import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';

import '../models/item_model.dart';

/// Serviço dos registros (itens perdidos e encontrados).
///
/// Usa o Firestore em tempo real: qualquer registro novo, editado ou
/// excluído aparece no mapa de todo mundo sem precisar recarregar.
/// As fotos ficam no Firebase Storage e o Firestore guarda só a URL.
class ItemService extends ChangeNotifier {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseStorage _storage = FirebaseStorage.instance;

  static const String _collectionName = 'items';

  List<ItemModel> _items = [];
  bool _isLoading = true;
  String? _errorMessage;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _subscription;

  List<ItemModel> get items => _items;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;

  /// Começa a ouvir a coleção de itens em tempo real.
  void init() {
    _subscription = _firestore.collection(_collectionName).snapshots().listen(
      (snapshot) {
        _items = snapshot.docs
            .map((doc) => ItemModel.fromMap(doc.id, doc.data()))
            .toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        _isLoading = false;
        _errorMessage = null;
        notifyListeners();
      },
      onError: (Object e) {
        _isLoading = false;
        _errorMessage =
            'Não foi possível carregar os registros. Verifique sua conexão.';
        debugPrint('Erro ao ouvir itens do Firestore: $e');
        notifyListeners();
      },
    );
  }

  ItemModel? itemById(String id) {
    for (final item in _items) {
      if (item.id == id) return item;
    }
    return null;
  }

  List<ItemModel> itemsByAuthor(String authorId) {
    return _items.where((item) => item.authorId == authorId).toList();
  }

  /// Envia a foto para o Firebase Storage e devolve a URL pública.
  Future<String> uploadPhoto(String itemId, File file) async {
    final ref = _storage.ref('items/$itemId.jpg');
    final snapshot = await ref.putFile(file);
    return snapshot.ref.getDownloadURL();
  }

  /// Salva um novo registro preservando TODOS os campos do modelo.
  Future<void> addItem(ItemModel item) async {
    try {
      await _firestore
          .collection(_collectionName)
          .doc(item.id)
          .set(item.toMap());
      // A lista é atualizada automaticamente pelo listener em tempo real.
    } catch (e) {
      debugPrint('Erro ao adicionar item no Firestore: $e');
      throw const ItemException(
        'Não foi possível salvar o registro. Verifique sua conexão e tente de novo.',
      );
    }
  }

  /// Atualiza o status ('aberto' ou 'devolvido') de um registro.
  Future<void> updateStatus(String id, String status) async {
    try {
      await _firestore
          .collection(_collectionName)
          .doc(id)
          .update({'status': status});
    } catch (e) {
      debugPrint('Erro ao atualizar status do item: $e');
      throw const ItemException(
        'Não foi possível atualizar o registro. Tente de novo.',
      );
    }
  }

  /// Exclui o registro e, se houver, a foto dele no Storage.
  Future<void> deleteItem(ItemModel item) async {
    try {
      await _firestore.collection(_collectionName).doc(item.id).delete();
    } catch (e) {
      debugPrint('Erro ao excluir item do Firestore: $e');
      throw const ItemException(
        'Não foi possível excluir o registro. Tente de novo.',
      );
    }

    if (item.imageUrl != null) {
      try {
        await _storage.ref('items/${item.id}.jpg').delete();
      } catch (e) {
        // Se a foto já não existir, o registro continua excluído.
        debugPrint('Aviso: foto do item não foi removida do Storage: $e');
      }
    }
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }
}

/// Erro de itens com mensagem pronta para mostrar ao usuário.
class ItemException implements Exception {
  final String message;
  const ItemException(this.message);

  @override
  String toString() => message;
}
