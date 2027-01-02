import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_sdk/miau_sdk.dart';
import 'package:miau_viagens/legal_page.dart';

class _Store implements MiauLegalStorage {
  final records = <MiauLegalScope, MiauLegalRecord>{};
  var reads = 0;
  var writes = 0;
  var failWrite = false;

  @override
  Future<MiauLegalRecord?> read(MiauLegalScope scope) async {
    reads++;
    return records[scope];
  }

  @override
  Future<void> write(MiauLegalScope scope, MiauLegalRecord record) async {
    if (failWrite) throw StateError('fixture storage unavailable');
    writes++;
    records[scope] = record;
  }
}

ViagensPublishedLegal _fixture(String terms, String privacy) =>
    ViagensPublishedLegal(
      documents: MiauLegalDocuments(
        termsVersion: terms,
        privacyVersion: privacy,
        termsUrl: Uri.parse('https://example.invalid/terms/$terms'),
        privacyUrl: Uri.parse('https://example.invalid/privacy/$privacy'),
      ),
      openDocument: (_) async => true,
    );

void main() {
  test(
    'legal storage refuses e-mail or another app as the account scope',
    () async {
      final storage = ViagensLegalStorage();
      await expectLater(
        storage.read((
          appId: 'miau-viagens',
          accountId: 'sample@example.invalid',
        )),
        throwsArgumentError,
      );
      await expectLater(
        storage.read((
          appId: 'another-app',
          accountId: '12345678-1234-1234-1234-123456789abc',
        )),
        throwsArgumentError,
      );
    },
  );

  test('secure storage adapter keeps independent account records', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final storage = ViagensLegalStorage();
    const a = (
      appId: 'miau-viagens',
      accountId: '12345678-1234-1234-1234-123456789abc',
    );
    const b = (
      appId: 'miau-viagens',
      accountId: '12345678-1234-1234-1234-123456789abd',
    );
    final date = DateTime.utc(2027, 1, 1);
    final record = MiauLegalRecord(
      termsVersion: 'fixture-1',
      termsAcceptedAt: date,
      privacyVersion: 'fixture-2',
      privacyAcknowledgedAt: date,
    );
    expect(await storage.read(a), isNull);
    await storage.write(a, record);
    expect((await storage.read(a))!.toJson(), record.toJson());
    expect(await storage.read(b), isNull);
    FlutterSecureStorage.setMockInitialValues({
      'viagens-legal-v1:${a.accountId}': 'malformed',
    });
    await expectLater(storage.read(a), throwsFormatException);
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets('release default cannot expose a draft or collect a record', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: ViagensLegalSettings())),
    );
    expect(find.byType(OutlinedButton), findsNothing);
    expect(find.byType(CheckboxListTile), findsNothing);
    expect(find.byType(MiauLegalForm), findsNothing);
  });

  testWidgets('guest can read unapproved drafts without fictitious consent', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final draft = File('docs/legal/privacidade-v1.md').readAsStringSync();
    expect(draft, contains('Rascunho para revisão'));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: ViagensLegalSettings(draftLoader: (_) async => draft),
          ),
        ),
      ),
    );
    final privacy = find.text('Aviso de Privacidade (rascunho)');
    await tester.ensureVisible(privacy);
    await tester.tap(privacy);
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Rascunho para revisão. Este documento ainda não está vigente.',
      ),
      findsOneWidget,
    );
    expect(find.byType(CheckboxListTile), findsNothing);
    expect(find.byKey(const ValueKey('miau-legal-continue')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('approved gate leaves guest data untouched', (tester) async {
    final store = _Store();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ViagensAccountLegalGate(
            published: _fixture('1', '1'),
            verifiedOwner: null,
            onUseAsGuest: () {},
            storage: store,
            child: const Text('Visitante'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Visitante'), findsOneWidget);
    expect(store.reads, 0);
    expect(store.writes, 0);
  });

  testWidgets(
    'acceptance requires both choices, isolates accounts and refreshes version',
    (tester) async {
      final store = _Store();
      Future<void> show(String owner, String terms) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ViagensAccountLegalGate(
                published: _fixture(terms, '1'),
                verifiedOwner: owner,
                onUseAsGuest: () {},
                storage: store,
                child: const Text('Área com conta'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      final terms = find.byKey(const ValueKey('miau-legal-terms'));
      final privacy = find.byKey(const ValueKey('miau-legal-privacy'));
      final continueButton = find.byKey(const ValueKey('miau-legal-continue'));

      await show('synthetic-A', '1');
      expect(find.text('Área com conta'), findsNothing);
      expect(tester.widget<FilledButton>(continueButton).onPressed, isNull);
      await tester.tap(terms);
      await tester.pump();
      expect(tester.widget<FilledButton>(continueButton).onPressed, isNull);
      await tester.tap(privacy);
      await tester.pump();
      store.failWrite = true;
      await tester.tap(continueButton);
      await tester.pumpAndSettle();
      expect(store.writes, 0);
      expect(find.text('Área com conta'), findsNothing);
      store.failWrite = false;
      await tester.tap(continueButton);
      await tester.pumpAndSettle();
      final scope = (appId: 'miau-viagens', accountId: 'synthetic-A');
      final original = store.records[scope]!;
      expect(store.writes, 1);
      expect(find.text('Área com conta'), findsOneWidget);

      await show('synthetic-B', '1');
      expect(find.text('Área com conta'), findsNothing);
      expect(tester.widget<CheckboxListTile>(terms).value, isFalse);
      expect(tester.widget<CheckboxListTile>(privacy).value, isFalse);
      expect(store.records.length, 1);

      await show('synthetic-A', '2');
      expect(find.text('Área com conta'), findsNothing);
      expect(tester.widget<CheckboxListTile>(terms).value, isFalse);
      expect(tester.widget<CheckboxListTile>(privacy).value, isTrue);
      await tester.tap(terms);
      await tester.pump();
      await tester.tap(continueButton);
      await tester.pumpAndSettle();
      expect(store.records[scope]!.termsVersion, '2');
      expect(
        store.records[scope]!.privacyAcknowledgedAt,
        original.privacyAcknowledgedAt,
      );
      expect(find.text('Área com conta'), findsOneWidget);
    },
  );
}
