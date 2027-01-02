import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_viagens/app.dart';
import 'package:miau_viagens/preferences.dart';
import 'package:miau_viagens/travel_mode.dart';
import 'package:miau_viagens/travel_page.dart';
import 'package:miau_viagens/trips.dart';

import 'app_test.dart' show FakeStore;

class _TravelStore extends FakeStore implements TravelModeStore {
  @override
  Future<Map<String, dynamic>?> loadTravelData(int tripId, String key) async =>
      null;

  @override
  Future<void> saveTravelData(
    int tripId,
    String key,
    Map<String, Object?> value,
  ) async {}
}

void main() {
  testWidgets('cold tap and warm tap during route open drain on return', (
    tester,
  ) async {
    final store = _TravelStore()
      ..value = const Preferences(welcomed: true)
      ..trips.addAll([
        const Trip(
          id: 1,
          title: 'Primeira viagem',
          destination: 'Fortaleza',
          country: 'Brasil',
          kind: TripKind.national,
          status: TripStatus.confirmed,
        ),
        const Trip(
          id: 2,
          title: 'Segunda viagem',
          destination: 'Tallinn',
          country: 'Estônia',
          kind: TripKind.international,
          status: TripStatus.confirmed,
        ),
      ]);
    const channel = MethodChannel('br.com.miau.viagens/travel');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    Map<String, dynamic>? pending = {'tripId': 1, 'category': 'general'};
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'tap':
          final value = pending;
          pending = null;
          return value;
        case 'allowed':
          return true;
        case 'list':
          return <Object?>[];
        case 'retain':
          return null;
        case 'precision':
        case 'reconcile':
          return {'requested': false, 'available': false, 'mode': 'inexact'};
        default:
          throw StateError('Unexpected native call');
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      ViagensApp(store: store, initial: store.value, trips: store),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<TravelPage>(find.byType(TravelPage)).trip.id, 1);

    pending = {'tripId': 2, 'category': 'general'};
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('tapReady'),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();
    expect(tester.widget<TravelPage>(find.byType(TravelPage)).trip.id, 1);
    Navigator.of(tester.element(find.byType(TravelPage))).pop();
    await tester.pumpAndSettle();
    // Do not wait for the one-minute UI clock or require another app resume.
    expect(tester.widget<TravelPage>(find.byType(TravelPage)).trip.id, 2);
    expect(pending, isNull);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
