import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miau_viagens/finance.dart';
import 'package:miau_viagens/itinerary.dart';
import 'package:miau_viagens/packing.dart';
import 'package:miau_viagens/packing_drafts.dart';
import 'package:miau_viagens/place_bridge.dart';
import 'package:miau_viagens/places.dart';
import 'package:miau_viagens/preferences.dart';
import 'package:miau_viagens/reservations.dart';
import 'package:miau_viagens/trips.dart';

class LegacyV7Database extends LocalDatabase {
  LegacyV7Database(super.executor, {super.coverDirectory});

  @override
  int get schemaVersion => 7;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {
      await customStatement('''
        CREATE TABLE preferences (
          id INTEGER PRIMARY KEY CHECK (id = 1),
          welcomed INTEGER NOT NULL CHECK (welcomed IN (0, 1)),
          appearance TEXT NOT NULL,
          palette TEXT NOT NULL,
          tab INTEGER NOT NULL CHECK (tab BETWEEN 0 AND 4)
        )
      ''');
      await customStatement('''
    CREATE TABLE trips (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      title TEXT NOT NULL,
      destination TEXT NOT NULL,
      country TEXT NOT NULL,
      kind TEXT NOT NULL CHECK (kind IN ('national', 'international')),
      status TEXT NOT NULL CHECK (status IN (
        'wished', 'planning', 'confirmed', 'underway', 'completed', 'cancelled'
      )),
      start_date TEXT,
      end_date TEXT,
      companions TEXT NOT NULL,
      cover_style TEXT NOT NULL,
      cover_digest TEXT CHECK (cover_digest IS NULL OR length(cover_digest) = 64),
      CHECK ((start_date IS NULL AND end_date IS NULL) OR
        (start_date IS NOT NULL AND end_date IS NOT NULL AND start_date <= end_date))
    )
  ''');
      await customStatement('''
    CREATE TABLE trip_drafts (
      draft_key TEXT PRIMARY KEY,
      fields TEXT NOT NULL,
      cover_digest TEXT CHECK (cover_digest IS NULL OR length(cover_digest)=64)
    )
  ''');
      await customStatement('''
      CREATE TABLE itinerary_activities (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        trip_id INTEGER NOT NULL,
        day TEXT NOT NULL,
        title TEXT NOT NULL,
        kind TEXT NOT NULL CHECK (kind IN (
          'attraction','restaurant','transport','freeTime','other'
        )),
        minute INTEGER CHECK (minute IS NULL OR minute BETWEEN 0 AND 1439),
        duration INTEGER CHECK (duration IS NULL OR duration BETWEEN 1 AND 1440),
        place TEXT NOT NULL,
        notes TEXT NOT NULL,
        zone TEXT NOT NULL,
        position INTEGER NOT NULL CHECK (position >= 0)
      )
    ''');
      await customStatement('''
      CREATE TABLE finance_entries (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        trip_id INTEGER NOT NULL,
        kind TEXT NOT NULL CHECK (kind IN ('expense','budget','savings','transfer')),
        currency TEXT NOT NULL CHECK (length(currency)=3),
        category TEXT NOT NULL,
        payload TEXT NOT NULL,
        import_key TEXT
      )
    ''');
      await customStatement('''
      CREATE TABLE finance_aux (
        trip_id INTEGER NOT NULL,
        key TEXT NOT NULL,
        payload TEXT NOT NULL,
        PRIMARY KEY (trip_id,key)
      )
    ''');
      await customStatement('''
      CREATE TABLE vault_records (
        trip_id INTEGER NOT NULL,
        id TEXT NOT NULL,
        envelope BLOB NOT NULL CHECK (length(envelope) BETWEEN 30 AND 32797),
        PRIMARY KEY (trip_id,id)
      )
    ''');
      await customStatement('''
      CREATE TABLE vault_attachments (
        trip_id INTEGER NOT NULL,
        record_id TEXT NOT NULL,
        id TEXT NOT NULL,
        envelope BLOB NOT NULL CHECK (length(envelope) BETWEEN 31 AND 8388637),
        PRIMARY KEY (trip_id,record_id,id)
      )
    ''');
      await customStatement('''
      CREATE TABLE packing_items (
        trip_id INTEGER NOT NULL,
        id TEXT NOT NULL,
        name_key TEXT NOT NULL,
        payload TEXT NOT NULL,
        PRIMARY KEY (trip_id,id),
        UNIQUE (trip_id,name_key)
      )
    ''');
      await customStatement('''
      CREATE TABLE packing_allowances (
        trip_id INTEGER NOT NULL,
        traveler TEXT NOT NULL,
        bag TEXT NOT NULL,
        limit_grams INTEGER,
        empty_grams INTEGER NOT NULL,
        PRIMARY KEY (trip_id,traveler,bag)
      )
    ''');
      await customStatement('''
      CREATE TABLE packing_templates (
        id TEXT PRIMARY KEY,
        name_key TEXT NOT NULL UNIQUE,
        payload TEXT NOT NULL
      )
    ''');
      await customStatement('''
    CREATE TABLE packing_volumes (
      trip_id INTEGER NOT NULL,
      id TEXT NOT NULL,
      traveler TEXT NOT NULL,
      bag TEXT NOT NULL,
      name TEXT NOT NULL,
      limit_grams INTEGER,
      empty_grams INTEGER NOT NULL,
      PRIMARY KEY (trip_id,id)
    )
  ''');
      await customStatement(
        'CREATE INDEX itinerary_trip_day ON itinerary_activities(trip_id,day,position,id)',
      );
      await customStatement(
        'CREATE INDEX finance_trip ON finance_entries(trip_id,currency,id)',
      );
      await customStatement(
        'CREATE UNIQUE INDEX finance_import ON finance_entries(trip_id,import_key) WHERE import_key IS NOT NULL',
      );
      await customStatement(
        "CREATE UNIQUE INDEX finance_budget ON finance_entries(trip_id,currency,category) WHERE kind='budget'",
      );
    },
  );
}

class TestPlacesBridge implements PlaceBridge {
  int calls = 0;
  bool offline = false;

  @override
  Future<List<PlaceMatch>> search(String query) async {
    calls++;
    if (offline) throw StateError('offline');
    return const [
      PlaceMatch('Museu', 'Lisboa, Portugal', Coordinates(38.7, -9.1)),
    ];
  }

  @override
  Future<void> openMap(List<MapPin> pins, {required bool dark}) async {}

  @override
  Future<void> openExternal(Uri uri) async {}
}

const trip = Trip(
  title: 'Viagem',
  destination: 'Lisboa',
  country: 'Portugal',
  kind: TripKind.international,
  status: TripStatus.planning,
);

SavedPlace place({
  String name = 'Café',
  Coordinates? point = const Coordinates(38.7, -9.1),
}) => SavedPlace(
  id: placeId(),
  name: name,
  kind: PlaceKind.food,
  point: point,
  address: 'Lisboa, Portugal',
);

void main() {
  test('validação, distância esférica, antimeridiano e URI segura', () {
    expect(Coordinates.parse('38,7', '-9,1')?.latitude, 38.7);
    expect(Coordinates.parse('NaN', '0'), isNull);
    expect(Coordinates.parse('91', '0'), isNull);
    expect(const Coordinates(90, 0).mapSupported, isFalse);
    expect(
      distanceKm(const Coordinates(0, 0), const Coordinates(0, 1)),
      closeTo(111.195, 0.01),
    );
    expect(
      distanceKm(const Coordinates(0, 179), const Coordinates(0, -179)),
      closeTo(222.39, 0.02),
    );
    expect(distanceKm(const Coordinates(1, 1), const Coordinates(1, 1)), 0);
    final cafe = place();
    expect(cafe.validate(), isNull);
    expect(filterPlaces([cafe], 'cafe').single.id, cafe.id);
    final uri = directionsUri(cafe);
    expect(uri.host, 'www.google.com');
    expect(uri.path, '/maps/dir/');
    expect(uri.queryParameters['destination'], '38.700000, -9.100000');
    final plain = place(name: 'Café & chá', point: null);
    expect(
      directionsUri(plain).queryParameters['destination'],
      'Lisboa, Portugal',
    );
    expect(externalSearchUri('A & B').queryParameters['query'], 'A & B');
  });

  test(
    'lugares e vínculos independentes, exclusão preserva atividade e wishlist',
    () async {
      final db = LocalDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final first = (await db.saveTrip(trip)).id!;
      final second = (await db.saveTrip(trip)).id!;
      final a = await db.saveActivity(
        ItineraryActivity(
          tripId: first,
          day: '2027-07-01',
          title: 'Museu',
          kind: ActivityKind.attraction,
        ),
      );
      final p = place();
      await db.savePlace(p, editing: false);
      await db.savePlace(p.withFavorite(true), editing: true);
      expect((await db.listPlaces()).single.favorite, isTrue);
      await db.linkTripPlace(first, p.id, true);
      await db.linkTripPlace(first, p.id, true);
      expect(await db.listTripPlaces(first), [p.id]);
      expect(await db.listTripPlaces(second), isEmpty);
      await db.linkActivityPin(first, a.id!, p.id);
      expect((await db.listActivityPins(first)).single.placeId, p.id);
      await expectLater(
        db.linkActivityPin(second, a.id!, p.id),
        throwsStateError,
      );
      await db.deletePlace(p.id);
      expect(await db.listActivityPins(first), isEmpty);
      expect(await db.listTripPlaces(first), isEmpty);
      expect((await db.listActivities(first)).single.id, a.id);
      final next = place(name: 'Outro');
      await db.savePlace(next, editing: false);
      await db.linkTripPlace(first, next.id, true);
      await db.linkActivityPin(first, a.id!, next.id);
      await db.deleteActivity(first, a.id!);
      expect(await db.listActivityPins(first), isEmpty);
      await db.deleteTrip(first);
      expect(await db.listTripPlaces(first), isEmpty);
      expect((await db.listPlaces()).single.id, next.id);
    },
  );

  test(
    'cache por consulta, validade, offline e limite de 100 buscas',
    () async {
      final db = LocalDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final bridge = TestPlacesBridge();
      final repository = PlaceSearchRepository(db, bridge);
      final now = DateTime.utc(2027, 1, 1);
      final first = await repository.search(' Lisboa ', now: now);
      expect(first.cached, isFalse);
      expect(first.matches.single.name, 'Museu');
      final second = await repository.search('lisboa', now: now);
      expect(second.cached, isTrue);
      expect(bridge.calls, 1);
      bridge.offline = true;
      final stale = await repository.search(
        'lisboa',
        now: now.add(const Duration(days: 8)),
      );
      expect(stale.stale, isTrue);
      expect(stale.matches.single.name, 'Museu');
      for (var i = 0; i < 101; i++) {
        await db.savePlaceSearch(
          'query-$i',
          PlaceSearchCache(now.add(Duration(minutes: i)), const []),
        );
      }
      expect(await db.loadPlaceSearch('query-0'), isNull);
      expect(await db.loadPlaceSearch('query-100'), isNotNull);
      await db.clearPlaceSearch();
      expect(await db.loadPlaceSearch('query-100'), isNull);
    },
  );

  test(
    'migração v7 preserva cofre, mala individual, rascunho e orçamento',
    () async {
      final dir = await Directory.systemTemp.createTemp('places-v7');
      final file = File('${dir.path}/db.sqlite');
      final covers = Directory('${dir.path}/covers');
      final legacy = LegacyV7Database(
        NativeDatabase(file),
        coverDirectory: covers,
      );
      final id = (await legacy.saveTrip(trip)).id!;
      await legacy.save(
        const Preferences(welcomed: true, appearance: Appearance.night),
      );
      final bagId = packingId();
      await legacy.saveAllowance(
        id,
        BagAllowance(
          traveler: packingSelf,
          bag: BagKind.checked,
          id: bagId,
          name: 'Mala azul',
          limitGrams: 23000,
        ),
      );
      final item = PackingItem(
        id: packingId(),
        name: 'Camisa',
        traveler: packingSelf,
        category: PackingCategory.clothing,
        bag: BagKind.checked,
        bagId: bagId,
      );
      await legacy.savePacking(id, item, editing: false);
      final draftKey = packingTripDraftKey(id, 'item/new');
      await legacy.savePackingDraft(draftKey, {'name': 'Rascunho'});
      await legacy.saveFinance(
        FinanceEntry(
          tripId: id,
          kind: FinanceKind.budget,
          currency: 'BRL',
          title: 'Limite',
          amount: 10000,
        ),
      );
      final bytes = Uint8List(60)..fillRange(0, 60, 137);
      bytes[0] = 1;
      final envelope = VaultEnvelope(vaultId(), bytes);
      await legacy.saveReservation(id, envelope, editing: false);
      await legacy.close();
      var db = LocalDatabase(NativeDatabase(file), coverDirectory: covers);
      try {
        expect((await db.load()).appearance, Appearance.night);
        expect((await db.listPacking(id)).single.bagId, bagId);
        expect((await db.listAllowances(id)).single.name, 'Mala azul');
        expect((await db.loadPackingDraft(draftKey))?['name'], 'Rascunho');
        expect((await db.listFinance(id)).single.amount, 10000);
        expect((await db.listReservations(id)).single.bytes, bytes);
        final p = place();
        await db.savePlace(p, editing: false);
        await db.linkTripPlace(id, p.id, true);
        await db.close();
        db = LocalDatabase(NativeDatabase(file), coverDirectory: covers);
        expect((await db.listPlaces()).single.id, p.id);
        expect(await db.listTripPlaces(id), [p.id]);
        expect((await db.listPacking(id)).single.id, item.id);
      } finally {
        await db.close();
        await dir.delete(recursive: true);
      }
    },
  );
}
