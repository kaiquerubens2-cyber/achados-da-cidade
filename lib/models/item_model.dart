import 'package:cloud_firestore/cloud_firestore.dart';

/// Modelo público de um registro do Achados da Cidade.
///
/// Um registro pode ser um item PERDIDO (alguém procura) ou ENCONTRADO
/// (alguém achou e quer devolver). O status indica se ele ainda está
/// ABERTO (aguardando o dono) ou se já foi DEVOLVIDO.
///
/// SEGURANÇA (correção A1): este modelo contém SOMENTE os campos
/// públicos do documento `items/{id}`. O detalhe secreto, o telefone
/// e as coordenadas exatas vivem em [ItemPrivateData], gravados nos
/// documentos privados `items/{id}/private/proof` e
/// `items/{id}/private/contact`, que as regras do Firestore só
/// liberam para o autor (e, no caso do telefone, para quem tiver a
/// reivindicação aprovada). As coordenadas públicas são arredondadas
/// para a grade de 0,0025° (~250 m) — ver [roundToGrid].
class ItemModel {
  final String id;
  final String title;
  final String description;

  /// Latitude PÚBLICA, já arredondada para a grade de 0,0025°.
  final double latitude;

  /// Longitude PÚBLICA, já arredondada para a grade de 0,0025°.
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

  final DateTime createdAt;
  final String authorId;
  final String authorName;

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
    this.imageBase64,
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

  /// Categorias sensíveis: para itens ENCONTRADOS delas, o detalhe
  /// secreto é obrigatório no formulário (são os itens que mais
  /// atraem golpes de falsa posse).
  static const List<String> sensitiveCategories = [
    'Documentos',
    'Carteira/Bolsa',
    'Eletrônicos',
  ];

  bool get isLost => type == typePerdido;
  bool get isFound => type == typeEncontrado;
  bool get isReturned => status == statusDevolvido;
  bool get isOpen => status == statusAberto;

  /// Verdadeiro quando o registro oferece gratificação pela devolução.
  bool get hasReward => reward.trim().isNotEmpty;

  /// Arredonda uma coordenada para a grade pública de 0,0025°
  /// (cerca de 250 m). As regras do Firestore rejeitam coordenadas
  /// fora dessa grade, para o pin público nunca revelar o endereço
  /// exato de quem publicou.
  static double roundToGrid(double v) =>
      double.parse(((v / 0.0025).round() * 0.0025).toStringAsFixed(4));

  ItemModel copyWith({
    String? title,
    String? description,
    double? latitude,
    double? longitude,
    String? category,
    String? type,
    String? status,
    String? imageBase64,
    DateTime? createdAt,
    String? authorId,
    String? authorName,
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
      createdAt: createdAt ?? this.createdAt,
      authorId: authorId ?? this.authorId,
      authorName: authorName ?? this.authorName,
      neighborhood: neighborhood ?? this.neighborhood,
      reward: reward ?? this.reward,
    );
  }

  /// Mapa do documento PÚBLICO. Contém apenas os campos que as
  /// regras do Firestore aceitam em `items/{id}` — nenhum dado
  /// privado pode entrar aqui.
  ///
  /// Na criação, o serviço substitui `createdAt` por
  /// `FieldValue.serverTimestamp()` (as regras exigem o horário do
  /// servidor); o valor daqui serve para os demais usos do modelo.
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
      'createdAt': Timestamp.fromDate(createdAt),
      'authorId': authorId,
      'authorName': authorName,
      'neighborhood': neighborhood,
      'reward': reward,
    };
  }

  /// Cria um ItemModel a partir de um documento do Firestore.
  /// Campos ausentes recebem padrões sensatos.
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
      createdAt: _toDateTime(map['createdAt']),
      authorId: (map['authorId'] as String?) ?? '',
      authorName: (map['authorName'] as String?) ?? 'Usuário',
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

  /// Como [_toDateTime], mas devolve null quando o valor está
  /// ausente ou ainda aguarda a confirmação do servidor
  /// (serverTimestamp pendente). Usado por [ItemClaim].
  static DateTime? _toDateTimeOrNull(dynamic value) {
    if (value is Timestamp) return value.toDate();
    if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
    if (value is String) return DateTime.tryParse(value);
    return null;
  }
}

/// Dados PRIVADOS de um item, guardados fora do documento público:
///
/// - `items/{id}/private/proof`: [proofHint] e as coordenadas
///   exatas — só o autor do item pode ler;
/// - `items/{id}/private/contact`: [contactPhone] — o autor e quem
///   tiver a reivindicação aprovada podem ler.
class ItemPrivateData {
  /// Detalhe secreto que só o dono do item sabe (opcional).
  /// Nunca é exibido publicamente: quem reivindica o item escreve
  /// a sua resposta, e o autor confere aqui se combina.
  final String? proofHint;

  /// Coordenadas exatas do pin marcado no formulário. O mapa
  /// público mostra só a região (coordenadas arredondadas); o local
  /// exato só é compartilhado pelo autor, no chat, após a aprovação.
  final double? exactLatitude;
  final double? exactLongitude;

  /// WhatsApp de quem publicou (somente números, com DDD).
  final String contactPhone;

  const ItemPrivateData({
    this.proofHint,
    this.exactLatitude,
    this.exactLongitude,
    required this.contactPhone,
  });

  /// Mapa do documento `private/proof`.
  Map<String, dynamic> toProofMap() {
    return {
      'proofHint': proofHint,
      'exactLatitude': exactLatitude,
      'exactLongitude': exactLongitude,
    };
  }

  /// Mapa do documento `private/contact`.
  Map<String, dynamic> toContactMap() {
    return {
      'contactPhone': contactPhone,
    };
  }

  /// Monta os dados privados a partir dos dois documentos privados
  /// (qualquer um pode vir nulo, se não existir ou não for legível).
  factory ItemPrivateData.fromMaps({
    Map<String, dynamic>? proof,
    Map<String, dynamic>? contact,
  }) {
    return ItemPrivateData(
      proofHint: proof?['proofHint'] as String?,
      exactLatitude: proof == null
          ? null
          : (proof['exactLatitude'] as num?)?.toDouble(),
      exactLongitude: proof == null
          ? null
          : (proof['exactLongitude'] as num?)?.toDouble(),
      contactPhone: (contact?['contactPhone'] as String?) ?? '',
    );
  }
}

/// Uma reivindicação de posse (`items/{id}/claims/{claimerId}`).
///
/// Quem acha que o item é seu (ou que achou o item perdido) envia
/// uma [answer] descrevendo um detalhe que só o dono sabe. O autor
/// do item confere a resposta e aprova ou recusa. São no máximo 3
/// tentativas — o limite é imposto pelas regras do Firestore.
class ItemClaim {
  static const String statusPendente = 'pendente';
  static const String statusAprovada = 'aprovada';
  static const String statusRecusada = 'recusada';

  /// Uid de quem reivindica (também é o id do documento).
  final String claimerId;

  /// Nome de exibição de quem reivindica (nunca derivado do e-mail).
  final String claimerName;

  /// Resposta ao detalhe secreto, escrita por quem reivindica.
  final String answer;

  /// 'pendente', 'aprovada' ou 'recusada'.
  final String status;

  /// Quantas tentativas já foram feitas (1 a 3).
  final int attempts;

  final DateTime? createdAt;
  final DateTime? updatedAt;

  const ItemClaim({
    required this.claimerId,
    required this.claimerName,
    required this.answer,
    required this.status,
    required this.attempts,
    this.createdAt,
    this.updatedAt,
  });

  bool get isPending => status == statusPendente;
  bool get isApproved => status == statusAprovada;
  bool get isRefused => status == statusRecusada;

  /// Tentativas que ainda restam depois de uma recusa.
  int get attemptsLeft => 3 - attempts;

  factory ItemClaim.fromMap(String claimerId, Map<String, dynamic> map) {
    return ItemClaim(
      claimerId: (map['claimerId'] as String?) ?? claimerId,
      claimerName: (map['claimerName'] as String?) ?? 'Usuário',
      answer: (map['answer'] as String?) ?? '',
      status: (map['status'] as String?) ?? statusPendente,
      attempts: (map['attempts'] as num?)?.toInt() ?? 1,
      createdAt: ItemModel._toDateTimeOrNull(map['createdAt']),
      updatedAt: ItemModel._toDateTimeOrNull(map['updatedAt']),
    );
  }
}
