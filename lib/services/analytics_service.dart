import 'dart:async';

import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:flutter/foundation.dart';

/// Métricas de uso do app (Firebase Analytics).
///
/// Coleta apenas eventos de uso anônimos (abertura do app, telas
/// visitadas e ações como publicar ou reivindicar um item), sem
/// nome, e-mail, conteúdo de mensagens ou localização. Os dados
/// ficam visíveis somente no console do Firebase do projeto,
/// acessível apenas ao responsável pelo app — conforme descrito
/// na política de privacidade.
///
/// Todas as chamadas são "dispare e esqueça": uma falha de rede
/// ou do serviço nunca pode atrapalhar o uso do app.
class AnalyticsService {
  AnalyticsService._();

  static final FirebaseAnalytics _analytics = FirebaseAnalytics.instance;

  /// Observador de telas para o GoRouter: registra cada tela
  /// visitada (screen_view) automaticamente.
  static final FirebaseAnalyticsObserver observer =
      FirebaseAnalyticsObserver(analytics: _analytics);

  static void _log(String name, [Map<String, Object>? parameters]) {
    unawaited(() async {
      try {
        await _analytics.logEvent(name: name, parameters: parameters);
      } catch (e) {
        debugPrint('Erro ao registrar evento de uso ($name): $e');
      }
    }());
  }

  /// Um item foi publicado (perdido ou encontrado).
  static void logItemPublished({
    required String type,
    required String category,
  }) {
    _log('item_publicado', {'tipo': type, 'categoria': category});
  }

  /// Um item foi marcado como devolvido.
  static void logItemReturned() {
    _log('item_devolvido');
  }

  /// Uma reivindicação de posse foi enviada (ou reenviada).
  static void logClaimCreated() {
    _log('reivindicacao_enviada');
  }

  /// O autor aprovou ou recusou uma reivindicação.
  static void logClaimDecided({required bool approved}) {
    _log('reivindicacao_decidida', {
      'resultado': approved ? 'aprovada' : 'recusada',
    });
  }

  /// O botão de compartilhar foi usado.
  static void logShare() {
    _log('item_compartilhado');
  }

  /// Uma conversa foi aberta a partir de um item.
  static void logChatOpened() {
    _log('chat_aberto');
  }
}
