import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_viagens/itinerary.dart';
import 'package:miau_viagens/itinerary_page.dart';
import 'package:miau_viagens/trips.dart';

class TestItinerary implements ItineraryStore {
  final items = <ItineraryActivity>[];
  List<int>? lastOrder;

  @override
  Future<List<ItineraryActivity>> listActivities(int tripId) async =>
      List.of(items);

  @override
  Future<ItineraryActivity> saveActivity(ItineraryActivity activity) async {
    final saved = activity.withIdentity(1, 0);
    items.add(saved);
    return saved;
  }

  @override
  Future<void> deleteActivity(int tripId, int id) async {
    items.removeWhere((item) => item.id == id);
  }

  @override
  Future<void> reorderActivities(int tripId, String day, List<int> ids) async {
    lastOrder = List.of(ids);
  }
}

void main() {
  testWidgets('roteiro vazio, editor e calendário em 320 dp com fonte 2x', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final store = TestItinerary();
    await tester.pumpWidget(
      MaterialApp(
        home: ItineraryPage(
          trip: const Trip(
            id: 1,
            title: 'Viagem',
            destination: 'Lisboa',
            country: 'Portugal',
            kind: TripKind.international,
            status: TripStatus.planning,
            start: '2027-07-10',
            end: '2027-07-20',
          ),
          store: store,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final add = find.text('Adicionar atividade');
    await tester.ensureVisible(add);
    await tester.pumpAndSettle();
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(find.text('Nova atividade'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'Museu');
    final save = find.byKey(const ValueKey('save-activity'));
    await tester.testTextInput.receiveAction(TextInputAction.done);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      save.hitTestable(),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(save.hitTestable(), findsOneWidget);
    await tester.tap(save.hitTestable());
    await tester.pumpAndSettle();
    expect(store.items.single.title, 'Museu');
    final calendar = find.text('Calendário');
    await tester.scrollUntilVisible(
      calendar.hitTestable(),
      -180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(calendar.hitTestable(), findsOneWidget);
    await tester.tap(calendar.hitTestable());
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('calendar-10')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reordena pelo gesto e pelos botões sem deslocar duas posições', (
    tester,
  ) async {
    final store = TestItinerary();
    for (var i = 0; i < 3; i++) {
      store.items.add(
        ItineraryActivity(
          id: i + 1,
          tripId: 1,
          day: '2027-07-10',
          title: 'Atividade ${i + 1}',
          kind: ActivityKind.attraction,
          position: i,
        ),
      );
    }
    await tester.pumpWidget(
      MaterialApp(
        home: ItineraryPage(
          trip: const Trip(
            id: 1,
            title: 'Viagem',
            destination: 'Lisboa',
            country: 'Portugal',
            kind: TripKind.international,
            status: TripStatus.planning,
            start: '2027-07-10',
            end: '2027-07-20',
          ),
          store: store,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final list = tester.widget<ReorderableListView>(
      find.byType(ReorderableListView),
    );
    list.onReorderItem!(0, 2);
    await tester.pumpAndSettle();
    expect(store.lastOrder, [2, 3, 1]);
    final down = find.widgetWithText(TextButton, 'Descer').first;
    await tester.ensureVisible(down);
    await tester.pumpAndSettle();
    await tester.tap(down);
    await tester.pumpAndSettle();
    expect(store.lastOrder, [3, 2, 1]);
    expect(tester.takeException(), isNull);
  });
}
