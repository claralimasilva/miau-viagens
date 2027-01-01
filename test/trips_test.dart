import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miau_viagens/preferences.dart';
import 'package:miau_viagens/trips.dart';

class LegacyDatabase extends LocalDatabase {
  LegacyDatabase(super.executor);

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) => customStatement('''
      CREATE TABLE preferences (
        id INTEGER PRIMARY KEY CHECK (id = 1),
        welcomed INTEGER NOT NULL CHECK (welcomed IN (0, 1)),
        appearance TEXT NOT NULL,
        palette TEXT NOT NULL,
        tab INTEGER NOT NULL CHECK (tab BETWEEN 0 AND 4)
      )
    '''),
  );
}

Trip sample({
  TripStatus status = TripStatus.planning,
  String? start = '2027-07-10',
  String? end = '2027-07-20',
}) => Trip(
  title: 'Férias',
  destination: 'Tallinn',
  country: 'Estônia',
  kind: TripKind.international,
  status: status,
  start: start,
  end: end,
  companions: const ['Pedro'],
);

void main() {
  test('datas civis, status e acompanhantes são validados', () {
    expect(fromBrazilianDate('29/02/2027'), isNull);
    expect(fromBrazilianDate('29/02/2028'), '2028-02-29');
    expect(sample(start: '2027-08-01').validate(), isNotNull);
    expect(sample(start: null).validate(), isNotNull);
    expect(
      sample(status: TripStatus.wished, start: null, end: null).validate(),
      isNull,
    );
    expect(
      sample(status: TripStatus.confirmed, start: null, end: null).validate(),
      isNotNull,
    );
    expect(normalizeCompanions('Ana\n ana \n\nPedro'), ['Ana', 'Pedro']);
    expect(normalizedSearch('  Férias em São Luís '), 'ferias em sao luis');
    expect(daysUntil('2027-07-10', DateTime(2027, 7, 9, 23, 59)), 1);
  });

  test('próxima aventura considera apenas datas e status elegíveis', () {
    final today = DateTime(2027, 7, 1);
    final future = sample().withId(1);
    final cancelled = sample(
      status: TripStatus.cancelled,
      start: '2027-07-02',
    ).withId(2);
    final wished = sample(
      status: TripStatus.wished,
      start: '2027-07-03',
    ).withId(3);
    final ongoing = sample(start: '2027-06-29').withId(4);
    expect(nextAdventure([future, cancelled, wished], today)?.id, 1);
    expect(nextAdventure([future, ongoing], today)?.id, 4);
    expect(nextAdventure([cancelled, wished], today), isNull);
    expect(countdown(future, today), 'Faltam 9 dias');
  });

  test(
    'migração v1 mantém preferências e viagens persistem após reabrir',
    () async {
      final directory = await Directory.systemTemp.createTemp('trip-migration');
      final file = File('${directory.path}/travel.sqlite');
      final old = LegacyDatabase(NativeDatabase(file));
      await old.save(
        const Preferences(
          welcomed: true,
          appearance: Appearance.night,
          palette: 'lavender',
          tab: 1,
        ),
      );
      await old.close();
      var database = LocalDatabase(
        NativeDatabase(file),
        coverDirectory: Directory("${directory.path}/covers"),
      );
      try {
        final preferences = await database.load();
        expect(preferences.welcomed, isTrue);
        expect(preferences.appearance, Appearance.night);
        expect(preferences.tab, 1);
        expect(await database.listTrips(), isEmpty);
        final trip = await database.saveTrip(sample());
        final saved = await database.saveTrip(
          Trip(
            id: trip.id,
            title: 'Alterada',
            destination: 'Tallinn',
            country: 'Estônia',
            kind: TripKind.international,
            status: TripStatus.confirmed,
            start: trip.start,
            end: trip.end,
            cover: Uint8List.fromList([1, 2, 3]),
          ),
        );
        expect(saved.id, trip.id);
        await database.close();
        database = LocalDatabase(
          NativeDatabase(file),
          coverDirectory: Directory("${directory.path}/covers"),
        );
        final reopened = (await database.listTrips()).single;
        expect(reopened.title, 'Alterada');
        expect(reopened.cover, [1, 2, 3]);
        expect((await database.load()).palette, 'lavender');
        await expectLater(
          database.saveTrip(sample(start: '2027-08-01').withId(trip.id!)),
          throwsArgumentError,
        );
        expect((await database.listTrips()).single.title, 'Alterada');
        await database.deleteTrip(trip.id!);
        expect(await database.listTrips(), isEmpty);
      } finally {
        await database.close();
        await directory.delete(recursive: true);
      }
    },
  );
  test('rascunho e foto em arquivo local sobrevivem ao encerramento', () async {
    final dir = await Directory.systemTemp.createTemp('viagens-draft');
    final dbFile = File('${dir.path}/db.sqlite');
    final covers = Directory('${dir.path}/covers');
    var db = LocalDatabase(NativeDatabase(dbFile), coverDirectory: covers);
    try {
      await db.saveDraft(
        null,
        TripDraft(
          fields: {'title': 'Viagem em edição', 'start': '12/'},
          cover: Uint8List.fromList([4, 5, 6]),
        ),
      );
      final rows = await db
          .customSelect('SELECT fields,cover_digest FROM trip_drafts')
          .get();
      expect(rows.single.read<String>('cover_digest').length, 64);
      expect(await covers.list().length, 1);
      await db.close();
      db = LocalDatabase(NativeDatabase(dbFile), coverDirectory: covers);
      final restored = await db.loadDraft(null);
      expect(restored?.fields['title'], 'Viagem em edição');
      expect(restored?.fields['start'], '12/');
      expect(restored?.cover, [4, 5, 6]);
      await db.clearDraft(null);
      expect(await db.loadDraft(null), isNull);
      expect(await covers.list().length, 0);
    } finally {
      await db.close();
      await dir.delete(recursive: true);
    }
  });
}
