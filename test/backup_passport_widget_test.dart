import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_viagens/backup.dart';
import 'package:miau_viagens/backup_page.dart';
import 'package:miau_viagens/trips.dart';

const trip = Trip(
  id: 1,
  title: 'Viagem Lisboa',
  destination: 'Lisboa',
  country: 'Portugal',
  kind: TripKind.international,
  status: TripStatus.planning,
);
const stamp = BackupPassportVisit(
  day: '2026-06-01',
  country: 'Portugal',
  city: 'Lisboa',
);

TravelBackup snapshot(bool include) => TravelBackup([
  BackupTrip(trip, [], [], [], [], passport: include ? [stamp] : []),
]);

class FakeBackupStore implements BackupStore {
  BackupSelection? selection;
  TravelBackup? restored;
  @override
  Future<TravelBackup> prepareBackup(BackupSelection selected) async {
    selection = selected;
    return snapshot(selected.passport);
  }

  @override
  Future<int> restoreBackup(TravelBackup backup) async {
    restored = backup;
    return backup.trips.length;
  }
}

void narrow(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 640);
  tester.platformDispatcher.textScaleFactorTestValue = 2;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

void main() {
  testWidgets(
    'local passport backup defaults to included, allows opt-out and confirms scope at 320dp 2x',
    (tester) async {
      narrow(tester);
      final store = FakeBackupStore();
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: BackupPage(store: store, trips: const [trip]),
        ),
      );
      await tester.pumpAndSettle();
      final selectTrip = find.widgetWithText(CheckboxListTile, 'Viagem Lisboa');
      await tester.scrollUntilVisible(selectTrip, 120);
      await tester.pumpAndSettle();
      await Scrollable.ensureVisible(tester.element(selectTrip), alignment: .5);
      await tester.pumpAndSettle();
      expect(selectTrip.hitTestable(), findsOneWidget);
      expect(tester.widget<CheckboxListTile>(selectTrip).value, isFalse);
      await tester.tap(selectTrip);
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(selectTrip).value, isTrue);

      final option = find.widgetWithText(
        CheckboxListTile,
        'Incluir carimbos do passaporte',
      );
      await tester.scrollUntilVisible(option, 150);
      await tester.pumpAndSettle();
      await Scrollable.ensureVisible(tester.element(option), alignment: .5);
      await tester.pumpAndSettle();
      expect(option.hitTestable(), findsOneWidget);
      expect(tester.widget<CheckboxListTile>(option).value, isTrue);
      await tester.tap(option);
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(option).value, isFalse);
      await tester.tap(option);
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(option).value, isTrue);
      final submit = find.text('Preparar backup local');
      await tester.scrollUntilVisible(submit, 150);
      await tester.pumpAndSettle();
      expect(submit.hitTestable(), findsOneWidget);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(store.selection!.tripIds, [1]);
      expect(store.selection!.passport, isTrue);
      expect(find.textContaining('Carimbos do passaporte: 1'), findsOneWidget);
      expect(
        find.textContaining('coordenadas quando registradas'),
        findsOneWidget,
      );
      expect(store.restored, isNull);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'local import preview restores stamps only after explicit confirmation',
    (tester) async {
      narrow(tester);
      final store = FakeBackupStore();
      const channel = MethodChannel('br.com.miau.viagens/portable-backup');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'import') return Uint8List.fromList([1, 2, 3]);
        if (call.method == 'decrypt') {
          expect(call.arguments['password'], 'senha-fixture-123');
          return snapshot(true).encode();
        }
        throw StateError('Unexpected native method');
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(),
          home: BackupPage(store: store, trips: const [trip]),
        ),
      );
      await tester.pumpAndSettle();
      final mode = find.widgetWithText(ChoiceChip, 'Restaurar');
      await tester.scrollUntilVisible(mode, 100);
      await tester.ensureVisible(mode);
      await tester.pumpAndSettle();
      await tester.tap(mode.hitTestable());
      await tester.pumpAndSettle();
      expect(find.text('Preparar backup local'), findsNothing);
      final open = find.text('Escolher arquivo de backup');
      await tester.scrollUntilVisible(open, 150);
      await tester.pumpAndSettle();
      await tester.tap(open);
      // The busy indicator remains animated behind the password dialog.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      final password = find.byType(TextField).last;
      await tester.ensureVisible(password);
      await tester.enterText(password, 'senha-fixture-123');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.widgetWithText(FilledButton, 'Continuar'));
      await tester.pumpAndSettle();
      final summary = find.text('Carimbos do passaporte: 1');
      await tester.scrollUntilVisible(summary, 150);
      await tester.pumpAndSettle();
      expect(summary, findsOneWidget);
      expect(store.restored, isNull);
      final restore = find.text('Restaurar como novas viagens');
      await tester.scrollUntilVisible(restore, 150);
      await tester.pumpAndSettle();
      await tester.tap(restore);
      await tester.pumpAndSettle();
      expect(store.restored!.passportCount, 1);
      expect(tester.takeException(), isNull);
    },
  );
}
