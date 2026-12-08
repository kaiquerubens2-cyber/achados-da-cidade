import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import '../models/item_model.dart';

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
/// - 'notif_permission_asked' (bool): permissão já foi solicitada.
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
  static const String _keyPermissionAsked = 'notif_permission_asked';

  static const String typesTodos = 'todos';
  static const String typesPerdidos = 'perdidos';
  static const String typesEncontrados = 'encontrados';

  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  static bool _pluginInitialized = false;
  static bool _workmanagerInitialized = false;

  /// Roteador global para abrir o item ao tocar na notificação.
  static GoRouter? _router;

  /// Item aguardando navegação (app ainda abrindo).
  static String? _pendingItemId;

  /// Verdadeiro quando a notificação-resumo foi tocada antes de o
  /// roteador existir: ao registrar o roteador, vai para a Home.
  static bool _pendingHome = false;

  /// Registra o roteador do app e abre o item pendente, se houver.
  static void attachRouter(GoRouter router) {
    _router = router;
    final pending = _pendingItemId;
    if (pending != null) {
      _pendingItemId = null;
      router.push('/item/$pending');
    } else if (_pendingHome) {
      _pendingHome = false;
      router.go('/home');
    }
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
      router.push('/item/$id');
    } else {
      _pendingItemId = id;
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

  static Future<void> _ensurePluginInitialized() async {
    if (_pluginInitialized) return;
    const androidSettings =
        AndroidInitializationSettings('@mipmap/launcher_icon');
    const settings = InitializationSettings(android: androidSettings);
    await _plugin.initialize(
      settings: settings,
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
    _pluginInitialized = true;
  }

  /// Pede a permissão de notificações (Android 13+) uma única vez.
  /// Com [force], pede mesmo que já tenha sido pedida antes
  /// (usado quando o usuário liga o interruptor nas configurações).
  static Future<void> requestPermissionIfNeeded({bool force = false}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!force && (prefs.getBool(_keyPermissionAsked) ?? false)) return;
      await prefs.setBool(_keyPermissionAsked, true);
      await _ensurePluginInitialized();
      final androidPlugin = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      await androidPlugin?.requestNotificationsPermission();
    } catch (e) {
      debugPrint('Erro ao pedir permissão de notificações: $e');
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
        existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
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

      final lastRaw = prefs.getString(_keyLastNotifiedAt);
      if (lastRaw == null) {
        // Primeira execução: só marca o ponto de partida, sem
        // notificar itens que já estavam no mapa.
        await prefs.setString(
          _keyLastNotifiedAt,
          DateTime.now().toIso8601String(),
        );
        return;
      }
      final lastNotified =
          DateTime.tryParse(lastRaw) ?? DateTime.fromMillisecondsSinceEpoch(0);

      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }

      final snapshot = await FirebaseFirestore.instance
          .collection('items')
          .orderBy('createdAt', descending: true)
          .limit(20)
          .get();

      final items = snapshot.docs
          .map((doc) => ItemModel.fromMap(doc.id, doc.data()))
          .toList();

      final newer =
          items.where((item) => item.createdAt.isAfter(lastNotified)).toList();
      if (newer.isEmpty) return;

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

      if (toNotify.isEmpty) return;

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
          id: item.id.hashCode & 0x7fffffff,
          title: item.isLost
              ? '⚠️ Item perdido publicado'
              : '🔎 Novo item encontrado',
          body: '${item.title} • $place',
          notificationDetails: details,
          payload: item.id,
        );
      }

      if (toNotify.length > 3) {
        await _plugin.show(
          id: 999999,
          title: 'Achados da Cidade',
          body:
              'Você tem ${toNotify.length} itens novos no Achados da Cidade',
          notificationDetails: details,
          payload: '',
        );
      }
    } catch (e) {
      debugPrint('Erro na verificação de itens novos: $e');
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
