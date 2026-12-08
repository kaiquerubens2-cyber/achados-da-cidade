import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../models/item_model.dart';

/// Serviço dos registros (itens perdidos e encontrados).
///
/// Usa o Firestore em tempo real: qualquer registro novo, editado ou
/// excluído aparece no mapa de todo mundo sem precisar recarregar.
/// As fotos são guardadas em base64 no próprio documento do item
/// (comprimidas na captura), sem depender do Firebase Storage.
class ItemService extends ChangeNotifier {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  static const String _collectionName = 'items';

  /// Limite de tamanho da foto (em bytes) para caber no documento.
  /// O Firestore aceita até 1 MB por documento; 700 KB de foto viram
  /// cerca de 933 KB em base64, deixando espaço para os outros campos.
  static const int maxPhotoBytes = 700 * 1024;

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

  /// Lê a foto do aparelho e devolve o conteúdo em base64, pronto para
  /// salvar no documento do item. Lança [ItemException] se a foto passar
  /// do limite de tamanho ou se não puder ser lida.
  Future<String> encodePhoto(File file) async {
    final List<int> bytes;
    try {
      bytes = await file.readAsBytes();
    } catch (e) {
      debugPrint('Erro ao ler a foto do item: $e');
      throw const ItemException(
        'Não foi possível ler a foto escolhida. Tente outra foto.',
      );
    }
    if (bytes.length > maxPhotoBytes) {
      throw const ItemException(
        'A foto ficou grande demais para salvar. '
        'Tire outra foto ou escolha uma imagem menor.',
      );
    }
    return base64Encode(bytes);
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

  /// Exclui o registro. A foto vai junto, pois fica no próprio documento.
  Future<void> deleteItem(ItemModel item) async {
    try {
      await _firestore.collection(_collectionName).doc(item.id).delete();
    } catch (e) {
      debugPrint('Erro ao excluir item do Firestore: $e');
      throw const ItemException(
        'Não foi possível excluir o registro. Tente de novo.',
      );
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
