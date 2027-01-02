import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_viagens/place_bridge.dart';
import 'package:miau_viagens/places.dart';
import 'package:miau_viagens/places_page.dart';

class MemoryPlaces implements PlaceStore {
  final places = <SavedPlace>[];
  final cache = <String, PlaceSearchCache>{};

  @override
  Future<List<SavedPlace>> listPlaces() async => List.of(places);
  @override
  Future<void> savePlace(SavedPlace place, {required bool editing}) async {
    places.removeWhere((p) => p.id == place.id);
    places.add(place);
  }

  @override
  Future<void> deletePlace(String id) async {
    places.removeWhere((p) => p.id == id);
  }

  @override
  Future<List<String>> listTripPlaces(int tripId) async => [];
  @override
  Future<void> linkTripPlace(int tripId, String id, bool linked) async {}
  @override
  Future<List<ActivityPin>> listActivityPins(int tripId) async => [];
  @override
  Future<void> linkActivityPin(
    int tripId,
    int activityId,
    String? placeId,
  ) async {}
  @override
  Future<PlaceSearchCache?> loadPlaceSearch(String query) async => cache[query];
  @override
  Future<void> savePlaceSearch(String query, PlaceSearchCache value) async {
    cache[query] = value;
  }

  @override
  Future<void> clearPlaceSearch() async {
    cache.clear();
  }
}

class FakePlacesBridge implements PlaceBridge {
  int searches = 0;
  List<MapPin>? openedPins;
  @override
  Future<List<PlaceMatch>> search(String query) async {
    searches++;
    return const [
      PlaceMatch('Museu de teste', 'Lisboa, Portugal', Coordinates(38.7, -9.1)),
    ];
  }

  @override
  Future<void> openMap(List<MapPin> pins, {required bool dark}) async {
    openedPins = List.of(pins);
  }

  @override
  Future<void> openExternal(Uri uri) async {}
}

void main() {
  testWidgets('mapa e ferramentas acessíveis sem lugares cadastrados', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final bridge = FakePlacesBridge();
    await tester.pumpWidget(
      MaterialApp(
        home: PlacesPage(store: MemoryPlaces(), bridge: bridge),
      ),
    );
    await tester.pumpAndSettle();
    final button = find.text('Ver no mapa');
    await tester.scrollUntilVisible(
      button,
      100,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(bridge.openedPins, isNotNull);
    expect(bridge.openedPins, isEmpty);
    expect(bridge.searches, 0);
  });

  testWidgets('busca explícita em 320dp e fonte 2x não salva automaticamente', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final store = MemoryPlaces();
    final bridge = FakePlacesBridge();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: PlacesPage(store: store, bridge: bridge),
      ),
    );
    await tester.pumpAndSettle();
    expect(bridge.searches, 0);
    final openSearch = find.text('Buscar endereço ou lugar');
    await tester.scrollUntilVisible(
      openSearch,
      100,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(openSearch);
    await tester.tap(openSearch);
    await tester.pumpAndSettle();
    expect(find.text('Buscar lugares'), findsOneWidget);
    final input = find.byType(TextField);
    await tester.scrollUntilVisible(
      input,
      100,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(input);
    await tester.enterText(input, 'Museu');
    await tester.pump();
    expect(bridge.searches, 0);
    final search = find.text('Buscar');
    await tester.scrollUntilVisible(
      search,
      100,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(search);
    await tester.tap(search);
    await tester.pumpAndSettle();
    expect(bridge.searches, 1);
    expect(store.places, isEmpty);
    final result = find.text('Revisar e salvar');
    await tester.scrollUntilVisible(
      result,
      100,
      scrollable: find.byType(Scrollable).first,
    );
    expect(result, findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
