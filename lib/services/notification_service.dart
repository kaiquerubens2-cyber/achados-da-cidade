import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import '../models/item_model.dart';
import 'match_service.dart';

/// Notificações de itens novos publicados no mapa.
///
/// Sem servidor pago: o Android acorda o app a cada ~15 minutos
/// (WorkManager), o app consulta a coleção "items" do Firestore e
/// mostra uma notificação local para cada item novo desde a última
/// verificação. Funciona mesmo com o app fechado.
///
/// Preferências guardadas no SharedPreferences:
/// - 'notif_enabled' (bool, padrão true): liga/desliga os avisos.
/// - 'notif_types' ('todos' | 'perdidos' | 'encontrados', padrão 'todos').
/// - 'last_notified_at' (ISO 8601): createdAt mais recente já processado.
/// - 'notified_match_pairs' (lista de "<meuId>:<outroId>"): pares de
///   match já avisados, para não repetir a notificação.
/// - 'chat_notified_<chatId>' (int, millis): última mensagem de cada
///   conversa já avisada, para não repetir o aviso de mensagem nova.
/// - 'claim_notified_<itemId>_<claimerId>' (int, millis): última
///   reivindicação pendente já avisada ao autor do item.
/// - 'my_claim_items' (lista de itemIds): itens que eu reivindiquei,
///   gravada pelo ClaimService ao enviar uma reivindicação.
/// - 'myclaim_status_<itemId>' (String): último status conhecido da
///   minha reivindicação, para avisar quando ele mudar.
/// - 'notif_permission_granted' (bool): último estado da permissão
///   confirmado em primeiro plano. Serve de reserva para a
///   verificação em segundo plano, onde o canal nativo pode não
///   estar disponível; a fonte principal é a permissão de runtime
///   POST_NOTIFICATIONS, lida via MethodChannel na MainActivity
///   (areNotificationsEnabled() devolve falso em alguns aparelhos,
///   ex.: MIUI/HyperOS, mesmo com a permissão concedida).
class NotificationService {
  NotificationService._();

  static const String _channelId = 'novos_itens';
  static const String _channelName = 'Novos itens';
  static const String _channelDescription =
      'Avisa quando um item novo é publicado no mapa';

  static const String _uniqueTaskName = 'check_new_items_unique';
  static const String _taskName = 'checkNewItems';

  static const String _keyEnabled = 'notif_enabled';
  static const String _keyTypes = 'notif_types';
  static const String _keyLastNotifiedAt = 'last_notified_at';
  static const String _keyNotifiedMatchPairs = 'notified_match_pairs';
  static const String _keyPermissionGranted = 'notif_permission_granted';

  /// Canal nativo (MainActivity) para abrir as configurações do app.
  static const MethodChannel _settingsChannel =
      MethodChannel('achados/settings');

  /// Guarda apenas desta sessão: evita pedir a permissão duas
  /// vezes seguidas na mesma abertura do app. Na próxima abertura,
  /// se a permissão ainda não tiver sido concedida, pede de novo.
  static bool _permissionRequestedThisSession = false;

  static const String typesTodos = 'todos';
  static const String typesPerdidos = 'perdidos';
  static const String typesEncontrados = 'encontrados';

  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  /// Inicialização do plugin em andamento (ou já concluída).
  /// Guardar o Future evita inicializações concorrentes: quem
  /// chega durante a inicialização aguarda a mesma operação, em
  /// vez de chamar initialize() de novo em paralelo.
  static Future<void>? _initFuture;

  static bool _workmanagerInitialized = false;

  /// Roteador global para abrir a tela certa ao tocar na notificação.
  static GoRouter? _router;

  /// Payload aguardando navegação (app ainda abrindo): um id de item
  /// ou 'chat:<chatId>' para abrir a conversa.
  static String? _pendingPayload;

  /// Verdadeiro quando a notificação-resumo foi tocada antes de o
  /// roteador existir: ao registrar o roteador, vai para a Home.
  static bool _pendingHome = false;

  /// Registra o roteador do app e abre o destino pendente, se houver.
  static void attachRouter(GoRouter router) {
    _router = router;
    final pending = _pendingPayload;
    if (pending != null) {
      _pendingPayload = null;
      _navigateToPayload(router, pending);
    } else if (_pendingHome) {
      _pendingHome = false;
      router.go('/home');
    }
  }

  static void _navigateToPayload(GoRouter router, String payload) {
    if (payload.startsWith('chat:')) {
      final chatId = payload.substring('chat:'.length);
      if (chatId.isNotEmpty) {
        router.push('/chat/$chatId');
        return;
      }
    }
    router.push('/item/$payload');
  }

  static void _openFromPayload(String? payload) {
    final id = payload?.trim() ?? '';
    if (id.isEmpty) {
      final router = _router;
      if (router != null) {
        router.go('/home');
      } else {
        _pendingHome = true;
      }
      return;
    }
    final router = _router;
    if (router != null) {
      _navigateToPayload(router, id);
    } else {
      _pendingPayload = id;
    }
  }

  static void _onNotificationResponse(NotificationResponse response) {
    _openFromPayload(response.payload);
  }

  /// Inicializa o plugin de notificações e o canal do Android.
  /// Também verifica se o app foi aberto por um toque em notificação.
  static Future<void> initNotifications() async {
    try {
      await _ensurePluginInitialized();
      final launchDetails = await _plugin.getNotificationAppLaunchDetails();
      if (launchDetails?.didNotificationLaunchApp ?? false) {
        _openFromPayload(launchDetails?.notificationResponse?.payload);
      }
    } catch (e) {
      debugPrint('Erro ao inicializar notificações: $e');
    }
  }

  /// Aguarda a inicialização completa do plugin. Chamadas
  /// simultâneas aguardam o mesmo Future; se a inicialização
  /// falhar, o Future é descartado para a próxima chamada tentar
  /// de novo.
  static Future<void> _ensurePluginInitialized() async {
    _initFuture ??= _initializePlugin();
    try {
      await _initFuture;
    } catch (_) {
      _initFuture = null;
      rethrow;
    }
  }

  static Future<void> _initializePlugin() async {
    const androidSettings =
        AndroidInitializationSettings('@mipmap/launcher_icon');
    const settings = InitializationSettings(android: androidSettings);
    await _plugin.initialize(
      settings,
      onDidReceiveNotificationResponse: _onNotificationResponse,
    );
    final androidPlugin = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await androidPlugin?.createNotificationChannel(
      const AndroidNotificationChannel(
        _channelId,
        _channelName,
        description: _channelDescription,
        importance: Importance.high,
      ),
    );
  }

  /// Estado das notificações lido direto do Android, via canal
  /// nativo na MainActivity:
  /// - permissionGranted: permissão de runtime POST_NOTIFICATIONS
  ///   concedida (a fonte autoritativa no Android 13+);
  /// - notificationsEnabled: areNotificationsEnabled() do sistema
  ///   (informativo — tem falsos negativos na MIUI/HyperOS);
  /// - channelImportance: importância do canal "novos_itens"
  ///   (0 = categoria desativada; -1 = canal ainda não criado).
  ///
  /// Devolve null se o canal nativo não responder (ex.: isolate de
  /// fundo do WorkManager, iOS) — nesse caso vale a reserva de
  /// [permissionGranted].
  static Future<
      ({
        bool permissionGranted,
        bool notificationsEnabled,
        int channelImportance,
      })?> _nativeNotificationStatus() async {
    try {
      final raw = await _settingsChannel
          .invokeMethod<Map<Object?, Object?>>('notificationStatus');
      if (raw == null) return null;
      return (
        permissionGranted: raw['permissionGranted'] == true,
        notificationsEnabled: raw['notificationsEnabled'] == true,
        channelImportance: (raw['channelImportance'] as num?)?.toInt() ?? -1,
      );
    } catch (_) {
      return null;
    }
  }

  /// As notificações estão liberadas, segundo
  /// areNotificationsEnabled()? (Em plataformas sem essa consulta,
  /// devolve true.)
  ///
  /// Atenção: em alguns aparelhos (ex.: Xiaomi/MIUI/HyperOS), esta
  /// consulta devolve falso mesmo com a permissão concedida nas
  /// configurações. Por isso ela é só reserva: a palavra final é
  /// da permissão de runtime, via [_nativeNotificationStatus].
  static Future<bool> _notificationsEnabled() async {
    final androidPlugin = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (androidPlugin == null) return true;
    return await androidPlugin.areNotificationsEnabled() ?? false;
  }

  /// Guarda o estado da permissão confirmado em primeiro plano,
  /// para a verificação em segundo plano não depender só de
  /// areNotificationsEnabled() (que tem falsos negativos na MIUI).
  static Future<void> _cachePermissionState(bool granted) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_keyPermissionGranted, granted);
    } catch (_) {
      // Sem cache, vale só a consulta ao sistema.
    }
  }

  /// Estado atual da permissão, sem pedir nada ao usuário.
  ///
  /// A fonte autoritativa é a permissão de runtime
  /// POST_NOTIFICATIONS, lida pelo canal nativo: se ela está
  /// concedida, a permissão está liberada — mesmo que
  /// areNotificationsEnabled() diga o contrário (falso negativo
  /// conhecido na MIUI/HyperOS). Só quando o canal nativo não
  /// responde (isolate de fundo, iOS) vale a reserva:
  /// areNotificationsEnabled() ou o último estado confirmado em
  /// primeiro plano.
  static Future<bool> permissionGranted() async {
    try {
      await _ensurePluginInitialized();
      final native = await _nativeNotificationStatus();
      if (native != null) {
        await _cachePermissionState(native.permissionGranted);
        return native.permissionGranted;
      }
      if (await _notificationsEnabled()) {
        await _cachePermissionState(true);
        return true;
      }
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_keyPermissionGranted) ?? false;
    } catch (e) {
      debugPrint('Erro ao conferir permissão de notificações: $e');
      return false;
    }
  }

  /// A categoria "Novos itens" foi desativada pelo usuário nas
  /// configurações (importância do canal em NONE)?
  ///
  /// Nesse caso a permissão pode estar concedida, mas o Android
  /// descarta os avisos em silêncio — a interface orienta o
  /// usuário a reativar a categoria. Devolve false quando o
  /// estado do canal não pode ser lido.
  static Future<bool> channelBlocked() async {
    final native = await _nativeNotificationStatus();
    return native != null && native.channelImportance == 0;
  }

  /// Garante a permissão de notificações (Android 13+) e devolve
  /// se ela está liberada.
  ///
  /// Se a permissão de runtime já estiver concedida, devolve true
  /// sem pedir de novo. Caso contrário, pede ao sistema e confirma
  /// o resultado relendo a permissão de runtime — nunca decide
  /// apenas por areNotificationsEnabled(), que em alguns aparelhos
  /// (MIUI/HyperOS) devolve falso mesmo com a permissão liberada.
  ///
  /// Dentro da mesma abertura do app, o pedido é feito uma vez só
  /// (com [force], pede mesmo assim: usado ao ligar o interruptor
  /// nas configurações).
  static Future<bool> ensurePermission({bool force = false}) async {
    try {
      await _ensurePluginInitialized();
      final androidPlugin = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (androidPlugin == null) return true;
      if (await permissionGranted()) return true;
      if (!force && _permissionRequestedThisSession) {
        return false;
      }
      _permissionRequestedThisSession = true;
      await androidPlugin.requestNotificationsPermission();
      return permissionGranted();
    } catch (e) {
      debugPrint('Erro ao garantir permissão de notificações: $e');
      return permissionGranted();
    }
  }

  /// Pede a permissão de notificações se ela ainda não estiver
  /// concedida — a cada abertura do app, até o usuário liberar.
  static Future<void> requestPermissionIfNeeded({bool force = false}) async {
    await ensurePermission(force: force);
  }

  /// Abre a tela de configurações de notificação do app no
  /// Android (via canal nativo na MainActivity), para o usuário
  /// liberar a permissão quando o pedido direto não resolve.
  static Future<void> openAppNotificationSettings() async {
    try {
      await _settingsChannel.invokeMethod<void>('openNotificationSettings');
    } catch (e) {
      debugPrint('Erro ao abrir configurações de notificação: $e');
    }
  }

  /// Abre as configurações da categoria "Novos itens" (canal de
  /// notificação), para o usuário reativá-la quando ela foi
  /// desativada. Se a tela do canal não abrir, cai para a tela
  /// geral de notificações do app.
  static Future<void> openChannelSettings() async {
    try {
      await _settingsChannel.invokeMethod<void>('openChannelSettings');
    } catch (e) {
      debugPrint('Erro ao abrir configurações da categoria: $e');
      await openAppNotificationSettings();
    }
  }

  /// Registra a verificação periódica (a cada 15 minutos, com rede).
  /// Se o usuário desligou os avisos, cancela a tarefa.
  static Future<void> schedulePeriodicCheck() async {
    try {
      if (!_workmanagerInitialized) {
        await Workmanager().initialize(
          callbackDispatcher,
          isInDebugMode: false,
        );
        _workmanagerInitialized = true;
      }
      final prefs = await SharedPreferences.getInstance();
      final enabled = prefs.getBool(_keyEnabled) ?? true;
      if (!enabled) {
        await Workmanager().cancelByUniqueName(_uniqueTaskName);
        return;
      }
      await Workmanager().registerPeriodicTask(
        _uniqueTaskName,
        _taskName,
        frequency: const Duration(minutes: 15),
        constraints: Constraints(networkType: NetworkType.connected),
        existingWorkPolicy: ExistingWorkPolicy.keep,
      );
    } catch (e) {
      debugPrint('Erro ao agendar verificação de itens novos: $e');
    }
  }

  /// Cancela a verificação periódica.
  static Future<void> cancelPeriodicCheck() async {
    try {
      await Workmanager().cancelByUniqueName(_uniqueTaskName);
    } catch (e) {
      debugPrint('Erro ao cancelar verificação de itens novos: $e');
    }
  }

  /// Lê as preferências de notificação do usuário.
  static Future<({bool enabled, String types})> loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    return (
      enabled: prefs.getBool(_keyEnabled) ?? true,
      types: prefs.getString(_keyTypes) ?? typesTodos,
    );
  }

  /// Liga ou desliga os avisos (e agenda/cancela a verificação).
  static Future<void> setEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyEnabled, enabled);
    if (enabled) {
      await schedulePeriodicCheck();
    } else {
      await cancelPeriodicCheck();
    }
  }

  /// Define quais tipos de item geram aviso.
  static Future<void> setTypes(String types) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyTypes, types);
  }

  /// Verificação em segundo plano: busca itens novos e notifica.
  /// Nunca lança exceção — em background, qualquer erro é silencioso.
  static Future<void> checkForNewItems() async {
    try {
      WidgetsFlutterBinding.ensureInitialized();

      final prefs = await SharedPreferences.getInstance();
      final enabled = prefs.getBool(_keyEnabled) ?? true;
      if (!enabled) return;
      final types = prefs.getString(_keyTypes) ?? typesTodos;

      // Sem a permissão do Android, nenhuma notificação aparece —
      // e os marcadores não avançam, para nada se perder: quando a
      // permissão for concedida, a próxima verificação avisa.
      // A barreira é só a permissão de runtime (permissionGranted):
      // areNotificationsEnabled() não bloqueia mais nada, porque
      // tem falsos negativos em alguns aparelhos (MIUI/HyperOS).
      if (!await permissionGranted()) return;

      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }

      final lastRaw = prefs.getString(_keyLastNotifiedAt);
      if (lastRaw == null) {
        // Primeira execução: marca o ponto de partida dos itens
        // (sem notificar o que já estava no mapa), mas ainda
        // confere as conversas — uma mensagem recente do chat
        // precisa avisar já nesta primeira vez.
        await prefs.setString(
          _keyLastNotifiedAt,
          DateTime.now().toIso8601String(),
        );
        await _notifyChats(prefs);
        await _notifyClaims(prefs);
        return;
      }
      final lastNotified =
          DateTime.tryParse(lastRaw) ?? DateTime.fromMillisecondsSinceEpoch(0);

      final snapshot = await FirebaseFirestore.instance
          .collection('items')
          .orderBy('createdAt', descending: true)
          .limit(50)
          .get();

      final items = snapshot.docs
          .map((doc) => ItemModel.fromMap(doc.id, doc.data()))
          .toList();

      final newer =
          items.where((item) => item.createdAt.isAfter(lastNotified)).toList();
      if (newer.isEmpty) {
        // Mesmo sem item novo, pode ter surgido um match entre um
        // item meu antigo e um item que já estava no mapa.
        await _notifyMatches(prefs, items);
        await _notifyChats(prefs);
        await _notifyClaims(prefs);
        return;
      }

      // Marca tudo o que foi visto como processado, mesmo o que o
      // filtro do usuário não vai notificar — assim nada se repete.
      final newest = newer
          .map((item) => item.createdAt)
          .reduce((a, b) => a.isAfter(b) ? a : b);
      await prefs.setString(_keyLastNotifiedAt, newest.toIso8601String());

      final myUid = FirebaseAuth.instance.currentUser?.uid;
      final toNotify = newer.where((item) {
        if (!item.isOpen) return false;
        if (myUid != null && item.authorId == myUid) return false;
        switch (types) {
          case typesPerdidos:
            return item.isLost;
          case typesEncontrados:
            return item.isFound;
          default:
            return true;
        }
      }).toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

      if (toNotify.isEmpty) {
        await _notifyMatches(prefs, items);
        await _notifyChats(prefs);
        await _notifyClaims(prefs);
        return;
      }

      await _ensurePluginInitialized();

      const details = NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          _channelName,
          channelDescription: _channelDescription,
          importance: Importance.high,
          priority: Priority.high,
          icon: '@mipmap/launcher_icon',
        ),
      );

      for (final item in toNotify.take(3)) {
        final place = (item.neighborhood != null &&
                item.neighborhood!.trim().isNotEmpty)
            ? item.neighborhood!.trim()
            : item.category;
        await _plugin.show(
          item.id.hashCode & 0x7fffffff,
          item.isLost
              ? '⚠️ Item perdido publicado'
              : '🔎 Novo item encontrado',
          '${item.title} • $place',
          details,
          payload: item.id,
        );
      }

      if (toNotify.length > 3) {
        await _plugin.show(
          999999,
          'Achados da Cidade',
          'Você tem ${toNotify.length} itens novos no Achados da Cidade',
          details,
          payload: '',
        );
      }

      // Depois dos avisos de itens novos, procura matches entre os
      // meus itens abertos e o que apareceu no mapa.
      await _notifyMatches(prefs, items);

      // Por fim, avisa mensagens novas das conversas do chat e
      // novidades das reivindicações de posse.
      await _notifyChats(prefs);
      await _notifyClaims(prefs);
    } catch (e) {
      debugPrint('Erro na verificação de itens novos: $e');
    }
  }

  /// Procura possíveis matches (perdido × encontrado) entre os meus
  /// itens abertos e os itens recentes do mapa, e avisa os pares
  /// ainda não notificados (no máximo 3 por verificação).
  ///
  /// Só roda com usuário logado e respeita o interruptor de avisos
  /// (quem chama já conferiu 'notif_enabled'). Tocar na notificação
  /// abre os detalhes do item da outra pessoa.
  static Future<void> _notifyMatches(
    SharedPreferences prefs,
    List<ItemModel> recentItems,
  ) async {
    try {
      final myUid = FirebaseAuth.instance.currentUser?.uid;
      if (myUid == null) return;

      // Meus itens abertos: consulta própria, porque um item meu
      // antigo pode não estar entre os recentes do mapa.
      final mineSnapshot = await FirebaseFirestore.instance
          .collection('items')
          .where('authorId', isEqualTo: myUid)
          .get();
      final myOpenItems = mineSnapshot.docs
          .map((doc) => ItemModel.fromMap(doc.id, doc.data()))
          .where((item) => item.isOpen)
          .toList();
      if (myOpenItems.isEmpty) return;

      final matches =
          findMatches(myItems: myOpenItems, allItems: recentItems);
      if (matches.isEmpty) return;

      final notifiedPairs =
          (prefs.getStringList(_keyNotifiedMatchPairs) ?? <String>[]).toSet();
      final newMatches = matches
          .where(
            (match) =>
                !notifiedPairs.contains('${match.mine.id}:${match.other.id}'),
          )
          .toList();
      if (newMatches.isEmpty) return;

      await _ensurePluginInitialized();

      const details = NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          _channelName,
          channelDescription: _channelDescription,
          importance: Importance.high,
          priority: Priority.high,
          icon: '@mipmap/launcher_icon',
        ),
      );

      final shownPairs = <String>[];
      for (final match in newMatches.take(3)) {
        final mine = match.mine;
        final other = match.other;
        final place = (other.neighborhood != null &&
                other.neighborhood!.trim().isNotEmpty)
            ? other.neighborhood!.trim()
            : 'Atalaia';
        final body = mine.isLost
            ? "Alguém achou algo parecido com '${mine.title}': "
                '${other.title} em $place. Toque para conferir.'
            : 'Alguém perdeu algo parecido com o que você achou: '
                '${other.title} em $place. Toque para conferir.';
        await _plugin.show(
          'match:${mine.id}:${other.id}'.hashCode & 0x7fffffff,
          '🎯 Possível match!',
          body,
          details,
          payload: other.id,
        );
        shownPairs.add('${mine.id}:${other.id}');
      }

      // Guarda os pares avisados para não repetir. A lista é
      // limitada para não crescer sem fim no aparelho.
      final updatedPairs = [...notifiedPairs, ...shownPairs];
      final trimmedPairs = updatedPairs.length > 200
          ? updatedPairs.sublist(updatedPairs.length - 200)
          : updatedPairs;
      await prefs.setStringList(_keyNotifiedMatchPairs, trimmedPairs);
    } catch (e) {
      debugPrint('Erro na verificação de matches: $e');
    }
  }

  /// Avisa mensagens novas das conversas do chat interno.
  ///
  /// Para cada conversa minha cuja última mensagem é da outra pessoa
  /// e é mais nova que o último aviso, mostra uma notificação com
  /// payload 'chat:<chatId>' (o toque abre a conversa). O marcador
  /// 'chat_notified_<chatId>' (millis) evita repetir o aviso; na
  /// primeira vez que uma conversa é vista, uma mensagem recente
  /// (menos de 30 minutos) avisa normalmente, e uma antiga só
  /// grava o marcador, sem notificar.
  static Future<void> _notifyChats(SharedPreferences prefs) async {
    try {
      final myUid = FirebaseAuth.instance.currentUser?.uid;
      if (myUid == null) return;

      final snapshot = await FirebaseFirestore.instance
          .collection('chats')
          .where('participants', arrayContains: myUid)
          .limit(20)
          .get();
      if (snapshot.docs.isEmpty) return;

      const details = NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          _channelName,
          channelDescription: _channelDescription,
          importance: Importance.high,
          priority: Priority.high,
          icon: '@mipmap/launcher_icon',
        ),
      );

      var shown = 0;
      for (final doc in snapshot.docs) {
        final data = doc.data();
        final lastSenderId = (data['lastSenderId'] as String?) ?? '';
        if (lastSenderId.isEmpty || lastSenderId == myUid) continue;

        final lastMessageAtRaw = data['lastMessageAt'];
        final lastMessageAt =
            lastMessageAtRaw is Timestamp ? lastMessageAtRaw.toDate() : null;
        if (lastMessageAt == null) continue;

        final key = 'chat_notified_${doc.id}';
        final millis = lastMessageAt.millisecondsSinceEpoch;
        final seen = prefs.getInt(key);
        if (seen == null) {
          // Primeira vez vendo esta conversa: mensagem antiga só
          // marca o ponto de partida; mensagem recente (menos de
          // 30 minutos) avisa normalmente, como as demais.
          final age = DateTime.now().difference(lastMessageAt);
          if (age > const Duration(minutes: 30)) {
            await prefs.setInt(key, millis);
            continue;
          }
        } else if (millis <= seen) {
          continue;
        }
        if (shown >= 5) continue;

        final namesRaw = data['participantNames'];
        var senderName = 'Alguém';
        if (namesRaw is Map) {
          final name = namesRaw[lastSenderId]?.toString().trim() ?? '';
          if (name.isNotEmpty) senderName = name;
        }
        final lastMessage = ((data['lastMessage'] as String?) ?? '').trim();
        final summary = lastMessage.length > 80
            ? '${lastMessage.substring(0, 80)}…'
            : lastMessage;

        await _ensurePluginInitialized();
        await _plugin.show(
          'chat:${doc.id}'.hashCode & 0x7fffffff,
          '💬 Nova mensagem',
          summary.isEmpty ? senderName : '$senderName: $summary',
          details,
          payload: 'chat:${doc.id}',
        );
        await prefs.setInt(key, millis);
        shown++;
      }
    } catch (e) {
      debugPrint('Erro na verificação de mensagens do chat: $e');
    }
  }

  /// Avisa novidades das reivindicações de posse (claims):
  ///
  /// - Para o AUTOR: reivindicações pendentes novas nos itens dele
  ///   ("🤝 Nova reivindicação"). O texto nunca mostra a resposta
  ///   de quem reivindicou — ela só aparece dentro do app, para o
  ///   autor conferir.
  /// - Para quem REIVINDICOU: mudança de status da própria
  ///   reivindicação (aprovada/recusada), com texto genérico.
  ///
  /// Respeita o interruptor geral de avisos (quem chama já conferiu
  /// 'notif_enabled' e a permissão) e o filtro "Avisar sobre":
  /// reivindicações de itens perdidos só avisam quem escolheu
  /// 'perdidos' ou 'todos', e o mesmo vale para encontrados.
  ///
  /// Como as regras não permitem listar claims de vários itens de
  /// uma vez, as minhas reivindicações são acompanhadas pela lista
  /// 'my_claim_items' gravada no aparelho pelo ClaimService.
  static Future<void> _notifyClaims(SharedPreferences prefs) async {
    try {
      final myUid = FirebaseAuth.instance.currentUser?.uid;
      if (myUid == null) return;

      final types = prefs.getString(_keyTypes) ?? typesTodos;
      bool typeAllowed(String itemType) {
        switch (types) {
          case typesPerdidos:
            return itemType == ItemModel.typePerdido;
          case typesEncontrados:
            return itemType == ItemModel.typeEncontrado;
          default:
            return true;
        }
      }

      const details = NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          _channelName,
          channelDescription: _channelDescription,
          importance: Importance.high,
          priority: Priority.high,
          icon: '@mipmap/launcher_icon',
        ),
      );

      final firestore = FirebaseFirestore.instance;
      var shown = 0;

      // --- Reivindicações pendentes nos MEUS itens (sou o autor) ---
      final mineSnapshot = await firestore
          .collection('items')
          .where('authorId', isEqualTo: myUid)
          .limit(20)
          .get();
      for (final itemDoc in mineSnapshot.docs) {
        if (shown >= 3) break;
        final itemData = itemDoc.data();
        final itemType =
            (itemData['type'] as String?) ?? ItemModel.typeEncontrado;
        if (!typeAllowed(itemType)) continue;
        final itemTitle = (itemData['title'] as String?) ?? 'seu item';

        final claimsSnapshot = await itemDoc.reference
            .collection('claims')
            .where('status', isEqualTo: ItemClaim.statusPendente)
            .limit(10)
            .get();
        for (final claimDoc in claimsSnapshot.docs) {
          if (shown >= 3) break;
          final data = claimDoc.data();
          final updatedRaw = data['updatedAt'] ?? data['createdAt'];
          final updatedAt =
              updatedRaw is Timestamp ? updatedRaw.toDate() : null;
          if (updatedAt == null) continue;

          final key =
              'claim_notified_${myUid}_${itemDoc.id}_${claimDoc.id}';
          final millis = updatedAt.millisecondsSinceEpoch;
          final seen = prefs.getInt(key);
          if (seen == null) {
            // Primeira vez vendo esta reivindicação: se ela já é
            // antiga, só marca o ponto de partida, sem notificar.
            final age = DateTime.now().difference(updatedAt);
            if (age > const Duration(minutes: 30)) {
              await prefs.setInt(key, millis);
              continue;
            }
          } else if (millis <= seen) {
            continue;
          }

          await _ensurePluginInitialized();
          await _plugin.show(
            'claim:${itemDoc.id}:${claimDoc.id}'.hashCode & 0x7fffffff,
            '🤝 Nova reivindicação',
            'Alguém reivindicou seu item "$itemTitle". '
                'Abra o app para conferir.',
            details,
            payload: itemDoc.id,
          );
          await prefs.setInt(key, millis);
          shown++;
        }
      }

      // --- Mudanças de status nas reivindicações que EU fiz ---
      final myClaimItems =
          prefs.getStringList('my_claim_items_$myUid') ??
              const <String>[];
      for (final itemId in myClaimItems.take(20)) {
        final claimSnap = await firestore
            .collection('items')
            .doc(itemId)
            .collection('claims')
            .doc(myUid)
            .get();
        final data = claimSnap.data();
        if (data == null) continue;
        final status =
            (data['status'] as String?) ?? ItemClaim.statusPendente;
        final key = 'myclaim_status_${myUid}_$itemId';
        final previous = prefs.getString(key);
        await prefs.setString(key, status);
        if (previous == status) continue;
        if (status == ItemClaim.statusPendente) continue;

        // Na primeira vez que vemos esta reivindicação, só avisa
        // se a decisão for recente (menos de 30 minutos).
        if (previous == null) {
          final updatedRaw = data['updatedAt'];
          final updatedAt =
              updatedRaw is Timestamp ? updatedRaw.toDate() : null;
          if (updatedAt == null ||
              DateTime.now().difference(updatedAt) >
                  const Duration(minutes: 30)) {
            continue;
          }
        }

        // Título e tipo do item para o texto e para o filtro
        // "Avisar sobre" (o documento público é legível).
        var itemTitle = 'o item';
        var itemType = ItemModel.typeEncontrado;
        try {
          final itemSnap =
              await firestore.collection('items').doc(itemId).get();
          final itemData = itemSnap.data();
          if (itemData != null) {
            itemTitle = (itemData['title'] as String?) ?? itemTitle;
            itemType = (itemData['type'] as String?) ?? itemType;
          }
        } catch (_) {
          // Sem o item, o aviso sai com o texto genérico.
        }
        if (!typeAllowed(itemType)) continue;

        await _ensurePluginInitialized();
        if (status == ItemClaim.statusAprovada) {
          await _plugin.show(
            'myclaim:$itemId'.hashCode & 0x7fffffff,
            '🎉 Reivindicação aprovada',
            'Sua reivindicação de "$itemTitle" foi aprovada! '
                'O contato já está liberado no app.',
            details,
            payload: itemId,
          );
        } else if (status == ItemClaim.statusRecusada) {
          await _plugin.show(
            'myclaim:$itemId'.hashCode & 0x7fffffff,
            'Reivindicação não aceita',
            'Sua reivindicação de "$itemTitle" não foi aceita '
                'desta vez. Você pode tentar de novo no app.',
            details,
            payload: itemId,
          );
        }
      }
    } catch (e) {
      debugPrint('Erro na verificação de reivindicações: $e');
    }
  }
}

/// Ponto de entrada do WorkManager (isolate de fundo).
/// Precisa ser uma função top-level para o Android encontrá-la.
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    await NotificationService.checkForNewItems();
    return Future.value(true);
  });
}
