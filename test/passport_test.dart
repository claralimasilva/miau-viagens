import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miau_viagens/passport.dart';
import 'package:miau_viagens/places.dart';
import 'package:miau_viagens/preferences.dart';
import 'package:miau_viagens/trips.dart';

const trip = Trip(
  title: 'Viagem',
  destination: 'Lisboa',
  country: 'Portugal',
  kind: TripKind.international,
  status: TripStatus.planning,
);

PassportVisit visit(
  int tripId, {
  String? id,
  String city = 'Lisboa',
  String country = 'Portugal',
  String region = 'Lisboa',
  String day = '2026-06-01',
  Coordinates? point,
}) => PassportVisit(
  id: id ?? placeId(),
  tripId: tripId,
  day: day,
  country: country,
  region: region,
  city: city,
  point: point,
);

void main() {
  test('only confirmed visits count; deduplicates names and uses the year of each visit', () {
    final a = visit(1, point: const Coordinates(38.7, -9.1));
    final b = visit(
      2,
      city: ' LISBOA ',
      country: 'portugal',
      region: 'Lisboa',
      day: '2027-01-01',
    );
    final c = visit(
      2,
      city: 'São Paulo',
      country: 'Brasil',
      region: 'São Paulo',
      day: '2027-01-01',
    );
    final d = visit(
      2,
      city: 'Sao Paulo',
      country: 'Brasil',
      region: 'Sao Paulo',
      day: '2027-01-02',
    );
    final stats = PassportStats([a, b, c, d]);
    expect(stats.cities, 2);
    expect(stats.countries, 2);
    expect(stats.regions, 2);
    expect(stats.days, 3);
    expect(stats.trips, 2);
    expect(stats.pins.length, 1);
    expect(PassportStats([a, b, c, d], year: 2027).visits.length, 3);
    expect(passportAwards(stats).where((a) => a.earned).length, 2);
    expect(passportAwards(PassportStats([])).any((a) => a.earned), isFalse);
    expect(
      visit(1, day: '2200-01-01').validate(DateTime.utc(2027, 1, 1)),
      isNotNull,
    );
    expect(
      visit(1, day: '2026-02-30').validate(DateTime.utc(2027, 1, 1)),
      isNotNull,
    );
  });

  test(
    'CRUD, duplicate prevention and parent deletion are transactional',
    () async {
      final db = LocalDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final id = (await db.saveTrip(trip)).id!;
      final second = (await db.saveTrip(trip)).id!;
      expect(await db.listPassportVisits(), isEmpty);
      final a = visit(id);
      await db.savePassportVisit(a, editing: false);
      await expectLater(
        db.savePassportVisit(visit(id, city: ' LISBOA '), editing: false),
        throwsStateError,
      );
      await db.savePassportVisit(
        visit(id, id: a.id, city: 'Porto'),
        editing: true,
      );
      final b = visit(second);
      await db.savePassportVisit(b, editing: false);
      expect((await db.listPassportVisits()).length, 2);
      await db.deleteTrip(id);
      expect((await db.listPassportVisits()).single.id, b.id);
      await db.deletePassportVisit(b.id);
      expect(await db.listPassportVisits(), isEmpty);
    },
  );

  test('v15 migration preserves trips and enables passport', () async {
    final dir = await Directory.systemTemp.createTemp('passport-v15');
    final file = File('${dir.path}/db.sqlite');
    var db = LocalDatabase(NativeDatabase(file));
    try {
      final id = (await db.saveTrip(trip)).id!;
      await db.customStatement('DROP TABLE passport_visits');
      await db.customStatement('PRAGMA user_version=15');
      await db.close();
      db = LocalDatabase(NativeDatabase(file));
      expect((await db.listTrips()).single.id, id);
      await db.savePassportVisit(visit(id), editing: false);
      await db.close();
      db = LocalDatabase(NativeDatabase(file));
      expect((await db.listPassportVisits()).single.city, 'Lisboa');
    } finally {
      await db.close();
      await dir.delete(recursive: true);
    }
  });
}
