import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_viagens/travel_precision.dart';

void main() {
  test('precisão só indica exata se a permissão e opção estiverem ativas', () {
    expect(
      ReminderPrecision.fromMap({
        'requested': true,
        'available': true,
        'mode': 'exact',
      }).exact,
      isTrue,
    );
    expect(
      ReminderPrecision.fromMap({
        'requested': true,
        'available': false,
        'mode': 'inexact',
      }).exact,
      isFalse,
    );
    expect(
      () => ReminderPrecision.fromMap({
        'requested': true,
        'available': false,
        'mode': 'exact',
      }),
      throwsStateError,
    );
  });

  for (final dark in [false, true]) {
    testWidgets('precisão contextual e retorno do Android: dark=$dark', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 711);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      const channel = MethodChannel('br.com.miau.viagens/travel');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var requested = false;
      var granted = false;
      var settings = 0;
      var pending = false;
      final calls = <String>[];
      Map<String, Object> current() => {
        'requested': requested,
        'available': granted,
        'mode': requested && granted ? 'exact' : 'inexact',
        'recoveryPending': pending,
      };
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        switch (call.method) {
          case 'precision':
            return current();
          case 'setPrecise':
            requested = call.arguments as bool;
            return current();
          case 'reconcile':
            pending = false;
            return current();
          case 'exactSettings':
            settings++;
            return true;
          default:
            throw StateError('Unexpected call');
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      await tester.pumpWidget(
        MaterialApp(
          theme: dark ? ThemeData.dark() : ThemeData.light(),
          home: const Scaffold(
            body: SafeArea(
              child: SingleChildScrollView(child: TravelPrecisionCard()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(calls, ['precision']);
      final toggle = find.byType(SwitchListTile);
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
      expect(find.textContaining('Horário aproximado'), findsOneWidget);
      expect(find.text('Permitir alarmes exatos'), findsNothing);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(settings, 0);
      expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
      expect(find.textContaining('continuam aproximados'), findsOneWidget);
      final action = find.text('Permitir alarmes exatos');
      await tester.ensureVisible(action);
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(settings, 1);

      granted = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.textContaining('Horário exato permitido'), findsOneWidget);
      expect(find.text('Permitir alarmes exatos'), findsNothing);

      granted = false;
      pending = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.textContaining('continuam aproximados'), findsOneWidget);
      expect(settings, 1);
      final recover = find.text('Recuperar lembretes');
      await tester.ensureVisible(recover);
      await tester.tap(recover);
      await tester.pumpAndSettle();
      expect(pending, isFalse);
      expect(recover, findsNothing);
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(requested, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
