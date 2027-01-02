import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miau_viagens/backup.dart';
import 'package:miau_viagens/finance.dart';
import 'package:miau_viagens/places.dart';
import 'package:miau_viagens/preferences.dart';
import 'package:miau_viagens/trips.dart';

const trip = Trip(
  title: 'Lisboa',
  destination: 'Lisboa',
  country: 'Portugal',
  kind: TripKind.international,
  status: TripStatus.planning,
);
const stamp = BackupPassportVisit(
  day: '2026-06-01',
  country: 'Portugal',
  city: 'Lisboa',
  region: 'Lisboa',
  point: Coordinates(38.72, -9.14),
);
const originalId = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

// Exact representation emitted before Passaporte Miau existed.
const legacy =
    '{"format":"miau-viagens-portable","version":1,"trips":[{"trip":{"title":"Lisboa","destination":"Lisboa","country":"Portugal","kind":"international","status":"planning","start":null,"end":null,"companions":[],"style":"lavender","cover":null},"activities":[],"finance":[],"allowances":[],"packing":[]}]}';

Uint8List bytes(Object value) =>
    Uint8List.fromList(utf8.encode(jsonEncode(value)));
TravelBackup archive({List<BackupPassportVisit> stamps = const [stamp]}) =>
    TravelBackup([BackupTrip(trip, [], [], [], [], passport: stamps)]);

void main() {
  test(
    'legacy archive and preexisting receipt digest remain byte-identical',
    () async {
      final db = LocalDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final raw = Uint8List.fromList(utf8.encode(legacy));
      final oldDigest = sha256.convert(raw).toString();
      final decoded = TravelBackup.decode(raw);
      expect(decoded.passportCount, 0);
      expect(decoded.encode(), raw);
      expect(decoded.digest, oldDigest);
      await db.saveTrip(trip);
      await db.customStatement(
        'INSERT INTO backup_receipts(digest,imported_at) VALUES(?,?)',
        [oldDigest, 0],
      );
      expect(await db.restoreBackup(decoded), 0);
      expect((await db.listTrips()).length, 1);
    },
  );

  test('opt-in scopes stamps to selected trip; restores fresh id and trip association', () async {
    final db = LocalDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final first = (await db.saveTrip(trip)).id!;
    final second = (await db.saveTrip(
      const Trip(
        title: 'Outra viagem',
        destination: 'Porto',
        country: 'Portugal',
        kind: TripKind.international,
        status: TripStatus.planning,
      ),
    )).id!;
    await db.savePassportVisit(
      stamp.toVisit(first, originalId),
      editing: false,
    );
    const different = BackupPassportVisit(
      day: '2026-06-02',
      country: 'Portugal',
      city: 'Porto',
    );
    await db.savePassportVisit(
      different.toVisit(second, 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'),
      editing: false,
    );
    final defaultArchive = await db.prepareBackup(BackupSelection([first]));
    expect(defaultArchive.passportCount, 0);
    expect(jsonDecode(utf8.decode(defaultArchive.encode()))['version'], 1);
    final selected = await db.prepareBackup(
      BackupSelection([first], passport: true),
    );
    final portable = jsonDecode(utf8.decode(selected.encode())) as Map;
    expect(portable['version'], 2);
    expect(selected.records, 2);
    final rawStamp = (portable['trips'] as List).single['passport'][0] as Map;
    expect(rawStamp.keys.toSet(), {
      'day',
      'country',
      'city',
      'region',
      'point',
    });
    final decoded = TravelBackup.decode(selected.encode());
    expect(decoded.passportCount, 1);
    expect(decoded.trips.single.passport.single.city, 'Lisboa');
    expect(await db.restoreBackup(decoded), 1);
    final newTrip = (await db.listTrips())
        .singleWhere((t) => t.id != first && t.id != second)
        .id!;
    final visits = await db.listPassportVisits();
    expect(visits.length, 3);
    expect(visits.singleWhere((x) => x.tripId == first).id, originalId);
    expect(visits.singleWhere((x) => x.tripId == second).city, 'Porto');
    final imported = visits.singleWhere((x) => x.tripId == newTrip);
    expect(imported.id, isNot(originalId));
    expect(imported.day, stamp.day);
    expect(imported.country, stamp.country);
    expect(imported.city, stamp.city);
    expect(imported.region, stamp.region);
    expect(imported.point!.latitude, 38.72);
    expect(imported.point!.longitude, -9.14);
    expect(await db.restoreBackup(decoded), 0);
    expect((await db.listPassportVisits()).length, 3);
    expect((await db.listTrips()).length, 3);
  });

  test('same city/date on different trips is allowed; duplicate within one trip refused', () {
    final twoTrips = TravelBackup([
      const BackupTrip(trip, [], [], [], [], passport: [stamp]),
      const BackupTrip(trip, [], [], [], [], passport: [stamp]),
    ]);
    expect(TravelBackup.decode(twoTrips.encode()).passportCount, 2);
    const porto = BackupPassportVisit(
      day: '2026-06-01',
      country: 'Portugal',
      city: 'Porto',
    );
    expect(
      archive(stamps: [stamp, porto]).digest,
      archive(stamps: [porto, stamp]).digest,
    );
    const caseVariant = BackupPassportVisit(
      day: '2026-06-01',
      country: ' PORTUGAL ',
      city: ' lIsBoA ',
      region: 'LISBOA',
    );
    expect(
      () => archive(stamps: [stamp, caseVariant]).encode(),
      throwsFormatException,
    );
    final tooMany = archive(stamps: List.filled(backupRecordLimit, stamp));
    expect(tooMany.encode, throwsFormatException);
  });

  test('malformed identities, coordinates, future dates and v1 hidden stamps fail closed', () {
    Map<String, dynamic> fresh() =>
        jsonDecode(utf8.decode(archive().encode())) as Map<String, dynamic>;
    Map<String, dynamic> firstStamp(Map<String, dynamic> value) =>
        ((value['trips'] as List).single['passport'] as List).single
            as Map<String, dynamic>;
    final withId = fresh();
    firstStamp(withId)['id'] = originalId;
    final withTrip = fresh();
    firstStamp(withTrip)['tripId'] = 42;
    final withPoint = fresh();
    firstStamp(withPoint)['point'] = {'lat': 91, 'lon': 0};
    final invalidDate = fresh();
    firstStamp(invalidDate)['day'] = '2026-02-30';
    final future = fresh();
    firstStamp(future)['day'] = '2199-01-01';
    final wrongVersion = fresh();
    wrongVersion['version'] = 1;
    for (final malicious in [
      withId,
      withTrip,
      withPoint,
      invalidDate,
      future,
      wrongVersion,
    ]) {
      expect(
        () => TravelBackup.decode(bytes(malicious)),
        throwsFormatException,
      );
    }
  });

  test(
    'restoration rolls back new stamps and trips if a later trip fails',
    () async {
      final db = LocalDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final id = (await db.saveTrip(trip)).id!;
      await db.savePassportVisit(stamp.toVisit(id, originalId), editing: false);
      final value = FinanceEntry(
        tripId: id,
        kind: FinanceKind.budget,
        currency: 'EUR',
        title: 'Limite',
        amount: 10000,
      ).toJson();
      final broken = TravelBackup([
        const BackupTrip(trip, [], [], [], [], passport: [stamp]),
        BackupTrip(
          trip,
          [],
          [Map<String, dynamic>.from(value), Map<String, dynamic>.from(value)],
          [],
          [],
        ),
      ]);
      await expectLater(db.restoreBackup(broken), throwsA(anything));
      expect((await db.listTrips()).single.id, id);
      expect((await db.listPassportVisits()).single.id, originalId);
      expect((await db.listPassportVisits()).single.tripId, id);
      final count = await db
          .customSelect('SELECT count(*) AS n FROM backup_receipts')
          .getSingle();
      expect(count.read<int>('n'), 0);
    },
  );
}
