import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:material_ui/material_ui.dart';
import 'package:miau_viagens/reservations.dart';
import 'package:miau_viagens/reservations_page.dart';
import 'package:miau_viagens/trips.dart';
import 'package:miau_viagens/vault_bridge.dart';

class MemoryVault implements ReservationStore {
  final records = <VaultEnvelope>[];
  final attachments = <VaultEnvelope>[];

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
  ) async =>
      attachments.map((a) => VaultAttachment(a.id, a.bytes.length)).toList();

  @override
  Future<int> vaultUsage(int tripId) async =>
      attachments.fold<int>(0, (sum, a) => sum + a.bytes.length);

  @override
  Future<void> saveAttachment(
    int tripId,
    String recordId,
    VaultEnvelope attachment,
  ) async {
    attachments.add(
      VaultEnvelope(attachment.id, Uint8List.fromList(attachment.bytes)),
    );
  }

  @override
  Future<Uint8List> readAttachment(
    int tripId,
    String recordId,
    String attachmentId,
  ) async => Uint8List.fromList(
    attachments.singleWhere((a) => a.id == attachmentId).bytes,
  );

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
  int unlocks = 0;
  String? scanned;
  final qrInputs = <String>[];
  final urls = <String>[];
  final passwords = <String?>[];

  @override
  Future<void> secure(bool active) async {
    secured = active;
  }

  @override
  Future<bool> unlock({required bool hasRecords}) async {
    unlocks++;
    return accepted && secured;
  }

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
  Future<Uint8List> importUrl(String url, int maxBytes) async {
    urls.add(url);
    return Uint8List.fromList([1, 37, 80, 68, 70, 45, 1, 2, 3]);
  }

  @override
  Future<Uint8List> generateQr(String text, int maxBytes) async {
    qrInputs.add(text);
    return Uint8List.fromList([3, 137, 80, 78, 71, 13, 10, 26, 10]);
  }

  @override
  Future<String?> scanQr() async => scanned;

  @override
  Future<VaultPreview> preview(
    String scope,
    Uint8List bytes,
    int page, {
    String? password,
  }) async {
    passwords.add(password);
    if (bytes.first == 1 && password != 'miau-test-only') {
      throw PlatformException(
        code: password == null
            ? 'pdf_password_required'
            : 'pdf_password_rejected',
      );
    }
    return VaultPreview(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4//8/AAX+Av4N70a4AAAAAElFTkSuQmCC',
      ),
      bytes.first == 1 ? 2 : 1,
    );
  }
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
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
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
      final unlock = find.widgetWithText(FilledButton, 'Desbloquear cofre');
      await tester.scrollUntilVisible(
        unlock.hitTestable(),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(unlock.hitTestable());
      await tester.pumpAndSettle();
      expect(find.text('Documento de teste'), findsNothing);
      expect(bridge.unlocks, 1);
      bridge.accepted = true;
      await tester.scrollUntilVisible(
        unlock.hitTestable(),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(unlock.hitTestable());
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Documento de teste'), 100);
      expect(find.text('Documento de teste'), findsOneWidget);
      final beforeLock = bridge.locks;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      expect(bridge.locks, greaterThan(beforeLock));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('Documento de teste'), findsNothing);
      expect(find.text('Cofre protegido'), findsOneWidget);
      expect(bridge.locks, greaterThan(0));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('URL, QR e PDF protegido passam pelo cofre, sem abrir links', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1600);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final store = MemoryVault();
    final bridge = TestBridge()..scanned = 'https://example.invalid/codigo';
    final record = Reservation(
      id: vaultId(),
      kind: ReservationKind.ticket,
      title: 'Ingresso sintético',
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
    Future<void> press(
      String label, {
      bool first = false,
      bool decode = false,
    }) async {
      final finder = first ? find.text(label).first : find.text(label);
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      expect(finder.hitTestable(), findsOneWidget);
      if (decode) {
        await tester.runAsync(() async {
          await tester.tap(finder.hitTestable());
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
      } else {
        await tester.tap(finder.hitTestable());
      }
      await tester.pumpAndSettle();
    }

    await press('Desbloquear cofre');
    await press('Abrir registro');
    await press('Importar por URL');
    await tester.enterText(
      find.byType(TextField),
      'https://example.invalid/arquivo.pdf',
    );
    await tester.pumpAndSettle();
    await press('Baixar e salvar');
    expect(bridge.urls, ['https://example.invalid/arquivo.pdf']);
    expect(store.attachments.length, 1);
    await press('Gerar QR');
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      'ABC123',
    );
    await press('Gerar e salvar');
    expect(bridge.qrInputs, ['ABC123']);
    expect(store.attachments.length, 2);
    final beforeScan = bridge.unlocks;
    await press('Escanear e salvar QR');
    expect(bridge.unlocks, beforeScan + 1);
    expect(bridge.qrInputs, ['ABC123', 'https://example.invalid/codigo']);
    expect(bridge.urls.length, 1); // Scanning a URL never opens it.
    expect(store.attachments.length, 3);
    await press('Abrir offline', first: true);
    expect(bridge.passwords.last, isNull);
    expect(find.text('Senha do PDF'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'errada');
    await tester.pumpAndSettle();
    await press('Abrir PDF');
    expect(find.textContaining('Senha incorreta'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'miau-test-only');
    await tester.pumpAndSettle();
    await press('Abrir PDF', decode: true);
    expect(find.text('Página 1 de 2'), findsOneWidget);
    await press('Próxima', decode: true);
    expect(find.text('Página 2 de 2'), findsOneWidget);
    expect(bridge.passwords.last, 'miau-test-only');
    await press('Fechar anexo');
    await press('Abrir offline', first: true);
    expect(
      bridge.passwords.last,
      isNull,
      reason: 'Senha esquecida ao fechar o documento',
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Senha do PDF'), findsNothing);
    expect(find.text('Cofre protegido'), findsOneWidget);
    expect(store.attachments.length, 3);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
}
