import 'dart:convert';
import 'dart:io';

import 'finance.dart';
import 'itinerary.dart';
import 'places.dart';
import 'trips.dart';

enum ReminderCategory {
  itinerary('Roteiro'),
  reservations('Reservas'),
  documents('Documentos'),
  packing('Bagagem'),
  general('Viagem');

  const ReminderCategory(this.label);
  final String label;
}

class TripReminder {
  const TripReminder(this.key, this.tripId, this.category, this.at);
  final String key;
  final int tripId;
  final ReminderCategory category;
  final DateTime at;

  Map<String, Object> toJson() => {
    'key': key,
    'tripId': tripId,
    'category': category.name,
    'at': at.millisecondsSinceEpoch,
  };

  factory TripReminder.fromJson(Map<String, dynamic> json) => TripReminder(
    json['key'] as String,
    json['tripId'] as int,
    ReminderCategory.values.byName(json['category'] as String),
    DateTime.fromMillisecondsSinceEpoch(json['at'] as int, isUtc: true),
  );
}

String manualReminderKey(int tripId, ReminderCategory category, DateTime at) =>
    'manual:$tripId:${category.name}:${at.millisecondsSinceEpoch}';

class ActivityMoment {
  const ActivityMoment(this.activity, this.day, this.at);
  final ItineraryActivity activity;
  final String? day;
  final DateTime? at;
}

class TravelAgenda {
  TravelAgenda(List<ActivityMoment> moments, DateTime now)
    : today = moments.where((m) => m.day == m.activity.day).toList(),
      unresolved = moments
          .where(
            (m) => m.day == null || (m.activity.minute != null && m.at == null),
          )
          .length,
      upcoming =
          (moments.where((m) => m.at != null && !m.at!.isBefore(now)).toList()
                ..sort((a, b) => a.at!.compareTo(b.at!)))
              .firstOrNull;

  final List<ActivityMoment> today;
  final int unresolved;
  final ActivityMoment? upcoming;
}

List<FinanceEntry> recentExpenses(List<FinanceEntry> entries) =>
    (entries
            .where((e) => e.kind == FinanceKind.expense && e.actual != null)
            .toList()
          ..sort((a, b) {
            final date = (b.date ?? '').compareTo(a.date ?? '');
            return date == 0 ? (b.id ?? 0).compareTo(a.id ?? 0) : date;
          }))
        .take(5)
        .toList();

abstract interface class TravelModeStore {
  Future<Map<String, dynamic>?> loadTravelData(int tripId, String key);
  Future<void> saveTravelData(
    int tripId,
    String key,
    Map<String, Object?> value,
  );
}

class WeatherDay {
  const WeatherDay(this.date, this.min, this.max, this.rain, this.code);
  final String date;
  final double? min;
  final double? max;
  final double? rain;
  final int? code;

  String get condition => switch (code) {
    0 => 'Céu limpo',
    1 || 2 || 3 => 'Parcialmente nublado ou nublado',
    45 || 48 => 'Neblina',
    51 || 53 || 55 || 56 || 57 => 'Garoa',
    61 || 63 || 65 || 66 || 67 || 80 || 81 || 82 => 'Chuva',
    71 || 73 || 75 || 77 || 85 || 86 => 'Neve',
    95 || 96 || 99 => 'Trovoadas',
    _ => 'Condição indisponível',
  };
}

class WeatherForecast {
  const WeatherForecast(this.checked, this.point, this.timezone, this.days);
  final DateTime checked;
  final Coordinates point;
  final String timezone;
  final List<WeatherDay> days;

  bool fresh(DateTime now) =>
      !now.isBefore(checked) &&
      now.difference(checked) < const Duration(hours: 1);

  Map<String, Object?> toJson() => {
    'checked': checked.toIso8601String(),
    'point': point.toJson(),
    'timezone': timezone,
    'days': [
      for (final d in days)
        {
          'date': d.date,
          'min': d.min,
          'max': d.max,
          'rain': d.rain,
          'code': d.code,
        },
    ],
  };

  factory WeatherForecast.fromJson(Map<String, dynamic> json) =>
      WeatherForecast(
        DateTime.parse(json['checked'] as String).toUtc(),
        Coordinates.fromJson(Map<String, dynamic>.from(json['point'] as Map)),
        json['timezone'] as String,
        (json['days'] as List).map((raw) {
          final d = raw as Map;
          return WeatherDay(
            d['date'] as String,
            (d['min'] as num?)?.toDouble(),
            (d['max'] as num?)?.toDouble(),
            (d['rain'] as num?)?.toDouble(),
            d['code'] as int?,
          );
        }).toList(),
      );

  factory WeatherForecast.parse(
    Map<String, dynamic> json,
    Coordinates point,
    DateTime checked,
  ) {
    final daily = json['daily'] as Map;
    final dates = daily['time'] as List;
    if (dates.isEmpty || dates.length > 7) {
      throw const FormatException('Previsão inválida');
    }
    double? value(String key, int i) {
      final raw = (daily[key] as List)[i];
      if (raw == null) return null;
      final n = (raw as num).toDouble();
      if (!n.isFinite) throw const FormatException('Valor inválido');
      return n;
    }

    final days = <WeatherDay>[];
    for (var i = 0; i < dates.length; i++) {
      final date = dates[i] as String;
      if (parseCivilDate(date) == null) {
        throw const FormatException('Data inválida');
      }
      final rain = value('precipitation_probability_max', i);
      if (rain != null && (rain < 0 || rain > 100)) {
        throw const FormatException('Probabilidade inválida');
      }
      days.add(
        WeatherDay(
          date,
          value('temperature_2m_min', i),
          value('temperature_2m_max', i),
          rain,
          value('weather_code', i)?.toInt(),
        ),
      );
    }
    return WeatherForecast(checked, point, json['timezone'] as String, days);
  }
}

Uri weatherUri(Coordinates p) =>
    Uri.https('api.open-meteo.com', '/v1/forecast', {
      'latitude': p.latitude.toStringAsFixed(3),
      'longitude': p.longitude.toStringAsFixed(3),
      'daily': 'weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max',
      'temperature_unit': 'celsius',
      'timezone': 'auto',
      'forecast_days': '7',
    });

typedef WeatherDownload = Future<Map<String, dynamic>> Function(Uri uri);

Future<Map<String, dynamic>> downloadWeather(Uri uri) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    final request = await client
        .getUrl(uri)
        .timeout(const Duration(seconds: 10));
    request.followRedirects = false;
    final response = await request.close().timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) throw HttpException('Clima indisponível');
    final bytes = <int>[];
    await for (final chunk in response.timeout(const Duration(seconds: 10))) {
      if (bytes.length + chunk.length > 65536) {
        throw const FormatException('Resposta grande');
      }
      bytes.addAll(chunk);
    }
    return Map<String, dynamic>.from(jsonDecode(utf8.decode(bytes)) as Map);
  } finally {
    client.close(force: true);
  }
}

class WeatherRepository {
  WeatherRepository(this.store, {this.download = downloadWeather});
  final TravelModeStore store;
  final WeatherDownload download;

  Future<WeatherForecast?> cached(int tripId) async {
    final json = await store.loadTravelData(tripId, 'weather');
    return json == null ? null : WeatherForecast.fromJson(json);
  }

  Future<WeatherForecast> get(
    int tripId,
    Coordinates point, {
    DateTime? now,
  }) async {
    if (!point.valid) throw ArgumentError('Coordenadas inválidas');
    final time = now ?? DateTime.now().toUtc();
    final prior = await cached(tripId);
    final same = prior != null && weatherUri(prior.point) == weatherUri(point);
    if (prior != null && same && prior.fresh(time)) return prior;
    final attempt = await store.loadTravelData(tripId, 'weather-attempt');
    final last = attempt == null
        ? null
        : DateTime.tryParse(attempt['at'] as String);
    if (last != null &&
        !time.isBefore(last) &&
        time.difference(last) < const Duration(hours: 1)) {
      if (prior != null && same) return prior;
      throw StateError(
        'Aguarde uma hora entre consultas de clima desta viagem.',
      );
    }
    await store.saveTravelData(tripId, 'weather-attempt', {
      'at': time.toIso8601String(),
    });
    try {
      final forecast = WeatherForecast.parse(
        await download(weatherUri(point)),
        point,
        time,
      );
      await store.saveTravelData(tripId, 'weather', forecast.toJson());
      return forecast;
    } catch (_) {
      if (prior != null && same) return prior;
      rethrow;
    }
  }
}
