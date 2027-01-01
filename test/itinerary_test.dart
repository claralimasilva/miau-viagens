import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miau_viagens/itinerary.dart';
import 'package:miau_viagens/preferences.dart';
import 'package:miau_viagens/trips.dart';

// Frozen schema from the Batch 2 main commit; no v3 tables in this fixture.
class LegacyV2Database extends LocalDatabase {
  LegacyV2Database(super.executor, {super.coverDirectory});

  @override
  int get schemaVersion => 2;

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
    },
  );
}

ItineraryActivity activity(
  int tripId, {
  int? id,
  String day = '2027-07-10',
  int? minute = 600,
  int? duration = 60,
  String zone = 'Lisboa',
}) => ItineraryActivity(
  id: id,
  tripId: tripId,
  day: day,
  title: 'Atividade',
  kind: ActivityKind.attraction,
  minute: minute,
  duration: duration,
  zone: zone,
);

Future<Trip> createTrip(LocalDatabase db) => db.saveTrip(
  const Trip(
    title: 'Viagem',
    destination: 'Lisboa',
    country: 'Portugal',
    kind: TripKind.international,
    status: TripStatus.planning,
  ),
);

void main() {
  test('valida horário e conflitos inclusive entre dias', () {
    expect(parseClock('23:59'), 1439);
    expect(parseClock('24:00'), isNull);
    expect(activity(1, duration: 0).validate(), isNotNull);
    final a = activity(1, id: 1, minute: 1410, duration: 90);
    final b = activity(1, id: 2, day: '2027-07-11', minute: 15);
    final c = activity(1, id: 3, day: '2027-07-11', minute: 15, zone: 'Paris');
    expect(conflicts([a, b, c]), {1, 2});
    expect(conflicts([a, activity(1, id: 4, minute: null)]), isEmpty);
  });

  test('CRUD e ordem por dia isolados; excluir viagem limpa roteiro', () async {
    final db = LocalDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final trip = await createTrip(db);
    final other = await createTrip(db);
    final a = await db.saveActivity(activity(trip.id!));
    final b = await db.saveActivity(activity(trip.id!, minute: 800));
    final c = await db.saveActivity(activity(other.id!));
    await db.reorderActivities(trip.id!, a.day, [b.id!, a.id!]);
    expect((await db.listActivities(trip.id!)).map((x) => x.id), [b.id, a.id]);
    await expectLater(
      db.reorderActivities(trip.id!, a.day, [c.id!, a.id!]),
      throwsStateError,
    );
    expect((await db.listActivities(trip.id!)).map((x) => x.id), [b.id, a.id]);
    final moved = await db.saveActivity(
      activity(trip.id!, id: a.id, day: '2027-07-11'),
    );
    expect(moved.day, '2027-07-11');
    await expectLater(db.deleteActivity(other.id!, a.id!), throwsStateError);
    await db.deleteActivity(trip.id!, b.id!);
    expect((await db.listActivities(trip.id!)).single.id, a.id);
    await db.deleteTrip(trip.id!);
    expect(await db.listActivities(trip.id!), isEmpty);
    expect((await db.listActivities(other.id!)).single.id, c.id);
  });

  test('migração v2 preserva viagem, capa, preferências e rascunho', () async {
    final directory = await Directory.systemTemp.createTemp('roteiro-v2');
    final file = File('${directory.path}/db.sqlite');
    final covers = Directory('${directory.path}/covers');
    final legacy = LegacyV2Database(
      NativeDatabase(file),
      coverDirectory: covers,
    );
    final trip = await legacy.saveTrip(
      Trip(
        title: 'Férias',
        destination: 'Lisboa',
        country: 'Portugal',
        kind: TripKind.international,
        status: TripStatus.planning,
        cover: Uint8List.fromList([1, 2, 3]),
      ),
    );
    await legacy.save(
      const Preferences(welcomed: true, appearance: Appearance.night, tab: 1),
    );
    await legacy.saveDraft(
      trip.id,
      TripDraft(fields: {'title': 'Rascunho'}, cover: trip.cover),
    );
    await legacy.close();
    var db = LocalDatabase(NativeDatabase(file), coverDirectory: covers);
    try {
      expect((await db.load()).appearance, Appearance.night);
      expect((await db.listTrips()).single.cover, [1, 2, 3]);
      expect((await db.loadDraft(trip.id))?.fields['title'], 'Rascunho');
      expect(await db.listActivities(trip.id!), isEmpty);
      final saved = await db.saveActivity(activity(trip.id!));
      await db.close();
      db = LocalDatabase(NativeDatabase(file), coverDirectory: covers);
      expect((await db.listActivities(trip.id!)).single.id, saved.id);
      expect((await db.listTrips()).single.title, 'Férias');
      expect((await db.loadDraft(trip.id))?.cover, [1, 2, 3]);
    } finally {
      await db.close();
      await directory.delete(recursive: true);
    }
  });
}
