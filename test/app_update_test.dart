import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miau_viagens/app_update.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('br.com.miau.viagens/update-test');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late AppUpdates updates;
  late DateTime now;
  late List<String> calls;
  late Map<String, Object> feed;
  late String installerResponse;
  late bool networkFailure;
  late Completer<String>? pendingDownload;

  setUp(() {
    now = DateTime(2027, 1, 1, 12);
    calls = [];
    feed = {
      'version': '0.1.2',
      'versionCode': 1002,
      'published': true,
      'downloaded': false,
      'checkedAt': now.millisecondsSinceEpoch,
    };
    installerResponse = 'permission';
    networkFailure = false;
    pendingDownload = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'installed':
          return {'version': '0.1.1', 'versionCode': 1001};
        case 'check':
          if (networkFailure) throw PlatformException(code: 'update');
          return feed;
        case 'download':
          expect(call.arguments['versionCode'], 1002);
          final pending = pendingDownload;
          if (pending != null) return pending.future;
          return 'downloaded';
        case 'install':
          expect(call.arguments['versionCode'], 1002);
          return installerResponse;
      }
      throw MissingPluginException();
    });
    updates = AppUpdates(channel: channel, now: () => now);
  });

  tearDown(() {
    updates.dispose();
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('respeita cache, atualização manual e falha offline', () async {
    await updates.check();
    expect(updates.availableCode, 1002);
    expect(updates.downloaded, isFalse);
    expect(calls, ['installed', 'check']);
    await updates.check();
    expect(calls, ['installed', 'check']);
    networkFailure = true;
    await updates.check(manual: true);
    expect(updates.availableCode, 1002);
    expect(updates.message, contains('offline'));
    now = now.add(const Duration(minutes: 14));
    await updates.check();
    expect(calls.where((call) => call == 'check').length, 2);
    now = now.add(const Duration(minutes: 2));
    networkFailure = false;
    await updates.check();
    expect(calls.where((call) => call == 'check').length, 3);
    expect(calls, isNot(contains('download')));
    expect(calls, isNot(contains('install')));
  });

  test('canal sem publicação e versão anterior instalada', () async {
    feed = {
      'version': '',
      'versionCode': 0,
      'published': false,
      'downloaded': false,
      'checkedAt': now.millisecondsSinceEpoch,
    };
    await updates.check(manual: true);
    expect(updates.availableCode, isNull);
    expect(updates.message, contains('ainda não publicou'));
    feed = {
      'version': '0.1.0',
      'versionCode': 1000,
      'published': true,
      'downloaded': false,
      'checkedAt': now.millisecondsSinceEpoch,
    };
    await updates.check(manual: true);
    expect(updates.availableCode, isNull);
    expect(updates.message, contains('anterior'));
    await updates.download();
    await updates.install();
    expect(calls, isNot(contains('download')));
    expect(calls, isNot(contains('install')));
  });

  test('dupla ação não repete download, autorização preserva APK', () async {
    await updates.check();
    pendingDownload = Completer<String>();
    final first = updates.download();
    final second = updates.download();
    await second;
    expect(calls.where((call) => call == 'download').length, 1);
    pendingDownload!.complete('downloaded');
    await first;
    expect(updates.downloaded, isTrue);
    expect(calls, isNot(contains('install')));
    await updates.install();
    expect(updates.message, contains('Autorize'));
    expect(updates.downloaded, isTrue);
    installerResponse = 'installer';
    await updates.install();
    expect(updates.message, contains('Confirme'));
    expect(calls.where((call) => call == 'download').length, 1);
  });

  testWidgets('Ajustes a 320 dp / texto 2x e temas: ações explícitas', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    Future<void> mount(ThemeData theme) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: ListView(
              padding: const EdgeInsets.all(20),
              children: [UpdateSettings(controller: updates)],
            ),
          ),
        ),
      );
      await tester.pump();
    }

    await mount(ThemeData.light());
    await tester.tap(find.text('Verificar atualizações'));
    await tester.pumpAndSettle();
    expect(find.text('Versão 0.1.2 disponível.'), findsOneWidget);
    await tester.ensureVisible(find.text('Baixar APK'));
    await tester.tap(find.text('Baixar APK'));
    await tester.pumpAndSettle();
    expect(calls, isNot(contains('install')));
    expect(tester.takeException(), isNull);
    await mount(ThemeData.dark());
    await tester.scrollUntilVisible(
      find.text('Instalar atualização').hitTestable(),
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Instalar atualização').hitTestable());
    await tester.pumpAndSettle();
    expect(find.textContaining('Autorize'), findsOneWidget);
    expect(find.text('Instalar atualização'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
