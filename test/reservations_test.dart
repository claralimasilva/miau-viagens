import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miau_viagens/finance.dart';
import 'package:miau_viagens/itinerary.dart';
import 'package:miau_viagens/preferences.dart';
import 'package:miau_viagens/reservations.dart';
import 'package:miau_viagens/trips.dart';

class LegacyV4Database extends LocalDatabase {
  LegacyV4Database(super.executor, {super.coverDirectory});

  @override
  int get schemaVersion => 4;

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

// Opaque test fixture only; actual AES-GCM is implemented by Android Keystore.
VaultEnvelope envelope([int length = 60]) {
  final bytes = Uint8List(length)..fillRange(0, length, 137);
  bytes[0] = 1;
  return VaultEnvelope(vaultId(), bytes);
}

Future<Trip> trip(LocalDatabase db) => db.saveTrip(
  const Trip(
    title: 'Férias',
    destination: 'Lisboa',
    country: 'Portugal',
    kind: TripKind.international,
    status: TripStatus.planning,
  ),
);

void main() {
  test('model validates civil dates, required title and expiry', () {
    final item = Reservation(
      id: vaultId(),
      kind: ReservationKind.passport,
      title: 'Passaporte',
      expiry: '2027-01-31',
    );
    expect(item.validate(), isNull);
    expect(expiryNotice(item, DateTime(2027, 1, 1)), 'Vence em 30 dia(s)');
    expect(expiryNotice(item, DateTime(2027, 2, 1)), 'Vencido');
    expect(
      Reservation.fromJson(
        item.id,
        Map<String, dynamic>.from(item.toJson()),
      ).title,
      item.title,
    );
    expect(
      Reservation(
        id: item.id,
        kind: item.kind,
        title: item.title,
        start: '2027-02-30',
      ).validate(),
      isNotNull,
    );
    expect(
      Reservation(
        id: item.id,
        kind: item.kind,
        title: '',
        start: '2027-01-01',
      ).validate(),
      isNotNull,
    );
    expect(reservationScope(1, item.id), isNot(reservationScope(2, item.id)));
    expect(
      attachmentScope(1, item.id, vaultId()),
      isNot(reservationScope(1, item.id)),
    );
  });

  test('opaque storage, scope isolation, limits, deletion', () async {
    final db = LocalDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final first = (await trip(db)).id!;
    final second = (await trip(db)).id!;
    final record = envelope();
    await db.saveReservation(first, record, editing: false);
    expect(await db.listReservations(second), isEmpty);
    await expectLater(
      db.saveReservation(second, record, editing: true),
      throwsStateError,
    );
    final a = envelope(8 * 1024 * 1024);
    final b = envelope(8 * 1024 * 1024);
    await db.saveAttachment(first, record.id, a);
    await db.saveAttachment(first, record.id, b);
    await expectLater(
      db.saveAttachment(first, record.id, envelope(8 * 1024 * 1024 + 29)),
      throwsStateError,
    );
    expect(await db.vaultUsage(first), 16 * 1024 * 1024);
    expect((await db.listAttachments(first, record.id)).length, 2);
    await expectLater(
      db.saveAttachment(second, record.id, envelope()),
      throwsStateError,
    );
    final invalid = VaultEnvelope(vaultId(), Uint8List(60));
    await expectLater(
      db.saveReservation(first, invalid, editing: false),
      throwsArgumentError,
    );
    await db.deleteAttachment(first, record.id, a.id);
    expect(await db.vaultUsage(first), 8 * 1024 * 1024);
    await db.deleteReservation(first, record.id);
    expect(await db.vaultUsage(first), 0);
    await db.saveReservation(first, record, editing: false);
    await db.saveAttachment(first, record.id, envelope());
    await db.deleteTrip(first);
    expect(await db.listReservations(first), isEmpty);
    expect(await db.vaultUsage(first), 0);
    expect((await db.listTrips()).single.id, second);
  });

  test(
    'v4 migration preserves finance, itinerary, preferences and drafts',
    () async {
      final dir = await Directory.systemTemp.createTemp('vault-v4');
      final file = File('${dir.path}/db.sqlite');
      final covers = Directory('${dir.path}/covers');
      final legacy = LegacyV4Database(
        NativeDatabase(file),
        coverDirectory: covers,
      );
      final saved = await trip(legacy);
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
          day: '2027-01-01',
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
      await legacy.close();
      var db = LocalDatabase(NativeDatabase(file), coverDirectory: covers);
      try {
        expect((await db.load()).appearance, Appearance.night);
        expect((await db.loadDraft(id))?.fields['title'], 'Rascunho');
        expect((await db.listActivities(id)).single.title, 'Museu');
        expect((await db.listFinance(id)).single.amount, 10000);
        final record = envelope();
        final attachment = envelope();
        await db.saveReservation(id, record, editing: false);
        await db.saveAttachment(id, record.id, attachment);
        await db.close();
        db = LocalDatabase(NativeDatabase(file), coverDirectory: covers);
        expect((await db.listReservations(id)).single.bytes, record.bytes);
        expect(
          await db.readAttachment(id, record.id, attachment.id),
          attachment.bytes,
        );
        expect((await db.listFinance(id)).single.amount, 10000);
      } finally {
        await db.close();
        await dir.delete(recursive: true);
      }
    },
  );
}
