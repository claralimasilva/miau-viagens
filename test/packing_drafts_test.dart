import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miau_viagens/packing.dart';
import 'package:miau_viagens/packing_drafts.dart';
import 'package:miau_viagens/preferences.dart';
import 'package:miau_viagens/trips.dart';

void main() {
  test('rascunhos resistem à reabertura, isolam viagens e são removidos atomicamente', () async {
    final temp = await Directory.systemTemp.createTemp('packing-drafts');
    final file = File('${temp.path}/local.sqlite');
    var db = LocalDatabase(NativeDatabase(file));
    try {
      const trip = Trip(
        title: 'Teste',
        destination: 'Cidade',
        country: 'Brasil',
        kind: TripKind.national,
        status: TripStatus.planning,
      );
      final one = (await db.saveTrip(trip)).id!;
      final two = (await db.saveTrip(trip)).id!;
      final key = packingTripDraftKey(one, 'item/new');
      final other = packingTripDraftKey(two, 'item/new');
      final nested = packingTemplateDraftKey('new');
      final id = packingId();
      final fields = {'id': id, 'name': 'Casaco', 'quantity': '1,'};
      await db.savePackingDraft(key, fields);
      await db.savePackingDraft(other, {'name': 'Outra viagem'});
      await db.savePackingDraft(nested, {'name': 'Modelo'});
      await db.savePackingDraft('$nested/item/new', {'name': 'Pendente'});
      await db.close();
      db = LocalDatabase(NativeDatabase(file));
      expect(await db.loadPackingDraft(key), fields);
      expect(await db.loadPackingDraft(other), {'name': 'Outra viagem'});
      await expectLater(
        db.finishPackingDraft(key, () async {
          await db.savePacking(
            one,
            PackingItem(
              id: id,
              name: 'Casaco',
              traveler: packingSelf,
              category: PackingCategory.clothing,
            ),
            editing: false,
          );
          throw StateError('falha durante o commit');
        }),
        throwsStateError,
      );
      expect(await db.listPacking(one), isEmpty);
      expect(await db.loadPackingDraft(key), fields);
      await db.finishPackingDraft(
        key,
        () => db.savePacking(
          one,
          PackingItem(
            id: id,
            name: 'Casaco',
            traveler: packingSelf,
            category: PackingCategory.clothing,
          ),
          editing: false,
        ),
      );
      expect(await db.loadPackingDraft(key), isNull);
      expect((await db.listPacking(one)).single.id, id);
      await db.finishPackingDraft(nested, () async {});
      expect(await db.loadPackingDraft(nested), isNull);
      expect(await db.loadPackingDraft('$nested/item/new'), isNull);
      await db.deleteTrip(two);
      await expectLater(
        db.savePackingDraft(other, {'name': 'Atrasado'}),
        throwsStateError,
      );
      expect(
        await db.customSelect('SELECT draft_key FROM trip_drafts').get(),
        isEmpty,
      );
    } finally {
      await db.close();
      await temp.delete(recursive: true);
    }
  });
}
