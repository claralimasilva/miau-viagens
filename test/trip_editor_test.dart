import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_viagens/trip_pages.dart';
import 'package:miau_viagens/trips.dart';

class MemoryTrips implements TripStore {
  Trip? saved;
  bool fail = false;

  @override
  Future<List<Trip>> listTrips() async => [if (saved != null) saved!];

  @override
  Future<Trip> saveTrip(Trip trip) async {
    if (fail) throw StateError('Falha sintética');
    return saved = trip.withId(1);
  }

  @override
  Future<void> deleteTrip(int id) async => saved = null;
}

void main() {
  testWidgets('editor mantém dados em erro, salva a 320 dp e fonte 2x', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final store = MemoryTrips()..fail = true;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () => Navigator.of(context).push<TripChange>(
                MaterialPageRoute(
                  builder: (_) => TripEditor(store: store),
                ),
              ),
              child: const Text('Abrir editor'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir editor'));
    await tester.pumpAndSettle();
    final title = find.byKey(const ValueKey('title'));
    final destination = find.byKey(const ValueKey('destination'));
    final save = find.byKey(const ValueKey('save-trip'));
    await tester.ensureVisible(title);
    await tester.enterText(title, 'Férias');
    await tester.ensureVisible(destination);
    await tester.enterText(destination, 'Fortaleza');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(store.saved, isNull);
    expect(find.textContaining('dados digitados'), findsOneWidget);
    store.fail = false;
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(store.saved?.title, 'Férias');
    expect(store.saved?.destination, 'Fortaleza');
    expect(find.text('Abrir editor'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
