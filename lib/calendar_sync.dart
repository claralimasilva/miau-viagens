import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'itinerary.dart';
import 'travel_bridge.dart';
import 'trips.dart';

/// CAS prevents a provider refresh from overwriting an editor save.
abstract interface class CalendarItineraryStore {
  Future<bool> saveCalendarActivityIfUnchanged(
    ItineraryActivity expected,
    ItineraryActivity next,
  );
}

Map<String, Object?> itineraryIdentity(ItineraryActivity a) => {
  'id': a.id,
  'trip': a.tripId,
  'day': a.day,
  'title': a.title,
  'kind': a.kind.name,
  'minute': a.minute,
  'duration': a.duration,
  'place': a.place,
  'notes': a.notes,
  'zone': a.zone,
  'position': a.position,
};

class CalendarValue {
  const CalendarValue({
    required this.title,
    required this.place,
    required this.start,
    required this.end,
    required this.zone,
    required this.allDay,
    required this.day,
    required this.minute,
  });

  final String title, place, zone, day;
  final int start, end, minute;
  final bool allDay;

  factory CalendarValue.fromMap(Map<String, dynamic> m) => CalendarValue(
    title: m['title'] as String,
    place: m['place'] as String,
    start: m['start'] as int,
    end: m['end'] as int,
    zone: m['zone'] as String,
    allDay: m['allDay'] as bool,
    day: m['day'] as String,
    minute: m['minute'] as int,
  );

  Map<String, Object> get fields => {
    'title': title,
    'place': place,
    'start': start,
    'end': end,
    'zone': zone,
    'allDay': allDay,
  };
  String get fingerprint =>
      sha256.convert(utf8.encode(jsonEncode(fields))).toString();

  ItineraryActivity toActivity(int trip, {ItineraryActivity? previous}) =>
      ItineraryActivity(
        id: previous?.id,
        tripId: trip,
        title: title,
        day: day,
        minute: allDay ? null : minute,
        duration: allDay ? null : (end - start) ~/ 60000,
        zone: allDay ? '' : zone,
        place: place,
        kind: previous?.kind ?? ActivityKind.other,
        notes: previous?.notes ?? '',
        position: previous?.position ?? 0,
      );
}

class CalendarChoice {
  const CalendarChoice(this.key, this.label);
  final String key, label;
}

class CalendarRemote {
  const CalendarRemote(this.status, {this.id, this.value});
  final String status;
  final int? id;
  final CalendarValue? value;
  factory CalendarRemote.fromMap(Map<String, dynamic> m) => m['status'] == 'ok'
      ? CalendarRemote(
          'ok',
          id: m['id'] as int,
          value: CalendarValue.fromMap(m),
        )
      : CalendarRemote(m['status'] as String);
}

abstract interface class CalendarProvider {
  Future<bool> allowed({bool request = false});
  Future<List<CalendarChoice>> calendars();
  Future<List<CalendarRemote>> events(String calendar, int from, int to);
  Future<CalendarRemote> read(String calendar, int event);
  Future<CalendarRemote> create(String calendar, CalendarValue value);
  Future<CalendarRemote> update(
    String calendar,
    int event,
    CalendarValue old,
    CalendarValue value,
  );
  Future<CalendarValue> localValue(ItineraryActivity local);
}

class AndroidCalendarProvider implements CalendarProvider {
  const AndroidCalendarProvider();
  static const channel = MethodChannel('br.com.miau.viagens/calendar-sync');
  @override
  Future<bool> allowed({bool request = false}) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    return await channel.invokeMethod<bool>(
          request ? 'permission' : 'allowed',
        ) ??
        false;
  }

  @override
  Future<List<CalendarChoice>> calendars() async => [
    for (final row in await channel.invokeListMethod<Map>('calendars') ?? [])
      CalendarChoice(row['key'] as String, row['label'] as String),
  ];

  @override
  Future<List<CalendarRemote>> events(
    String calendar,
    int from,
    int to,
  ) async => [
    for (final row
        in await channel.invokeListMethod<Map>('events', {
              'calendar': calendar,
              'from': from,
              'to': to,
            }) ??
            [])
      CalendarRemote.fromMap(Map<String, dynamic>.from(row)),
  ];

  Future<CalendarRemote> _event(
    String method,
    Map<String, Object> arguments,
  ) async => CalendarRemote.fromMap(
    (await channel.invokeMapMethod<String, dynamic>(method, arguments))!,
  );

  @override
  Future<CalendarRemote> read(String calendar, int event) =>
      _event('read', {'calendar': calendar, 'event': event});
  @override
  Future<CalendarRemote> create(String calendar, CalendarValue value) =>
      _event('create', {'calendar': calendar, 'value': value.fields});
  @override
  Future<CalendarRemote> update(
    String calendar,
    int event,
    CalendarValue old,
    CalendarValue value,
  ) => _event('update', {
    'calendar': calendar,
    'event': event,
    'expected': old.fields,
    'value': value.fields,
  });

  @override
  Future<CalendarValue> localValue(ItineraryActivity local) async {
    final allDay = local.minute == null;
    var zone = local.zone.trim();
    if (allDay) {
      zone = 'UTC';
    } else {
      if (zone.isEmpty || local.duration == null) {
        throw const FormatException('Defina fuso e duração no roteiro.');
      }
      if (RegExp(r'^(?:UTC|GMT)?[+-]\d{2}:\d{2}$').hasMatch(zone)) {
        zone = 'GMT${zone.replaceFirst(RegExp(r"^(UTC|GMT)"), "")}';
      }
    }
    final start = allDay
        ? parseCivilDate(local.day)
        : await const TravelBridge().resolve(local.day, local.minute!, zone);
    if (start == null) throw const FormatException('Horário ou fuso inválido.');
    final end = start.add(Duration(minutes: allDay ? 1440 : local.duration!));
    return CalendarValue(
      title: local.title.trim(),
      place: local.place.trim(),
      start: start.millisecondsSinceEpoch,
      end: end.millisecondsSinceEpoch,
      zone: zone,
      allDay: allDay,
      day: local.day,
      minute: local.minute ?? 0,
    );
  }
}

/// Device-only metadata; not backed up or associated with Conta Miau OAuth.
/// Pending exports/imports never auto-retry an ambiguous creation.
class CalendarLink {
  const CalendarLink({
    required this.calendar,
    required this.trip,
    this.activity,
    this.event,
    this.baseline,
    this.status = 'pending',
  });
  final String calendar;
  final int trip;
  final int? activity, event;
  final String? baseline;
  final String status;
  factory CalendarLink.fromJson(Map<String, dynamic> j) => CalendarLink(
    calendar: j['calendar'] as String,
    trip: j['trip'] as int,
    activity: j['activity'] as int?,
    event: j['event'] as int?,
    baseline: j['baseline'] as String?,
    status: j['status'] as String,
  );
  Map<String, Object?> toJson() => {
    'calendar': calendar,
    'trip': trip,
    'activity': activity,
    'event': event,
    'baseline': baseline,
    'status': status,
  };
  CalendarLink withStatus(String value, {String? fingerprint}) => CalendarLink(
    calendar: calendar,
    trip: trip,
    activity: activity,
    event: event,
    baseline: fingerprint ?? baseline,
    status: value,
  );
}

abstract interface class CalendarLinkStorage {
  Future<List<CalendarLink>> read();
  Future<void> write(List<CalendarLink> links);
}

class SecureCalendarLinks implements CalendarLinkStorage {
  const SecureCalendarLinks();
  static const _storage = FlutterSecureStorage();
  static const _key = 'viagens_calendar_links_v1';
  @override
  Future<List<CalendarLink>> read() async {
    final raw = await _storage.read(key: _key);
    if (raw == null) return [];
    return [
      for (final j in jsonDecode(raw) as List)
        CalendarLink.fromJson(Map<String, dynamic>.from(j as Map)),
    ];
  }

  @override
  Future<void> write(List<CalendarLink> links) => _storage.write(
    key: _key,
    value: jsonEncode(links.map((l) => l.toJson()).toList()),
  );
}

enum CalendarDecision { unchanged, upload, download, conflict }

CalendarDecision calendarDecision(
  String baseline,
  String local,
  String remote,
) {
  if (local == remote) return CalendarDecision.unchanged;
  if (local == baseline) return CalendarDecision.download;
  if (remote == baseline) return CalendarDecision.upload;
  return CalendarDecision.conflict;
}

class CalendarSync extends ChangeNotifier {
  CalendarSync({
    this.provider = const AndroidCalendarProvider(),
    this.storage = const SecureCalendarLinks(),
  });
  static final instance = CalendarSync();
  final CalendarProvider provider;
  final CalendarLinkStorage storage;
  bool busy = false;
  List<CalendarLink> links = const [];
  String? error;
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded || busy) return;
    await _run(() async {
      links = List.unmodifiable(await storage.read());
      _loaded = true;
    });
  }

  Future<void> _persist(List<CalendarLink> next) async {
    await storage.write(next);
    links = List.unmodifiable(next);
  }

  Future<void> _replace(CalendarLink old, CalendarLink next) =>
      _persist([for (final link in links) identical(link, old) ? next : link]);

  Future<void> _run(Future<void> Function() action) async {
    if (busy) return;
    busy = true;
    error = null;
    notifyListeners();
    try {
      await action();
    } on FormatException catch (e) {
      error = e.message;
    } catch (_) {
      error = 'Não foi possível concluir a sincronização. Confira as cópias existentes antes de tentar novamente.';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> export(ItineraryActivity activity, String calendar) async {
    await load();
    await _run(() async {
      if (!_loaded ||
          activity.id == null ||
          links.length >= 200 ||
          links.any(
            (l) => l.trip == activity.tripId && l.activity == activity.id,
          )) {
        throw StateError('link unavailable');
      }
      if (!await provider.allowed()) throw StateError('permission');
      final value = await provider.localValue(activity);
      final pending = CalendarLink(
        calendar: calendar,
        trip: activity.tripId,
        activity: activity.id,
      );
      await _persist([...links, pending]);
      final result = await provider.create(calendar, value);
      if (result.value == null || result.id == null) throw StateError('event');
      final fingerprint = result.value!.fingerprint;
      await _replace(
        pending,
        CalendarLink(
          calendar: calendar,
          trip: activity.tripId,
          activity: activity.id,
          event: result.id,
          baseline: value.fingerprint,
          status: fingerprint == value.fingerprint ? 'linked' : 'conflict',
        ),
      );
    });
  }

  Future<void> importEvent(
    Trip trip,
    String calendar,
    CalendarRemote item,
    ItineraryStore store,
  ) async {
    await load();
    await _run(() async {
      if (!_loaded ||
          trip.id == null ||
          item.id == null ||
          links.length >= 200 ||
          links.any((l) => l.calendar == calendar && l.event == item.id)) {
        throw StateError('link unavailable');
      }
      final fresh = await provider.read(calendar, item.id!);
      if (fresh.value == null ||
          fresh.value!.fingerprint != item.value?.fingerprint) {
        throw StateError('event changed');
      }
      final activity = fresh.value!.toActivity(trip.id!);
      if (activity.validate() != null || !isWithinTrip(trip, activity.day)) {
        throw StateError('invalid');
      }
      final pending = CalendarLink(
        calendar: calendar,
        trip: trip.id!,
        event: item.id,
      );
      await _persist([...links, pending]);
      final saved = await store.saveActivity(activity);
      await _replace(
        pending,
        CalendarLink(
          calendar: calendar,
          trip: trip.id!,
          activity: saved.id,
          event: item.id,
          baseline: fresh.value!.fingerprint,
          status: 'linked',
        ),
      );
    });
  }

  Future<void> disconnect(CalendarLink link) => _run(
    () => _persist([
      for (final candidate in links)
        if (!identical(candidate, link)) candidate,
    ]),
  );

  Future<void> synchronize(
    TripStore trips,
    ItineraryStore store, {
    CalendarLink? selected,
    bool? preferCalendar,
  }) async {
    await load();
    if (!_loaded || links.isEmpty || store is! CalendarItineraryStore) return;
    final cas = store as CalendarItineraryStore;
    await _run(() async {
      if (!await provider.allowed()) {
        error = 'Acesso à agenda desativado. Nenhuma cópia foi alterada.';
        return;
      }
      final existingTrips = {for (final t in await trips.listTrips()) t.id: t};
      for (final link in List<CalendarLink>.of(links)) {
        if (selected != null && !identical(selected, link)) continue;
        if (link.activity == null ||
            link.event == null ||
            link.baseline == null) {
          continue;
        }
        try {
          final trip = existingTrips[link.trip];
          final activities = trip == null
              ? const <ItineraryActivity>[]
              : await store.listActivities(link.trip);
          final local = activities
              .where((a) => a.id == link.activity)
              .firstOrNull;
          if (local == null) {
            if (link.status != 'localMissing') {
              await _replace(link, link.withStatus('localMissing'));
            }
            continue;
          }
          final remote = await provider.read(link.calendar, link.event!);
          if (remote.value == null) {
            if (link.status != remote.status) {
              await _replace(link, link.withStatus(remote.status));
            }
            continue;
          }
          final remoteValue = remote.value!;
          final localValue = await provider.localValue(local);
          if (link.status == 'conflict' &&
              preferCalendar == null &&
              localValue.fingerprint != remoteValue.fingerprint) {
            continue;
          }
          final decision = preferCalendar == null
              ? calendarDecision(
                  link.baseline!,
                  localValue.fingerprint,
                  remoteValue.fingerprint,
                )
              : (preferCalendar
                    ? CalendarDecision.download
                    : CalendarDecision.upload);
          switch (decision) {
            case CalendarDecision.conflict:
              if (link.status != 'conflict') {
                await _replace(link, link.withStatus('conflict'));
              }
              break;
            case CalendarDecision.unchanged:
              if (link.status != 'linked' ||
                  link.baseline != localValue.fingerprint) {
                await _replace(
                  link,
                  link.withStatus(
                    'linked',
                    fingerprint: localValue.fingerprint,
                  ),
                );
              }
              break;
            case CalendarDecision.upload:
              final current = (await store.listActivities(link.trip))
                  .where((a) => a.id == local.id)
                  .firstOrNull;
              if (current == null ||
                  !mapEquals(
                    itineraryIdentity(current),
                    itineraryIdentity(local),
                  )) {
                continue;
              }
              final updated = await provider.update(
                link.calendar,
                link.event!,
                remoteValue,
                localValue,
              );
              if (updated.value?.fingerprint == localValue.fingerprint) {
                await _replace(
                  link,
                  link.withStatus(
                    'linked',
                    fingerprint: localValue.fingerprint,
                  ),
                );
              } else {
                await _replace(link, link.withStatus('conflict'));
              }
              break;
            case CalendarDecision.download:
              final next = remoteValue.toActivity(link.trip, previous: local);
              if (next.validate() != null ||
                  trip == null ||
                  !isWithinTrip(trip, next.day)) {
                await _replace(link, link.withStatus('outOfTrip'));
                break;
              }
              if (await cas.saveCalendarActivityIfUnchanged(local, next)) {
                await _replace(
                  link,
                  link.withStatus(
                    'linked',
                    fingerprint: remoteValue.fingerprint,
                  ),
                );
              } else {
                await _replace(link, link.withStatus('conflict'));
              }
              break;
          }
        } catch (_) {
          error = 'Uma ou mais atividades não puderam ser sincronizadas. Confira o fuso, o acesso e tente novamente.';
        }
      }
    });
  }
}
