import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_viagens/reservations.dart';
import 'package:miau_viagens/reservations_page.dart';
import 'package:miau_viagens/trips.dart';
import 'package:miau_viagens/vault_bridge.dart';

class MemoryVault implements ReservationStore {
  final records = <VaultEnvelope>[];

  @override
  Future<List<VaultEnvelope>> listReservations(int tripId) async =>
      List.of(records);

  @override
  Future<void> saveReservation(
    int tripId,
    VaultEnvelope record, {
    required bool editing,
  }) async {
    records.removeWhere((r) => r.id == record.id);
    records.add(record);
  }

  @override
  Future<void> deleteReservation(int tripId, String id) async {
    records.removeWhere((r) => r.id == id);
  }

  @override
  Future<List<VaultAttachment>> listAttachments(
    int tripId,
    String recordId,
  ) async => [];

  @override
  Future<int> vaultUsage(int tripId) async => 0;

  @override
  Future<void> saveAttachment(
    int tripId,
    String recordId,
    VaultEnvelope attachment,
  ) async {}

  @override
  Future<Uint8List> readAttachment(
    int tripId,
    String recordId,
    String attachmentId,
  ) async => Uint8List(0);

  @override
  Future<void> deleteAttachment(
    int tripId,
    String recordId,
    String attachmentId,
  ) async {}
}

// Test double deliberately not cryptographic; tests presentation and lifecycle.
class TestBridge implements VaultBridge {
  bool secured = false;
  bool accepted = true;
  int locks = 0;

  @override
  Future<void> secure(bool active) async {
    secured = active;
  }

  @override
  Future<bool> unlock({required bool hasRecords}) async => accepted && secured;

  @override
  Future<void> lock() async {
    locks++;
  }

  @override
  Future<Uint8List> seal(String scope, Uint8List bytes) async =>
      Uint8List.fromList(bytes);

  @override
  Future<Uint8List> open(String scope, Uint8List bytes) async =>
      Uint8List.fromList(bytes);

  @override
  Future<Uint8List?> pick() async => null;

  @override
  Future<VaultPreview> preview(String scope, Uint8List bytes, int page) async =>
      throw StateError('not implemented in test double');
}

void main() {
  testWidgets(
    'locked state, explicit authentication, hidden lifecycle and 320dp 2x',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final store = MemoryVault();
      final bridge = TestBridge()..accepted = false;
      final record = Reservation(
        id: vaultId(),
        kind: ReservationKind.passport,
        title: 'Documento de teste',
        code: 'ABC123',
      );
      store.records.add(
        VaultEnvelope(
          record.id,
          Uint8List.fromList(utf8.encode(jsonEncode(record.toJson()))),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: ReservationsPage(
            trip: const Trip(
              id: 1,
              title: 'Viagem',
              destination: 'Lisboa',
              country: 'Portugal',
              kind: TripKind.international,
              status: TripStatus.planning,
            ),
            store: store,
            bridge: bridge,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Cofre protegido'), findsOneWidget);
      expect(find.text('Documento de teste'), findsNothing);
      final unlock = find.text('Desbloquear cofre');
      await tester.ensureVisible(unlock);
      await tester.tap(unlock);
      await tester.pumpAndSettle();
      expect(find.text('Documento de teste'), findsNothing);
      bridge.accepted = true;
      await tester.ensureVisible(unlock);
      await tester.tap(unlock);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Documento de teste'), 100);
      expect(find.text('Documento de teste'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pumpAndSettle();
      expect(find.text('Documento de teste'), findsNothing);
      expect(find.text('Cofre protegido'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('Documento de teste'), findsNothing);
      expect(bridge.locks, greaterThan(0));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );
}
