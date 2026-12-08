import 'dart:math' as math;

import '../models/item_model.dart';

/// Um possível encontro entre um item meu e um item de outra pessoa.
///
/// [mine] é o meu registro (perdido ou encontrado) e [other] é o
/// registro de outro autor, do tipo oposto, que parece combinar com
/// o meu. [score] mede a força da combinação (maior = mais provável)
/// e [distanceKm] é a distância entre os dois pontos do mapa
/// (-1 quando algum dos dois não tem coordenadas válidas).
class ItemMatch {
  final ItemModel mine;
  final ItemModel other;
  final double score;
  final double distanceKm;

  const ItemMatch({
    required this.mine,
    required this.other,
    required this.score,
    required this.distanceKm,
  });
}

/// Palavras comuns que não ajudam a identificar um item e por isso
/// são ignoradas na comparação de textos.
const Set<String> _stopwords = {
  // Palavras do próprio contexto de perder/achar.
  'perdi', 'achei', 'encontrei', 'perdido', 'encontrado', 'perdeu',
  'achou', 'encontrou', 'item', 'objeto', 'meu', 'minha', 'meus',
  'minhas',
  // Palavras de ligação e outras muito comuns no português.
  'uma', 'para', 'com', 'pela', 'pelo', 'pelas', 'pelos', 'como',
  'mais', 'muito', 'onde', 'quando', 'sobre', 'entre', 'depois',
  'antes', 'tambem', 'esta', 'este', 'esse', 'essa', 'isso', 'aquele',
  'aquela', 'estava', 'estou', 'tinha', 'foram', 'sendo', 'desde',
  'perto', 'aqui', 'ali', 'la', 'dia', 'hoje', 'ontem', 'agora',
};

/// Distância máxima (em km) para dois itens entrarem na lista de
/// matches quando ambos têm coordenadas válidas.
const double _maxDistanceKm = 5.0;

/// Remove acentos, baixa a caixa e troca qualquer caractere que não
/// seja letra ou número por espaço, para comparar textos de forma
/// tolerante ("Carteira PRETA!" e "carteira preta" viram o mesmo).
String _normalize(String text) {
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
  return result.replaceAll(RegExp(r'[^a-z0-9]+'), ' ');
}

/// Palavras significativas de um texto: 4+ letras e fora da lista de
/// palavras comuns.
Set<String> _meaningfulWords(String text) {
  return _normalize(text)
      .split(' ')
      .where((word) => word.length >= 4 && !_stopwords.contains(word))
      .toSet();
}

/// Verdadeiro quando as coordenadas parecem reais (não são o padrão
/// 0,0 de registros antigos nem valores fora do planeta).
bool _hasValidCoordinates(ItemModel item) {
  final lat = item.latitude;
  final lng = item.longitude;
  if (lat.isNaN || lng.isNaN) return false;
  if (lat == 0 && lng == 0) return false;
  return lat >= -90 && lat <= 90 && lng >= -180 && lng <= 180;
}

/// Distância em quilômetros entre dois pontos (fórmula de haversine).
double _distanceKmBetween(ItemModel a, ItemModel b) {
  const earthRadiusKm = 6371.0;
  double toRad(double degrees) => degrees * math.pi / 180.0;

  final dLat = toRad(b.latitude - a.latitude);
  final dLng = toRad(b.longitude - a.longitude);
  final lat1 = toRad(a.latitude);
  final lat2 = toRad(b.latitude);

  final h = math.pow(math.sin(dLat / 2), 2) +
      math.cos(lat1) * math.cos(lat2) * math.pow(math.sin(dLng / 2), 2);
  return 2 * earthRadiusKm * math.asin(math.min(1.0, math.sqrt(h)));
}

/// Formata a distância de um match para exibição:
/// "a 800 m", "a 2,3 km". Devolve '' quando a distância é
/// desconhecida ([distanceKm] < 0).
String formatMatchDistance(double distanceKm) {
  if (distanceKm < 0) return '';
  if (distanceKm < 1) {
    return 'a ${(distanceKm * 1000).round()} m';
  }
  if (distanceKm < 10) {
    final text = distanceKm.toStringAsFixed(1).replaceAll('.', ',');
    return 'a $text km';
  }
  return 'a ${distanceKm.round()} km';
}

/// Procura possíveis matches entre os meus itens abertos e os itens
/// abertos de outros autores, do tipo oposto (perdido ↔ encontrado).
///
/// Critérios para um par entrar na lista:
/// - mesma categoria;
/// - pelo menos uma palavra significativa em comum entre
///   título+descrição dos dois;
/// - distância de até 5 km, quando os dois têm coordenadas válidas
///   (sem coordenadas, o par é aceito e a distância fica -1).
///
/// A pontuação ([ItemMatch.score]) soma 1 por palavra em comum
/// (máx. 3), bônus de proximidade (≤1 km: +2; ≤3 km: +1) e +1 quando
/// os títulos compartilham uma palavra longa (6+ letras). O resultado
/// vem ordenado por pontuação (desc) e distância (asc), sem pares
/// duplicados.
List<ItemMatch> findMatches({
  required List<ItemModel> myItems,
  required List<ItemModel> allItems,
}) {
  final bestByPair = <String, ItemMatch>{};

  for (final mine in myItems) {
    if (!mine.isOpen) continue;
    final myWords = _meaningfulWords('${mine.title} ${mine.description}');
    final myTitleWords = _meaningfulWords(mine.title);
    if (myWords.isEmpty) continue;

    for (final other in allItems) {
      if (other.id == mine.id) continue;
      if (!other.isOpen) continue;
      if (other.authorId == mine.authorId) continue;
      // Tipos opostos: perdido combina com encontrado e vice-versa.
      if (other.type == mine.type) continue;
      if (other.category != mine.category) continue;

      final otherWords =
          _meaningfulWords('${other.title} ${other.description}');
      final common = myWords.intersection(otherWords);
      if (common.isEmpty) continue;

      final bothHaveCoords =
          _hasValidCoordinates(mine) && _hasValidCoordinates(other);
      final distanceKm =
          bothHaveCoords ? _distanceKmBetween(mine, other) : -1.0;
      if (bothHaveCoords && distanceKm > _maxDistanceKm) continue;

      var score = math.min(common.length, 3).toDouble();
      if (bothHaveCoords) {
        if (distanceKm <= 1) {
          score += 2;
        } else if (distanceKm <= 3) {
          score += 1;
        }
      }
      final otherTitleWords = _meaningfulWords(other.title);
      final hasLongTitleWord = myTitleWords
          .intersection(otherTitleWords)
          .any((word) => word.length >= 6);
      if (hasLongTitleWord) score += 1;

      final match = ItemMatch(
        mine: mine,
        other: other,
        score: score,
        distanceKm: distanceKm,
      );

      // Um par de itens entra uma única vez (chave sem ordem), mesmo
      // se aparecer invertido ou repetido nas listas.
      final pairKey = ([mine.id, other.id]..sort()).join('|');
      final existing = bestByPair[pairKey];
      if (existing == null || match.score > existing.score) {
        bestByPair[pairKey] = match;
      }
    }
  }

  final matches = bestByPair.values.toList()
    ..sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      if (byScore != 0) return byScore;
      // Distância desconhecida (-1) vai para o fim.
      final distA = a.distanceKm < 0 ? double.infinity : a.distanceKm;
      final distB = b.distanceKm < 0 ? double.infinity : b.distanceKm;
      return distA.compareTo(distB);
    });
  return matches;
}

/// Atalho para os matches de um único item meu (usado na tela de
/// detalhes do próprio registro).
List<ItemMatch> findMatchesForItem(
  ItemModel mine,
  List<ItemModel> allItems,
) {
  return findMatches(myItems: [mine], allItems: allItems);
}
