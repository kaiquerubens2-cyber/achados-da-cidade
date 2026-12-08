import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import 'package:achados_da_cidade/models/item_model.dart';
import 'package:achados_da_cidade/services/auth_service.dart';
import 'package:achados_da_cidade/services/chat_service.dart';
import 'package:achados_da_cidade/services/claim_service.dart';
import 'package:achados_da_cidade/services/item_service.dart';
import 'package:achados_da_cidade/services/match_service.dart';
import 'package:achados_da_cidade/services/analytics_service.dart';
import 'package:achados_da_cidade/services/notification_service.dart';
import 'package:achados_da_cidade/theme.dart';

/// Centro padrão do mapa: Atalaia-AL.
const LatLng kAtalaia = LatLng(-9.5036, -36.0125);

class AppRouter {
  static GoRouter createRouter(AuthService authService) {
    final router = GoRouter(
      observers: [AnalyticsService.observer],
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => const WelcomeScreen(),
        ),
        GoRoute(
          path: '/login',
          builder: (context, state) => LoginScreen(
            startInRegisterMode: state.uri.queryParameters['cadastro'] == '1',
          ),
        ),
        GoRoute(
          path: '/home',
          builder: (context, state) => const HomeScreen(),
        ),
        GoRoute(
          path: '/add',
          builder: (context, state) => const AddItemScreen(),
        ),
        GoRoute(
          path: '/meus',
          builder: (context, state) => const MyItemsScreen(),
        ),
        GoRoute(
          path: '/matches',
          builder: (context, state) => const MatchesScreen(),
        ),
        GoRoute(
          path: '/conversas',
          builder: (context, state) => const ConversationsScreen(),
        ),
        GoRoute(
          path: '/chat/:id',
          builder: (context, state) =>
              ChatScreen(chatId: state.pathParameters['id']!),
        ),
        GoRoute(
          path: '/item/:id',
          builder: (context, state) =>
              ItemDetailScreen(itemId: state.pathParameters['id']!),
        ),
        GoRoute(
          path: '/sobre',
          builder: (context, state) => const AboutScreen(),
        ),
      ],
    );
    // Permite abrir o item ao tocar numa notificação.
    NotificationService.attachRouter(router);
    return router;
  }
}

// ---------------------------------------------------------------------------
// Utilidades
// ---------------------------------------------------------------------------

/// Avatar circular com as iniciais do nome (para listas de conversa).
Widget initialsAvatar(String name, {double radius = 22}) {
  final parts = name.trim().split(RegExp(r'\s+'))
      .where((part) => part.isNotEmpty)
      .toList();
  var initials = '?';
  if (parts.isNotEmpty) {
    initials = parts.first[0].toUpperCase();
    if (parts.length > 1) {
      initials += parts.last[0].toUpperCase();
    }
  }
  return CircleAvatar(
    radius: radius,
    backgroundColor: AppColors.emerald,
    child: Text(
      initials,
      style: const TextStyle(
        color: Colors.white,
        fontWeight: FontWeight.w800,
        fontSize: 15,
      ),
    ),
  );
}

/// Horário curto para listas de conversa:
/// "agora", "há 5 min", "ontem", "14:32" (hoje) ou "08/12".
String chatTimeLabel(DateTime? date) {
  if (date == null) return '';
  final now = DateTime.now();
  final diff = now.difference(date);
  if (diff.inMinutes < 1) return 'agora';
  if (diff.inMinutes < 60) return 'há ${diff.inMinutes} min';
  final today = DateTime(now.year, now.month, now.day);
  final messageDay = DateTime(date.year, date.month, date.day);
  if (messageDay == today) return DateFormat('HH:mm').format(date);
  if (today.difference(messageDay).inDays == 1) return 'ontem';
  return DateFormat('dd/MM').format(date);
}

String relativeDate(DateTime date) {
  final now = DateTime.now();
  final diff = now.difference(date);
  if (diff.inMinutes < 1) return 'agora mesmo';
  if (diff.inMinutes < 60) return 'há ${diff.inMinutes} min';
  if (diff.inHours < 24) {
    return diff.inHours == 1 ? 'há 1 hora' : 'há ${diff.inHours} horas';
  }
  if (diff.inDays < 7) {
    return diff.inDays == 1 ? 'há 1 dia' : 'há ${diff.inDays} dias';
  }
  return DateFormat('dd/MM/yyyy').format(date);
}

/// Remove acentos e normaliza o texto para comparações tolerantes.
String normalizeText(String text) {
  const accents = {
    'á': 'a', 'à': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a',
    'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e',
    'í': 'i', 'ì': 'i', 'î': 'i', 'ï': 'i',
    'ó': 'o', 'ò': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o',
    'ú': 'u', 'ù': 'u', 'û': 'u', 'ü': 'u',
    'ç': 'c', 'ñ': 'n',
  };
  var result = text.toLowerCase().trim();
  accents.forEach((from, to) {
    result = result.replaceAll(from, to);
  });
  return result.replaceAll(RegExp(r'\s+'), ' ');
}

String onlyDigits(String text) => text.replaceAll(RegExp(r'[^0-9]'), '');

/// Formata um telefone brasileiro para exibição:
/// 11 dígitos → (82) 99409-6014; 10 dígitos → (82) 9409-6014.
/// Qualquer outro tamanho é mostrado como está.
String formatPhoneBr(String phone) {
  final digits = onlyDigits(phone);
  if (digits.length == 11) {
    return '(${digits.substring(0, 2)}) '
        '${digits.substring(2, 7)}-${digits.substring(7)}';
  }
  if (digits.length == 10) {
    return '(${digits.substring(0, 2)}) '
        '${digits.substring(2, 6)}-${digits.substring(6)}';
  }
  return phone;
}

void showMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message)),
  );
}

Widget itemPhoto(ItemModel item, {double? height, double? width}) {
  return _ItemImage(item: item, height: height, width: width);
}

/// Foto de um registro: a foto em base64 guardada no Firestore.
///
/// URLs externas de imagem NÃO são mais carregadas (correção A7):
/// um anúncio com URL arbitrária registraria o IP de quem abrisse
/// a tela. Sem foto (ou com base64 inválido), mostra o placeholder.
class _ItemImage extends StatelessWidget {
  final ItemModel item;
  final double? height;
  final double? width;

  const _ItemImage({required this.item, this.height, this.width});

  @override
  Widget build(BuildContext context) {
    final base64 = item.imageBase64;
    if (base64 != null && base64.isNotEmpty) {
      try {
        return Image.memory(
          base64Decode(base64),
          height: height,
          width: width,
          fit: BoxFit.cover,
          errorBuilder: (context, error, stack) =>
              _photoPlaceholder(context, height, width),
        );
      } catch (_) {
        // Base64 inválido: mostra o placeholder.
      }
    }
    return _photoPlaceholder(context, height, width);
  }
}

Widget _photoPlaceholder(BuildContext context, double? height, double? width) {
  final scheme = Theme.of(context).colorScheme;
  return Container(
    height: height,
    width: width,
    color: scheme.surfaceContainerHighest,
    child: Center(
      child: Icon(
        Icons.image_not_supported_outlined,
        color: scheme.onSurfaceVariant,
      ),
    ),
  );
}

// ---------------------------------------------------------------------------
// Componentes visuais compartilhados (identidade do app)
// ---------------------------------------------------------------------------

/// Selo de status em cápsula: verde (encontrado), coral (perdido)
/// ou cinza (devolvido).
Widget statusPill(ItemModel item) {
  final Color background;
  final IconData icon;
  final String label;
  if (item.isReturned) {
    background = AppColors.greyReturned;
    icon = Icons.check_circle;
    label = 'Devolvido';
  } else if (item.isLost) {
    background = AppColors.coral;
    icon = Icons.search;
    label = 'Perdido';
  } else {
    background = AppColors.found;
    icon = Icons.volunteer_activism;
    label = 'Encontrado';
  }
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(999),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: Colors.white),
        const SizedBox(width: 5),
        Text(
          label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    ),
  );
}

/// Selo neutro de categoria.
Widget categoryPill(BuildContext context, String category) {
  final scheme = Theme.of(context).colorScheme;
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: scheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(
      category,
      style: TextStyle(
        color: scheme.onSurface,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

/// Selo dourado de gratificação. No card da lista usa a versão
/// compacta ("💰 R$ 50"); nos detalhes, a completa
/// ("💰 Gratificação: R$ 50").
Widget rewardPill(ItemModel item, {bool compact = false}) {
  final reward = formatReward(item.reward);
  final pill = Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: AppColors.gold,
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(
      compact ? '💰 $reward' : '💰 Gratificação: $reward',
      maxLines: compact ? 1 : null,
      overflow: compact ? TextOverflow.ellipsis : null,
      style: const TextStyle(
        color: AppColors.navy,
        fontSize: 12,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
  // Na versão compacta, limita a largura para uma gratificação longa
  // não estourar o card (o texto corta com "...").
  if (!compact) return pill;
  return ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 170),
    child: pill,
  );
}

/// Formata a gratificação para exibição: valores numéricos viram
/// "R$ 50,00"; textos livres ("um lanche", por exemplo) passam
/// como foram escritos.
String formatReward(String raw) {
  final text = raw.trim();
  final value = double.tryParse(text.replaceAll(',', '.'));
  if (value == null) return text;
  final fixed = value.toStringAsFixed(2).replaceAll('.', ',');
  return 'R\$ $fixed';
}

/// Compartilha um registro (WhatsApp, redes sociais etc.) com um
/// texto pronto que divulga o app.
Future<void> shareItem(ItemModel item) async {
  final neighborhood = item.neighborhood?.trim() ?? '';
  final placePart = neighborhood.isEmpty ? '' : ' — $neighborhood';
  final base = item.isFound
      ? '🔎 Achado em Atalaia: ${item.title} (${item.category})$placePart. '
          'É seu? Reivindique no app Achados da Cidade com um detalhe '
          'que só você sabe e recupere com segurança.'
      : '⚠️ Perdido em Atalaia: ${item.title} (${item.category})$placePart. '
          'Viu por aí? Avise pelo app Achados da Cidade e ajude a '
          'devolver com segurança.';
  final withReward = item.hasReward
      ? '$base 💰 Gratificação: ${formatReward(item.reward)}.'
      : base;
  final itemId = item.id.trim();
  final link = itemId.isEmpty
      ? 'https://kaiquerubens2-cyber.github.io/achados-da-cidade/'
      : 'https://kaiquerubens2-cyber.github.io/achados-da-cidade/?item=$itemId';
  final text = '$withReward\n\nVeja o item e baixe o app: $link';
  AnalyticsService.logShare();
  try {
    await SharePlus.instance.share(
      ShareParams(
        text: text,
        subject: 'Achados da Cidade — ${item.title}',
      ),
    );
  } catch (_) {
    // Se o compartilhamento falhar, não há nada a fazer aqui:
    // o usuário pode tentar de novo pelo botão.
  }
}

/// Selo neutro com a distância entre dois itens de um match
/// ("a 800 m" / "a 2,3 km"). Não aparece quando a distância é
/// desconhecida.
Widget distancePill(BuildContext context, double distanceKm) {
  final text = formatMatchDistance(distanceKm);
  if (text.isEmpty) return const SizedBox.shrink();
  final scheme = Theme.of(context).colorScheme;
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: scheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(999),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.place_outlined, size: 13, color: scheme.onSurface),
        const SizedBox(width: 4),
        Text(
          text,
          style: TextStyle(
            color: scheme.onSurface,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );
}

/// Card de um possível match: meu item de um lado, o item parecido
/// do outro, com distância e botões para abrir os dois registros.
Widget matchCard(BuildContext context, ItemMatch match) {
  final textTheme = Theme.of(context).textTheme;
  final scheme = Theme.of(context).colorScheme;
  final mine = match.mine;
  final other = match.other;

  return Card(
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('🎯', style: TextStyle(fontSize: 16)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Seu item: ${mine.title}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w800),
                ),
              ),
              const SizedBox(width: 8),
              statusPill(mine),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: itemPhoto(other, height: 56, width: 56),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Possível match: ${other.title}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        statusPill(other),
                        categoryPill(context, other.category),
                        distancePill(context, match.distanceKm),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.schedule,
                              size: 13,
                              color: scheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 3),
                            Text(
                              relativeDate(other.createdAt),
                              style: textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => context.push('/item/${mine.id}'),
                  child: const Text('Ver meu item'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.gold,
                    foregroundColor: AppColors.navy,
                  ),
                  onPressed: () => context.push('/item/${other.id}'),
                  child: const Text('Ver item'),
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

/// Tiles do mapa: Esri World Street Map (grátis, sem chave de API,
/// visual limpo estilo Google Maps). Atenção: a Esri usa a ordem
/// {z}/{y}/{x} na URL.
TileLayer esriTileLayer() {
  return TileLayer(
    urlTemplate:
        'https://server.arcgisonline.com/ArcGIS/rest/services/World_Street_Map/MapServer/tile/{z}/{y}/{x}',
    retinaMode: false,
    userAgentPackageName: 'com.achados_dacidade',
    maxZoom: 19,
  );
}

/// Atribuição obrigatória dos tiles (Esri + OpenStreetMap).
/// Fica no canto inferior esquerdo para não ficar atrás do botão
/// flutuante "Novo registro" (canto inferior direito).
Widget mapAttribution() {
  return const RichAttributionWidget(
    alignment: AttributionAlignment.bottomLeft,
    attributions: [
      TextSourceAttribution(
        'Esri, HERE, Garmin, © OpenStreetMap contributors',
        prependCopyright: false,
      ),
    ],
  );
}

/// Marcador do mapa: pin colorido dentro de um círculo branco com
/// sombra, para destacar sobre qualquer fundo de mapa.
Widget mapPin({
  required Color color,
  required IconData icon,
  VoidCallback? onTap,
}) {
  final pin = Container(
    width: 52,
    height: 52,
    decoration: BoxDecoration(
      color: Colors.white,
      shape: BoxShape.circle,
      border: Border.all(color: color, width: 2.5),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.25),
          blurRadius: 6,
          offset: const Offset(0, 2),
        ),
      ],
    ),
    child: Icon(icon, color: color, size: 30),
  );
  if (onTap == null) return pin;
  return GestureDetector(onTap: onTap, child: pin);
}

/// Marcador de um registro, com a cor do seu tipo/status.
Marker itemMarker(ItemModel item, {VoidCallback? onTap}) {
  final color = item.isReturned
      ? AppColors.greyReturned
      : (item.isLost ? AppColors.coral : AppColors.found);
  return Marker(
    point: LatLng(item.latitude, item.longitude),
    width: 56,
    height: 56,
    child: mapPin(
      color: color,
      icon: item.isReturned ? Icons.check_circle : Icons.location_on,
      onTap: onTap,
    ),
  );
}

/// Logo do app com cantos arredondados e sombra suave.
Widget appLogo(double size) {
  final radius = BorderRadius.circular(size * 0.22);
  return Container(
    decoration: BoxDecoration(
      borderRadius: radius,
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.25),
          blurRadius: 18,
          offset: const Offset(0, 8),
        ),
      ],
    ),
    child: ClipRRect(
      borderRadius: radius,
      child: Image.asset(
        'assets/icons/app_icon.png',
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stack) => Container(
          width: size,
          height: size,
          color: AppColors.navy,
          child: Icon(
            Icons.travel_explore,
            color: AppColors.gold,
            size: size * 0.5,
          ),
        ),
      ),
    ),
  );
}

/// Botão flutuante estendido com o gradiente da marca.
class GradientFab extends StatelessWidget {
  final VoidCallback onPressed;
  final String label;
  final IconData icon;

  const GradientFab({
    super.key,
    required this.onPressed,
    required this.label,
    this.icon = Icons.add,
  });

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(18);
    // FloatingActionButton.extended se dimensiona pelo conteúdo (ícone +
    // texto), então nada é cortado. O gradiente e a sombra ficam no
    // Container externo, que acompanha exatamente o tamanho do botão;
    // o FAB em si vai transparente e sem elevação para não vazar
    // nenhum retângulo atrás do gradiente.
    return Container(
      decoration: BoxDecoration(
        gradient: AppColors.brandGradient,
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: AppColors.navy.withValues(alpha: 0.35),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: FloatingActionButton.extended(
        onPressed: onPressed,
        backgroundColor: Colors.transparent,
        elevation: 0,
        highlightElevation: 0,
        hoverElevation: 0,
        focusElevation: 0,
        splashColor: Colors.white.withValues(alpha: 0.25),
        shape: RoundedRectangleBorder(borderRadius: radius),
        extendedPadding: const EdgeInsets.symmetric(horizontal: 20),
        extendedIconLabelSpacing: 8,
        icon: Icon(icon, color: Colors.white, size: 22),
        label: Text(
          label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

/// Estado vazio amigável: ícone em círculo suave + título + explicação.
Widget emptyState(
  BuildContext context, {
  required IconData icon,
  required String title,
  required String subtitle,
}) {
  final scheme = Theme.of(context).colorScheme;
  final textTheme = Theme.of(context).textTheme;
  return Center(
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 88,
            height: 88,
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 40, color: scheme.primary),
          ),
          const SizedBox(height: 16),
          Text(
            title,
            textAlign: TextAlign.center,
            style: textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: textTheme.bodyMedium
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    ),
  );
}

/// Card de registro usado na lista da Home e em Meus registros:
/// foto grande à esquerda, título forte, categoria • bairro,
/// selo de status e tempo decorrido.
Widget itemCard(
  BuildContext context,
  ItemModel item, {
  required VoidCallback onTap,
  Widget? trailing,
}) {
  final scheme = Theme.of(context).colorScheme;
  final textTheme = Theme.of(context).textTheme;
  final subtitle = [
    item.category,
    if (item.neighborhood != null && item.neighborhood!.isNotEmpty)
      item.neighborhood!,
  ].join(' • ');

  return Card(
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: itemPhoto(item, height: 76, width: 76),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleMedium,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      statusPill(item),
                      if (item.hasReward)
                        rewardPill(item, compact: true),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.schedule,
                            size: 13,
                            color: scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            relativeDate(item.createdAt),
                            style: textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
            // Sem ação própria (ex.: menu de Meus registros), o card
            // ganha um botão discreto de compartilhar.
            trailing ??
                IconButton(
                  icon: const Icon(Icons.share_outlined, size: 20),
                  color: scheme.onSurfaceVariant,
                  tooltip: 'Compartilhar',
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.all(6),
                  constraints:
                      const BoxConstraints(minWidth: 36, minHeight: 36),
                  onPressed: () => shareItem(item),
                ),
          ],
        ),
      ),
    ),
  );
}

// ---------------------------------------------------------------------------
// Boas-vindas
// ---------------------------------------------------------------------------

class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    final goldButton = ElevatedButton.styleFrom(
      backgroundColor: AppColors.gold,
      foregroundColor: AppColors.navy,
      minimumSize: const Size.fromHeight(54),
      textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
    );
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(gradient: AppColors.brandGradient),
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                  appLogo(132),
                  const SizedBox(height: 24),
                  const Text(
                    'Achados da Cidade',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                      letterSpacing: -0.4,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Buscar • Encontrar • Aproveitar',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: AppColors.goldBright,
                      letterSpacing: 0.4,
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Perdeu algo em Atalaia? Achou algo na rua?\n'
                    'Registre no mapa e ajude o item a voltar para o dono.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 15,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 22),
                  const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _WelcomeFeature(icon: Icons.map_outlined, label: 'Mapa'),
                      SizedBox(width: 8),
                      _WelcomeFeature(
                        icon: Icons.photo_camera_outlined,
                        label: 'Foto',
                      ),
                      SizedBox(width: 8),
                      _WelcomeFeature(
                        icon: Icons.handshake_outlined,
                        label: 'Devolução',
                      ),
                    ],
                  ),
                  const SizedBox(height: 32),
                  if (auth.isAuthenticated) ...[
                    Text(
                      'Olá, ${auth.displayName}!',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 14),
                    ElevatedButton(
                      style: goldButton,
                      onPressed: () => context.go('/home'),
                      child: const Text('Ir para o mapa'),
                    ),
                  ] else ...[
                    ElevatedButton(
                      style: goldButton,
                      onPressed: () => context.go('/login'),
                      child: const Text('Entrar'),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        minimumSize: const Size.fromHeight(54),
                        side: const BorderSide(color: Colors.white, width: 1.6),
                        textStyle: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      onPressed: () => context.go('/login?cadastro=1'),
                      child: const Text('Criar conta'),
                    ),
                    const SizedBox(height: 8),
                    TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.white70,
                      ),
                      onPressed: () => context.go('/home'),
                      child: const Text('Continuar como visitante'),
                    ),
                  ],
                  const SizedBox(height: 30),
                  Text(
                    'Criado por Kaique Rubens • Atalaia-AL',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.85),
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Mini recurso exibido na tela de boas-vindas (ícone + rótulo).
class _WelcomeFeature extends StatelessWidget {
  final IconData icon;
  final String label;

  const _WelcomeFeature({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: Colors.white),
          const SizedBox(width: 6),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Sobre o app (autoria)
// ---------------------------------------------------------------------------

/// Tela "Sobre o app": apresenta o criador e os canais de contato.
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  Future<void> _openInstagram(BuildContext context) async {
    final uri = Uri.parse('https://instagram.com/kaique.rubens');
    try {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok && context.mounted) {
        showMessage(context, 'Instagram: @kaique.rubens');
      }
    } catch (_) {
      if (context.mounted) {
        showMessage(context, 'Instagram: @kaique.rubens');
      }
    }
  }

  Future<void> _openPrivacyPolicy(BuildContext context) async {
    final uri = Uri.parse(
      'https://kaiquerubens2-cyber.github.io/achados-da-cidade/privacidade.html',
    );
    try {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok && context.mounted) {
        showMessage(
          context,
          'Política de Privacidade: kaiquerubens2-cyber.github.io/achados-da-cidade/privacidade.html',
        );
      }
    } catch (_) {
      if (context.mounted) {
        showMessage(
          context,
          'Política de Privacidade: kaiquerubens2-cyber.github.io/achados-da-cidade/privacidade.html',
        );
      }
    }
  }

  Future<void> _openEmail(BuildContext context) async {
    final uri = Uri.parse(
      'mailto:kaiquerubens2@gmail.com?subject=Achados%20da%20Cidade',
    );
    try {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok && context.mounted) {
        showMessage(context, 'E-mail: kaiquerubens2@gmail.com');
      }
    } catch (_) {
      if (context.mounted) {
        showMessage(context, 'E-mail: kaiquerubens2@gmail.com');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Sobre o app')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 32),
        child: Column(
          children: [
            appLogo(116),
            const SizedBox(height: 20),
            Text(
              'Achados da Cidade',
              textAlign: TextAlign.center,
              style: textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Criado por Kaique Rubens',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(
              'Atalaia-AL • Brasil',
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              'Um mapa colaborativo para recuperar o que a cidade perdeu '
              '— feito por um atalaiense, para Atalaia.',
              textAlign: TextAlign.center,
              style: textTheme.bodyLarge?.copyWith(height: 1.45),
            ),
            const SizedBox(height: 28),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.gold,
                foregroundColor: AppColors.navy,
                minimumSize: const Size.fromHeight(52),
                textStyle: const TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
              onPressed: () => _openInstagram(context),
              icon: const Icon(Icons.camera_alt_outlined),
              label: const Text('Seguir no Instagram'),
            ),
            const SizedBox(height: 6),
            Text(
              '@kaique.rubens',
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
                textStyle: const TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              onPressed: () => _openEmail(context),
              icon: const Icon(Icons.mail_outline),
              label: const Text('Falar com o criador'),
            ),
            const SizedBox(height: 6),
            Text(
              'kaiquerubens2@gmail.com',
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
                textStyle: const TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              onPressed: () => _openPrivacyPolicy(context),
              icon: const Icon(Icons.privacy_tip_outlined),
              label: const Text('Política de Privacidade'),
            ),
            const SizedBox(height: 30),
            Text(
              'Buscar • Encontrar • Aproveitar',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: Theme.of(context).brightness == Brightness.dark
                    ? AppColors.goldBright
                    : const Color(0xFF9A7B00),
                letterSpacing: 0.4,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Versão 3.0.1 • Atualizado em 08/12/2026',
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Login / Cadastro
// ---------------------------------------------------------------------------

class LoginScreen extends StatefulWidget {
  final bool startInRegisterMode;

  const LoginScreen({super.key, this.startInRegisterMode = false});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();

  late bool _registerMode;
  bool _loading = false;
  bool _showPassword = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _registerMode = widget.startInRegisterMode;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    final auth = context.read<AuthService>();
    try {
      if (_registerMode) {
        await auth.signUp(
          name: _nameController.text.trim(),
          email: _emailController.text.trim(),
          password: _passwordController.text,
        );
      } else {
        await auth.signIn(
          email: _emailController.text.trim(),
          password: _passwordController.text,
        );
      }
      if (mounted) context.go('/home');
    } on AuthException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Algo deu errado. Tente de novo.');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_registerMode ? 'Criar conta' : 'Entrar'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.go('/'),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(child: appLogo(84)),
              const SizedBox(height: 18),
              Text(
                _registerMode ? 'Crie sua conta' : 'Bem-vindo de volta',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 6),
              Text(
                _registerMode
                    ? 'Crie sua conta para publicar registros.'
                    : 'Entre para publicar e gerenciar seus registros.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 24),
              if (_registerMode) ...[
                TextFormField(
                  controller: _nameController,
                  decoration: const InputDecoration(
                    labelText: 'Seu nome',
                    prefixIcon: Icon(Icons.person_outline),
                  ),
                  validator: (value) =>
                      value == null || value.trim().isEmpty
                          ? 'Informe seu nome'
                          : null,
                ),
                const SizedBox(height: 14),
              ],
              TextFormField(
                controller: _emailController,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                  labelText: 'E-mail',
                  prefixIcon: Icon(Icons.email_outlined),
                ),
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return 'Informe seu e-mail';
                  }
                  if (!value.contains('@')) return 'E-mail inválido';
                  return null;
                },
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _passwordController,
                obscureText: !_showPassword,
                decoration: InputDecoration(
                  labelText: 'Senha',
                  prefixIcon: const Icon(Icons.lock_outline),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _showPassword
                          ? Icons.visibility_off
                          : Icons.visibility,
                    ),
                    onPressed: () =>
                        setState(() => _showPassword = !_showPassword),
                  ),
                ),
                validator: (value) {
                  if (value == null || value.isEmpty) {
                    return 'Informe sua senha';
                  }
                  if (_registerMode && value.length < 6) {
                    return 'A senha precisa ter pelo menos 6 caracteres';
                  }
                  return null;
                },
              ),
              if (_error != null) ...[
                const SizedBox(height: 14),
                Text(
                  _error!,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.error,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: 20),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size.fromHeight(50),
                ),
                onPressed: _loading ? null : _submit,
                child: _loading
                    ? const SizedBox(
                        height: 22,
                        width: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(_registerMode ? 'Criar conta' : 'Entrar'),
              ),
              const SizedBox(height: 10),
              TextButton(
                onPressed: _loading
                    ? null
                    : () => setState(() {
                          _registerMode = !_registerMode;
                          _error = null;
                        }),
                child: Text(
                  _registerMode
                      ? 'Já tenho conta — entrar'
                      : 'Não tenho conta — criar agora',
                ),
              ),
              TextButton(
                onPressed: () => context.go('/home'),
                child: const Text('Continuar como visitante'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Tela principal: mapa + lista
// ---------------------------------------------------------------------------

enum _Filter { todos, perdidos, encontrados, devolvidos }

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0; // 0 = mapa, 1 = lista
  String _searchQuery = '';
  _Filter _filter = _Filter.todos;

  /// Quando ligado, mostra só itens com gratificação
  /// (combinado com o filtro de tipo acima).
  bool _onlyReward = false;

  LatLng _center = kAtalaia;
  final MapController _mapController = MapController();
  bool _locating = false;

  @override
  void initState() {
    super.initState();
    // A localização NÃO é buscada ao abrir (correção A6): o mapa
    // começa no centro de Atalaia e o GPS só é usado quando a
    // pessoa toca no botão de localizar.
    // Com a tela inicial visível: pede a permissão de notificações
    // (se ainda não estiver liberada) e roda uma verificação
    // imediata, para itens, matches e mensagens recentes avisarem
    // já na abertura do app, sem esperar o ciclo de 15 minutos.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await NotificationService.requestPermissionIfNeeded();
      unawaited(NotificationService.checkForNewItems());
    });
  }

  @override
  void dispose() {
    _mapController.dispose();
    super.dispose();
  }

  /// Centraliza o mapa na localização atual. Só roda quando a
  /// pessoa toca no botão de localizar — nunca automaticamente.
  Future<void> _resolveLocation() async {
    if (_locating) return;
    setState(() => _locating = true);
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (mounted) {
          showMessage(
            context,
            'A localização do aparelho está desligada. '
            'Ative o GPS para usar este botão.',
          );
        }
        return;
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        if (mounted) {
          showMessage(
            context,
            'Sem permissão de localização. Você pode liberar nas '
            'configurações do aparelho.',
          );
        }
        return;
      }
      final position = await Geolocator.getCurrentPosition(
        timeLimit: const Duration(seconds: 8),
      );
      if (mounted) {
        final point = LatLng(position.latitude, position.longitude);
        setState(() => _center = point);
        _mapController.move(point, 15);
      }
    } catch (_) {
      if (mounted) {
        showMessage(
          context,
          'Não foi possível obter sua localização agora.',
        );
      }
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  List<ItemModel> _applyFilters(List<ItemModel> items) {
    final query = normalizeText(_searchQuery);
    return items.where((item) {
      switch (_filter) {
        case _Filter.todos:
          break;
        case _Filter.perdidos:
          if (!item.isLost || item.isReturned) return false;
          break;
        case _Filter.encontrados:
          if (!item.isFound || item.isReturned) return false;
          break;
        case _Filter.devolvidos:
          if (!item.isReturned) return false;
          break;
      }
      if (_onlyReward && !item.hasReward) return false;
      if (query.isEmpty) return true;
      final haystack = normalizeText(
        '${item.title} ${item.description} ${item.category} '
        '${item.neighborhood ?? ''} ${item.reward}',
      );
      return haystack.contains(query);
    }).toList();
  }

  void _openAdd() {
    final auth = context.read<AuthService>();
    if (auth.isAuthenticated) {
      context.push('/add');
    } else {
      showMessage(context, 'Faça login para publicar um registro.');
      context.push('/login');
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    final itemService = context.watch<ItemService>();
    final filtered = _applyFilters(itemService.items);

    // Matches do usuário logado, calculados da mesma lista que a
    // Home já tem em memória (sem nova consulta ao Firestore).
    final matches = auth.isAuthenticated
        ? findMatches(
            myItems: itemService
                .itemsByAuthor(auth.uid ?? '')
                .where((item) => item.isOpen)
                .toList(),
            allItems: itemService.items,
          )
        : const <ItemMatch>[];

    return Scaffold(
      appBar: AppBar(
        backgroundColor: AppColors.navy,
        foregroundColor: Colors.white,
        titleSpacing: 2,
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // FittedBox encolhe a fonte só o necessário para o título
            // caber inteiro, sem cortar com "...".
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                'Achados da Cidade',
                maxLines: 1,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            Text(
              'Perdidos e achados • Atalaia-AL',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white70,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: 'Voltar',
          padding: const EdgeInsets.all(6),
          constraints: const BoxConstraints(minWidth: 42, minHeight: 42),
          onPressed: () => context.go('/'),
        ),
        actions: [
          // Conversas do chat interno, com selo de não lidas
          // (o botão se esconde sozinho para quem não está logado).
          const _ConversationsButton(),
          // Pílula dourada com texto: deixa claro que ali estão o
          // "Sobre o app" e os contatos do criador.
          Padding(
            padding: const EdgeInsets.only(right: 2),
            child: Tooltip(
              message: 'Sobre o app e contatos do criador',
              child: Material(
                color: AppColors.gold,
                borderRadius: BorderRadius.circular(20),
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: () => context.push('/sobre'),
                  child: const Padding(
                    padding:
                        EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.star, size: 16, color: AppColors.navy),
                        SizedBox(width: 5),
                        Text(
                          'Sobre',
                          style: TextStyle(
                            color: AppColors.navy,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.person_outline),
            tooltip: auth.isAuthenticated ? 'Meus registros' : 'Entrar',
            padding: const EdgeInsets.all(6),
            constraints: const BoxConstraints(minWidth: 42, minHeight: 42),
            onPressed: () =>
                context.push(auth.isAuthenticated ? '/meus' : '/login'),
          ),
          if (auth.isAuthenticated)
            IconButton(
              icon: const Icon(Icons.logout),
              tooltip: 'Sair',
              padding: const EdgeInsets.all(6),
              constraints: const BoxConstraints(minWidth: 42, minHeight: 42),
              onPressed: () async {
                await auth.signOut();
                if (context.mounted) {
                  showMessage(context, 'Você saiu da conta.');
                }
              },
            ),
        ],
      ),
      body: Column(
        children: [
          Container(
            decoration: const BoxDecoration(
              gradient: AppColors.headerGradient,
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(24)),
            ),
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 20),
            child: Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.18),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: TextField(
                onChanged: (value) => setState(() => _searchQuery = value),
                cursorColor: AppColors.navy,
                style: const TextStyle(
                  color: AppColors.navy,
                  fontWeight: FontWeight.w600,
                ),
                decoration: const InputDecoration(
                  hintText: 'Pesquisar por título, categoria ou bairro...',
                  hintStyle: TextStyle(color: Color(0xFF7C8DA6)),
                  prefixIcon: Icon(Icons.search, color: AppColors.navy),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                  contentPadding:
                      EdgeInsets.symmetric(horizontal: 16, vertical: 15),
                ),
              ),
            ),
          ),
          if (matches.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Material(
                color: AppColors.gold,
                borderRadius: BorderRadius.circular(16),
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => context.push('/matches'),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            matches.length == 1
                                ? '🎯 Você tem 1 possível match!'
                                : '🎯 Você tem ${matches.length} possíveis matches!',
                            style: const TextStyle(
                              color: AppColors.navy,
                              fontSize: 14.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        const Icon(
                          Icons.arrow_forward_ios,
                          size: 16,
                          color: AppColors.navy,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
            child: Row(
              children: [
                _filterChip('Todos', _Filter.todos),
                _filterChip('Perdidos', _Filter.perdidos),
                _filterChip('Encontrados', _Filter.encontrados),
                _filterChip('Devolvidos', _Filter.devolvidos),
                _rewardFilterChip(),
              ],
            ),
          ),
          Expanded(
            child: itemService.isLoading
                ? const Center(child: CircularProgressIndicator())
                : itemService.errorMessage != null
                    ? _errorView(itemService.errorMessage!)
                    : IndexedStack(
                        index: _tab,
                        children: [
                          _buildMap(filtered),
                          _buildList(filtered),
                        ],
                      ),
          ),
        ],
      ),
      floatingActionButton: GradientFab(
        onPressed: _openAdd,
        label: 'Novo registro',
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (index) => setState(() => _tab = index),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.map_outlined),
            selectedIcon: Icon(Icons.map),
            label: 'Mapa',
          ),
          NavigationDestination(
            icon: Icon(Icons.list_alt_outlined),
            selectedIcon: Icon(Icons.list_alt),
            label: 'Lista',
          ),
        ],
      ),
    );
  }

  Widget _filterChip(String label, _Filter filter) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final selected = _filter == filter;
    final selectedColor = isDark ? AppColors.gold : AppColors.navy;
    final labelColor = selected
        ? (isDark ? AppColors.navy : Colors.white)
        : scheme.onSurface;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: GestureDetector(
        onTap: () => setState(() => _filter = filter),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          decoration: BoxDecoration(
            color: selected ? selectedColor : scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected ? selectedColor : scheme.outlineVariant,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (selected) ...[
                Icon(Icons.check, size: 15, color: labelColor),
                const SizedBox(width: 4),
              ],
              Text(
                label,
                style: TextStyle(
                  color: labelColor,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Chip alternável de gratificação: ligado, mostra só itens que
  /// oferecem recompensa pela devolução. Dourado quando ativo,
  /// combinando com o selo de gratificação dos cards.
  Widget _rewardFilterChip() {
    final scheme = Theme.of(context).colorScheme;
    final selected = _onlyReward;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: GestureDetector(
        onTap: () => setState(() => _onlyReward = !_onlyReward),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          decoration: BoxDecoration(
            color: selected
                ? AppColors.gold
                : scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected ? AppColors.gold : scheme.outlineVariant,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (selected) ...[
                const Icon(Icons.check, size: 15, color: AppColors.navy),
                const SizedBox(width: 4),
              ],
              Text(
                '💰 Gratificação',
                style: TextStyle(
                  color: selected ? AppColors.navy : scheme.onSurface,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _errorView(String message) {
    return emptyState(
      context,
      icon: Icons.cloud_off,
      title: 'Algo deu errado',
      subtitle: message,
    );
  }

  Widget _buildMap(List<ItemModel> items) {
    final markers = items
        .map((item) => itemMarker(
              item,
              onTap: () => context.push('/item/${item.id}'),
            ))
        .toList();

    return Stack(
      children: [
        FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            initialCenter: _center,
            initialZoom: 14,
          ),
          children: [
            esriTileLayer(),
            MarkerLayer(markers: markers),
            mapAttribution(),
          ],
        ),
        Positioned(
          top: 12,
          left: 12,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.94),
              borderRadius: BorderRadius.circular(999),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.15),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.location_on,
                  size: 16,
                  color: AppColors.navy,
                ),
                const SizedBox(width: 5),
                Text(
                  items.length == 1
                      ? '1 registro'
                      : '${items.length} registros',
                  style: const TextStyle(
                    color: AppColors.navy,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
        // Marca d'água discreta de autoria (não intercepta toques),
        // empilhada logo acima da atribuição do mapa.
        Positioned(
          left: 12,
          bottom: 38,
          child: IgnorePointer(
            child: Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: AppColors.navy.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(999),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.travel_explore,
                    size: 13,
                    color: AppColors.goldBright,
                  ),
                  SizedBox(width: 5),
                  Text(
                    'Achados da Cidade • Kaique Rubens',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        // Botão de localizar: o GPS só é usado neste toque.
        Positioned(
          right: 12,
          bottom: 38,
          child: Material(
            color: Colors.white.withValues(alpha: 0.94),
            shape: const CircleBorder(),
            elevation: 3,
            child: IconButton(
              tooltip: 'Usar minha localização',
              onPressed: _locating ? null : _resolveLocation,
              icon: _locating
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(
                      Icons.my_location,
                      color: AppColors.navy,
                    ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildList(List<ItemModel> items) {
    if (items.isEmpty) {
      if (_onlyReward && _searchQuery.trim().isEmpty) {
        return emptyState(
          context,
          icon: Icons.payments_outlined,
          title: 'Nenhum item com gratificação',
          subtitle:
              'Nenhum registro com gratificação por aqui no momento.\n'
              'Toque no filtro "💰 Gratificação" para ver todos de novo.',
        );
      }
      if (_searchQuery.trim().isNotEmpty) {
        return emptyState(
          context,
          icon: Icons.search_off,
          title: 'Nada encontrado por aqui',
          subtitle:
              'Nenhum registro combina com "${_searchQuery.trim()}".\n'
              'Tente outra palavra ou limpe os filtros.',
        );
      }
      return emptyState(
        context,
        icon: Icons.map_outlined,
        title: 'O mapa ainda está vazio',
        subtitle:
            'Nenhum registro por aqui ainda.\n'
            'Toque em "Novo registro" para publicar o primeiro achado de Atalaia.',
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
      itemCount: items.length,
      separatorBuilder: (context, index) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final item = items[index];
        return itemCard(
          context,
          item,
          onTap: () => context.push('/item/${item.id}'),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Cadastro de novo registro
// ---------------------------------------------------------------------------

class AddItemScreen extends StatefulWidget {
  const AddItemScreen({super.key});

  @override
  State<AddItemScreen> createState() => _AddItemScreenState();
}

class _AddItemScreenState extends State<AddItemScreen> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _neighborhoodController = TextEditingController();
  final _rewardController = TextEditingController();
  final _proofController = TextEditingController();
  final _phoneController = TextEditingController();

  /// Interruptor da gratificação: desligado, o campo nem aparece
  /// e o registro é salvo sem recompensa.
  bool _offerReward = false;

  String _type = ItemModel.typeEncontrado;
  String _category = ItemModel.categories.last;

  /// O pin começa no centro de Atalaia. O GPS só é usado quando a
  /// pessoa toca em "Usar minha localização" (correção A6) — o
  /// formulário nunca publica a posição atual por padrão.
  LatLng _selectedLocation = kAtalaia;
  final MapController _addMapController = MapController();
  bool _gettingLocation = false;

  File? _selectedImage;
  final ImagePicker _picker = ImagePicker();

  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _loadSavedPhone();
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    _neighborhoodController.dispose();
    _rewardController.dispose();
    _proofController.dispose();
    _phoneController.dispose();
    _addMapController.dispose();
    super.dispose();
  }

  Future<void> _loadSavedPhone() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('whatsapp');
    if (saved != null && saved.isNotEmpty && mounted) {
      _phoneController.text = saved;
    }
  }

  /// Move o pin para a localização atual. Só roda no toque do
  /// botão "Usar minha localização".
  Future<void> _setCurrentLocation() async {
    if (_gettingLocation) return;
    setState(() => _gettingLocation = true);
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (mounted) {
          showMessage(
            context,
            'A localização do aparelho está desligada. '
            'Você pode marcar o local tocando no mapa.',
          );
        }
        return;
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        if (mounted) {
          showMessage(
            context,
            'Sem permissão de localização. Você pode marcar o '
            'local tocando no mapa.',
          );
        }
        return;
      }
      final position = await Geolocator.getCurrentPosition(
        timeLimit: const Duration(seconds: 8),
      );
      if (mounted) {
        final point = LatLng(position.latitude, position.longitude);
        setState(() => _selectedLocation = point);
        _addMapController.move(point, 15);
      }
    } catch (_) {
      if (mounted) {
        showMessage(
          context,
          'Não foi possível obter sua localização agora. '
          'Você pode marcar o local tocando no mapa.',
        );
      }
    } finally {
      if (mounted) setState(() => _gettingLocation = false);
    }
  }

  /// O detalhe secreto é obrigatório para itens encontrados das
  /// categorias sensíveis (Documentos, Carteira/Bolsa, Eletrônicos).
  bool get _proofRequired =>
      _type == ItemModel.typeEncontrado &&
      ItemModel.sensitiveCategories.contains(_category);

  Future<void> _pickPhoto(ImageSource source) async {
    // Comprime já na captura: a foto vai em base64 para o Firestore,
    // que aceita no máximo 1 MB por documento.
    final image = await _picker.pickImage(
      source: source,
      imageQuality: 70,
      maxWidth: 1024,
      maxHeight: 1024,
    );
    if (image != null && mounted) {
      setState(() => _selectedImage = File(image.path));
    }
  }

  Future<void> _saveItem() async {
    final auth = context.read<AuthService>();
    if (!auth.isAuthenticated) {
      showMessage(context, 'Faça login para publicar um registro.');
      context.push('/login');
      return;
    }
    if (!_formKey.currentState!.validate()) return;

    setState(() => _saving = true);
    final itemService = context.read<ItemService>();
    final id = const Uuid().v4();

    try {
      String? imageBase64;
      if (_selectedImage != null) {
        imageBase64 = await itemService.encodePhoto(_selectedImage!);
      }

      final phone = onlyDigits(_phoneController.text);

      // Nome público do autor: o nome cadastrado na conta, nunca a
      // parte do e-mail (que vazaria o endereço). Limite de 60
      // caracteres, como exigem as regras.
      final rawName = auth.user?.displayName?.trim() ?? '';
      final authorName = rawName.isEmpty
          ? 'Usuário'
          : (rawName.length > 60 ? rawName.substring(0, 60) : rawName);

      // Documento público: coordenadas arredondadas para a grade
      // de ~250 m. As coordenadas exatas vão para os dados
      // privados, junto com o detalhe secreto e o telefone.
      final item = ItemModel(
        id: id,
        title: _titleController.text.trim(),
        description: _descriptionController.text.trim(),
        latitude: ItemModel.roundToGrid(_selectedLocation.latitude),
        longitude: ItemModel.roundToGrid(_selectedLocation.longitude),
        category: _category,
        type: _type,
        status: ItemModel.statusAberto,
        imageBase64: imageBase64,
        createdAt: DateTime.now(),
        authorId: auth.uid ?? '',
        authorName: authorName,
        neighborhood: _neighborhoodController.text.trim().isEmpty
            ? null
            : _neighborhoodController.text.trim(),
        reward: _offerReward ? _rewardController.text.trim() : '',
      );
      final priv = ItemPrivateData(
        proofHint: _proofController.text.trim().isEmpty
            ? null
            : _proofController.text.trim(),
        exactLatitude: _selectedLocation.latitude,
        exactLongitude: _selectedLocation.longitude,
        contactPhone: phone,
      );

      await itemService.createItem(item, priv);

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('whatsapp', phone);

      if (mounted) {
        showMessage(context, 'Registro publicado no mapa!');
        context.go('/home');
      }
    } on ItemException catch (e) {
      if (mounted) showMessage(context, e.message);
    } catch (_) {
      if (mounted) {
        showMessage(
          context,
          'Não foi possível salvar. Verifique sua conexão e tente de novo.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Novo registro'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.go('/home'),
        ),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              'O que aconteceu?',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _typeCard(
                    label: 'Achei algo',
                    icon: Icons.volunteer_activism,
                    color: AppColors.found,
                    selected: _type == ItemModel.typeEncontrado,
                    onTap: () =>
                        setState(() => _type = ItemModel.typeEncontrado),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _typeCard(
                    label: 'Perdi algo',
                    icon: Icons.search,
                    color: AppColors.coral,
                    selected: _type == ItemModel.typePerdido,
                    onTap: () =>
                        setState(() => _type = ItemModel.typePerdido),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _titleController,
              maxLength: 80,
              decoration: const InputDecoration(
                labelText: 'Título (ex.: Carteira preta, Chave com chaveiro azul)',
                prefixIcon: Icon(Icons.title_outlined),
                counterText: '',
              ),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Informe um título'
                  : null,
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _descriptionController,
              maxLength: 500,
              decoration: const InputDecoration(
                labelText: 'Descrição',
                hintText: 'Conte onde e como foi, sem revelar detalhes '
                    'que só o dono sabe.',
                prefixIcon: Icon(Icons.notes_outlined),
                counterText: '',
              ),
              maxLines: 3,
            ),
            const SizedBox(height: 14),
            DropdownButtonFormField<String>(
              value: _category,
              decoration: const InputDecoration(
                labelText: 'Categoria',
                prefixIcon: Icon(Icons.category_outlined),
              ),
              items: ItemModel.categories
                  .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                  .toList(),
              onChanged: (value) {
                if (value != null) setState(() => _category = value);
              },
            ),
            if (_category == 'Documentos') ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.amber.shade50,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.amber.shade200),
                ),
                child: const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.warning_amber_outlined,
                      size: 20,
                      color: Color(0xFF92400E),
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Nunca fotografe números de documentos. '
                        'Fotografe só a capa ou cubra os dados '
                        'pessoais antes de publicar.',
                        style: TextStyle(
                          color: Color(0xFF92400E),
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),
            TextFormField(
              controller: _neighborhoodController,
              maxLength: 60,
              decoration: const InputDecoration(
                labelText: 'Bairro ou ponto de referência (opcional)',
                prefixIcon: Icon(Icons.place_outlined),
                counterText: '',
              ),
            ),
            const SizedBox(height: 6),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Ofereço gratificação'),
              subtitle: const Text(
                'Quem devolver recebe a gratificação combinada '
                'diretamente com você.',
              ),
              secondary: const Icon(Icons.payments_outlined),
              value: _offerReward,
              onChanged: (value) => setState(() => _offerReward = value),
            ),
            if (_offerReward) ...[
              TextFormField(
                controller: _rewardController,
                maxLength: 60,
                decoration: const InputDecoration(
                  labelText: 'Valor ou descrição (ex.: R\$ 50)',
                  hintText: 'Opcional — pode combinar depois pelo WhatsApp',
                  prefixIcon: Icon(Icons.attach_money),
                  counterText: '',
                ),
              ),
              const SizedBox(height: 4),
            ],
            const SizedBox(height: 12),
            Text(
              'Foto do item',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 10),
            Center(
              child: _selectedImage != null
                  ? Stack(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(20),
                          child: Image.file(
                            _selectedImage!,
                            height: 160,
                            width: 160,
                            fit: BoxFit.cover,
                          ),
                        ),
                        Positioned(
                          top: 6,
                          right: 6,
                          child: Material(
                            color: Colors.black.withValues(alpha: 0.55),
                            shape: const CircleBorder(),
                            child: IconButton(
                              icon: const Icon(
                                Icons.close,
                                color: Colors.white,
                                size: 18,
                              ),
                              tooltip: 'Remover foto',
                              onPressed: () =>
                                  setState(() => _selectedImage = null),
                            ),
                          ),
                        ),
                      ],
                    )
                  : Container(
                      height: 160,
                      width: 160,
                      decoration: BoxDecoration(
                        color:
                            Theme.of(context).colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: Theme.of(context).colorScheme.outlineVariant,
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.photo_camera_outlined,
                            size: 36,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Sem foto',
                            style: TextStyle(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _pickPhoto(ImageSource.camera),
                  icon: const Icon(Icons.camera_alt, size: 18),
                  label: const Text('Câmera'),
                ),
                const SizedBox(width: 10),
                OutlinedButton.icon(
                  onPressed: () => _pickPhoto(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined, size: 18),
                  label: const Text('Galeria'),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Text(
              'Local no mapa',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              'O local aproximado (região) fica público no mapa. '
              'Marque um ponto de referência próximo, como uma '
              'praça ou comércio — não a sua casa. O local exato '
              'só é compartilhado no chat, depois da comprovação.',
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 10),
            Container(
              height: 220,
              decoration: BoxDecoration(
                border: Border.all(
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
                borderRadius: BorderRadius.circular(20),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: FlutterMap(
                  mapController: _addMapController,
                  options: MapOptions(
                    initialCenter: _selectedLocation,
                    initialZoom: 15,
                    onTap: (tapPosition, point) {
                      setState(() => _selectedLocation = point);
                    },
                  ),
                  children: [
                    esriTileLayer(),
                    MarkerLayer(
                      markers: [
                        Marker(
                          point: _selectedLocation,
                          width: 56,
                          height: 56,
                          child: mapPin(
                            color: AppColors.navy,
                            icon: Icons.location_on,
                          ),
                        ),
                      ],
                    ),
                    mapAttribution(),
                  ],
                ),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: _gettingLocation ? null : _setCurrentLocation,
                icon: _gettingLocation
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.my_location, size: 16),
                label: Text(
                  _gettingLocation
                      ? 'Buscando localização...'
                      : 'Usar minha localização',
                ),
              ),
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: _proofController,
              maxLength: 200,
              decoration: InputDecoration(
                labelText: _proofRequired
                    ? 'Detalhe secreto (obrigatório)'
                    : 'Detalhe secreto (opcional, recomendado)',
                hintText: _proofRequired
                    ? 'Obrigatório neste tipo de item: algo que só '
                        'o dono sabe (ex.: o que tinha dentro, uma '
                        'marca específica).'
                    : 'Algo que só o dono sabe. Não aparece '
                        'publicamente: serve para confirmar a posse.',
                prefixIcon: const Icon(Icons.lock_outline),
                counterText: '',
              ),
              maxLines: 2,
              validator: (value) {
                if (_proofRequired &&
                    (value == null || value.trim().isEmpty)) {
                  return 'Informe um detalhe secreto: ele é '
                      'obrigatório para itens encontrados desta '
                      'categoria.';
                }
                return null;
              },
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _phoneController,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: 'Seu WhatsApp (com DDD)',
                hintText: 'Ex.: 82 99999-9999',
                prefixIcon: Icon(Icons.chat_outlined),
              ),
              validator: (value) {
                final digits = onlyDigits(value ?? '');
                if (digits.length < 10 || digits.length > 11) {
                  return 'Informe um WhatsApp válido com DDD';
                }
                return null;
              },
            ),
            const SizedBox(height: 6),
            Text(
              'Seu número fica guardado em área privada e só é '
              'liberado depois que você aprovar a comprovação de '
              'posse de quem reivindicar o item.',
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 20),
            ElevatedButton(
              onPressed: _saving ? null : _saveItem,
              child: _saving
                  ? const SizedBox(
                      height: 22,
                      width: 22,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Publicar no mapa'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _typeCard({
    required String label,
    required IconData icon,
    required Color color,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(vertical: 18),
        decoration: BoxDecoration(
          color: selected ? color : scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected ? color : scheme.outlineVariant,
            width: 1.6,
          ),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: color.withValues(alpha: 0.35),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ]
              : null,
        ),
        child: Column(
          children: [
            Icon(icon, size: 30, color: selected ? Colors.white : color),
            const SizedBox(height: 8),
            Text(
              label,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: selected ? Colors.white : scheme.onSurface,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              selected ? 'Selecionado' : 'Toque para escolher',
              style: TextStyle(
                fontSize: 11,
                color: selected
                    ? Colors.white.withValues(alpha: 0.85)
                    : scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Detalhes do item + fluxo de prova de posse
// ---------------------------------------------------------------------------

class ItemDetailScreen extends StatefulWidget {
  final String itemId;

  const ItemDetailScreen({super.key, required this.itemId});

  @override
  State<ItemDetailScreen> createState() => _ItemDetailScreenState();
}

class _ItemDetailScreenState extends State<ItemDetailScreen> {
  bool _working = false;
  bool _openingChat = false;
  bool _sendingClaim = false;
  String? _decidingClaimId;

  final ClaimService _claimService = ClaimService();

  /// Stream da minha reivindicação, criado uma vez por uid.
  Stream<ItemClaim?>? _myClaimStream;
  String? _myClaimStreamUid;

  /// Telefone liberado após a aprovação (buscado uma vez).
  String? _approvedPhone;
  bool _phoneFetchStarted = false;

  /// Dados privados do item (só o autor consegue ler), buscados
  /// uma vez para mostrar o detalhe secreto na conferência das
  /// reivindicações.
  Future<ItemPrivateData?>? _privateFuture;
  String? _privateFutureItemId;

  /// Stream das reivindicações recebidas (visão do autor), criado
  /// uma única vez por item.
  Stream<List<ItemClaim>>? _authorClaimsStream;
  String? _authorClaimsItemId;

  Stream<List<ItemClaim>> _ensureAuthorClaimsStream(String itemId) {
    if (_authorClaimsStream == null || _authorClaimsItemId != itemId) {
      _authorClaimsItemId = itemId;
      _authorClaimsStream = _claimService.itemClaimsStream(itemId);
    }
    return _authorClaimsStream!;
  }

  Stream<ItemClaim?> _ensureMyClaimStream(String? uid, String itemId) {
    if (_myClaimStream == null || _myClaimStreamUid != uid) {
      _myClaimStreamUid = uid;
      _myClaimStream = _claimService.myClaimStream(itemId);
    }
    return _myClaimStream!;
  }

  Future<ItemPrivateData?> _ensurePrivateFuture(ItemModel item) {
    if (_privateFuture == null || _privateFutureItemId != item.id) {
      _privateFutureItemId = item.id;
      _privateFuture =
          context.read<ItemService>().fetchPrivateData(item.id);
    }
    return _privateFuture!;
  }

  /// Abre o chat interno com [otherUid] sobre este item. Usado
  /// depois da aprovação da reivindicação, nos dois sentidos:
  /// quem reivindicou fala com o autor, e o autor fala com quem
  /// reivindicou. Sem login, leva para a tela de entrada.
  Future<void> _openChatWith(
    ItemModel item,
    String otherUid,
    String otherName,
  ) async {
    final auth = context.read<AuthService>();
    if (!auth.isAuthenticated) {
      showMessage(
        context,
        'Entre para conversar com segurança pelo app.',
      );
      context.push('/login');
      return;
    }
    if (otherUid.trim().isEmpty) {
      showMessage(
        context,
        'Este registro antigo não tem autor identificado para conversar.',
      );
      return;
    }
    setState(() => _openingChat = true);
    try {
      final chatId = await ChatService().openChat(
        item: item,
        otherUid: otherUid,
        otherName: otherName,
      );
      if (mounted) context.push('/chat/$chatId');
    } on ChatException catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _openingChat = false);
    }
  }

  /// Diálogo da reivindicação: a pessoa descreve um detalhe que
  /// só o dono sabe. A resposta vai para o autor conferir — o
  /// contato NÃO é liberado aqui (correção A1/A2).
  Future<void> _claimDialog(ItemModel item, {ItemClaim? retryOf}) async {
    final auth = context.read<AuthService>();
    if (!auth.isAuthenticated) {
      showMessage(
        context,
        'Entre na sua conta para reivindicar o item.',
      );
      context.push('/login');
      return;
    }

    final controller = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          retryOf == null
              ? (item.isFound ? 'Confirme que é seu' : 'Você achou este item?')
              : 'Tentar de novo',
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              item.isFound
                  ? 'Descreva um detalhe do item que só o dono '
                      'saberia (ex.: o que tinha dentro, uma marca, '
                      'uma cor específica). Quem achou o item vai '
                      'conferir sua resposta.'
                  : 'Conte como você reconhece o item (um detalhe '
                      'que só quem está com ele sabe). Quem perdeu '
                      'vai conferir sua resposta.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              maxLength: 200,
              decoration: const InputDecoration(
                labelText: 'Detalhe do item',
                prefixIcon: Icon(Icons.lock_outline),
                counterText: '',
              ),
              maxLines: 2,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Enviar'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    if (controller.text.trim().isEmpty) {
      showMessage(context, 'Descreva um detalhe do item para continuar.');
      return;
    }

    setState(() => _sendingClaim = true);
    try {
      if (retryOf == null) {
        await _claimService.createClaim(
          itemId: item.id,
          answer: controller.text,
        );
      } else {
        await _claimService.retryClaim(
          itemId: item.id,
          answer: controller.text,
          currentAttempts: retryOf.attempts,
        );
      }
      if (mounted) {
        showMessage(
          context,
          'Reivindicação enviada! Você será avisado quando houver '
          'resposta.',
        );
      }
    } on ClaimException catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _sendingClaim = false);
    }
  }

  /// O autor aprova ou recusa uma reivindicação pendente.
  Future<void> _decideClaim(
    ItemModel item,
    ItemClaim claim,
    bool approve,
  ) async {
    setState(() => _decidingClaimId = claim.claimerId);
    try {
      if (approve) {
        await _claimService.approveClaim(item.id, claim.claimerId);
        if (mounted) {
          showMessage(
            context,
            'Reivindicação aprovada! O contato foi liberado para '
            '${claim.claimerName}.',
          );
        }
      } else {
        await _claimService.refuseClaim(item.id, claim.claimerId);
        if (mounted) {
          showMessage(context, 'Reivindicação recusada.');
        }
      }
    } on ClaimException catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _decidingClaimId = null);
    }
  }

  /// Busca o telefone liberado depois da aprovação (uma vez só).
  void _loadApprovedPhone(ItemModel item) {
    if (_phoneFetchStarted) return;
    _phoneFetchStarted = true;
    context.read<ItemService>().fetchContactPhone(item.id).then((phone) {
      if (mounted) setState(() => _approvedPhone = phone);
    });
  }

  Future<void> _changeStatus(ItemModel item, String status) async {
    setState(() => _working = true);
    try {
      await context.read<ItemService>().updateStatus(item.id, status);
      if (mounted) {
        showMessage(
          context,
          status == ItemModel.statusDevolvido
              ? 'Item marcado como devolvido. Obrigado!'
              : 'Registro reaberto.',
        );
      }
    } on ItemException catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _deleteItem(ItemModel item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Excluir registro?'),
        content: const Text(
          'O registro e a foto serão removidos do mapa para sempre.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _working = true);
    try {
      await context.read<ItemService>().deleteItem(item);
      if (mounted) {
        showMessage(context, 'Registro excluído.');
        context.go('/home');
      }
    } on ItemException catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    final itemService = context.watch<ItemService>();
    final item = itemService.itemById(widget.itemId);

    // Quando o dono está vendo o próprio item aberto, procura os
    // possíveis matches dele para mostrar na tela.
    final matches = (item != null &&
            auth.isAuthenticated &&
            auth.uid == item.authorId &&
            item.isOpen)
        ? findMatchesForItem(item, itemService.items).take(3).toList()
        : const <ItemMatch>[];

    return Scaffold(
      appBar: AppBar(
        title: const Text('Detalhes'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.go('/home'),
        ),
      ),
      body: item == null
          ? emptyState(
              context,
              icon: Icons.search_off,
              title: 'Registro não encontrado',
              subtitle: 'Ele pode ter sido excluído pelo autor.',
            )
          : _buildBody(context, item, auth, matches),
    );
  }

  Widget _buildBody(
    BuildContext context,
    ItemModel item,
    AuthService auth,
    List<ItemMatch> matches,
  ) {
    final isAuthor = auth.isAuthenticated && auth.uid == item.authorId;
    final point = LatLng(item.latitude, item.longitude);

    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    Widget metaItem(IconData icon, String text) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: scheme.onSurfaceVariant),
          const SizedBox(width: 4),
          Text(text, style: textTheme.bodySmall),
        ],
      );
    }

    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        ClipRRect(
          borderRadius:
              const BorderRadius.vertical(bottom: Radius.circular(28)),
          child: itemPhoto(item, height: 260, width: double.infinity),
        ),
        Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  statusPill(item),
                  categoryPill(context, item.category),
                  if (item.hasReward) rewardPill(item),
                ],
              ),
              if (item.hasReward) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(
                      Icons.payments_outlined,
                      size: 15,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        'A gratificação é combinada diretamente '
                        'entre vocês na entrega.',
                        style: textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 14),
              Text(
                item.title,
                style: textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 14,
                runSpacing: 6,
                children: [
                  metaItem(Icons.schedule, relativeDate(item.createdAt)),
                  if (item.neighborhood != null &&
                      item.neighborhood!.isNotEmpty)
                    metaItem(Icons.place_outlined, item.neighborhood!),
                  metaItem(Icons.person_outline, 'por ${item.authorName}'),
                ],
              ),
              const SizedBox(height: 14),
              if (item.description.isNotEmpty) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Text(
                    item.description,
                    style: textTheme.bodyMedium,
                  ),
                ),
                const SizedBox(height: 16),
              ],
              Container(
                height: 190,
                decoration: BoxDecoration(
                  border: Border.all(color: scheme.outlineVariant),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: FlutterMap(
                    options: MapOptions(
                      initialCenter: point,
                      initialZoom: 15,
                    ),
                    children: [
                      esriTileLayer(),
                      MarkerLayer(
                        markers: [itemMarker(item)],
                      ),
                      mapAttribution(),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(
                    Icons.place_outlined,
                    size: 15,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      'Local aproximado (região). O ponto exato é '
                      'combinado no chat, depois da comprovação.',
                      style: textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              if (item.isReturned)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.green.shade50,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: Colors.green.shade200),
                  ),
                  child: const Text(
                    'Este item já foi devolvido ao dono. 🎉',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF14532D),
                    ),
                  ),
                ),
              if (isAuthor) ...[
                const SizedBox(height: 8),
                if (item.isOpen)
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                      backgroundColor: AppColors.found,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: _working
                        ? null
                        : () => _changeStatus(
                            item, ItemModel.statusDevolvido),
                    icon: const Icon(Icons.check_circle_outline),
                    label: const Text('Marcar como devolvido'),
                  )
                else
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                    ),
                    onPressed: _working
                        ? null
                        : () =>
                            _changeStatus(item, ItemModel.statusAberto),
                    icon: const Icon(Icons.replay),
                    label: const Text('Reabrir registro'),
                  ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                    foregroundColor: Theme.of(context).colorScheme.error,
                    side: BorderSide(
                      color: Theme.of(context).colorScheme.error,
                      width: 1.4,
                    ),
                  ),
                  onPressed: _working ? null : () => _deleteItem(item),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Excluir registro'),
                ),
              ] else if (item.isOpen) ...[
                _claimArea(context, item, auth),
              ],
              if (isAuthor) ...[
                _authorClaims(context, item),
                _itemConversations(context, item, auth),
              ],
              if (matches.isNotEmpty) ...[
                const SizedBox(height: 20),
                Row(
                  children: [
                    const Text('🎯', style: TextStyle(fontSize: 17)),
                    const SizedBox(width: 6),
                    Text(
                      'Possíveis matches',
                      style: textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Itens parecidos com o seu que apareceram no mapa. '
                  'Confira se algum deles é o par do seu registro.',
                  style: textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 10),
                for (final match in matches) ...[
                  Card(
                    child: InkWell(
                      onTap: () =>
                          context.push('/item/${match.other.id}'),
                      borderRadius: BorderRadius.circular(20),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: itemPhoto(
                                match.other,
                                height: 52,
                                width: 52,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment:
                                    CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    match.other.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.titleSmall
                                        ?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 5),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      statusPill(match.other),
                                      distancePill(
                                        context,
                                        match.distanceKm,
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            const Icon(Icons.chevron_right),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
              ],
              const SizedBox(height: 12),
              // Compartilhar fica visível para qualquer visitante
              // (autor, dono procurando ou só curioso): é a
              // divulgação gratuita do app.
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                ),
                onPressed: () => shareItem(item),
                icon: const Icon(Icons.share_outlined),
                label: const Text('Compartilhar'),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
          child: Text(
            'Achados da Cidade • criado por Kaique Rubens',
            textAlign: TextAlign.center,
            style: textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _openWhatsApp(ItemModel item, String phone) async {
    final digits = onlyDigits(phone);
    final waNumber =
        (digits.length == 10 || digits.length == 11) ? '55$digits' : digits;
    final message = "Olá! Vi seu registro no Achados da Cidade "
        "sobre o item '${item.title}'.";
    final uri = Uri.parse(
      'https://wa.me/$waNumber?text=${Uri.encodeComponent(message)}',
    );
    var opened = false;
    try {
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      opened = false;
    }
    if (!opened && mounted) {
      showMessage(
        context,
        'Não foi possível abrir o WhatsApp. '
        'Número: ${formatPhoneBr(phone)}',
      );
    }
  }

  /// Área de reivindicação para quem NÃO é o autor do item.
  /// O contato só aparece com a reivindicação aprovada pelo autor
  /// — a liberação é imposta pelas regras do Firestore.
  Widget _claimArea(BuildContext context, ItemModel item, AuthService auth) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    if (!auth.isAuthenticated) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              item.isFound
                  ? 'Este item é seu?'
                  : 'Você achou este item?',
              style: textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            Text(
              'Entre na sua conta para reivindicar o item com '
              'segurança. O contato só é liberado depois da '
              'comprovação de posse.',
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.gold,
                foregroundColor: AppColors.navy,
                minimumSize: const Size.fromHeight(50),
                textStyle: const TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
              onPressed: () => context.push('/login'),
              icon: const Icon(Icons.login),
              label: const Text('Entrar para reivindicar'),
            ),
          ],
        ),
      );
    }

    return StreamBuilder<ItemClaim?>(
      stream: _ensureMyClaimStream(auth.uid, item.id),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: scheme.outlineVariant),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Não foi possível carregar sua reivindicação.',
                  style: textTheme.bodyMedium,
                ),
                TextButton(
                  onPressed: () {
                    setState(() {
                      _myClaimStream =
                          _claimService.myClaimStream(item.id);
                    });
                  },
                  child: const Text('Tentar de novo'),
                ),
              ],
            ),
          );
        }
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Center(child: CircularProgressIndicator()),
          );
        }

        final claim = snapshot.data;
        if (claim == null) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.gold,
                  foregroundColor: AppColors.navy,
                  minimumSize: const Size.fromHeight(54),
                  textStyle: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                onPressed: _sendingClaim ? null : () => _claimDialog(item),
                icon: _sendingClaim
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        item.isFound
                            ? Icons.pan_tool
                            : Icons.volunteer_activism,
                      ),
                label: Text(item.isFound ? 'É meu!' : 'Eu achei!'),
              ),
              const SizedBox(height: 8),
              Text(
                'Você descreve um detalhe que só o dono sabe e '
                'quem publicou confere. O contato só é liberado '
                'depois da aprovação.',
                textAlign: TextAlign.center,
                style: textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          );
        }

        if (claim.isPending) {
          return _claimStatusCard(
            context,
            icon: Icons.hourglass_top_outlined,
            title: 'Reivindicação enviada',
            body: 'Aguardando a resposta de quem publicou. '
                'Você será avisado quando houver novidade.',
          );
        }

        if (claim.isRefused) {
          final left = claim.attemptsLeft;
          return _claimStatusCard(
            context,
            icon: Icons.cancel_outlined,
            title: 'Sua comprovação não foi aceita',
            body: left > 0
                ? 'Tente lembrar de outro detalhe específico do '
                    'item. Você ainda tem '
                    '${left == 1 ? '1 tentativa' : '$left tentativas'}.'
                : 'Você já usou as 3 tentativas para este item.',
            action: left > 0
                ? FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.gold,
                      foregroundColor: AppColors.navy,
                      minimumSize: const Size.fromHeight(50),
                      textStyle: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    onPressed: _sendingClaim
                        ? null
                        : () => _claimDialog(item, retryOf: claim),
                    icon: const Icon(Icons.replay),
                    label: const Text('Tentar de novo'),
                  )
                : null,
          );
        }

        // Aprovada: busca o telefone liberado e mostra o contato.
        _loadApprovedPhone(item);
        return _contactCard(item, _approvedPhone);
      },
    );
  }

  Widget _claimStatusCard(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String body,
    Widget? action,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 20, color: scheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            body,
            style: textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          if (action != null) ...[
            const SizedBox(height: 12),
            action,
          ],
        ],
      ),
    );
  }

  /// Seção do AUTOR: reivindicações recebidas, com a resposta de
  /// cada pessoa, uma sugestão de semelhança com o detalhe secreto
  /// e os botões de aprovar/recusar. Quem decide é sempre o autor.
  Widget _authorClaims(BuildContext context, ItemModel item) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 20),
        Row(
          children: [
            const Text('🤝', style: TextStyle(fontSize: 17)),
            const SizedBox(width: 6),
            Text(
              'Reivindicações',
              style: textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w800),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Quem acha que o item é dele (ou que achou o seu item) '
          'envia um detalhe para você conferir. Aprove só se o '
          'detalhe conferir de verdade.',
          style: textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 10),
        FutureBuilder<ItemPrivateData?>(
          future: _ensurePrivateFuture(item),
          builder: (context, privateSnapshot) {
            final hint = privateSnapshot.data?.proofHint;
            return StreamBuilder<List<ItemClaim>>(
              stream: _ensureAuthorClaimsStream(item.id),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Text(
                    'Não foi possível carregar as reivindicações.',
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  );
                }
                if (snapshot.connectionState == ConnectionState.waiting &&
                    !snapshot.hasData) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                final claims = snapshot.data ?? const <ItemClaim>[];
                if (claims.isEmpty) {
                  return Text(
                    'Nenhuma reivindicação ainda. Quando alguém '
                    'reivindicar, a resposta aparece aqui.',
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  );
                }
                return Column(
                  children: [
                    for (final claim in claims) ...[
                      _authorClaimCard(context, item, claim, hint),
                      const SizedBox(height: 10),
                    ],
                  ],
                );
              },
            );
          },
        ),
      ],
    );
  }

  Widget _authorClaimCard(
    BuildContext context,
    ItemModel item,
    ItemClaim claim,
    String? hint,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final deciding = _decidingClaimId == claim.claimerId;
    final hasHint = hint != null && hint.trim().isNotEmpty;
    final matches = hasHint && ClaimService.strongMatch(claim.answer, hint);

    Widget statusChip() {
      final (label, bg, fg) = switch (claim.status) {
        ItemClaim.statusAprovada => (
            'Aprovada',
            Colors.green.shade100,
            const Color(0xFF14532D),
          ),
        ItemClaim.statusRecusada => (
            'Recusada',
            Colors.red.shade100,
            const Color(0xFF7F1D1D),
          ),
        _ => (
            'Aguardando sua decisão',
            Colors.amber.shade100,
            const Color(0xFF92400E),
          ),
      };
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: fg,
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                initialsAvatar(claim.claimerName),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        claim.claimerName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.titleSmall
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        'Tentativa ${claim.attempts} de 3',
                        style: textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                statusChip(),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                '"${claim.answer}"',
                style: textTheme.bodyMedium,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(
                  !hasHint
                      ? Icons.help_outline
                      : (matches
                          ? Icons.check_circle_outline
                          : Icons.info_outline),
                  size: 16,
                  color: !hasHint
                      ? scheme.onSurfaceVariant
                      : (matches
                          ? AppColors.found
                          : scheme.onSurfaceVariant),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    !hasHint
                        ? 'Você não cadastrou um detalhe secreto '
                            'neste item — confira a resposta com '
                            'atenção.'
                        : (matches
                            ? 'Parece combinar com o seu detalhe '
                                'secreto.'
                            : 'Não parece combinar com o seu detalhe '
                                'secreto.'),
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            if (claim.isPending) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                        foregroundColor: scheme.error,
                        side: BorderSide(color: scheme.error, width: 1.4),
                      ),
                      onPressed: deciding
                          ? null
                          : () => _decideClaim(item, claim, false),
                      icon: const Icon(Icons.close),
                      label: const Text('Recusar'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                        backgroundColor: AppColors.found,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: deciding
                          ? null
                          : () => _decideClaim(item, claim, true),
                      icon: deciding
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.check),
                      label: const Text('Aprovar'),
                    ),
                  ),
                ],
              ),
            ],
            if (claim.isApproved) ...[
              const SizedBox(height: 12),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  backgroundColor: AppColors.emerald,
                  foregroundColor: Colors.white,
                ),
                onPressed: _openingChat
                    ? null
                    : () => _openChatWith(
                        item, claim.claimerId, claim.claimerName),
                icon: const Icon(Icons.forum_outlined),
                label: const Text('Conversar no app'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Conversas que outras pessoas abriram sobre este item
  /// (visível só para o dono do registro).
  Widget _itemConversations(
    BuildContext context,
    ItemModel item,
    AuthService auth,
  ) {
    return _ItemConversations(itemId: item.id);
  }

  /// Cartão de contato liberado após a aprovação da reivindicação.
  /// [phone] vem do documento privado `private/contact`, que as
  /// regras só liberam para quem teve a reivindicação aprovada.
  Widget _contactCard(ItemModel item, String? phone) {
    final formattedPhone = formatPhoneBr(phone ?? '');
    final hasWhatsAppNumber = onlyDigits(phone ?? '').length >= 10;
    // Cores escuras explícitas: o fundo do cartão é verde-claro nos dois
    // temas, então os textos precisam ser escuros para ficarem legíveis
    // também no tema escuro.
    const titleColor = Color(0xFF14532D);
    const bodyColor = Color(0xFF374151);
    const phoneColor = Color(0xFF111827);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.green.shade50,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.green.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '🎉 Reivindicação aprovada — contato liberado',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 16,
              color: titleColor,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            item.isFound
                ? 'Fale com ${item.authorName}, que encontrou o item:'
                : 'Fale com ${item.authorName}, que perdeu o item:',
            style: const TextStyle(color: bodyColor),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  phone == null
                      ? 'Carregando contato...'
                      : (phone.isEmpty
                          ? 'Contato não informado'
                          : formattedPhone),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: phoneColor,
                  ),
                ),
              ),
              if (phone != null && phone.isNotEmpty)
                IconButton(
                  icon: const Icon(Icons.copy, color: titleColor),
                  tooltip: 'Copiar número',
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(text: formattedPhone),
                    );
                    if (mounted) {
                      showMessage(context, 'Número copiado!');
                    }
                  },
                ),
            ],
          ),
          const SizedBox(height: 8),
          // Caminho principal: conversar dentro do app, sem expor
          // o número de ninguém.
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              minimumSize: const Size.fromHeight(50),
              backgroundColor: AppColors.emerald,
              foregroundColor: Colors.white,
            ),
            onPressed: _openingChat
                ? null
                : () => _openChatWith(item, item.authorId, item.authorName),
            icon: _openingChat
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.forum_outlined),
            label: const Text('Conversar no app'),
          ),
          if (hasWhatsAppNumber) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
                foregroundColor: const Color(0xFF128C7E),
                side: const BorderSide(
                  color: Color(0xFF128C7E),
                  width: 1.4,
                ),
              ),
              onPressed: () => _openWhatsApp(item, phone!),
              icon: const Icon(Icons.chat_outlined),
              label: const Text('Chamar no WhatsApp'),
            ),
          ],
          const SizedBox(height: 8),
          const Text(
            'Combine a entrega em um local público e movimentado '
            '(praça, comércio ou escola), de preferência durante o dia.',
            style: TextStyle(color: bodyColor),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Meus registros
// ---------------------------------------------------------------------------

class MyItemsScreen extends StatelessWidget {
  const MyItemsScreen({super.key});

  Future<void> _confirmDelete(BuildContext context, ItemModel item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Excluir registro?'),
        content: const Text(
          'O registro e a foto serão removidos do mapa para sempre.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      await context.read<ItemService>().deleteItem(item);
      if (context.mounted) showMessage(context, 'Registro excluído.');
    } on ItemException catch (e) {
      if (context.mounted) showMessage(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    final itemService = context.watch<ItemService>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Meus registros'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.go('/home'),
        ),
      ),
      body: Column(
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: NotificationSettingsCard(),
          ),
          Expanded(
            child: !auth.isAuthenticated
                ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    emptyState(
                      context,
                      icon: Icons.person_outline,
                      title: 'Entre na sua conta',
                      subtitle:
                          'Entre na sua conta para ver e gerenciar '
                          'seus registros.',
                    ),
                    const SizedBox(height: 8),
                    ElevatedButton(
                      onPressed: () => context.go('/login'),
                      child: const Text('Entrar'),
                    ),
                  ],
                ),
              ),
            )
          : Builder(
              builder: (context) {
                final mine = itemService.itemsByAuthor(auth.uid ?? '');
                if (mine.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          emptyState(
                            context,
                            icon: Icons.inbox_outlined,
                            title: 'Nenhum registro seu ainda',
                            subtitle:
                                'Você ainda não publicou nenhum registro.\n'
                                'Perdeu ou achou algo? Conte para a cidade!',
                          ),
                          const SizedBox(height: 8),
                          ElevatedButton.icon(
                            onPressed: () => context.push('/add'),
                            icon: const Icon(Icons.add),
                            label: const Text('Novo registro'),
                          ),
                        ],
                      ),
                    ),
                  );
                }
                return ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                  itemCount: mine.length,
                  separatorBuilder: (context, index) =>
                      const SizedBox(height: 12),
                  itemBuilder: (context, index) {
                    final item = mine[index];
                    return itemCard(
                      context,
                      item,
                      onTap: () => context.push('/item/${item.id}'),
                      trailing: PopupMenuButton<String>(
                        onSelected: (action) async {
                          if (action == 'devolvido') {
                            await itemService.updateStatus(
                                item.id, ItemModel.statusDevolvido);
                          } else if (action == 'reabrir') {
                            await itemService.updateStatus(
                                item.id, ItemModel.statusAberto);
                          } else if (action == 'excluir') {
                            await _confirmDelete(context, item);
                          }
                        },
                        itemBuilder: (context) => [
                          if (item.isOpen)
                            const PopupMenuItem(
                              value: 'devolvido',
                              child: Text('Marcar como devolvido'),
                            )
                          else
                            const PopupMenuItem(
                              value: 'reabrir',
                              child: Text('Reabrir registro'),
                            ),
                          const PopupMenuItem(
                            value: 'excluir',
                            child: Text('Excluir'),
                          ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
      floatingActionButton: auth.isAuthenticated
          ? GradientFab(
              onPressed: () => context.push('/add'),
              label: 'Novo registro',
            )
          : null,
    );
  }
}

// ---------------------------------------------------------------------------
// Possíveis matches
// ---------------------------------------------------------------------------

/// Tela com os possíveis matches dos meus itens abertos: registros
/// de outras pessoas, do tipo oposto, que parecem combinar com os
/// meus (mesma categoria, palavras em comum e perto no mapa).
/// Calculada ao vivo da mesma lista em tempo real da Home.
class MatchesScreen extends StatelessWidget {
  const MatchesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    final itemService = context.watch<ItemService>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Possíveis matches'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go('/home');
            }
          },
        ),
      ),
      body: _buildBody(context, auth, itemService),
    );
  }

  Widget _buildBody(
    BuildContext context,
    AuthService auth,
    ItemService itemService,
  ) {
    if (itemService.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (!auth.isAuthenticated) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              emptyState(
                context,
                icon: Icons.person_outline,
                title: 'Entre na sua conta',
                subtitle:
                    'Entre na sua conta para ver os possíveis matches '
                    'dos seus registros.',
              ),
              const SizedBox(height: 8),
              ElevatedButton(
                onPressed: () => context.go('/login'),
                child: const Text('Entrar'),
              ),
            ],
          ),
        ),
      );
    }

    final matches = findMatches(
      myItems: itemService
          .itemsByAuthor(auth.uid ?? '')
          .where((item) => item.isOpen)
          .toList(),
      allItems: itemService.items,
    );

    if (matches.isEmpty) {
      return emptyState(
        context,
        icon: Icons.search_off,
        title: 'Nenhum match por enquanto',
        subtitle:
            'Assim que algo parecido com seus itens aparecer, '
            'avisamos você.',
      );
    }

    final textTheme = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Text(
            matches.length == 1
                ? 'Encontramos 1 item parecido com os seus registros:'
                : 'Encontramos ${matches.length} itens parecidos com os seus registros:',
            style: textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            itemCount: matches.length,
            separatorBuilder: (context, index) => const SizedBox(height: 12),
            itemBuilder: (context, index) => matchCard(context, matches[index]),
          ),
        ),
      ],
    );
  }
}

/// Cartão de configurações das notificações de itens novos.
///
/// Fica no topo da tela "Meus registros" (área da conta): um
/// interruptor para ligar/desligar os avisos e a escolha de quais
/// tipos de item geram notificação.
class NotificationSettingsCard extends StatefulWidget {
  const NotificationSettingsCard({super.key});

  @override
  State<NotificationSettingsCard> createState() =>
      _NotificationSettingsCardState();
}

class _NotificationSettingsCardState extends State<NotificationSettingsCard>
    with WidgetsBindingObserver {
  bool _enabled = true;
  String _types = NotificationService.typesTodos;
  bool _loaded = false;

  /// Permissão de notificações do Android: true = liberada,
  /// false = bloqueada, null = ainda conferindo.
  bool? _permissionGranted;

  /// Categoria "Novos itens" desativada nas configurações do
  /// celular (o Android descarta os avisos mesmo com a permissão
  /// concedida).
  bool _channelBlocked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Ao voltar das configurações do celular, reconfere a
    // permissão para a linha de status refletir a mudança.
    if (state == AppLifecycleState.resumed) {
      _refreshPermission();
    }
  }

  Future<void> _load() async {
    final settings = await NotificationService.loadSettings();
    if (!mounted) return;
    setState(() {
      _enabled = settings.enabled;
      _types = settings.types;
      _loaded = true;
    });
    await _refreshPermission();
  }

  Future<void> _refreshPermission() async {
    final granted = await NotificationService.permissionGranted();
    final channelBlocked =
        granted && await NotificationService.channelBlocked();
    if (!mounted) return;
    setState(() {
      _permissionGranted = granted;
      _channelBlocked = channelBlocked;
    });
  }

  Future<void> _openSettings() async {
    await NotificationService.openAppNotificationSettings();
  }

  Future<void> _openChannelSettings() async {
    await NotificationService.openChannelSettings();
  }

  Future<void> _onToggle(bool value) async {
    setState(() => _enabled = value);
    await NotificationService.setEnabled(value);
    if (value) {
      await NotificationService.requestPermissionIfNeeded(force: true);
      await _refreshPermission();
    }
  }

  Future<void> _onTypesChanged(Set<String> selection) async {
    final value = selection.first;
    setState(() => _types = value);
    await NotificationService.setTypes(value);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: Icon(
                Icons.notifications_outlined,
                color: scheme.primary,
              ),
              title: const Text(
                'Receber notificações de itens novos',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: const Text(
                'Avisa quando algo novo é publicado no mapa',
              ),
              value: _enabled,
              onChanged: _loaded ? _onToggle : null,
            ),
            // Aviso de permissão só quando há problema real: com
            // tudo certo, o cartão fica limpo, sem linha de status.
            if (_permissionGranted == false) ...[
              const SizedBox(height: 4),
              const Text(
                'Permissão do Android: bloqueada ❌',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              const Text(
                'Sem essa permissão, o Android não mostra os avisos. '
                'Libere nas configurações do celular.',
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _openSettings,
                icon: const Icon(Icons.settings_outlined),
                label: const Text('Abrir configurações'),
              ),
            ] else if (_channelBlocked) ...[
              const SizedBox(height: 4),
              const Text(
                'Categoria "Novos itens" desativada ❌',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              const Text(
                'A permissão está liberada, mas a categoria de '
                'avisos "Novos itens" está desligada nas '
                'configurações — sem ela, o Android descarta as '
                'notificações. Ative a categoria para receber os '
                'avisos.',
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _openChannelSettings,
                icon: const Icon(Icons.settings_outlined),
                label: const Text('Abrir configurações'),
              ),
            ],
            if (_enabled) ...[
              const SizedBox(height: 4),
              const Text(
                'Avisar sobre:',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(
                    value: NotificationService.typesTodos,
                    label: Text('Todos'),
                  ),
                  ButtonSegment(
                    value: NotificationService.typesPerdidos,
                    label: Text('Só perdidos'),
                  ),
                  ButtonSegment(
                    value: NotificationService.typesEncontrados,
                    label: Text('Só encontrados'),
                  ),
                ],
                selected: {_types},
                onSelectionChanged: _loaded ? _onTypesChanged : null,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Conversas (chat interno)
// ---------------------------------------------------------------------------

/// Botão de conversas da AppBar da Home, com selo de não lidas.
/// Esconde-se sozinho para quem não está logado. O stream é criado
/// uma vez por usuário (não a cada reconstrução da Home) e um erro
/// de leitura apenas esconde o selo — nunca trava a tela.
class _ConversationsButton extends StatefulWidget {
  const _ConversationsButton();

  @override
  State<_ConversationsButton> createState() => _ConversationsButtonState();
}

class _ConversationsButtonState extends State<_ConversationsButton> {
  final ChatService _chatService = ChatService();
  Stream<int>? _unreadStream;
  String? _streamUid;

  void _ensureStream(String? uid) {
    if (uid == null || uid.isEmpty) {
      _unreadStream = null;
      _streamUid = null;
      return;
    }
    if (_unreadStream == null || _streamUid != uid) {
      _streamUid = uid;
      _unreadStream = _chatService.unreadCountStream(uid);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    if (!auth.isAuthenticated) return const SizedBox.shrink();
    _ensureStream(auth.uid);
    return StreamBuilder<int>(
      stream: _unreadStream,
      builder: (context, snapshot) {
        final unread = snapshot.hasError ? 0 : (snapshot.data ?? 0);
        return IconButton(
          tooltip: 'Conversas',
          padding: const EdgeInsets.all(6),
          constraints: const BoxConstraints(minWidth: 42, minHeight: 42),
          onPressed: () => context.push('/conversas'),
          icon: Stack(
            clipBehavior: Clip.none,
            children: [
              const Icon(Icons.forum_outlined),
              if (unread > 0)
                Positioned(
                  right: -6,
                  top: -5,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.gold,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      unread > 9 ? '9+' : '$unread',
                      style: const TextStyle(
                        color: AppColors.navy,
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Conversas abertas sobre um item, na tela de detalhes do dono.
/// Some quando não há conversa; em caso de erro, mostra a seção
/// com um botão para tentar de novo.
class _ItemConversations extends StatefulWidget {
  final String itemId;

  const _ItemConversations({required this.itemId});

  @override
  State<_ItemConversations> createState() => _ItemConversationsState();
}

class _ItemConversationsState extends State<_ItemConversations> {
  final ChatService _chatService = ChatService();
  Stream<List<ChatSummary>>? _chatsStream;
  String? _streamUid;

  void _ensureStream(String? uid) {
    if (uid == null || uid.isEmpty) {
      _chatsStream = null;
      _streamUid = null;
      return;
    }
    if (_chatsStream == null || _streamUid != uid) {
      _streamUid = uid;
      _chatsStream = _chatService.myChatsStream(uid);
    }
  }

  void _retry() {
    setState(() {
      _chatsStream = _chatService.myChatsStream(_streamUid ?? '');
    });
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    if (!auth.isAuthenticated) return const SizedBox.shrink();
    _ensureStream(auth.uid);

    final textTheme = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;

    Widget header() {
      return Row(
        children: [
          const Text('💬', style: TextStyle(fontSize: 17)),
          const SizedBox(width: 6),
          Text(
            'Conversas sobre este item',
            style: textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
        ],
      );
    }

    return StreamBuilder<List<ChatSummary>>(
      stream: _chatsStream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 20),
              header(),
              const SizedBox(height: 8),
              Text(
                'Não foi possível carregar as conversas.',
                style: textTheme.bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
              TextButton(
                onPressed: _retry,
                child: const Text('Tentar de novo'),
              ),
            ],
          );
        }
        final chats = (snapshot.data ?? const <ChatSummary>[])
            .where((chat) => chat.itemId == widget.itemId)
            .toList();
        if (chats.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 20),
            header(),
            const SizedBox(height: 10),
            for (final chat in chats) ...[
              Card(
                child: InkWell(
                  onTap: () => context.push('/chat/${chat.chatId}'),
                  borderRadius: BorderRadius.circular(20),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        initialsAvatar(chat.otherName),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                chat.otherName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.titleSmall?.copyWith(
                                  fontWeight: chat.unread
                                      ? FontWeight.w800
                                      : FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                chat.lastMessage.isEmpty
                                    ? 'Conversa iniciada'
                                    : chat.lastMessage,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (chat.unread)
                          Container(
                            width: 10,
                            height: 10,
                            margin: const EdgeInsets.only(right: 6),
                            decoration: const BoxDecoration(
                              color: AppColors.gold,
                              shape: BoxShape.circle,
                            ),
                          ),
                        const Icon(Icons.chevron_right),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
            ],
          ],
        );
      },
    );
  }
}

/// Lista das conversas do usuário: cada conversa é ligada a um item
/// e a outra pessoa, e só nasce depois da prova de posse.
class ConversationsScreen extends StatefulWidget {
  const ConversationsScreen({super.key});

  @override
  State<ConversationsScreen> createState() => _ConversationsScreenState();
}

class _ConversationsScreenState extends State<ConversationsScreen> {
  final ChatService _chatService = ChatService();
  Stream<List<ChatSummary>>? _chatsStream;
  String? _streamUid;

  void _ensureStream(String? uid) {
    if (uid == null || uid.isEmpty) {
      _chatsStream = null;
      _streamUid = null;
      return;
    }
    if (_chatsStream == null || _streamUid != uid) {
      _streamUid = uid;
      _chatsStream = _chatService.myChatsStream(uid);
    }
  }

  void _retry() {
    setState(() {
      _chatsStream = _chatService.myChatsStream(_streamUid ?? '');
    });
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Conversas'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go('/home');
            }
          },
        ),
      ),
      body: _buildBody(context, auth),
    );
  }

  Widget _buildBody(BuildContext context, AuthService auth) {
    if (!auth.isAuthenticated) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              emptyState(
                context,
                icon: Icons.person_outline,
                title: 'Entre na sua conta',
                subtitle:
                    'Entre na sua conta para conversar com segurança '
                    'pelo app, sem expor seu WhatsApp.',
              ),
              const SizedBox(height: 8),
              ElevatedButton(
                onPressed: () => context.go('/login'),
                child: const Text('Entrar'),
              ),
            ],
          ),
        ),
      );
    }

    _ensureStream(auth.uid);
    final textTheme = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;

    return StreamBuilder<List<ChatSummary>>(
      stream: _chatsStream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  emptyState(
                    context,
                    icon: Icons.cloud_off_outlined,
                    title: 'Não foi possível carregar',
                    subtitle:
                        'Verifique sua conexão e tente de novo em instantes.',
                  ),
                  const SizedBox(height: 8),
                  ElevatedButton(
                    onPressed: _retry,
                    child: const Text('Tentar de novo'),
                  ),
                ],
              ),
            ),
          );
        }
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final chats = snapshot.data ?? const <ChatSummary>[];
        if (chats.isEmpty) {
          return emptyState(
            context,
            icon: Icons.forum_outlined,
            title: 'Nenhuma conversa ainda',
            subtitle:
                'Quando alguém provar que um item é dela, '
                'a conversa aparece aqui.',
          );
        }
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          itemCount: chats.length,
          separatorBuilder: (context, index) => const SizedBox(height: 10),
          itemBuilder: (context, index) {
            final chat = chats[index];
            return Card(
              child: InkWell(
                onTap: () => context.push('/chat/${chat.chatId}'),
                borderRadius: BorderRadius.circular(20),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      initialsAvatar(chat.otherName),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              chat.otherName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.titleSmall?.copyWith(
                                fontWeight: chat.unread
                                    ? FontWeight.w800
                                    : FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              chat.lastMessage.isEmpty
                                  ? 'Sobre: ${chat.itemTitle}'
                                  : '${chat.itemTitle} • ${chat.lastMessage}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                                fontWeight: chat.unread
                                    ? FontWeight.w700
                                    : FontWeight.w400,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            chatTimeLabel(chat.lastMessageAt),
                            style: textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 6),
                          if (chat.unread)
                            Container(
                              width: 10,
                              height: 10,
                              decoration: const BoxDecoration(
                                color: AppColors.gold,
                                shape: BoxShape.circle,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

/// Tela de uma conversa: balões de mensagem, faixa de segurança e
/// campo de envio. Ao abrir (e ao receber mensagens com a tela
/// aberta), a conversa é marcada como lida.
class ChatScreen extends StatefulWidget {
  final String chatId;

  const ChatScreen({super.key, required this.chatId});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final ChatService _chatService = ChatService();
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  bool _sending = false;
  bool _sendingLocation = false;
  int _lastMessageCount = -1;

  /// Streams criados uma única vez (não a cada reconstrução), com
  /// o uid do usuário logado no momento em que a tela abriu.
  late Stream<ChatSummary?> _chatStream;
  late Stream<List<ChatMessage>> _messagesStream;

  @override
  void initState() {
    super.initState();
    final uid = context.read<AuthService>().uid ?? '';
    _chatStream = _chatService.chatStream(widget.chatId, uid);
    _messagesStream = _chatService.messagesStream(widget.chatId);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _chatService.markRead(widget.chatId);
    });
  }

  void _retryMessages() {
    setState(() {
      _lastMessageCount = -1;
      _messagesStream = _chatService.messagesStream(widget.chatId);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(
          _scrollController.position.maxScrollExtent,
        );
      }
    });
  }

  /// Envia o local exato do item na conversa. Só o autor do item
  /// consegue: as coordenadas exatas ficam no documento privado,
  /// que só ele lê. O mapa público mostra apenas a região.
  Future<void> _sendExactLocation(ChatSummary chat) async {
    if (_sendingLocation) return;
    setState(() => _sendingLocation = true);
    try {
      final priv =
          await context.read<ItemService>().fetchPrivateData(chat.itemId);
      final lat = priv?.exactLatitude;
      final lng = priv?.exactLongitude;
      if (lat == null || lng == null) {
        if (mounted) {
          showMessage(
            context,
            'Este item não tem um local exato salvo. Combine o '
            'ponto de entrega pela conversa.',
          );
        }
        return;
      }
      await _chatService.sendExactLocation(widget.chatId, lat, lng);
      _scrollToBottom();
    } on ChatException catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _sendingLocation = false);
    }
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    _controller.clear();
    try {
      await _chatService.sendMessage(widget.chatId, text);
      _scrollToBottom();
    } on ChatException catch (e) {
      if (mounted) {
        _controller.text = text;
        showMessage(context, e.message);
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();

    if (!auth.isAuthenticated) {
      return Scaffold(
        appBar: AppBar(
          title: const Text('Conversa'),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () => context.go('/home'),
          ),
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                emptyState(
                  context,
                  icon: Icons.person_outline,
                  title: 'Entre na sua conta',
                  subtitle:
                      'Entre para conversar com segurança pelo app.',
                ),
                const SizedBox(height: 8),
                ElevatedButton(
                  onPressed: () => context.go('/login'),
                  child: const Text('Entrar'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final myUid = auth.uid ?? '';
    final itemService = context.watch<ItemService>();
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go('/conversas');
            }
          },
        ),
        title: StreamBuilder<ChatSummary?>(
          stream: _chatStream,
          builder: (context, snapshot) {
            final chat = snapshot.data;
            return InkWell(
              onTap: chat == null || chat.itemId.isEmpty
                  ? null
                  : () => context.push('/item/${chat.itemId}'),
              child: Row(
                children: [
                  initialsAvatar(chat?.otherName ?? 'Conversa', radius: 17),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          chat?.otherName ?? 'Conversa',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          chat == null
                              ? 'Achados da Cidade'
                              : 'Sobre: ${chat.itemTitle}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            color: scheme.surfaceContainerHighest,
            child: Row(
              children: [
                Icon(
                  Icons.shield_outlined,
                  size: 18,
                  color: scheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '🛡️ Combine a entrega em local público e movimentado. '
                    'Nunca pague nada adiantado.',
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          // Para o autor do item: atalho para enviar o local exato
          // (o mapa público mostra só a região aproximada).
          StreamBuilder<ChatSummary?>(
            stream: _chatStream,
            builder: (context, snapshot) {
              final chat = snapshot.data;
              if (chat == null || chat.itemId.isEmpty) {
                return const SizedBox.shrink();
              }
              final item = itemService.itemById(chat.itemId);
              if (item == null || item.authorId != myUid) {
                return const SizedBox.shrink();
              }
              return Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(44),
                  ),
                  onPressed: _sendingLocation
                      ? null
                      : () => _sendExactLocation(chat),
                  icon: _sendingLocation
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.place_outlined),
                  label: const Text('Enviar local exato'),
                ),
              );
            },
          ),
          Expanded(
            child: StreamBuilder<List<ChatMessage>>(
              stream: _messagesStream,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          emptyState(
                            context,
                            icon: Icons.cloud_off_outlined,
                            title: 'Não foi possível carregar',
                            subtitle:
                                'Verifique sua conexão e tente de novo '
                                'em instantes.',
                          ),
                          const SizedBox(height: 8),
                          ElevatedButton(
                            onPressed: _retryMessages,
                            child: const Text('Tentar de novo'),
                          ),
                        ],
                      ),
                    ),
                  );
                }
                if (snapshot.connectionState == ConnectionState.waiting &&
                    !snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final messages = snapshot.data ?? const <ChatMessage>[];
                if (messages.length != _lastMessageCount) {
                  _lastMessageCount = messages.length;
                  _scrollToBottom();
                  // Chegou mensagem com a tela aberta: já conta
                  // como lida.
                  if (messages.isNotEmpty &&
                      messages.last.senderId != myUid) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      _chatService.markRead(widget.chatId);
                    });
                  }
                }
                if (messages.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Text(
                        'Conversa criada! Combine a entrega com segurança.\n'
                        'Ninguém precisa mostrar o número de telefone aqui.',
                        textAlign: TextAlign.center,
                        style: textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  );
                }
                return ListView.builder(
                  controller: _scrollController,
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  itemCount: messages.length,
                  itemBuilder: (context, index) {
                    final message = messages[index];
                    final mine = message.senderId == myUid;
                    final time = DateFormat('HH:mm')
                        .format(message.createdAt ?? DateTime.now());
                    return Align(
                      alignment:
                          mine ? Alignment.centerRight : Alignment.centerLeft,
                      child: Container(
                        constraints: BoxConstraints(
                          maxWidth: MediaQuery.of(context).size.width * 0.75,
                        ),
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
                        decoration: BoxDecoration(
                          color: mine
                              ? AppColors.emerald
                              : scheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.only(
                            topLeft: const Radius.circular(16),
                            topRight: const Radius.circular(16),
                            bottomLeft: Radius.circular(mine ? 16 : 4),
                            bottomRight: Radius.circular(mine ? 4 : 16),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              message.text,
                              style: TextStyle(
                                color: mine ? Colors.white : scheme.onSurface,
                                fontSize: 15,
                                height: 1.3,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              time,
                              style: TextStyle(
                                color: mine
                                    ? Colors.white70
                                    : scheme.onSurfaceVariant,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      maxLength: 1000,
                      minLines: 1,
                      maxLines: 4,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                        hintText: 'Escreva uma mensagem...',
                        counterText: '',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.all(
                            Radius.circular(24),
                          ),
                        ),
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                      ),
                      onSubmitted: (_) => _send(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Material(
                    color: AppColors.emerald,
                    shape: const CircleBorder(),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: _sending ? null : _send,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: _sending
                            ? const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(
                                Icons.send,
                                color: Colors.white,
                                size: 22,
                              ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
