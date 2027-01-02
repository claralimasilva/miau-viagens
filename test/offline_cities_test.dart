import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:miau_viagens/offline_cities.dart';
import 'package:miau_viagens/places.dart';

Uint8List fixture(List<String> rows) =>
    Uint8List.fromList(gzip.encode(utf8.encode(rows.join('\n'))));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'offline search reads the packaged shard through the real app entry point',
    () async {
      final results = await const OfflineCityIndex().search(
        'Fortaleza, Brasil',
      );
      expect(results, isNotEmpty);
      expect(results.first.name, 'Fortaleza');
      expect(results.first.source, 'geonames');
      expect(validGeoNamesId(results.first.externalId), isTrue);
    },
  );

  test(
    'offline city ranking, region ambiguity and explicit GeoNames provenance',
    () {
      final bytes = fixture([
        '1\tSão Paulo\tSao Paulo\t-23.55\t-46.63\tBR\tBrazil\tSão Paulo\t12000000',
        '2\tSão Paulo\tSao Paulo\t-19.9\t-44\tBR\tBrazil\tMinas Gerais\t12000',
        '3\tSao Paulo do Norte\tSao Paulo do Norte\t-19\t-44\tBR\tBrazil\tMinas Gerais\t2000',
        '4\tCorrupt\tCorrupt\t91\t0\tBR\tBrazil\t\t1',
      ]);
      final result = searchCityShard((bytes, 'Sao Paulo'));
      expect(result.map((r) => r['externalId']), ['1', '2', '3']);
      final region = searchCityShard((bytes, 'São Paulo, Minas Gerais'));
      expect(region.map((r) => r['externalId']), ['2', '3']);
      final match = PlaceMatch.fromJson(result.first);
      expect(match.source, 'geonames');
      expect(match.valid, isTrue);
      final place = SavedPlace(
        id: 'a' * 32,
        name: match.name,
        kind: PlaceKind.destination,
        address: match.address,
        point: match.point,
        source: match.source,
        externalId: match.externalId,
      );
      expect(place.validate(), isNull);
      expect(
        SavedPlace.fromJson(place.toJson()).withFavorite(true).externalId,
        '1',
      );
      expect(searchCityShard((bytes, 'Corrupt')), isEmpty);
    },
  );
  test(
    'real bundled shard finds Fortaleza and Tallinn without native geocoder',
    () async {
      final fort = await File('assets/places/cities_f.tsv.gz').readAsBytes();
      final tallinn = await File('assets/places/cities_t.tsv.gz').readAsBytes();
      final a = searchCityShard((fort, 'Fortaleza, Brasil'));
      final b = searchCityShard((tallinn, 'Tallinn, Estônia'));
      expect(a, isNotEmpty);
      expect(b, isNotEmpty);
      final place = PlaceMatch.fromJson(a.first);
      expect(place.name, 'Fortaleza');
      expect(place.address, contains('Brasil'));
      expect(place.point.latitude, closeTo(-3.73, 0.3));
      expect(PlaceMatch.fromJson(b.first).point.latitude, closeTo(59.44, 0.3));
    },
  );
}
