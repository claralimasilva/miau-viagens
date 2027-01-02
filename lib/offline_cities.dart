import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'places.dart';
import 'trips.dart';

// Bundled CC BY 4.0 GeoNames data, not a web service or a precise address
// database. Only the requested prefix shard is opened, and parsed off the UI.
const offlineCityCredit = 'GeoNames · CC BY 4.0';
const offlineCityLicense = 'https://creativecommons.org/licenses/by/4.0/';

const _countryPt = <String, String>{
  'BR': 'Brasil',
  'PT': 'Portugal',
  'EE': 'Estônia',
  'LV': 'Letônia',
  'LT': 'Lituânia',
  'US': 'Estados Unidos',
  'GB': 'Reino Unido',
  'DE': 'Alemanha',
  'FR': 'França',
  'ES': 'Espanha',
  'IT': 'Itália',
  'NL': 'Países Baixos',
  'BE': 'Bélgica',
  'CH': 'Suíça',
  'AT': 'Áustria',
  'IS': 'Islândia',
  'IE': 'Irlanda',
  'NO': 'Noruega',
  'SE': 'Suécia',
  'DK': 'Dinamarca',
  'FI': 'Finlândia',
  'JP': 'Japão',
  'CN': 'China',
  'KR': 'Coreia do Sul',
  'AR': 'Argentina',
  'CL': 'Chile',
  'UY': 'Uruguai',
  'PY': 'Paraguai',
  'PE': 'Peru',
  'CO': 'Colômbia',
  'MX': 'México',
  'CA': 'Canadá',
  'AU': 'Austrália',
  'NZ': 'Nova Zelândia',
  'PL': 'Polônia',
  'CZ': 'Tchéquia',
  'GR': 'Grécia',
  'TR': 'Turquia',
  'RU': 'Rússia',
  'UA': 'Ucrânia',
  'IN': 'Índia',
  'ZA': 'África do Sul',
  'EG': 'Egito',
  'TH': 'Tailândia',
};

String _key(String input) {
  var result = normalizedSearch(input).replaceAll(RegExp(r'\s+'), ' ');
  const groups = {
    'a': 'āăąåǎǻ',
    'c': 'ćĉċč',
    'd': 'ďđ',
    'e': 'ēĕėęěë',
    'g': 'ĝğġģ',
    'h': 'ĥħ',
    'i': 'īĭįïîǐı',
    'j': 'ĵ',
    'k': 'ķ',
    'l': 'ĺļľł',
    'n': 'ńņňñ',
    'o': 'ōŏőöøǒ',
    'r': 'ŕŗř',
    's': 'śŝşšș',
    't': 'ţťțŧ',
    'u': 'ūŭůűųûǔ',
    'w': 'ŵ',
    'y': 'ýÿŷ',
    'z': 'źżž',
  };
  for (final e in groups.entries) {
    for (final char in e.value.split('')) {
      result = result.replaceAll(char, e.key);
    }
  }
  return result;
}

class OfflineCityIndex {
  const OfflineCityIndex();
  Future<List<PlaceMatch>> search(String raw) async {
    final query = raw.trim();
    final name = query.split(',').first.trim();
    if (name.length < 2 || query.length > 200) {
      throw ArgumentError('Digite o nome de uma cidade.');
    }
    final normalized = _key(name);
    final first = normalized[0];
    final prefix = RegExp(r'^[a-z]$').hasMatch(first) ? first : '_';
    final bytes = await rootBundle.load('assets/places/cities_$prefix.tsv.gz');
    if (bytes.lengthInBytes > 512 * 1024) {
      throw const FormatException('Catálogo offline inválido.');
    }
    final rows = await compute(searchCityShard, (
      Uint8List.sublistView(bytes),
      query,
    ));
    return rows.map(PlaceMatch.fromJson).where((m) => m.valid).toList();
  }
}

// Kept pure for deterministic unit tests. The signed bundled asset is bounded;
// the network is never queried by this code and search text is not persisted.
List<Map<String, dynamic>> searchCityShard((Uint8List, String) request) {
  final raw = request.$2.trim();
  final parts = raw.split(',');
  final name = _key(parts.first);
  final region = parts.length > 1 ? _key(parts.skip(1).join(' ')) : '';
  if (name.length < 2 || raw.length > 200) return [];
  if (request.$1.length > 512 * 1024) {
    throw const FormatException('Catálogo offline inválido.');
  }
  final data = gzip.decode(request.$1);
  if (data.length > 4 * 1024 * 1024) {
    throw const FormatException('Catálogo offline inválido.');
  }
  final rows =
      <({int rank, int population, String id, Map<String, dynamic> match})>[];
  final ids = <String>{};
  for (final line in const LineSplitter().convert(utf8.decode(data))) {
    final f = line.split('\t');
    if (f.length != 9 || !validGeoNamesId(f[0])) continue;
    final native = _key(f[1]), ascii = _key(f[2]);
    if (!native.startsWith(name) && !ascii.startsWith(name)) continue;
    final country = _countryPt[f[5]] ?? f[6];
    final locationText = _key('${f[7]} $country ${f[6]} ${f[5]}');
    if (region.isNotEmpty &&
        !region.split(RegExp(r'\s+')).every(locationText.contains)) {
      continue;
    }
    final point = Coordinates.parse(f[3], f[4]);
    if (point == null || !point.mapSupported || !ids.add(f[0])) continue;
    final address = [
      if (f[7].isNotEmpty) f[7],
      country,
      '(${f[5]})',
    ].join(', ');
    final match = PlaceMatch(
      f[1],
      address,
      point,
      source: 'geonames',
      externalId: f[0],
    );
    if (!match.valid) continue;
    rows.add((
      rank: (native == name || ascii == name) ? 0 : 1,
      population: int.tryParse(f[8]) ?? 0,
      id: f[0],
      match: match.toJson(),
    ));
  }
  rows.sort((a, b) {
    final rank = a.rank.compareTo(b.rank);
    if (rank != 0) return rank;
    final population = b.population.compareTo(a.population);
    if (population != 0) return population;
    return a.id.compareTo(b.id);
  });
  return rows.take(8).map((r) => r.match).toList();
}
