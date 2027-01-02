import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_viagens/calendar_sync.dart';
import 'package:miau_viagens/calendar_sync_page.dart';
import 'package:miau_viagens/itinerary.dart';
import 'package:miau_viagens/trips.dart';

const trip = Trip(
  id: 1,
  title: 'Tallinn',
  destination: 'Tallinn',
  country: 'Estônia',
  kind: TripKind.international,
  status: TripStatus.planning,
  start: '2027-07-01',
  end: '2027-07-10',
);
const local = ItineraryActivity(
  id: 5,
  tripId: 1,
  day: '2027-07-02',
  title: 'Museu',
  kind: ActivityKind.attraction,
  notes: 'Privado',
);

class MemoryLinks implements CalendarLinkStorage {
  List<CalendarLink> saved = [];
  @override
  Future<List<CalendarLink>> read() async => saved;
  @override
  Future<void> write(List<CalendarLink> links) async {
    saved = [...links];
  }
}

class FakeStore implements TripStore, ItineraryStore, CalendarItineraryStore {
  ItineraryActivity? item = local;
  @override
  Future<List<Trip>> listTrips() async => [trip];
  @override
  Future<List<ItineraryActivity>> listActivities(int id) async =>
      item == null ? [] : [item!];
  @override
  Future<ItineraryActivity> saveActivity(ItineraryActivity a) async =>
      item = a.withIdentity(a.id ?? 7, 0);
  @override
  Future<bool> saveCalendarActivityIfUnchanged(
    ItineraryActivity expected,
    ItineraryActivity next,
  ) async {
    if (!identical(item, expected)) return false;
    item = next;
    return true;
  }

  @override
  Future<void> deleteActivity(int tripId, int id) async {
    item = null;
  }

  @override
  Future<Trip> saveTrip(Trip trip) async => trip;
  @override
  Future<void> deleteTrip(int id) async {}
  @override
  Future<void> reorderActivities(int tripId, String day, List<int> ids) async {}
}

class FakeProvider implements CalendarProvider {
  CalendarValue? current;
  int creates = 0, updates = 0;
  bool failAfterCreate = false, permission = true;
  @override
  Future<bool> allowed({bool request = false}) async => permission;
  @override
  Future<List<CalendarChoice>> calendars() async => const [
    CalendarChoice('agenda', 'Agenda autorizada'),
  ];
  @override
  Future<List<CalendarRemote>> events(
    String calendar,
    int from,
    int to,
  ) async => [await read(calendar, 9)];
  @override
  Future<CalendarRemote> create(String calendar, CalendarValue value) async {
    creates++;
    current = value;
    if (failAfterCreate) throw StateError('lost response');
    return read(calendar, 9);
  }

  @override
  Future<CalendarRemote> read(String calendar, int event) async =>
      current == null
      ? const CalendarRemote('missing')
      : CalendarRemote('ok', id: 9, value: current);
  @override
  Future<CalendarRemote> update(
    String calendar,
    int event,
    CalendarValue old,
    CalendarValue value,
  ) async {
    if (current?.fingerprint != old.fingerprint) {
      return const CalendarRemote('conflict');
    }
    updates++;
    current = value;
    return read(calendar, event);
  }

  @override
  Future<CalendarValue> localValue(ItineraryActivity item) async {
    final date = parseCivilDate(item.day)!;
    return CalendarValue(
      title: item.title,
      place: item.place,
      start: date.millisecondsSinceEpoch,
      end: date.add(const Duration(days: 1)).millisecondsSinceEpoch,
      zone: 'UTC',
      allDay: true,
      day: item.day,
      minute: 0,
    );
  }
}

ItineraryActivity titled(String name) => ItineraryActivity(
  id: local.id,
  tripId: local.tripId,
  day: local.day,
  title: name,
  kind: local.kind,
  notes: local.notes,
);

void main() {
  late CalendarSync sync;
  late FakeProvider provider;
  late FakeStore store;
  late MemoryLinks storage;
  setUp(() {
    provider = FakeProvider();
    store = FakeStore();
    storage = MemoryLinks();
    sync = CalendarSync(provider: provider, storage: storage);
  });

  test(
    'explicit link is persistent; repeated export does not duplicate',
    () async {
      await sync.export(local, 'agenda');
      final next = CalendarSync(provider: provider, storage: storage);
      await next.export(local, 'agenda');
      expect(provider.creates, 1);
      expect(next.links.single.status, 'linked');
      expect(next.links.single.toJson().toString(), isNot(contains('Privado')));
    },
  );

  test(
    'upload and download edits without loop or overwriting personal notes',
    () async {
      await sync.export(local, 'agenda');
      store.item = titled('Museu novo');
      await sync.synchronize(store, store);
      expect(provider.current!.title, 'Museu novo');
      expect(provider.updates, 1);
      provider.current = await provider.localValue(
        titled('Alterado na agenda'),
      );
      await sync.synchronize(store, store);
      expect(store.item!.title, 'Alterado na agenda');
      expect(store.item!.notes, 'Privado');
      await sync.synchronize(store, store);
      expect(provider.updates, 1);
    },
  );

  test('two-sided edit creates conflict; explicit choice resolves', () async {
    await sync.export(local, 'agenda');
    store.item = titled('Roteiro');
    provider.current = await provider.localValue(titled('Agenda'));
    await sync.synchronize(store, store);
    expect(sync.links.single.status, 'conflict');
    expect(store.item!.title, 'Roteiro');
    expect(provider.current!.title, 'Agenda');
    await sync.synchronize(
      store,
      store,
      selected: sync.links.single,
      preferCalendar: true,
    );
    expect(store.item!.title, 'Agenda');
    expect(sync.links.single.status, 'linked');
  });

  test(
    'missing remote and local never recreate or delete the other copy',
    () async {
      await sync.export(local, 'agenda');
      provider.current = null;
      await sync.synchronize(store, store);
      expect(sync.links.single.status, 'missing');
      expect(store.item, local);
      expect(provider.creates, 1);
      provider.current = await provider.localValue(local);
      store.item = null;
      await sync.synchronize(store, store);
      expect(sync.links.single.status, 'localMissing');
      expect(provider.current, isNotNull);
    },
  );

  test(
    'lost create response is pending and never automatically retries',
    () async {
      provider.failAfterCreate = true;
      await sync.export(local, 'agenda');
      expect(sync.links.single.status, 'pending');
      final restarted = CalendarSync(provider: provider, storage: storage);
      await restarted.synchronize(store, store);
      await restarted.export(local, 'agenda');
      expect(provider.creates, 1);
    },
  );

  test(
    'import selected event once; permission revocation blocks editing',
    () async {
      provider.current = await provider.localValue(titled('Evento existente'));
      final event = await provider.read('agenda', 9);
      await sync.importEvent(trip, 'agenda', event, store);
      expect(store.item!.title, 'Evento existente');
      expect(provider.creates, 0);
      await sync.importEvent(trip, 'agenda', event, store);
      expect(sync.links.length, 1);
      provider.permission = false;
      provider.current = await provider.localValue(titled('Alterado'));
      await sync.synchronize(store, store);
      expect(store.item!.title, 'Evento existente');
      expect(sync.error, contains('desativado'));
    },
  );

  testWidgets(
    'opt-in page fits 320dp / 2x and does not request permission on open',
    (tester) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: CalendarSyncPage(
            trips: const [trip],
            store: store,
            tripStore: store,
            sync: sync,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final choice = find.text('Permitir e escolher agenda');
      await tester.scrollUntilVisible(choice, 180);
      await tester.ensureVisible(choice);
      await tester.pumpAndSettle();
      await tester.tap(choice);
      await tester.pumpAndSettle();
      expect(find.text('Escolher agenda Google'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(provider.creates, 0);
    },
  );
}
