import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_viagens/app.dart';
import 'package:miau_viagens/preferences.dart';
import 'package:miau_viagens/trips.dart';

class FakeStore implements PreferenceStore, TripStore {
  Preferences value = const Preferences();
  bool fail = false;
  final trips = <Trip>[];

  @override
  Future<List<Trip>> listTrips() async => List.of(trips);

  @override
  Future<Trip> saveTrip(Trip trip) async {
    final saved = trip.id == null ? trip.withId(trips.length + 1) : trip;
    trips.removeWhere((value) => value.id == saved.id);
    trips.add(saved);
    return saved;
  }

  @override
  Future<void> deleteTrip(int id) async {
    trips.removeWhere((value) => value.id == id);
  }

  @override
  Future<Preferences> load() async => value;

  @override
  Future<void> save(Preferences next) async {
    if (fail) throw StateError('Falha de gravação sintética');
    value = next;
  }
}

void main() {
  testWidgets('welcome, footer, temas e retomada a 320 dp / fonte 2x', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final store = FakeStore();
    await tester.pumpWidget(
      ViagensApp(store: store, initial: store.value, trips: store),
    );
    await tester.pumpAndSettle();
    final start = find.text('Começar como visitante');
    await tester.ensureVisible(start);
    expect(MediaQuery.textScalerOf(tester.element(start)).scale(12), 24);
    await tester.tap(start);
    await tester.pumpAndSettle();
    expect(store.value.welcomed, isTrue);
    expect(find.text('Próxima aventura'), findsOneWidget);
    expect(tester.takeException(), isNull);

    for (final tab in [1, 2, 3, 4, 0, 4]) {
      await tester.tap(find.byKey(ValueKey('tab-$tab')));
      await tester.pumpAndSettle();
      expect(store.value.tab, tab);
      expect(tester.takeException(), isNull);
    }

    await tester.tap(find.text('Aparência'));
    await tester.pumpAndSettle();
    final night = find.text('Noturno');
    await tester.ensureVisible(night);
    await tester.pumpAndSettle();
    expect(night.hitTestable(), findsOneWidget);
    await tester.tap(night.hitTestable());
    await tester.pumpAndSettle();
    expect(store.value.appearance, Appearance.night);
    expect(
      Theme.of(tester.element(find.byKey(const ValueKey('tab-4')))).brightness,
      Brightness.dark,
    );
    expect(tester.takeException(), isNull);
    final day = find.text('Diurno');
    await tester.ensureVisible(day);
    await tester.pumpAndSettle();
    expect(day.hitTestable(), findsOneWidget);
    await tester.tap(day.hitTestable());
    await tester.pumpAndSettle();
    expect(store.value.appearance, Appearance.day);
    expect(
      Theme.of(tester.element(find.byKey(const ValueKey('tab-4')))).brightness,
      Brightness.light,
    );

    final automatic = find.text('Automático');
    await tester.ensureVisible(automatic);
    await tester.pumpAndSettle();
    expect(automatic.hitTestable(), findsOneWidget);
    await tester.tap(automatic.hitTestable());
    await tester.pumpAndSettle();
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expect(
      Theme.of(tester.element(find.byKey(const ValueKey('tab-4')))).brightness,
      Brightness.dark,
    );

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      ViagensApp(store: store, initial: store.value, trips: store),
    );
    await tester.pumpAndSettle();
    expect(find.text('Aparência'), findsOneWidget);
    expect(store.value.tab, 4);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('cartão abre central de leitura e edição preserva a viagem', (
    tester,
  ) async {
    final store = FakeStore();
    store.value = const Preferences(welcomed: true);
    store.trips.add(
      const Trip(
        id: 1,
        title: 'Férias',
        destination: 'Lisboa',
        country: 'Portugal',
        kind: TripKind.international,
        status: TripStatus.planning,
        start: '2099-06-01',
        end: '2099-06-10',
      ),
    );
    await tester.pumpWidget(
      ViagensApp(store: store, initial: store.value, trips: store),
    );
    await tester.pumpAndSettle();
    final open = find.byKey(const ValueKey('trip-open-1'));
    await tester.ensureVisible(open);
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(find.text('Minha viagem'), findsOneWidget);
    expect(find.text('Férias'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.byTooltip('Editar viagem'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsWidgets);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Minha viagem'), findsOneWidget);
    expect(store.trips.single.title, 'Férias');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Próxima aventura'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('falha de persistência não avança o welcome', (tester) async {
    final store = FakeStore()..fail = true;
    await tester.pumpWidget(
      ViagensApp(store: store, initial: store.value, trips: store),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Começar como visitante'));
    await tester.pumpAndSettle();
    expect(store.value.welcomed, isFalse);
    expect(
      find.textContaining('A escolha anterior foi mantida'),
      findsOneWidget,
    );
    store.fail = false;
    await tester.tap(find.text('Começar como visitante'));
    await tester.pumpAndSettle();
    expect(store.value.welcomed, isTrue);
    await tester.pumpWidget(const SizedBox());
  });
}
