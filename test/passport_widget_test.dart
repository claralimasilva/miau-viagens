import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_viagens/passport.dart';
import 'package:miau_viagens/passport_page.dart';
import 'package:miau_viagens/trips.dart';

class FakePassport implements PassportStore {
  @override
  Future<List<PassportVisit>> listPassportVisits() async => [
    const PassportVisit(
      id: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      tripId: 1,
      day: '2026-06-01',
      country: 'Portugal',
      city: 'Lisboa',
    ),
  ];
  @override
  Future<void> savePassportVisit(
    PassportVisit v, {
    required bool editing,
  }) async {}
  @override
  Future<void> deletePassportVisit(String id) async {}
}

void main() {
  testWidgets('passaporte reflow 320dp and 2x', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    const channel = MethodChannel('br.com.miau.viagens/passport-widget');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'enabled') return false;
      if (call.method == 'publish') return null;
      throw StateError('Unexpected native method: ${call.method}');
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: PassportPage(
          store: FakePassport(),
          trips: const [
            Trip(
              id: 1,
              title: 'Viagem',
              destination: 'Lisboa',
              country: 'Portugal',
              kind: TripKind.international,
              status: TripStatus.planning,
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Meu passaporte'), findsOneWidget);
    final register = find.widgetWithText(FilledButton, 'Registrar visita');
    await tester.scrollUntilVisible(register, 120);
    expect(tester.widget<FilledButton>(register).onPressed, isNotNull);
    await tester.scrollUntilVisible(find.text('Lisboa'), 150);
    expect(find.text('Lisboa'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
