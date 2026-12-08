import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../models/item_model.dart';
import 'analytics_service.dart';

/// Serviço dos registros (itens perdidos e encontrados).
///
/// Usa o Firestore em tempo real: qualquer registro novo, editado ou
/// excluído aparece no mapa de todo mundo sem precisar recarregar.
/// As fotos são guardadas em base64 no próprio documento do item
/// (comprimidas na captura), sem depender do Firebase Storage.
///
/// SEGURANÇA (correção A1): o documento público `items/{id}` contém
/// somente campos públicos, com as coordenadas arredondadas para a
/// grade de 0,0025°. O detalhe secreto, o telefone e as coordenadas
/// exatas ficam nos documentos privados `private/proof` e
/// `private/contact`, gravados no mesmo lote atômico da criação.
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

  DocumentReference<Map<String, dynamic>> _itemRef(String itemId) =>
      _firestore.collection(_collectionName).doc(itemId);

  DocumentReference<Map<String, dynamic>> _privateRef(
    String itemId,
    String docId,
  ) =>
      _itemRef(itemId).collection('private').doc(docId);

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

  /// Cria um novo registro de forma ATÔMICA: o documento público,
  /// `private/proof` e `private/contact` são gravados num único
  /// WriteBatch — ou todos entram, ou nenhum entra. Assim nunca
  /// existe anúncio público sem seus dados privados, nem documento
  /// privado órfão.
  ///
  /// As coordenadas públicas são arredondadas aqui (grade de
  /// 0,0025°), mesmo que o formulário já as envie arredondadas: é a
  /// última barreira antes das regras do Firestore, que rejeitam
  /// coordenadas exatas no documento público. O `createdAt` usa o
  /// horário do servidor, como as regras exigem.
  Future<void> createItem(ItemModel item, ItemPrivateData priv) async {
    try {
      final publicData = item.toMap()
        ..['latitude'] = ItemModel.roundToGrid(item.latitude)
        ..['longitude'] = ItemModel.roundToGrid(item.longitude)
        ..['createdAt'] = FieldValue.serverTimestamp();

      final batch = _firestore.batch();
      batch.set(_itemRef(item.id), publicData);
      batch.set(_privateRef(item.id, 'proof'), priv.toProofMap());
      batch.set(_privateRef(item.id, 'contact'), priv.toContactMap());
      await batch.commit();
      AnalyticsService.logItemPublished(
        type: item.type,
        category: item.category,
      );
      // A lista é atualizada automaticamente pelo listener em tempo real.
    } catch (e) {
      debugPrint('Erro ao criar item no Firestore: $e');
      throw const ItemException(
        'Não foi possível salvar o registro. Verifique sua conexão e tente de novo.',
      );
    }
  }

  /// Lê os dados privados de um item (detalhe secreto, coordenadas
  /// exatas e telefone). Só funciona para o AUTOR do item — as
  /// regras do Firestore negam a leitura para qualquer outra
  /// pessoa. Devolve null se os documentos não existirem ou a
  /// leitura for negada.
  Future<ItemPrivateData?> fetchPrivateData(String itemId) async {
    try {
      final proofSnap = await _privateRef(itemId, 'proof').get();
      final contactSnap = await _privateRef(itemId, 'contact').get();
      if (!proofSnap.exists && !contactSnap.exists) return null;
      return ItemPrivateData.fromMaps(
        proof: proofSnap.data(),
        contact: contactSnap.data(),
      );
    } catch (e) {
      debugPrint('Erro ao ler dados privados do item: $e');
      return null;
    }
  }

  /// Lê somente o telefone de contato de um item. Funciona para o
  /// autor e para quem tiver a reivindicação aprovada; para
  /// qualquer outra pessoa, as regras negam e o retorno é null.
  Future<String?> fetchContactPhone(String itemId) async {
    try {
      final snap = await _privateRef(itemId, 'contact').get();
      final phone = snap.data()?['contactPhone'] as String?;
      if (phone == null || phone.trim().isEmpty) return null;
      return phone;
    } catch (e) {
      debugPrint('Erro ao ler telefone de contato do item: $e');
      return null;
    }
  }

  /// Atualiza o status ('aberto' ou 'devolvido') de um registro.
  /// Grava somente o campo status — as regras validam o documento
  /// resultante, que já contém apenas campos públicos.
  Future<void> updateStatus(String id, String status) async {
    try {
      await _itemRef(id).update({'status': status});
      if (status == 'devolvido') AnalyticsService.logItemReturned();
    } catch (e) {
      debugPrint('Erro ao atualizar status do item: $e');
      throw const ItemException(
        'Não foi possível atualizar o registro. Tente de novo.',
      );
    }
  }

  /// Exclui o registro, os seus documentos privados e as
  /// reivindicações num único lote — nada fica órfão no banco.
  /// A foto vai junto, pois fica no próprio documento. As regras
  /// permitem ao autor excluir as claims do próprio item.
  Future<void> deleteItem(ItemModel item) async {
    try {
      final claims = await _itemRef(item.id).collection('claims').get();
      final batch = _firestore.batch();
      for (final claim in claims.docs) {
        batch.delete(claim.reference);
      }
      batch.delete(_privateRef(item.id, 'proof'));
      batch.delete(_privateRef(item.id, 'contact'));
      batch.delete(_itemRef(item.id));
      await batch.commit();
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
