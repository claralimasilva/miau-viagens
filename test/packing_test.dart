import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miau_viagens/finance.dart';
import 'package:miau_viagens/itinerary.dart';
import 'package:miau_viagens/packing.dart';
import 'package:miau_viagens/preferences.dart';
import 'package:miau_viagens/reservations.dart';
import 'package:miau_viagens/trips.dart';

class LegacyV5Database extends LocalDatabase {
  LegacyV5Database(super.executor, {super.coverDirectory});

  @override
  int get schemaVersion => 5;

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

const destination = Trip(
  title: 'Férias',
  destination: 'Lisboa',
  country: 'Portugal',
  kind: TripKind.international,
  status: TripStatus.planning,
  start: '2027-07-10',
  end: '2027-07-20',
  companions: ['Ana'],
);

PackingItem item({
  String name = 'Camiseta',
  String traveler = packingSelf,
  int quantity = 3,
  int packed = 1,
  int? grams = 150,
}) => PackingItem(
  id: packingId(),
  name: name,
  traveler: traveler,
  category: PackingCategory.clothing,
  bag: BagKind.carryOn,
  quantity: quantity,
  packed: packed,
  grams: grams,
);

void main() {
  test('quantidades, progresso real e peso parcial incluindo tara', () {
    final a = item();
    final b = item(name: 'Calça', quantity: 2, packed: 2, grams: null);
    final progress = PackingProgress([a, b]);
    expect(progress.total, 5);
    expect(progress.packed, 3);
    expect(progress.fraction, 0.6);
    expect(PackingProgress([]).fraction, isNull);
    final weight = BagWeight(
      [a, b],
      allowance: const BagAllowance(
        traveler: packingSelf,
        bag: BagKind.carryOn,
        emptyGrams: 500,
        limitGrams: 900,
      ),
    );
    expect(weight.planned, 950);
    expect(weight.packed, 650);
    expect(weight.unknown, 2);
    expect(weight.unknownPacked, 2);
    expect(weight.exceeds, isTrue);
    expect(weight.complete, isFalse);
    expect(item(packed: 4).validate(), isNotNull);
    expect(item(grams: 0).validate(), isNotNull);
  });

  test('sugestões por duração, clima, tipo e viajante; sem sobrescrever', () {
    expect(tripDays(destination), 11);
    final suggestions = packingSuggestions(
      destination,
      packingSelf,
      TripStyle.beach,
      PackingClimate.cold,
    );
    expect(
      suggestions.singleWhere((i) => i.name == 'Roupas íntimas').quantity,
      7,
    );
    expect(suggestions.any((i) => i.name == 'Roupa de banho'), isTrue);
    expect(suggestions.any((i) => i.name == 'Casaco'), isTrue);
    expect(suggestions.any((i) => i.name == 'Passaporte, se exigido'), isTrue);
    expect(
      suggestions.every(
        (i) => i.grams == null && i.packed == 0 && i.validate() == null,
      ),
      isTrue,
    );
    final original = item(
      name: '  CAMISÉTAS   OU BLUSAS ',
      quantity: 2,
      packed: 2,
    );
    final others = newPackingItems([original], suggestions);
    expect(others.any((i) => i.name == 'Camisetas ou blusas'), isFalse);
    final second = packingSuggestions(
      destination,
      'person:Ana',
      TripStyle.general,
      PackingClimate.unknown,
      daysOverride: 2,
    );
    expect(second.singleWhere((i) => i.name == 'Roupas íntimas').quantity, 2);
    expect(newPackingItems([original], second).length, second.length);
  });

  test(
    'CRUD, isolamento, deduplicação, modelos e exclusão de viagem',
    () async {
      final db = LocalDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final first = (await db.saveTrip(destination)).id!;
      final second = (await db.saveTrip(destination)).id!;
      final a = item();
      await db.savePacking(first, a, editing: false);
      await db.savePacking(first, a.copyWith(packed: 2), editing: true);
      expect(await db.importPacking(first, [item(name: 'CAMISÉTA')]), 0);
      expect((await db.listPacking(first)).single.packed, 2);
      final ana = item(traveler: 'person:Ana', packed: 0);
      expect(await db.importPacking(first, [ana]), 1);
      expect(await db.importPacking(first, [ana]), 0);
      expect(await db.listPacking(second), isEmpty);
      await expectLater(
        db.savePacking(second, a, editing: true),
        throwsStateError,
      );
      await db.saveAllowance(
        first,
        const BagAllowance(
          traveler: packingSelf,
          bag: BagKind.carryOn,
          limitGrams: 10000,
          emptyGrams: 2000,
        ),
      );
      expect((await db.listAllowances(first)).single.limitGrams, 10000);
      final template = PackingTemplate(packingId(), 'Praia', [item(packed: 0)]);
      expect(template.validate(), isNull);
      await db.savePackingTemplate(template, editing: false);
      final edited = PackingTemplate(template.id, 'Verão', template.items);
      await db.savePackingTemplate(edited, editing: true);
      expect((await db.listPackingTemplates()).single.name, 'Verão');
      await db.deletePacking(first, ana.id);
      expect((await db.listPacking(first)).length, 1);
      await db.deleteTrip(first);
      expect(await db.listPacking(first), isEmpty);
      expect(await db.listAllowances(first), isEmpty);
      expect((await db.listPackingTemplates()).single.id, template.id);
      await db.deletePackingTemplate(template.id);
      expect(await db.listPackingTemplates(), isEmpty);
    },
  );

  test(
    'duas malas do mesmo tipo têm tara, limite e itens independentes',
    () async {
      final db = LocalDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final trip = (await db.saveTrip(destination)).id!;
      final other = (await db.saveTrip(destination)).id!;
      final firstId = packingId(), secondId = packingId();
      final first = BagAllowance(
        id: firstId,
        name: 'Azul',
        traveler: packingSelf,
        bag: BagKind.checked,
        limitGrams: 23000,
        emptyGrams: 2000,
      );
      final second = BagAllowance(
        id: secondId,
        name: 'Rosa',
        traveler: packingSelf,
        bag: BagKind.checked,
        limitGrams: 10000,
        emptyGrams: 1000,
      );
      await db.saveAllowance(trip, first);
      await db.saveAllowance(trip, second);
      PackingItem shirts(
        String volume,
        int grams, {
        String traveler = packingSelf,
      }) => PackingItem(
        id: packingId(),
        name: 'Camiseta',
        traveler: traveler,
        category: PackingCategory.clothing,
        bag: BagKind.checked,
        bagId: volume,
        grams: grams,
        quantity: 2,
        packed: 1,
      );
      final a = shirts(firstId, 2000), b = shirts(secondId, 5000);
      await db.savePacking(trip, a, editing: false);
      await db.savePacking(trip, b, editing: false);
      final items = await db.listPacking(trip);
      expect(items.length, 2);
      expect((await db.listAllowances(trip)).length, 2);
      expect(
        BagWeight(items.where(first.matches), allowance: first).planned,
        6000,
      );
      expect(
        BagWeight(items.where(second.matches), allowance: second).planned,
        11000,
      );
      expect(
        BagWeight(items.where(second.matches), allowance: second).exceeds,
        isTrue,
      );
      expect(a.copyWith(packed: 2).bagId, firstId);
      expect(PackingItem.fromJson(a.toJson()).bagId, firstId);
      await expectLater(
        db.savePacking(other, a, editing: false),
        throwsStateError,
      );
      await expectLater(
        db.savePacking(
          trip,
          shirts(firstId, 100, traveler: 'person:Ana'),
          editing: false,
        ),
        throwsStateError,
      );
      await expectLater(db.deleteVolume(trip, firstId), throwsStateError);
      await db.deletePacking(trip, a.id);
      await db.deleteVolume(trip, firstId);
      expect((await db.listAllowances(trip)).single.id, secondId);
      expect((await db.listPacking(trip)).single.id, b.id);
      await db.deleteTrip(trip);
      expect(await db.listAllowances(trip), isEmpty);
    },
  );

  test('migração v6 preserva o peso agregado e os itens anteriores', () async {
    final directory = await Directory.systemTemp.createTemp('packing-v6');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/db.sqlite');
    var db = LocalDatabase(NativeDatabase(file));
    final trip = (await db.saveTrip(destination)).id!;
    final old = item();
    await db.savePacking(trip, old, editing: false);
    await db.saveAllowance(
      trip,
      const BagAllowance(
        traveler: packingSelf,
        bag: BagKind.carryOn,
        limitGrams: 10000,
        emptyGrams: 1200,
      ),
    );
    // Reconstruct the v6 schema exactly before reopening through the migration.
    await db.customStatement('DROP TABLE packing_volumes');
    // This fixture starts with the current onCreate and then reconstructs
    // v6. The later v8–v10 tables did not exist in a genuine v6 database.
    for (final table in [
      'collaboration_cache',
      'collaboration_drafts',
      'diary_drafts',
      'diary_photos',
      'diary_entries',
      'linked_reminders',
      'travel_data',
      'activity_pins',
      'trip_places',
      'place_search_cache',
      'saved_places',
    ]) {
      await db.customStatement('DROP TABLE $table');
    }
    await db.customStatement('PRAGMA user_version = 6');
    await db.close();
    db = LocalDatabase(NativeDatabase(file));
    try {
      final allowance = (await db.listAllowances(trip)).single;
      final saved = (await db.listPacking(trip)).single;
      expect(allowance.id, isNull);
      expect(allowance.emptyGrams, 1200);
      expect(saved.id, old.id);
      expect(saved.bagId, isNull);
      expect(BagWeight([saved], allowance: allowance).planned, 1650);
      final id = packingId();
      await db.saveAllowance(
        trip,
        BagAllowance(
          id: id,
          name: 'Nova',
          traveler: packingSelf,
          bag: BagKind.carryOn,
          limitGrams: 5000,
        ),
      );
      expect((await db.listAllowances(trip)).length, 2);
    } finally {
      await db.close();
    }
  });

  test(
    'v5 preserva dados do cofre, finanças, roteiro, preferências e rascunho',
    () async {
      final directory = await Directory.systemTemp.createTemp('packing-v5');
      final file = File('${directory.path}/db.sqlite');
      final covers = Directory('${directory.path}/covers');
      final legacy = LegacyV5Database(
        NativeDatabase(file),
        coverDirectory: covers,
      );
      final saved = await legacy.saveTrip(destination);
      final id = saved.id!;
      await legacy.save(
        const Preferences(welcomed: true, appearance: Appearance.night),
      );
      await legacy.saveDraft(
        id,
        const TripDraft(fields: {'title': 'Rascunho'}),
      );
      await legacy.saveActivity(
        ItineraryActivity(
          tripId: id,
          day: '2027-07-10',
          title: 'Museu',
          kind: ActivityKind.attraction,
        ),
      );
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
        expect((await db.loadDraft(id))?.fields['title'], 'Rascunho');
        expect((await db.listActivities(id)).single.title, 'Museu');
        expect((await db.listFinance(id)).single.amount, 10000);
        expect((await db.listReservations(id)).single.bytes, bytes);
        final a = item();
        await db.savePacking(id, a, editing: false);
        await db.close();
        db = LocalDatabase(NativeDatabase(file), coverDirectory: covers);
        expect((await db.listPacking(id)).single.packed, 1);
        expect((await db.listReservations(id)).single.bytes, bytes);
        expect((await db.listFinance(id)).single.amount, 10000);
      } finally {
        await db.close();
        await directory.delete(recursive: true);
      }
    },
  );
}
