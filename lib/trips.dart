import 'dart:typed_data';

enum TripStatus {
  wished('Desejada'),
  planning('Planejando'),
  confirmed('Confirmada'),
  underway('Em andamento'),
  completed('Concluída'),
  cancelled('Cancelada');

  const TripStatus(this.label);
  final String label;

  bool get active => this == planning || this == confirmed || this == underway;
}

enum TripKind {
  national('Nacional'),
  international('Internacional');

  const TripKind(this.label);
  final String label;
}

enum CoverStyle {
  lavender('Lavanda', 0xFF7656A6),
  rose('Rosa', 0xFFC0447B),
  plum('Ameixa', 0xFF69466F),
  sand('Dourado', 0xFF9A7236);

  const CoverStyle(this.label, this.color);
  final String label;
  final int color;
}

const maxCoverBytes = 1024 * 1024;

class Trip {
  const Trip({
    this.id,
    required this.title,
    required this.destination,
    required this.country,
    required this.kind,
    required this.status,
    this.start,
    this.end,
    this.companions = const [],
    this.coverStyle = CoverStyle.lavender,
    this.cover,
    this.coverUnavailable = false,
  });

  final int? id;
  final String title;
  final String destination;
  final String country;
  final TripKind kind;
  final TripStatus status;
  final String? start;
  final String? end;
  final List<String> companions;
  final CoverStyle coverStyle;
  final Uint8List? cover;

  /// A missing or corrupt stored cover is not equivalent to removing it.
  final bool coverUnavailable;

  Trip withId(int value) => Trip(
    id: value,
    title: title,
    destination: destination,
    country: country,
    kind: kind,
    status: status,
    start: start,
    end: end,
    companions: companions,
    coverStyle: coverStyle,
    cover: cover,
    coverUnavailable: coverUnavailable,
  );

  String? validate() {
    if (title.trim().isEmpty || title.length > 120) {
      return 'Informe um nome de até 120 caracteres.';
    }
    if (destination.trim().isEmpty || destination.length > 160) {
      return 'Informe um destino de até 160 caracteres.';
    }
    if (country.trim().isEmpty || country.length > 100) {
      return 'Informe um país de até 100 caracteres.';
    }
    if ((start == null) != (end == null)) {
      return 'Informe as duas datas ou deixe ambas em branco.';
    }
    if (start != null &&
        (parseCivilDate(start!) == null ||
            parseCivilDate(end!) == null ||
            end!.compareTo(start!) < 0)) {
      return 'As datas precisam ser válidas e estar em ordem.';
    }
    if (start == null &&
        status != TripStatus.wished &&
        status != TripStatus.planning &&
        status != TripStatus.cancelled) {
      return 'Defina as datas para esse status.';
    }
    if (companions.length > 50 ||
        companions.any((name) => name.isEmpty || name.length > 100)) {
      return 'Use até 50 acompanhantes, com nomes de até 100 caracteres.';
    }
    if (coverUnavailable && (id == null || cover != null)) {
      return 'Escolha uma nova capa ou mantenha a referência existente.';
    }
    if (cover != null && (cover!.isEmpty || cover!.length > maxCoverBytes)) {
      return 'A capa deve ter até 1 MB.';
    }
    return null;
  }
}

String normalizedSearch(String input) {
  const replacements = {
    'á': 'a',
    'à': 'a',
    'ã': 'a',
    'â': 'a',
    'ä': 'a',
    'é': 'e',
    'ê': 'e',
    'è': 'e',
    'í': 'i',
    'ì': 'i',
    'ó': 'o',
    'ô': 'o',
    'õ': 'o',
    'ò': 'o',
    'ú': 'u',
    'ü': 'u',
    'ù': 'u',
    'ç': 'c',
  };
  return input
      .trim()
      .toLowerCase()
      .split('')
      .map((char) => replacements[char] ?? char)
      .join();
}

class TripDraft {
  const TripDraft({required this.fields, this.cover});
  final Map<String, String> fields;
  final Uint8List? cover;
}

abstract interface class TripDraftStore {
  Future<TripDraft?> loadDraft(int? tripId);
  Future<void> saveDraft(int? tripId, TripDraft draft);
  Future<void> clearDraft(int? tripId);
}

abstract interface class TripStore {
  Future<List<Trip>> listTrips();
  Future<Trip> saveTrip(Trip trip);
  Future<void> deleteTrip(int id);
}

DateTime? parseCivilDate(String value) {
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
  if (match == null) return null;
  final year = int.parse(match[1]!);
  final month = int.parse(match[2]!);
  final day = int.parse(match[3]!);
  if (year < 1900 || year > 2200) return null;
  final date = DateTime.utc(year, month, day);
  if (date.year != year || date.month != month || date.day != day) {
    return null;
  }
  return date;
}

String? fromBrazilianDate(String input) {
  final match = RegExp(r'^(\d{2})/(\d{2})/(\d{4})$').firstMatch(input.trim());
  if (match == null) return null;
  final iso = '${match[3]}-${match[2]}-${match[1]}';
  return parseCivilDate(iso) == null ? null : iso;
}

String formatDate(String? value) {
  if (value == null) return 'Sem data definida';
  final parts = value.split('-');
  return '${parts[2]}/${parts[1]}/${parts[0]}';
}

List<String> normalizeCompanions(String input) {
  final seen = <String>{};
  return [
    for (final line in input.split('\n'))
      if (line.trim().isNotEmpty && seen.add(line.trim().toLowerCase()))
        line.trim(),
  ];
}

/// Calendar days, not elapsed 24-hour periods (avoids DST drift).
int daysUntil(String date, DateTime today) {
  final civilToday = DateTime.utc(today.year, today.month, today.day);
  return parseCivilDate(date)!.difference(civilToday).inDays;
}

Trip? nextAdventure(List<Trip> trips, DateTime today) {
  final eligible = trips.where((trip) {
    if (!trip.status.active || trip.start == null || trip.end == null) {
      return false;
    }
    return daysUntil(trip.end!, today) >= 0;
  }).toList();
  eligible.sort((a, b) {
    final aDays = daysUntil(a.start!, today);
    final bDays = daysUntil(b.start!, today);
    final aRank = aDays < 0 ? 0 : aDays;
    final bRank = bDays < 0 ? 0 : bDays;
    final rank = aRank.compareTo(bRank);
    if (rank != 0) return rank;
    final date = a.start!.compareTo(b.start!);
    if (date != 0) return date;
    return (a.id ?? 0).compareTo(b.id ?? 0);
  });
  return eligible.isEmpty ? null : eligible.first;
}

String countdown(Trip trip, DateTime today) {
  if (trip.start == null) return 'Sem data definida';
  final days = daysUntil(trip.start!, today);
  if (days > 0) return days == 1 ? 'Falta 1 dia' : 'Faltam $days dias';
  if (days == 0) return 'Começa hoje';
  if (trip.end != null && daysUntil(trip.end!, today) >= 0) {
    return 'Período da viagem em andamento';
  }
  return 'Período da viagem encerrado';
}
