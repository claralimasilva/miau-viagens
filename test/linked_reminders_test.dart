import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miau_viagens/itinerary.dart';
import 'package:miau_viagens/linked_reminders.dart';
import 'package:miau_viagens/preferences.dart';
import 'package:miau_viagens/reservations.dart';
import 'package:miau_viagens/travel_bridge.dart';
import 'package:miau_viagens/travel_mode.dart';
import 'package:miau_viagens/trips.dart';

const trip = Trip(
  title: 'Viagem',
  destination: 'Lisboa',
  country: 'Portugal',
  kind: TripKind.international,
  status: TripStatus.planning,
);
final fixedNow = DateTime.utc(2027, 1, 1);

Future<DateTime?> fakeResolve(String day, int minute, String zone) async {
  if (zone == 'Invalid/DST' || minute == 123) return null;
  final offset = switch (zone) {
    'UTC' => 0,
    'UTC+02:00' => 2,
    'UTC-03:00' => -3,
    _ => throw StateError('Resolver unavailable'),
  };
  return DateTime.parse('${day}T00:00:00Z')
      .add(Duration(minutes: minute - offset * 60));
}

LocalDatabase dbFor(NativeDatabase executor) => LocalDatabase(
  executor,
  reminderResolver: fakeResolve,
  reminderNow: () => fixedNow,
);

ItineraryActivity activity(
  int tripId, {
  int? id,
  String day = '2030-02-01',
  int? minute = 540,
  String zone = '',
  String title = 'Museu',
}) => ItineraryActivity(
  id: id,
  tripId: tripId,
  day: day,
  title: title,
  kind: ActivityKind.attraction,
  minute: minute,
  zone: zone,
);
LinkedReminderSource selection(ItineraryActivity a, String zone) =>
    LinkedReminderSource(
      tripId: a.tripId,
      category: ReminderCategory.itinerary,
      id: a.id.toString(),
      day: a.day,
      minute: a.minute,
      zone: zone,
    );
VaultEnvelope envelope(String id, int fill) {
  final bytes = Uint8List(60)..fillRange(0, 60, fill);
  bytes[0] = 1;
  return VaultEnvelope(id, bytes);
}

LinkedReminderSource protectedSource(
  int tripId,
  VaultEnvelope item,
  ReminderCategory category,
  String day,
) => LinkedReminderSource(
  tripId: tripId,
  category: category,
  id: item.id,
  day: day,
  protectedDigest: sha256.convert(item.bytes).toString(),
);

class FakeTravelBridge extends TravelBridge {
  final alarms = <String, TripReminder>{};
  int schedules = 0;
  int removes = 0;
  bool failRead = false, failSchedule = false;
  @override
  Future<List<TripReminder>> list(int tripId) async {
    if (failRead) throw StateError('read failed');
    return alarms.values.where((a) => a.tripId == tripId).toList();
  }

  @override
  Future<void> schedule(TripReminder reminder) async {
    if (failSchedule) throw StateError('scheduling failed');
    schedules++;
    alarms[reminder.key] = reminder;
  }

  @override
  Future<void> remove(String key) async {
    removes++;
    alarms.remove(key);
  }

  @override
  Future<DateTime?> resolve(String day, int minute, String zone) =>
      fakeResolve(day, minute, zone);
  @override
  Future<bool> permission({bool request = false}) async => true;
}

void main() {
  test('source edits follow date/time and inherited zone, use stable keys, preserve manual alarms', () async {
    final db = dbFor(NativeDatabase.memory());
    addTearDown(db.close);
    final id = (await db.saveTrip(trip)).id!;
    final other = (await db.saveTrip(trip)).id!;
    await db.saveTravelData(id, 'zone', {'zone': 'UTC'});
    final a = await db.saveActivity(activity(id));
    final b = await db.saveActivity(
      activity(id, zone: 'UTC-03:00', title: 'Outra'),
    );
    final native = FakeTravelBridge();
    final sync = LinkedReminderCoordinator(db, native);
    final manual = TripReminder(
      manualReminderKey(
        id,
        ReminderCategory.itinerary,
        DateTime.utc(2030, 2, 1, 8),
      ),
      id,
      ReminderCategory.itinerary,
      DateTime.utc(2030, 2, 1, 8),
    );
    await native.schedule(manual);
    expect(await sync.create(selection(a, 'UTC'), leadMinutes: 60), isTrue);
    final first = (await db.listLinkedReminders(id)).single;
    expect(first.triggerAt, manual.at);
    expect(isLinkedReminderKey(first.key), isTrue);
    expect(first.key, isNot(manual.key));
    expect(await sync.create(selection(a, 'UTC'), leadMinutes: 60), isTrue);
    expect((await db.listLinkedReminders(id)).single.key, first.key);
    expect(await sync.create(selection(a, 'UTC'), leadMinutes: 180), isTrue);
    expect(
      await sync.create(selection(b, 'UTC-03:00'), leadMinutes: 60),
      isTrue,
    );
    final explicit = (await db.listLinkedReminders(id))
        .singleWhere((l) => l.sourceId == b.id.toString());
    expect(explicit.triggerAt, DateTime.utc(2030, 2, 1, 11));
    final moved = activity(id, id: a.id, day: '2030-02-03', minute: 660);
    await sync.change(
      id,
      (link) => link.sourceId == a.id.toString(),
      () => db.saveActivity(moved),
    );
    final changed = (await db.listLinkedReminders(id))
        .singleWhere((l) => l.key == first.key);
    expect(changed.triggerAt, DateTime.utc(2030, 2, 3, 10));
    expect(native.alarms[first.key]?.at, changed.triggerAt);
    expect(native.alarms[manual.key]?.at, manual.at);
    await sync.change(
      id,
      (link) => link.sourceId == a.id.toString(),
      () => db.saveTravelData(id, 'zone', {'zone': 'UTC+02:00'}),
    );
    expect(native.alarms[first.key]?.at, DateTime.utc(2030, 2, 3, 8));
    expect(native.alarms[explicit.key]?.at, explicit.triggerAt);
    await expectLater(
      db.saveLinkedReminder(selection(a, 'UTC'), leadMinutes: 30),
      throwsStateError,
    );
    await expectLater(
      db.saveLinkedReminder(
        LinkedReminderSource(
          tripId: other,
          category: ReminderCategory.itinerary,
          id: a.id.toString(),
          day: a.day,
          minute: a.minute,
          zone: 'UTC',
        ),
        leadMinutes: 30,
      ),
      throwsStateError,
    );
    final before = native.schedules;
    expect(await sync.reconcile(id), isTrue);
    expect(native.schedules, before);
    await sync.change(
      id,
      (l) => l.sourceId == a.id.toString(),
      () => db.deleteActivity(id, a.id!),
    );
    expect((await db.listLinkedReminders(id)).single.key, explicit.key);
    expect(native.alarms.containsKey(first.key), isFalse);
    expect(native.alarms.containsKey(manual.key), isTrue);
    await db.deleteTrip(id);
    expect(await sync.reconcile(id), isTrue);
    expect(await db.listLinkedReminders(id), isEmpty);
    expect(native.alarms.keys, [
      manual.key,
    ]); // coordinator never alters manual alarms
  });

  test('paused invalid/past source, failed resolver rollback, crash-window desired and retry', () async {
    final db = dbFor(NativeDatabase.memory());
    addTearDown(db.close);
    final id = (await db.saveTrip(trip)).id!;
    await db.saveTravelData(id, 'zone', {'zone': 'UTC'});
    final a = await db.saveActivity(activity(id));
    final native = FakeTravelBridge();
    final sync = LinkedReminderCoordinator(db, native);
    expect(await sync.create(selection(a, 'UTC'), leadMinutes: 60), isTrue);
    final link = (await db.listLinkedReminders(id)).single;
    await expectLater(
      sync.change(
        id,
        (_) => true,
        () => db.saveActivity(activity(id, id: a.id, zone: 'unavailable')),
      ),
      throwsStateError,
    );
    expect((await db.listActivities(id)).single.zone, '');
    expect((await db.listLinkedReminders(id)).single.triggerAt, link.triggerAt);
    expect(native.alarms[link.key]?.at, link.triggerAt);
    // Direct source persistence simulates process death before method-channel reconciliation.
    await db.saveActivity(
      activity(id, id: a.id, day: '2030-02-02', minute: 720),
    );
    final desired = (await db.listLinkedReminders(id)).single.triggerAt;
    expect(desired, DateTime.utc(2030, 2, 2, 11));
    expect(native.alarms[link.key]?.at, link.triggerAt);
    native.failSchedule = true;
    expect(await sync.reconcile(id), isFalse);
    expect(native.alarms.containsKey(link.key), isFalse);
    expect((await db.listLinkedReminders(id)).single.triggerAt, desired);
    native.failSchedule = false;
    expect(await sync.reconcile(id), isTrue);
    expect(native.alarms[link.key]?.at, desired);
    native.failRead = true;
    expect(await sync.reconcile(id), isFalse);
    expect(native.alarms[link.key]?.at, desired);
    native.failRead = false;
    await sync.change(
      id,
      (_) => true,
      () => db.saveActivity(activity(id, id: a.id, minute: 123)),
    );
    expect((await db.listLinkedReminders(id)).single.triggerAt, isNull);
    expect(native.alarms, isEmpty);
    await sync.change(
      id,
      (_) => true,
      () => db.saveActivity(activity(id, id: a.id, day: '2020-02-01')),
    );
    expect((await db.listLinkedReminders(id)).single.triggerAt, isNull);
    expect(native.alarms, isEmpty);
    await sync.change(
      id,
      (_) => true,
      () => db.saveActivity(activity(id, id: a.id, minute: null)),
    );
    expect((await db.listLinkedReminders(id)).single.triggerAt, isNull);
    await sync.change(
      id,
      (_) => true,
      () => db.saveActivity(activity(id, id: a.id, day: '2030-02-04')),
    );
    expect(native.alarms[link.key]?.at, DateTime.utc(2030, 2, 4, 8));
    await sync.remove(id, link.key);
    expect(await db.listLinkedReminders(id), isEmpty);
    expect(native.alarms, isEmpty);
    await db.saveActivity(activity(id, id: a.id, day: '2030-02-05'));
    expect(await sync.reconcile(id), isTrue);
    expect(native.alarms, isEmpty); // explicit revocation is not recreated
  });

  test('protected dates: atomic envelope changes, independent start/expiry, opaque proof, cancel/delete', () async {
    final db = dbFor(NativeDatabase.memory());
    addTearDown(db.close);
    final id = (await db.saveTrip(trip)).id!;
    final first = envelope(vaultId(), 7);
    await db.saveReservation(id, first, editing: false);
    final native = FakeTravelBridge();
    final sync = LinkedReminderCoordinator(db, native);
    expect(
      await sync.create(
        protectedSource(id, first, ReminderCategory.reservations, '2030-02-01'),
        leadMinutes: 1440,
        localMinute: 600,
        zone: 'UTC+02:00',
      ),
      isTrue,
    );
    expect(
      await sync.create(
        protectedSource(id, first, ReminderCategory.documents, '2030-03-01'),
        leadMinutes: 43200,
        localMinute: 540,
        zone: 'UTC-03:00',
      ),
      isTrue,
    );
    final start = (await db.listLinkedReminders(id))
        .singleWhere((l) => l.category == ReminderCategory.reservations);
    final expiry = (await db.listLinkedReminders(id))
        .singleWhere((l) => l.category == ReminderCategory.documents);
    expect(start.triggerAt, DateTime.utc(2030, 1, 31, 8));
    expect(expiry.triggerAt, DateTime.utc(2030, 1, 30, 12));
    final second = envelope(first.id, 8);
    await expectLater(
      db.saveReservation(id, second, editing: true),
      throwsStateError,
    );
    expect((await db.listReservations(id)).single.bytes, first.bytes);
    await sync.change(
      id,
      (_) => true,
      () => db.saveProtectedReservation(
        id,
        second,
        ProtectedReminderTiming(first.id, '2030-02-03', '2030-03-02', false),
        editing: true,
      ),
    );
    expect(native.alarms[start.key]?.at, DateTime.utc(2030, 2, 2, 8));
    expect(native.alarms[expiry.key]?.at, DateTime.utc(2030, 1, 31, 12));
    expect((await db.listReservations(id)).single.bytes, second.bytes);
    await expectLater(
      db.saveLinkedReminder(
        protectedSource(id, first, ReminderCategory.documents, '2030-03-01'),
        leadMinutes: 60,
        localMinute: 540,
        zone: 'UTC',
      ),
      throwsStateError,
    );
    // The two absolute notification times plus chosen hour/zone are the only
    // timing metadata. No original vault dates or clear record content.
    final row = (await db.customSelect('SELECT * FROM linked_reminders').get())
        .first
        .data;
    expect(row.keys.toSet(), {
      'alarm_key',
      'trip_id',
      'category',
      'source_id',
      'lead_minutes',
      'local_minute',
      'zone',
      'trigger_at',
    });
    expect(row.values, isNot(contains('2030-02-03')));
    expect(row.values, isNot(contains('2030-03-02')));
    final third = envelope(first.id, 9);
    await sync.change(
      id,
      (_) => true,
      () => db.saveProtectedReservation(
        id,
        third,
        ProtectedReminderTiming(first.id, null, '2030-03-02', false),
        editing: true,
      ),
    );
    expect(native.alarms.containsKey(start.key), isFalse);
    expect(native.alarms.containsKey(expiry.key), isTrue);
    expect(
      (await db.listLinkedReminders(id))
          .singleWhere((l) => l.key == start.key)
          .triggerAt,
      isNull,
    );
    await sync.change(
      id,
      (_) => true,
      () => db.saveProtectedReservation(
        id,
        envelope(first.id, 10),
        ProtectedReminderTiming(first.id, '2030-02-10', '2030-03-03', true),
        editing: true,
      ),
    );
    expect(await db.listLinkedReminders(id), isEmpty);
    expect(native.alarms, isEmpty);
    final another = envelope(vaultId(), 11);
    await db.saveReservation(id, another, editing: false);
    await sync.create(
      protectedSource(id, another, ReminderCategory.documents, '2030-04-01'),
      leadMinutes: 60,
      localMinute: 540,
      zone: 'UTC',
    );
    await sync.change(
      id,
      (_) => true,
      () => db.deleteReservation(id, another.id),
    );
    expect(await db.listLinkedReminders(id), isEmpty);
    expect(native.alarms, isEmpty);
  });

  test('v9 migration and durable link survives database reopen', () async {
    final dir = await Directory.systemTemp.createTemp('viagens-reminders-v9');
    final file = File('${dir.path}/miau_viagens.sqlite');
    var db = dbFor(NativeDatabase(file));
    try {
      final id = (await db.saveTrip(trip)).id!;
      await db.saveTravelData(id, 'zone', {'zone': 'UTC'});
      final a = await db.saveActivity(activity(id));
      await db.customStatement('DROP TABLE collaboration_cache');
      await db.customStatement('DROP TABLE collaboration_drafts');
      await db.customStatement('DROP TABLE diary_drafts');
      await db.customStatement('DROP TABLE diary_photos');
      await db.customStatement('DROP TABLE diary_entries');
      await db.customStatement('DROP TABLE linked_reminders');
      await db.customStatement('PRAGMA user_version=9');
      await db.close();
      db = dbFor(NativeDatabase(file));
      expect((await db.listActivities(id)).single.id, a.id);
      expect((await db.loadTravelData(id, 'zone'))?['zone'], 'UTC');
      expect(await db.listLinkedReminders(id), isEmpty);
      final first = await db.saveLinkedReminder(
        selection(a, 'UTC'),
        leadMinutes: 60,
      );
      await db.close();
      db = dbFor(NativeDatabase(file));
      expect((await db.listLinkedReminders(id)).single.key, first.key);
      expect(
        (await db.listLinkedReminders(id)).single.triggerAt,
        first.triggerAt,
      );
      final native = FakeTravelBridge();
      expect(await LinkedReminderCoordinator(db, native).reconcile(id), isTrue);
      expect(native.alarms[first.key]?.at, first.triggerAt);
      await db.saveTrip(
        const Trip(
          title: 'Viagem',
          destination: 'Lisboa',
          country: 'Portugal',
          kind: TripKind.international,
          status: TripStatus.cancelled,
        ).withId(id),
      );
      expect(await db.listLinkedReminders(id), isEmpty);
    } finally {
      await db.close();
      await dir.delete(recursive: true);
    }
  });
}
