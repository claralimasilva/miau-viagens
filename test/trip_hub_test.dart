import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_viagens/trip_pages.dart';
import 'package:miau_viagens/trips.dart';

void main() {
  testWidgets('central 320 dp / 2x mantém ações e volta ao contexto', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    const trip = Trip(
      id: 1,
      title: 'Viagem com nome comprido',
      destination: 'Lisboa',
      country: 'Portugal',
      kind: TripKind.international,
      status: TripStatus.planning,
    );
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: TripHubPage(
          trip: trip,
          latest: () => trip,
          edit: (_) async {},
          actions: [
            TripHubAction('Roteiro', Icons.calendar_today_outlined, (_) async {
              calls++;
            }),
            TripHubAction(
              'Reservas',
              Icons.confirmation_number_outlined,
              (_) async {},
            ),
          ],
          travel: (_) async {},
          share: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Roteiro'), 150);
    await tester.tap(find.text('Roteiro'));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.text('Minha viagem'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
