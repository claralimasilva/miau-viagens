import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miau_viagens/backup.dart';
import 'package:miau_viagens/finance.dart';
import 'package:miau_viagens/itinerary.dart';
import 'package:miau_viagens/packing.dart';
import 'package:miau_viagens/preferences.dart';
import 'package:miau_viagens/trips.dart';

const trip = Trip(
  title: 'Lisboa',
  destination: 'Lisboa',
  country: 'Portugal',
  kind: TripKind.international,
  status: TripStatus.planning,
);

void main() {
  test(
    'restores copies with new identities; repeat import idempotent',
    () async {
      final db = LocalDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final id = (await db.saveTrip(trip)).id!;
      await db.saveActivity(
        ItineraryActivity(
          tripId: id,
          day: '2027-04-01',
          title: 'Museu',
          kind: ActivityKind.attraction,
        ),
      );
      await db.saveFinance(
        FinanceEntry(
          tripId: id,
          kind: FinanceKind.budget,
          currency: 'EUR',
          title: 'Limite',
          amount: 10000,
        ),
      );
      await db.savePacking(
        id,
        PackingItem(
          id: packingId(),
          name: 'Camisa',
          traveler: packingSelf,
          category: PackingCategory.clothing,
        ),
        editing: false,
      );
      final archive = await db.prepareBackup(
        BackupSelection([id], finance: true),
      );
      final decoded = TravelBackup.decode(archive.encode());
      expect(decoded.trips.single.activities.single.title, 'Museu');
      expect(decoded.trips.single.finance.length, 1);
      expect(await db.restoreBackup(decoded), 1);
      final ids = (await db.listTrips()).map((t) => t.id!).toList();
      final copy = ids.singleWhere((i) => i != id);
      expect((await db.listActivities(copy)).single.title, 'Museu');
      expect((await db.listFinance(copy)).single.amount, 10000);
      expect((await db.listPacking(copy)).single.name, 'Camisa');
      expect(await db.restoreBackup(decoded), 0);
      expect((await db.listTrips()).length, 2);
    },
  );
  test(
    'malformed or duplicate budget rollback preserves existing trips',
    () async {
      final db = LocalDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final id = (await db.saveTrip(trip)).id!;
      final budget = FinanceEntry(
        tripId: id,
        kind: FinanceKind.budget,
        currency: 'EUR',
        title: 'Limite',
        amount: 10000,
      ).toJson();
      final archive = TravelBackup([
        BackupTrip(
          trip,
          [],
          [
            Map<String, dynamic>.from(budget),
            Map<String, dynamic>.from(budget),
          ],
          [],
          [],
        ),
      ]);
      await expectLater(db.restoreBackup(archive), throwsA(anything));
      expect((await db.listTrips()).single.id, id);
      expect(await db.listFinance(id), isEmpty);
    },
  );
  test('empty and oversized selections are rejected before encryption', () {
    expect(() => const TravelBackup([]).encode(), throwsFormatException);
    final many = TravelBackup(
      List.generate(101, (_) => const BackupTrip(trip, [], [], [], [])),
    );
    expect(many.encode, throwsFormatException);
  });
  test('migration v14 retains trip and adds restore receipts', () async {
    final dir = await Directory.systemTemp.createTemp('backup-v14');
    final file = File('${dir.path}/db.sqlite');
    var db = LocalDatabase(NativeDatabase(file));
    try {
      final id = (await db.saveTrip(trip)).id!;
      await db.customStatement('DROP TABLE backup_receipts');
      await db.customStatement('PRAGMA user_version=14');
      await db.close();
      db = LocalDatabase(NativeDatabase(file));
      expect((await db.listTrips()).single.id, id);
      final archive = await db.prepareBackup(BackupSelection([id]));
      expect(await db.restoreBackup(archive), 1);
      expect(await db.restoreBackup(archive), 0);
    } finally {
      await db.close();
      await dir.delete(recursive: true);
    }
  });
}
