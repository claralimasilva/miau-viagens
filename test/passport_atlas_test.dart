import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_viagens/passport.dart';
import 'package:miau_viagens/passport_atlas.dart';
import 'package:miau_viagens/passport_territory_page.dart';
import 'package:miau_viagens/places.dart';

String asset(String name) => File('assets/passport/$name').readAsStringSync();
PassportVisit visit(
  String country, {
  String region = '',
  String city = 'Cidade',
  String day = '2026-01-01',
  Coordinates? point,
}) => PassportVisit(
  id: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  tripId: 1,
  day: day,
  country: country,
  city: city,
  region: region,
  point: point,
);

void main() {
  late PassportAtlas atlas;
  late Map<String, dynamic> index;
  setUpAll(() {
    index = jsonDecode(asset('index.json')) as Map<String, dynamic>;
    atlas = decodePassportAssetChunks([
      asset('index.json'),
      for (final filename in index['countries'] as List)
        asset(filename as String),
    ]);
  });

  test('real offline countries and exact aliases; ambiguous and unknown names unresolved', () {
    expect(atlas.countries.length, 242);
    expect(atlas.regions.length, 294);
    expect(atlas.resolveCountry('  Brásil  '), 'BRA');
    expect(atlas.resolveCountry('Brazil'), 'BRA');
    expect(atlas.resolveCountry('EUA'), 'USA');
    expect(atlas.resolveCountry('Portugal'), 'PRT');
    expect(atlas.resolveCountry('Congo'), isNull);
    expect(atlas.resolveCountry('Coreia'), isNull);
    expect(atlas.resolveCountry('Congo-Kinshasa'), 'COD');
    expect(atlas.resolveCountry('Brasil e Portugal'), isNull);
    expect(atlas.resolveCountry('País inventado'), isNull);
  });

  test('all Brazil states present; geometry separate and region aliases scoped to parent', () {
    final metadata = atlas.regionsOf('BRA');
    expect(metadata.length, 27);
    expect(metadata.every((r) => r.polygons.isEmpty), isTrue);
    expect(atlas.resolveRegion('BRA', 'ceára'), 'BRA-621');
    expect(atlas.resolveRegion('BRA', 'CE'), 'BRA-621');
    expect(atlas.resolveRegion('PRT', 'CE'), isNull);
    final files = (index['regionFiles'] as Map)['BRA'] as List;
    final regions = decodePassportRegionChunks([
      for (final name in files) asset(name as String),
    ]);
    expect(regions.length, 27);
    expect(
      regions.every((r) => r.country == 'BRA' && r.polygons.isNotEmpty),
      isTrue,
    );
    expect(regions.map((r) => r.id).toSet(), metadata.map((r) => r.id).toSet());
  });

  test('all state files match index and preserve nonempty closed polygons', () {
    for (final entry in (index['regionFiles'] as Map).entries) {
      final id = entry.key as String;
      final decoded = decodePassportRegionChunks([
        for (final name in entry.value as List) asset(name as String),
      ]);
      expect(
        decoded.map((r) => r.id).toSet(),
        atlas.regionsOf(id).map((r) => r.id).toSet(),
      );
      expect(
        decoded.every((r) => r.country == id && r.polygons.isNotEmpty),
        isTrue,
      );
      expect(decoded, hasLength(atlas.regionsOf(id).length));
    }
  });

  test('only explicit confirmed stamps color territories; no fabricated points or coordinate inference', () {
    final stats = PassportStats([
      visit('Brasil', region: 'Ceará', city: 'Fortaleza'),
      visit('BRA', region: 'CE', city: 'Exemplo'),
      visit(
        'Congo',
        region: 'Sem certeza',
        city: 'Outra',
        point: const Coordinates(-3.7, -38.5),
      ),
      visit('Portugal', region: 'Lisboa', city: 'Lisboa'),
      visit('Estônia', day: '2027-05-01'),
    ], year: 2026);
    final territories = PassportTerritories(atlas, stats.visits);
    expect(territories.countries, {'BRA', 'PRT'});
    expect(territories.regions, {'BRA-621'});
    expect(territories.pins, hasLength(1));
    expect(territories.pins.single.country, isNull);
    expect(territories.pins.single.point.latitude, -3.7);
    expect(territories.unmatchedCountries, contains('Congo'));
    expect(territories.unmatchedRegions, contains('Lisboa · Portugal'));
  });

  testWidgets('map opens without city coordinates at 320dp, 2x dark', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: PassportTerritoryPage(
          stats: PassportStats([
            visit('Brasil', region: 'Ceará', city: 'Fortaleza'),
            visit('Congo', city: 'Outra'),
          ]),
          loadAtlas: () async => atlas,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final selector = find.byType(DropdownButton<String?>);
    await tester.scrollUntilVisible(selector, 100);
    expect(find.text('Mapa mundial'), findsWidgets);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('passport-territory-map')),
      120,
    );
    final paint = tester.widget<CustomPaint>(
      find.byKey(const ValueKey('passport-territory-map')),
    );
    final painter = paint.painter! as PassportTerritoryPainter;
    expect(painter.territories.countries, {'BRA'});
    expect(painter.territories.regions, {'BRA-621'});
    expect(painter.pins, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
