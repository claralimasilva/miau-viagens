import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miau_viagens/backup.dart';
import 'package:miau_viagens/preferences.dart';
import 'package:miau_viagens/trips.dart';

Trip example({
  int? id,
  String title = 'Férias',
  Uint8List? cover,
  bool unavailable = false,
}) => Trip(
  id: id,
  title: title,
  destination: 'Tallinn',
  country: 'Estônia',
  kind: TripKind.international,
  status: TripStatus.planning,
  cover: cover,
  coverUnavailable: unavailable,
);

void main() {
  test(
    'a broken cover does not hide other trips or disappear on text edit',
    () async {
      final dir = await Directory.systemTemp.createTemp('audit-cover');
      final db = LocalDatabase(NativeDatabase.memory(), coverDirectory: dir);
      try {
        final bytes = Uint8List.fromList([255, 216, 5, 255, 217]);
        final saved = await db.saveTrip(example(cover: bytes));
        final other = await db.saveTrip(example(title: 'Outra'));
        final file =
            (await dir.list().where((f) => f is File).toList()).single as File;
        await file.writeAsBytes([1, 2, 3]);
        final trips = await db.listTrips();
        final broken = trips.singleWhere((t) => t.id == saved.id);
        expect(broken.cover, isNull);
        expect(broken.coverUnavailable, isTrue);
        expect(
          trips.singleWhere((t) => t.id == other.id).coverUnavailable,
          isFalse,
        );
        await db.saveTrip(
          example(id: saved.id, title: 'Editada', unavailable: true),
        );
        expect(await file.exists(), isTrue);
        expect(
          (await db.listTrips())
              .singleWhere((t) => t.id == saved.id)
              .coverUnavailable,
          isTrue,
        );
        await expectLater(
          db.prepareBackup(BackupSelection([saved.id!])),
          throwsA(anything),
        );
        final without = await db.prepareBackup(
          BackupSelection([saved.id!], covers: false),
        );
        expect(without.trips.single.trip.title, 'Editada');
        await db.saveTrip(example(id: saved.id, cover: bytes));
        final repaired = (await db.listTrips()).singleWhere(
          (t) => t.id == saved.id,
        );
        expect(repaired.cover, bytes);
        expect(repaired.coverUnavailable, isFalse);
        await file.delete();
        expect(
          (await db.listTrips())
              .singleWhere((t) => t.id == saved.id)
              .coverUnavailable,
          isTrue,
        );
        // Only an explicit replacement/removal clears the stored reference.
        await db.saveTrip(example(id: saved.id));
        expect(
          (await db.listTrips())
              .singleWhere((t) => t.id == saved.id)
              .coverUnavailable,
          isFalse,
        );
      } finally {
        await db.close();
        await dir.delete(recursive: true);
      }
    },
  );
}
