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
    expect(find.text('Registrar visita'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Lisboa'), 150);
    expect(find.text('Lisboa'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
