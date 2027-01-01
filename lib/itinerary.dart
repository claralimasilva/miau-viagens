import 'trips.dart';

enum ActivityKind {
  attraction('Atração'),
  restaurant('Restaurante'),
  transport('Deslocamento'),
  freeTime('Tempo livre'),
  other('Outra atividade');

  const ActivityKind(this.label);
  final String label;
}

class ItineraryActivity {
  const ItineraryActivity({
    this.id,
    required this.tripId,
    required this.day,
    required this.title,
    required this.kind,
    this.minute,
    this.duration,
    this.place = '',
    this.notes = '',
    this.zone = '',
    this.position = 0,
  });

  final int? id;
  final int tripId;
  final String day;
  final String title;
  final ActivityKind kind;
  final int? minute;
  final int? duration;
  final String place;
  final String notes;
  // Wall-clock time at the activity's location, not the phone's timezone.
  final String zone;
  final int position;

  ItineraryActivity withIdentity(int value, int order) => ItineraryActivity(
    id: value,
    tripId: tripId,
    day: day,
    title: title,
    kind: kind,
    minute: minute,
    duration: duration,
    place: place,
    notes: notes,
    zone: zone,
    position: order,
  );

  String? validate() {
    if (tripId <= 0 || parseCivilDate(day) == null) {
      return 'Informe um dia válido.';
    }
    if (title.trim().isEmpty || title.length > 120) {
      return 'Informe um título de até 120 caracteres.';
    }
    if (minute != null && (minute! < 0 || minute! >= 1440)) {
      return 'Informe um horário válido.';
    }
    if (duration != null && (duration! < 1 || duration! > 1440)) {
      return 'Informe uma duração entre 1 e 1440 minutos.';
    }
    if (place.length > 200 || notes.length > 2000 || zone.length > 80) {
      return 'Revise o tamanho do local, fuso ou observações.';
    }
    return null;
  }
}

abstract interface class ItineraryStore {
  Future<List<ItineraryActivity>> listActivities(int tripId);
  Future<ItineraryActivity> saveActivity(ItineraryActivity activity);
  Future<void> deleteActivity(int tripId, int id);
  Future<void> reorderActivities(int tripId, String day, List<int> ids);
}

String civilIso(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

int? parseClock(String value) {
  final match = RegExp(r'^(\d{2}):(\d{2})$').firstMatch(value.trim());
  if (match == null) return null;
  final h = int.parse(match[1]!);
  final m = int.parse(match[2]!);
  return h < 24 && m < 60 ? h * 60 + m : null;
}

String formatClock(int? minute) {
  if (minute == null) return 'Sem horário';
  return '${(minute ~/ 60).toString().padLeft(2, '0')}:'
      '${(minute % 60).toString().padLeft(2, '0')}';
}

bool isWithinTrip(Trip trip, String day) {
  if (trip.start == null || trip.end == null) return true;
  return day.compareTo(trip.start!) >= 0 && day.compareTo(trip.end!) <= 0;
}

/// Detect overlap in comparable wall-clock schedules, including midnight.
/// Different or unspecified zones are not guessed to be equivalent.
Set<int> conflicts(List<ItineraryActivity> activities) {
  final scheduled = activities
      .where((a) => a.id != null && a.minute != null && a.duration != null)
      .toList();
  final result = <int>{};
  for (var i = 0; i < scheduled.length; i++) {
    final a = scheduled[i];
    final aStart =
        parseCivilDate(a.day)!.millisecondsSinceEpoch ~/
            Duration.millisecondsPerMinute +
        a.minute!;
    for (var j = i + 1; j < scheduled.length; j++) {
      final b = scheduled[j];
      if (a.tripId != b.tripId ||
          a.zone.trim().toLowerCase() != b.zone.trim().toLowerCase()) {
        continue;
      }
      final bStart =
          parseCivilDate(b.day)!.millisecondsSinceEpoch ~/
              Duration.millisecondsPerMinute +
          b.minute!;
      if (aStart < bStart + b.duration! && bStart < aStart + a.duration!) {
        result.addAll([a.id!, b.id!]);
      }
    }
  }
  return result;
}
