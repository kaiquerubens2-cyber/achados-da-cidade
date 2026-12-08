import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/item_model.dart';
import 'analytics_service.dart';

/// Reivindicações de posse (claims) do Achados da Cidade.
///
/// Fluxo: quem acha que o item é seu (ou que achou o item perdido)
/// envia uma resposta descrevendo um detalhe que só o dono sabe. A
/// resposta vira o documento `items/{itemId}/claims/{uid}` — o id é
/// o uid de quem reivindica, então cada pessoa tem no máximo uma
/// reivindicação ativa por item. O autor do item lê a resposta no
/// próprio aparelho, confere com o seu detalhe secreto e aprova ou
/// recusa. Só com a aprovação o contato (telefone e chat) é
/// liberado — a liberação é imposta pelas regras do Firestore, não
/// pela tela.
///
/// São no máximo 3 tentativas: depois de uma recusa, a pessoa pode
/// tentar de novo (tentativas 2 e 3). O limite é validado nas
/// regras: `attempts` só sobe de 1 em 1, nunca passa de 3, e uma
/// nova tentativa só é aceita a partir do status 'recusada'.
class ClaimService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

  CollectionReference<Map<String, dynamic>> _claimsRef(String itemId) =>
      _firestore.collection('items').doc(itemId).collection('claims');

  DocumentReference<Map<String, dynamic>> _myClaimRef(String itemId) {
    final uid = _auth.currentUser?.uid ?? '';
    return _claimsRef(itemId).doc(uid);
  }

  /// Nome de exibição de quem reivindica: o nome cadastrado na
  /// conta, ou 'Usuário'. NUNCA deriva do e-mail — o nome aparece
  /// para o autor do item, e a parte do e-mail antes do '@'
  /// vazaria o endereço da pessoa.
  String get _claimerName {
    final name = _auth.currentUser?.displayName?.trim() ?? '';
    if (name.isEmpty) return 'Usuário';
    return name.length > 60 ? name.substring(0, 60) : name;
  }

  String _requireUid() {
    final uid = _auth.currentUser?.uid;
    if (uid == null || uid.isEmpty) {
      throw const ClaimException(
        'Entre na sua conta para reivindicar o item.',
      );
    }
    return uid;
  }

  /// Cria a reivindicação de posse com a [answer] informada.
  ///
  /// Se já existir uma reivindicação desta pessoa para o item, o
  /// erro explica a situação (pendente, aprovada ou recusada com
  /// tentativas restantes) em vez de tentar gravar por cima.
  Future<void> createClaim({
    required String itemId,
    required String answer,
  }) async {
    final uid = _requireUid();
    final trimmed = answer.trim();
    if (trimmed.isEmpty) {
      throw const ClaimException(
        'Descreva um detalhe do item para continuar.',
      );
    }
    final limited =
        trimmed.length > 200 ? trimmed.substring(0, 200) : trimmed;

    try {
      final ref = _myClaimRef(itemId);
      final existing = await ref.get();
      if (existing.exists) {
        final claim = ItemClaim.fromMap(uid, existing.data()!);
        if (claim.isPending) {
          throw const ClaimException(
            'Você já enviou uma reivindicação para este item. '
            'Aguarde a resposta de quem publicou.',
          );
        }
        if (claim.isApproved) {
          throw const ClaimException(
            'Sua reivindicação já foi aprovada. O contato está liberado.',
          );
        }
        // Recusada: quem chama deve usar retryClaim.
        throw const ClaimException(
          'Sua comprovação anterior não foi aceita. '
          'Use "Tentar de novo" para enviar outra resposta.',
        );
      }

      await ref.set({
        'claimerId': uid,
        'claimerName': _claimerName,
        'answer': limited,
        'status': ItemClaim.statusPendente,
        'attempts': 1,
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
      await _rememberClaimedItem(itemId);
      AnalyticsService.logClaimCreated();
    } on ClaimException {
      rethrow;
    } catch (e) {
      debugPrint('Erro ao criar reivindicação: $e');
      throw const ClaimException(
        'Não foi possível enviar a reivindicação. '
        'Verifique sua conexão e tente de novo.',
      );
    }
  }

  /// Guarda o item na lista local de itens reivindicados por mim.
  /// A verificação de notificações usa essa lista para acompanhar
  /// o status das minhas reivindicações (as regras não permitem
  /// listar claims de vários itens de uma vez).
  Future<void> _rememberClaimedItem(String itemId) async {
    try {
      final uid = _auth.currentUser?.uid;
      if (uid == null) return;
      final prefs = await SharedPreferences.getInstance();
      // Chaves por conta: num aparelho com mais de uma conta, os
      // marcadores de uma não podem interferir nos da outra.
      final items =
          prefs.getStringList('my_claim_items_$uid') ?? <String>[];
      if (!items.contains(itemId)) {
        items.add(itemId);
        await prefs.setStringList('my_claim_items_$uid', items);
      }
      await prefs.setString(
        'myclaim_status_${uid}_$itemId',
        ItemClaim.statusPendente,
      );
    } catch (e) {
      debugPrint('Erro ao guardar item reivindicado: $e');
    }
  }

  /// Nova tentativa depois de uma recusa: grava a nova [answer],
  /// soma 1 em [currentAttempts] e volta o status para 'pendente'.
  /// As regras do Firestore conferem o salto exato de +1 e o teto
  /// de 3 tentativas.
  Future<void> retryClaim({
    required String itemId,
    required String answer,
    required int currentAttempts,
  }) async {
    _requireUid();
    if (currentAttempts >= 3) {
      throw const ClaimException(
        'Você já usou as 3 tentativas para este item.',
      );
    }
    final trimmed = answer.trim();
    if (trimmed.isEmpty) {
      throw const ClaimException(
        'Descreva um detalhe do item para continuar.',
      );
    }
    final limited =
        trimmed.length > 200 ? trimmed.substring(0, 200) : trimmed;

    try {
      await _myClaimRef(itemId).update({
        'answer': limited,
        'attempts': currentAttempts + 1,
        'status': ItemClaim.statusPendente,
        'updatedAt': FieldValue.serverTimestamp(),
      });
      await _rememberClaimedItem(itemId);
      AnalyticsService.logClaimCreated();
    } catch (e) {
      debugPrint('Erro ao tentar de novo a reivindicação: $e');
      throw const ClaimException(
        'Não foi possível enviar a nova tentativa. '
        'Verifique sua conexão e tente de novo.',
      );
    }
  }

  /// A minha reivindicação para este item, em tempo real
  /// (null enquanto eu não reivindicar nada).
  Stream<ItemClaim?> myClaimStream(String itemId) {
    final uid = _auth.currentUser?.uid;
    if (uid == null || uid.isEmpty) {
      return Stream<ItemClaim?>.value(null);
    }
    return _myClaimRef(itemId).snapshots().map((doc) {
      final data = doc.data();
      if (data == null) return null;
      return ItemClaim.fromMap(uid, data);
    });
  }

  /// Todas as reivindicações de um item, para o AUTOR conferir e
  /// decidir. As regras só permitem esta listagem ao autor.
  /// Pendentes primeiro; dentro de cada grupo, as mais recentes
  /// antes.
  Stream<List<ItemClaim>> itemClaimsStream(String itemId) {
    return _claimsRef(itemId).snapshots().map((snapshot) {
      final claims = snapshot.docs
          .map((doc) => ItemClaim.fromMap(doc.id, doc.data()))
          .toList()
        ..sort((a, b) {
          if (a.isPending != b.isPending) return a.isPending ? -1 : 1;
          final aTime = a.updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
          final bTime = b.updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
          return bTime.compareTo(aTime);
        });
      return claims;
    });
  }

  /// O autor aprova a reivindicação: libera o telefone e o chat
  /// para quem reivindicou (a liberação é imposta pelas regras).
  Future<void> approveClaim(String itemId, String claimerId) async {
    try {
      await _claimsRef(itemId).doc(claimerId).update({
        'status': ItemClaim.statusAprovada,
        'updatedAt': FieldValue.serverTimestamp(),
      });
      AnalyticsService.logClaimDecided(approved: true);
    } catch (e) {
      debugPrint('Erro ao aprovar reivindicação: $e');
      throw const ClaimException(
        'Não foi possível aprovar. Verifique sua conexão e tente de novo.',
      );
    }
  }

  /// O autor recusa a reivindicação. Quem reivindicou pode tentar
  /// de novo, se ainda tiver tentativas.
  Future<void> refuseClaim(String itemId, String claimerId) async {
    try {
      await _claimsRef(itemId).doc(claimerId).update({
        'status': ItemClaim.statusRecusada,
        'updatedAt': FieldValue.serverTimestamp(),
      });
      AnalyticsService.logClaimDecided(approved: false);
    } catch (e) {
      debugPrint('Erro ao recusar reivindicação: $e');
      throw const ClaimException(
        'Não foi possível recusar. Verifique sua conexão e tente de novo.',
      );
    }
  }

  /// Compara a [answer] de quem reivindica com o detalhe secreto
  /// [hint] do autor, de forma FORTE — sem a contenção trivial da
  /// versão antiga (digitar "a" ou uma palavra comum não combina).
  ///
  /// Verdadeiro quando:
  /// - os textos normalizados (minúsculas, sem acentos nem
  ///   pontuação) são iguais; ou
  /// - há pelo menos 2 palavras significativas (4+ letras) em
  ///   comum, e elas são pelo menos metade das palavras
  ///   significativas do detalhe secreto.
  ///
  /// Isto é apenas uma SUGESTÃO visual para o autor ("Parece
  /// combinar"): quem decide aprovar ou recusar é sempre o autor.
  static bool strongMatch(String answer, String? hint) {
    if (hint == null || hint.trim().isEmpty) return false;
    final normalizedAnswer = _normalize(answer);
    final normalizedHint = _normalize(hint);
    if (normalizedAnswer.isEmpty || normalizedHint.isEmpty) return false;
    if (normalizedAnswer == normalizedHint) return true;

    final hintWords = _meaningfulWords(normalizedHint);
    if (hintWords.isEmpty) return false;
    final answerWords = _meaningfulWords(normalizedAnswer);
    final common = hintWords.intersection(answerWords);
    return common.length >= 2 && common.length * 2 >= hintWords.length;
  }

  /// Minúsculas, sem acentos, e qualquer caractere que não seja
  /// letra ou número vira espaço ("Carteira PRETA!" e
  /// "carteira preta" normalizam igual).
  static String _normalize(String text) {
    const accents = {
      'á': 'a', 'à': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a',
      'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e',
      'í': 'i', 'ì': 'i', 'î': 'i', 'ï': 'i',
      'ó': 'o', 'ò': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o',
      'ú': 'u', 'ù': 'u', 'û': 'u', 'ü': 'u',
      'ç': 'c', 'ñ': 'n',
    };
    var result = text.toLowerCase();
    accents.forEach((from, to) {
      result = result.replaceAll(from, to);
    });
    return result
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .trim()
        .replaceAll(RegExp(r'\s+'), ' ');
  }

  /// Palavras significativas de um texto já normalizado:
  /// 4 ou mais letras.
  static Set<String> _meaningfulWords(String normalized) {
    return normalized
        .split(' ')
        .where((word) => word.length >= 4)
        .toSet();
  }
}

/// Erro de reivindicação com mensagem pronta para o usuário.
class ClaimException implements Exception {
  final String message;
  const ClaimException(this.message);

  @override
  String toString() => message;
}
