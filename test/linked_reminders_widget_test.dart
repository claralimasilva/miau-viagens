import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_viagens/itinerary.dart';
import 'package:miau_viagens/linked_reminders.dart';
import 'package:miau_viagens/reservations.dart';
import 'package:miau_viagens/travel_mode.dart';
import 'package:miau_viagens/travel_page.dart';
import 'package:miau_viagens/trips.dart';

import 'linked_reminders_test.dart' show FakeTravelBridge, fakeResolve;

class TravelTestBridge extends FakeTravelBridge {
  @override
  Future<String?> civilDay(String zone, DateTime instant) async =>
      civilIso(instant);
}

class TravelTestStore
    implements TravelModeStore, ItineraryStore, LinkedReminderStore {
  final links = <LinkedReminder>[];
  LinkedReminderSource? lastSource;
  final selected = const ItineraryActivity(
    id: 7,
    tripId: 1,
    day: '2030-02-01',
    title: 'Visita ao museu',
    kind: ActivityKind.attraction,
    minute: 540,
    zone: 'UTC',
  );

  @override
  Future<Map<String, dynamic>?> loadTravelData(int tripId, String key) async =>
      key == 'zone' ? {'zone': 'UTC'} : null;
  @override
  Future<void> saveTravelData(
    int tripId,
    String key,
    Map<String, Object?> value,
  ) async {}
  @override
  Future<List<ItineraryActivity>> listActivities(int tripId) async => [
    selected,
  ];
  @override
  Future<ItineraryActivity> saveActivity(ItineraryActivity activity) async =>
      activity;
  @override
  Future<void> deleteActivity(int tripId, int id) async {}
  @override
  Future<void> reorderActivities(int tripId, String day, List<int> ids) async {}
  @override
  Future<List<LinkedReminder>> listLinkedReminders(int tripId) async =>
      List.of(links);
  @override
  Future<LinkedReminder> saveLinkedReminder(
    LinkedReminderSource source, {
    required int leadMinutes,
    int? localMinute,
    String? zone,
  }) async {
    lastSource = source;
    final moment = await fakeResolve(source.day, source.minute!, source.zone!);
    final link = LinkedReminder(
      key: newLinkedReminderKey(source.tripId, source.category),
      tripId: source.tripId,
      category: source.category,
      sourceId: source.id,
      leadMinutes: leadMinutes,
      triggerAt: moment!.subtract(Duration(minutes: leadMinutes)),
    );
    links.add(link);
    return link;
  }

  @override
  Future<void> deleteLinkedReminder(int tripId, String key) async {
    links.removeWhere((link) => link.key == key);
  }

  @override
  Future<void> saveProtectedReservation(
    int tripId,
    VaultEnvelope envelope,
    ProtectedReminderTiming timing, {
    required bool editing,
  }) async {}
}

void main() {
  testWidgets(
    '320dp / 2x: source CTA creates linked reminder, not editable copy',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      // The precision card has its own native channel, separate from the injected alarm bridge.
      const channel = MethodChannel('br.com.miau.viagens/travel');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'precision') {
          return {'requested': false, 'available': false, 'mode': 'inexact'};
        }
        throw StateError('Unexpected native method: ${call.method}');
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final store = TravelTestStore();
      final bridge = TravelTestBridge();
      const current = Trip(
        id: 1,
        title: 'Viagem',
        destination: 'Lisboa',
        country: 'Portugal',
        kind: TripKind.international,
        status: TripStatus.planning,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: TravelPage(trip: current, store: store, bridge: bridge),
        ),
      );
      await tester.pumpAndSettle();
      final create = find.widgetWithText(TextButton, 'Criar lembrete');
      await tester.scrollUntilVisible(
        create.hitTestable(),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(create.hitTestable());
      await tester.pumpAndSettle();
      final date = find.text('Data do compromisso: 01/02/2030');
      await tester.scrollUntilVisible(
        date,
        100,
        scrollable: find.byType(Scrollable).first,
      );
      expect(date, findsOneWidget);
      final hour = find.text('Horário local: 09:00');
      await tester.scrollUntilVisible(
        hour,
        100,
        scrollable: find.byType(Scrollable).first,
      );
      expect(hour, findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      final schedule = find.widgetWithText(
        FilledButton,
        'Agendar e permitir notificações',
      );
      await tester.scrollUntilVisible(
        schedule.hitTestable(),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(schedule.hitTestable());
      await tester.pumpAndSettle();
      expect(store.lastSource?.id, '7');
      expect(store.links.single.triggerAt, DateTime.utc(2030, 2, 1, 8));
      expect(bridge.alarms.keys.single, startsWith('linked:1:itinerary:'));
      final card = find.text('Roteiro · Vinculado');
      await tester.scrollUntilVisible(
        card,
        170,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Visita ao museu'), findsWidgets);
      final cancel = find.widgetWithText(TextButton, 'Cancelar vínculo');
      await tester.scrollUntilVisible(
        cancel.hitTestable(),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      await Scrollable.ensureVisible(tester.element(cancel), alignment: .5);
      await tester.pump(const Duration(milliseconds: 350));
      expect(cancel.hitTestable(), findsOneWidget);
      await tester.tap(cancel.hitTestable());
      await tester.pumpAndSettle();
      expect(store.links, isEmpty);
      expect(bridge.alarms, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
