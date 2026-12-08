import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import '../models/item_model.dart';
import 'analytics_service.dart';

/// Chat interno do Achados da Cidade.
///
/// Depois que o autor aprova a reivindicação de posse, quem perdeu
/// e quem achou podem conversar dentro do app, sem expor o número
/// de WhatsApp. Cada conversa é ligada a um item e a duas pessoas:
///
/// - Coleção `chats`: um documento por conversa, com id determinístico
///   `'<itemId>_<uidMenor>_<uidMaior>'` (uids ordenados), para a mesma
///   dupla no mesmo item sempre cair na mesma conversa.
/// - Subcoleção `chats/{chatId}/messages`: as mensagens da conversa.
///
/// As regras do Firestore só permitem ler e escrever para quem está
/// na lista `participants` da conversa.
class ChatService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

  static const String _collectionName = 'chats';
  static const String _messagesName = 'messages';

  /// Uid do usuário logado neste momento (null se deslogado).
  ///
  /// As consultas de conversa usam sempre este uid — nunca um uid
  /// guardado de uma sessão anterior.
  String? get currentUid => _auth.currentUser?.uid;

  /// Uid efetivo para uma consulta: o do usuário logado agora;
  /// se ninguém estiver logado, usa o [fallback] recebido.
  String _effectiveUid(String fallback) {
    final uid = _auth.currentUser?.uid;
    if (uid != null && uid.isNotEmpty) return uid;
    return fallback;
  }

  /// Nome de exibição do usuário logado: displayName, senão a parte
  /// do e-mail antes do '@', senão 'Usuário'. Limitado a 60
  /// caracteres, como exigem as regras do Firestore para
  /// senderName.
  String get _myDisplayName {
    final user = _auth.currentUser;
    if (user == null) return 'Usuário';
    final name = user.displayName;
    if (name != null && name.trim().isNotEmpty) {
      return _truncateName(name.trim());
    }
    final email = user.email ?? '';
    if (email.contains('@')) return _truncateName(email.split('@').first);
    return 'Usuário';
  }

  static String _truncateName(String name) =>
      name.length > 60 ? name.substring(0, 60) : name;

  /// Id determinístico da conversa entre duas pessoas sobre um item.
  static String chatIdFor(String itemId, String uidA, String uidB) {
    final sorted = [uidA, uidB]..sort();
    return '${itemId}_${sorted[0]}_${sorted[1]}';
  }

  /// Abre (ou cria) a conversa com [otherUid] sobre o [item] e
  /// devolve o id da conversa. Se ela já existir, só devolve o id.
  Future<String> openChat({
    required ItemModel item,
    required String otherUid,
    required String otherName,
  }) async {
    final me = _auth.currentUser;
    if (me == null) {
      throw const ChatException(
        'Entre na sua conta para conversar com segurança pelo app.',
      );
    }
    if (otherUid.trim().isEmpty || otherUid == me.uid) {
      throw const ChatException(
        'Não foi possível iniciar a conversa com esta pessoa.',
      );
    }

    final chatId = chatIdFor(item.id, me.uid, otherUid);
    final ref = _firestore.collection(_collectionName).doc(chatId);

    try {
      final snapshot = await ref.get();
      if (snapshot.exists) return chatId;

      await ref.set({
        'itemId': item.id,
        'itemTitle': item.title,
        'itemType': item.type,
        'participants': [me.uid, otherUid],
        'participantNames': {
          me.uid: _myDisplayName,
          otherUid: otherName.trim().isEmpty ? 'Usuário' : otherName.trim(),
        },
        'lastMessage': '',
        'lastMessageAt': FieldValue.serverTimestamp(),
        'lastSenderId': '',
        'createdAt': FieldValue.serverTimestamp(),
        'lastRead': <String, dynamic>{},
      });
      AnalyticsService.logChatOpened();
      return chatId;
    } on ChatException {
      rethrow;
    } catch (e) {
      debugPrint('Erro ao abrir conversa no Firestore: $e');
      throw const ChatException(
        'Não foi possível abrir a conversa. Verifique sua conexão e tente de novo.',
      );
    }
  }

  /// Conversas do usuário logado, da mais recente para a mais
  /// antiga. A ordenação é feita em memória para não exigir índice
  /// composto.
  ///
  /// Cada chamada cria um `snapshots()` novo: o Firestore entrega o
  /// resultado atual a cada novo ouvinte. (Não usar cache com
  /// `asBroadcastStream()`: ele não repete o último resultado para
  /// quem assina depois, e a tela ficava esperando para sempre.)
  Stream<List<ChatSummary>> myChatsStream(String uid) {
    final effectiveUid = _effectiveUid(uid);
    if (effectiveUid.isEmpty) {
      return Stream<List<ChatSummary>>.value(const <ChatSummary>[]);
    }
    return _firestore
        .collection(_collectionName)
        .where('participants', arrayContains: effectiveUid)
        .snapshots()
        .map((snapshot) {
      final chats = snapshot.docs
          .map((doc) => ChatSummary.fromMap(doc.id, doc.data(), effectiveUid))
          .toList()
        ..sort((a, b) {
          final aTime =
              a.lastMessageAt ?? DateTime.fromMillisecondsSinceEpoch(0);
          final bTime =
              b.lastMessageAt ?? DateTime.fromMillisecondsSinceEpoch(0);
          return bTime.compareTo(aTime);
        });
      return chats;
    });
  }

  /// Quantidade de conversas com mensagem não lida (para o selo
  /// no ícone de conversas da Home).
  Stream<int> unreadCountStream(String uid) {
    return myChatsStream(uid)
        .map((chats) => chats.where((chat) => chat.unread).length);
  }

  /// Uma conversa específica, em tempo real (cabeçalho da tela de chat).
  Stream<ChatSummary?> chatStream(String chatId, String uid) {
    final effectiveUid = _effectiveUid(uid);
    return _firestore
        .collection(_collectionName)
        .doc(chatId)
        .snapshots()
        .map((doc) {
      final data = doc.data();
      if (data == null) return null;
      return ChatSummary.fromMap(doc.id, data, effectiveUid);
    });
  }

  /// Mensagens da conversa, da mais antiga para a mais nova
  /// (últimas 100). Mensagens recém-enviadas ainda sem o horário do
  /// servidor aparecem no fim, com o horário do aparelho.
  Stream<List<ChatMessage>> messagesStream(String chatId) {
    return _firestore
        .collection(_collectionName)
        .doc(chatId)
        .collection(_messagesName)
        .orderBy('createdAt', descending: true)
        .limit(100)
        .snapshots()
        .map((snapshot) {
      final now = DateTime.now();
      final messages = snapshot.docs
          .map((doc) => ChatMessage.fromMap(doc.id, doc.data()))
          .toList()
        ..sort(
          (a, b) => (a.createdAt ?? now).compareTo(b.createdAt ?? now),
        );
      return messages;
    });
  }

  /// Envia uma mensagem e atualiza o resumo da conversa.
  Future<void> sendMessage(String chatId, String text) async {
    final me = _auth.currentUser;
    if (me == null) {
      throw const ChatException(
        'Entre na sua conta para enviar mensagens.',
      );
    }
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final limited =
        trimmed.length > 1000 ? trimmed.substring(0, 1000) : trimmed;

    try {
      final chatRef = _firestore.collection(_collectionName).doc(chatId);
      final messageRef = chatRef.collection(_messagesName).doc();
      final batch = _firestore.batch();
      batch.set(messageRef, {
        'senderId': me.uid,
        'senderName': _myDisplayName,
        'text': limited,
        'createdAt': FieldValue.serverTimestamp(),
      });
      batch.update(chatRef, {
        'lastMessage': limited,
        'lastMessageAt': FieldValue.serverTimestamp(),
        'lastSenderId': me.uid,
      });
      await batch.commit();
    } catch (e) {
      debugPrint('Erro ao enviar mensagem no Firestore: $e');
      throw const ChatException(
        'Não foi possível enviar a mensagem. Verifique sua conexão e tente de novo.',
      );
    }
  }

  /// Envia o local exato do item como mensagem de texto com link
  /// de mapa. Usado pelo AUTOR do item depois da aprovação da
  /// reivindicação: o mapa público mostra só a região aproximada,
  /// e o ponto exato é compartilhado aqui, na conversa privada.
  Future<void> sendExactLocation(
    String chatId,
    double latitude,
    double longitude,
  ) async {
    final lat = latitude.toStringAsFixed(6);
    final lng = longitude.toStringAsFixed(6);
    await sendMessage(
      chatId,
      '📍 Local exato combinado: https://www.google.com/maps?q=$lat,$lng',
    );
  }

  /// Marca a conversa como lida pelo usuário logado.
  /// Falhas aqui são silenciosas: não vale incomodar quem está lendo.
  Future<void> markRead(String chatId) async {
    final me = _auth.currentUser;
    if (me == null) return;
    try {
      await _firestore.collection(_collectionName).doc(chatId).update({
        'lastRead.${me.uid}': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      debugPrint('Erro ao marcar conversa como lida: $e');
    }
  }
}

/// Resumo de uma conversa para listas e cabeçalhos.
class ChatSummary {
  final String chatId;
  final String itemId;
  final String itemTitle;

  /// 'perdido' ou 'encontrado'
  final String itemType;

  final String otherUid;
  final String otherName;
  final String lastMessage;
  final DateTime? lastMessageAt;
  final String lastSenderId;

  /// Verdadeiro quando a última mensagem é da outra pessoa e ainda
  /// não foi lida por mim.
  final bool unread;

  const ChatSummary({
    required this.chatId,
    required this.itemId,
    required this.itemTitle,
    required this.itemType,
    required this.otherUid,
    required this.otherName,
    required this.lastMessage,
    required this.lastMessageAt,
    required this.lastSenderId,
    required this.unread,
  });

  factory ChatSummary.fromMap(
    String chatId,
    Map<String, dynamic> map,
    String myUid,
  ) {
    final participants = (map['participants'] as List<dynamic>? ?? [])
        .map((uid) => uid.toString())
        .toList();
    final otherUid = participants.firstWhere(
      (uid) => uid != myUid,
      orElse: () => '',
    );

    final namesRaw = map['participantNames'];
    final names = namesRaw is Map
        ? namesRaw.map((key, value) => MapEntry(key.toString(), value.toString()))
        : <String, String>{};

    final lastMessageAt = _toDateTime(map['lastMessageAt']);
    final lastSenderId = (map['lastSenderId'] as String?) ?? '';

    final lastReadRaw = map['lastRead'];
    DateTime? myLastRead;
    if (lastReadRaw is Map) {
      myLastRead = _toDateTime(lastReadRaw[myUid]);
    }

    final unread = lastSenderId.isNotEmpty &&
        lastSenderId != myUid &&
        lastMessageAt != null &&
        (myLastRead == null || lastMessageAt.isAfter(myLastRead));

    return ChatSummary(
      chatId: chatId,
      itemId: (map['itemId'] as String?) ?? '',
      itemTitle: (map['itemTitle'] as String?) ?? 'Item',
      itemType: (map['itemType'] as String?) ?? ItemModel.typeEncontrado,
      otherUid: otherUid,
      otherName: names[otherUid] ?? 'Usuário',
      lastMessage: (map['lastMessage'] as String?) ?? '',
      lastMessageAt: lastMessageAt,
      lastSenderId: lastSenderId,
      unread: unread,
    );
  }

  static DateTime? _toDateTime(dynamic value) {
    if (value is Timestamp) return value.toDate();
    if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
    if (value is String) return DateTime.tryParse(value);
    return null;
  }
}

/// Uma mensagem dentro de uma conversa.
class ChatMessage {
  final String id;
  final String senderId;
  final String senderName;
  final String text;

  /// Nulo por um instante, enquanto o servidor confirma o horário
  /// de uma mensagem recém-enviada.
  final DateTime? createdAt;

  const ChatMessage({
    required this.id,
    required this.senderId,
    required this.senderName,
    required this.text,
    required this.createdAt,
  });

  factory ChatMessage.fromMap(String id, Map<String, dynamic> map) {
    return ChatMessage(
      id: id,
      senderId: (map['senderId'] as String?) ?? '',
      senderName: (map['senderName'] as String?) ?? 'Usuário',
      text: (map['text'] as String?) ?? '',
      createdAt: ChatSummary._toDateTime(map['createdAt']),
    );
  }
}

/// Erro de chat com mensagem pronta para mostrar ao usuário.
class ChatException implements Exception {
  final String message;
  const ChatException(this.message);

  @override
  String toString() => message;
}
