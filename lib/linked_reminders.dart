import 'dart:math';

import 'reservations.dart';
import 'travel_bridge.dart';
import 'travel_mode.dart';

/// The selected source and its preview stay local. A protected source carries
/// the digest of the authenticated ciphertext to reject a stale form.
class LinkedReminderSource {
  const LinkedReminderSource({
    required this.tripId,
    required this.category,
    required this.id,
    required this.day,
    this.minute,
    this.zone,
    this.protectedDigest,
  });
  final int tripId;
  final ReminderCategory category;
  final String id;
  final String day;
  final int? minute;
  final String? zone;
  final String? protectedDigest;
}

const linkedReminderLeads = [0, 30, 60, 180, 1440, 10080, 43200];

/// A stored consent to remind about a specific source, not a copy of its date.
/// For date-only protected records, minute and zone are user-chosen reminder
/// settings; the original date, title, code and contents remain in the vault.
class LinkedReminder {
  const LinkedReminder({
    required this.key,
    required this.tripId,
    required this.category,
    required this.sourceId,
    required this.leadMinutes,
    this.localMinute,
    this.zone,
    this.triggerAt,
  });
  final String key;
  final int tripId;
  final ReminderCategory category;
  final String sourceId;
  final int leadMinutes;
  final int? localMinute;
  final String? zone;
  final DateTime? triggerAt;

  TripReminder? get alarm => triggerAt == null
      ? null
      : TripReminder(key, tripId, category, triggerAt!);
}

bool isLinkedReminderKey(String key) => RegExp(
  r'^linked:[1-9][0-9]*:(itinerary|reservations|documents):[0-9a-f]{32}$',
).hasMatch(key);

String newLinkedReminderKey(int tripId, ReminderCategory category) {
  final random = Random.secure();
  final id = List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  final key = 'linked:$tripId:${category.name}:$id';
  if (!isLinkedReminderKey(key)) throw ArgumentError('Vínculo inválido');
  return key;
}

typedef ReminderResolver = Future<DateTime?> Function(
  String day,
  int minute,
  String zone,
);

class ProtectedReminderTiming {
  const ProtectedReminderTiming(
    this.id,
    this.start,
    this.expiry,
    this.cancelled,
  );
  final String id;
  final String? start, expiry;
  final bool cancelled;
}

class LinkedReminderLimit implements Exception {
  const LinkedReminderLimit();
}

abstract interface class LinkedReminderStore {
  Future<List<LinkedReminder>> listLinkedReminders(int tripId);
  Future<LinkedReminder> saveLinkedReminder(
    LinkedReminderSource source, {
    required int leadMinutes,
    int? localMinute,
    String? zone,
  });
  Future<void> deleteLinkedReminder(int tripId, String key);

  /// The authenticated plaintext contributes only dates/status in memory to
  /// recompute desired triggers inside the same transaction as its envelope.
  Future<void> saveProtectedReservation(
    int tripId,
    VaultEnvelope envelope,
    ProtectedReminderTiming timing, {
    required bool editing,
  });
}

/// Idempotent desired-state -> Android reconciliation. Source mutations and
/// reconciliation are serialized per store. Native also validates the current
/// desired row directly before firing or restoring a linked alarm, so process
/// death between the SQLite commit and the method-channel call cannot send an
/// obsolete reminder. Manual reminder keys are never modified here.
class LinkedReminderCoordinator {
  LinkedReminderCoordinator(this.store, this.bridge);
  final LinkedReminderStore store;
  final TravelBridge bridge;
  static final _tails = Expando<Future<void>>();

  Future<T> _serial<T>(Future<T> Function() operation) {
    final result = (_tails[store] ?? Future<void>.value()).then(
      (_) => operation(),
    );
    _tails[store] = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<bool> reconcile(int tripId) => _serial(() => _reconcile(tripId));

  Future<bool> _reconcile(int tripId) async {
    try {
      final desired = {
        for (final reminder in await store.listLinkedReminders(tripId))
          reminder.key: reminder,
      };
      final native = {
        for (final alarm in await bridge.list(tripId))
          if (isLinkedReminderKey(alarm.key)) alarm.key: alarm,
      };
      var success = true;
      // Remove obsolete or moved actual alarms first. Do not remove a due
      // alarm whose desired timestamp is unchanged: Android may deliver late.
      for (final alarm in native.values.toList()) {
        final target = desired[alarm.key]?.triggerAt;
        if (target == alarm.at) continue;
        try {
          await bridge.remove(alarm.key);
          native.remove(alarm.key);
        } catch (_) {
          success = false;
        }
      }
      final now = DateTime.now().toUtc();
      for (final reminder in desired.values) {
        final alarm = reminder.alarm;
        if (alarm == null || !alarm.at.isAfter(now)) continue;
        if (native[alarm.key]?.at == alarm.at) continue;
        try {
          await bridge.schedule(alarm);
        } catch (_) {
          success = false;
        }
      }
      return success;
    } catch (_) {
      // A failed read must never be treated as an empty authoritative list.
      return false;
    }
  }

  /// Cancel pending alarms before an actual source timing mutation where
  /// possible. The durable desired row remains until the DB transaction, so
  /// failed source edits can rearm the previous accepted time.
  Future<T> change<T>(
    int tripId,
    bool Function(LinkedReminder) affected,
    Future<T> Function() commit,
  ) => _serial(() async {
    try {
      final links = await store.listLinkedReminders(tripId);
      for (final link in links.where(affected)) {
        try {
          await bridge.remove(link.key);
        } catch (_) {
          // The native receiver independently checks desired state. Source
          // editing stays usable even if Android is temporarily unavailable.
        }
      }
      return await commit();
    } finally {
      await _reconcile(tripId);
    }
  });

  Future<bool> create(
    LinkedReminderSource source, {
    required int leadMinutes,
    int? localMinute,
    String? zone,
  }) => _serial(() async {
    final existing = await store.listLinkedReminders(source.tripId);
    for (final link in existing) {
      if (link.category == source.category &&
          link.sourceId == source.id &&
          link.leadMinutes == leadMinutes) {
        try {
          await bridge.remove(link.key);
        } catch (_) {}
      }
    }
    try {
      await store.saveLinkedReminder(
        source,
        leadMinutes: leadMinutes,
        localMinute: localMinute,
        zone: zone,
      );
    } catch (_) {
      await _reconcile(source.tripId);
      rethrow;
    }
    return _reconcile(source.tripId);
  });

  Future<void> remove(int tripId, String key) => change(
    tripId,
    (link) => link.key == key,
    () => store.deleteLinkedReminder(tripId, key),
  );
}

LinkedReminderCoordinator? linkedReminderCoordinator(
  Object store,
  TravelBridge bridge,
) => store is LinkedReminderStore
    ? LinkedReminderCoordinator(store, bridge)
    : null;
