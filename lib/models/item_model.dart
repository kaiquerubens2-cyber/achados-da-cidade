import 'package:cloud_firestore/cloud_firestore.dart';

/// Modelo de um registro do Achados da Cidade.
///
/// Um registro pode ser um item PERDIDO (alguém procura) ou ENCONTRADO
/// (alguém achou e quer devolver). O status indica se ele ainda está
/// ABERTO (aguardando o dono) ou se já foi DEVOLVIDO.
class ItemModel {
  final String id;
  final String title;
  final String description;
  final double latitude;
  final double longitude;
  final String category;

  /// 'perdido' ou 'encontrado'
  final String type;

  /// 'aberto' ou 'devolvido'
  final String status;

  /// Foto do item em base64, guardada no próprio documento do Firestore.
  /// A foto é comprimida na captura (máx. 1024px, qualidade 70) para
  /// caber no limite de 1 MB por documento.
  final String? imageBase64;

  /// URL pública da foto (legado da época do Firebase Storage).
  /// Mantida apenas para compatibilidade com registros antigos.
  final String? imageUrl;

  /// Caminho local antigo da foto (legado de versões anteriores).
  /// Mantido apenas para compatibilidade com registros antigos.
  final String? imagePath;

  final DateTime createdAt;
  final String authorId;
  final String authorName;

  /// WhatsApp de quem publicou (somente números, com DDD).
  final String contactPhone;

  /// Detalhe secreto que só o dono do item sabe (opcional).
  /// Não é exibido publicamente: serve para comprovar a posse
  /// antes de revelar o contato de quem publicou.
  final String? proofHint;

  /// Bairro ou ponto de referência (opcional).
  final String? neighborhood;

  /// Gratificação oferecida pela devolução (opcional).
  /// Texto livre, ex.: "R$ 50". Vazio = sem gratificação.
  final String reward;

  const ItemModel({
    required this.id,
    required this.title,
    required this.description,
    required this.latitude,
    required this.longitude,
    required this.category,
    required this.type,
    required this.status,
    required this.createdAt,
    required this.authorId,
    required this.authorName,
    required this.contactPhone,
    this.imageBase64,
    this.imageUrl,
    this.imagePath,
    this.proofHint,
    this.neighborhood,
    this.reward = '',
  });

  static const String typePerdido = 'perdido';
  static const String typeEncontrado = 'encontrado';
  static const String statusAberto = 'aberto';
  static const String statusDevolvido = 'devolvido';

  static const List<String> categories = [
    'Documentos',
    'Eletrônicos',
    'Chaves',
    'Carteira/Bolsa',
    'Animais',
    'Roupas',
    'Outros',
  ];

  bool get isLost => type == typePerdido;
  bool get isFound => type == typeEncontrado;
  bool get isReturned => status == statusDevolvido;
  bool get isOpen => status == statusAberto;

  /// Verdadeiro quando o registro oferece gratificação pela devolução.
  bool get hasReward => reward.trim().isNotEmpty;

  ItemModel copyWith({
    String? title,
    String? description,
    double? latitude,
    double? longitude,
    String? category,
    String? type,
    String? status,
    String? imageBase64,
    String? imageUrl,
    String? imagePath,
    DateTime? createdAt,
    String? authorId,
    String? authorName,
    String? contactPhone,
    String? proofHint,
    String? neighborhood,
    String? reward,
  }) {
    return ItemModel(
      id: id,
      title: title ?? this.title,
      description: description ?? this.description,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      category: category ?? this.category,
      type: type ?? this.type,
      status: status ?? this.status,
      imageBase64: imageBase64 ?? this.imageBase64,
      imageUrl: imageUrl ?? this.imageUrl,
      imagePath: imagePath ?? this.imagePath,
      createdAt: createdAt ?? this.createdAt,
      authorId: authorId ?? this.authorId,
      authorName: authorName ?? this.authorName,
      contactPhone: contactPhone ?? this.contactPhone,
      proofHint: proofHint ?? this.proofHint,
      neighborhood: neighborhood ?? this.neighborhood,
      reward: reward ?? this.reward,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'title': title,
      'description': description,
      'latitude': latitude,
      'longitude': longitude,
      'category': category,
      'type': type,
      'status': status,
      'imageBase64': imageBase64,
      'imageUrl': imageUrl,
      'imagePath': imagePath,
      'createdAt': Timestamp.fromDate(createdAt),
      'authorId': authorId,
      'authorName': authorName,
      'contactPhone': contactPhone,
      'proofHint': proofHint,
      'neighborhood': neighborhood,
      'reward': reward,
    };
  }

  /// Cria um ItemModel a partir de um documento do Firestore.
  /// Campos ausentes (registros antigos) recebem padrões sensatos.
  factory ItemModel.fromMap(String id, Map<String, dynamic> map) {
    return ItemModel(
      id: id,
      title: (map['title'] as String?) ?? 'Sem título',
      description: (map['description'] as String?) ?? '',
      latitude: _toDouble(map['latitude']),
      longitude: _toDouble(map['longitude']),
      category: (map['category'] as String?) ?? 'Outros',
      type: (map['type'] as String?) ?? typeEncontrado,
      status: (map['status'] as String?) ?? statusAberto,
      imageBase64: map['imageBase64'] as String?,
      imageUrl: map['imageUrl'] as String?,
      imagePath: map['imagePath'] as String?,
      createdAt: _toDateTime(map['createdAt']),
      authorId: (map['authorId'] as String?) ?? '',
      authorName: (map['authorName'] as String?) ?? 'Usuário',
      contactPhone: (map['contactPhone'] as String?) ?? '',
      proofHint: map['proofHint'] as String?,
      neighborhood: map['neighborhood'] as String?,
      reward: (map['reward'] as String?) ?? '',
    );
  }

  static double _toDouble(dynamic value) {
    if (value is double) return value;
    if (value is int) return value.toDouble();
    if (value is String) return double.tryParse(value) ?? 0.0;
    return 0.0;
  }

  static DateTime _toDateTime(dynamic value) {
    if (value is Timestamp) return value.toDate();
    if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
    if (value is String) {
      return DateTime.tryParse(value) ?? DateTime.fromMillisecondsSinceEpoch(0);
    }
    return DateTime.fromMillisecondsSinceEpoch(0);
  }
}
