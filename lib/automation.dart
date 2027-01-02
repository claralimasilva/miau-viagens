import 'package:flutter/services.dart';

import 'calendar_sync.dart';
import 'places.dart';
import 'trips.dart';

class CalendarTripSeed {
  const CalendarTripSeed(this.title, this.place, this.start, this.end);

  final String title, place, start, end;

  bool get valid {
    final a = parseCivilDate(start), b = parseCivilDate(end);
    return title.trim().isNotEmpty && title.length <= 120 &&
        place.length <= 200 && a != null && b != null &&
        !b.isBefore(a) && b.difference(a).inDays <= 366;
  }

  factory CalendarTripSeed.fromMap(Map<String, dynamic> map) =>
      CalendarTripSeed(map['title'] as String, map['place'] as String,
        map['start'] as String, map['end'] as String);
}

class CalendarTripSource {
  const CalendarTripSource({this.provider = const AndroidCalendarProvider()});
  final CalendarProvider provider;

  Future<List<CalendarTripSeed>> events(String calendar, DateTime from, DateTime to) async {
    final a = DateTime.utc(from.year, from.month, from.day);
    final b = DateTime.utc(to.year, to.month, to.day);
    if (b.isBefore(a) || b.difference(a).inDays > 364) {
      throw const FormatException('Selecione até 365 dias.');
    }
    final rows = await AndroidCalendarProvider.channel.invokeListMethod<Map>(
      'tripEvents', {'calendar': calendar,
        'from': a.subtract(const Duration(days: 1)).millisecondsSinceEpoch,
        'to': b.add(const Duration(days: 2)).millisecondsSinceEpoch},
    ).timeout(const Duration(seconds: 20));
    return [
      for (final raw in rows ?? []) CalendarTripSeed.fromMap(Map<String,dynamic>.from(raw)),
    ].where((s) => s.valid && !parseCivilDate(s.start)!.isBefore(a)
        && !parseCivilDate(s.start)!.isAfter(b)).take(100).toList();
  }
}

/// Address format is produced by the bundled GeoNames catalog, not by
/// arbitrary network results: "region, country, (CC)" or "country, (CC)".
String? offlineCountry(PlaceMatch match) {
  if (match.source != 'geonames') return null;
  final parts = match.address.split(',').map((s) => s.trim()).toList();
  if (parts.length < 2 || !RegExp(r'^\([A-Z]{2}\)$').hasMatch(parts.last)) return null;
  final country = parts[parts.length - 2];
  return country.isEmpty || country.length > 100 ? null : country;
}

class LocationSuggestion {
  const LocationSuggestion(this.point, this.accuracy, this.city, this.region,
      this.country, this.countryCode);
  final Coordinates point;
  final double accuracy;
  final String city, region, country, countryCode;
  factory LocationSuggestion.fromMap(Map<String,dynamic> map) {
    final point = Coordinates.fromJson(Map<String,dynamic>.from(map['point'] as Map));
    final accuracy = (map['accuracy'] as num).toDouble();
    final city = map['city'] as String? ?? '';
    final region = map['region'] as String? ?? '';
    final country = map['country'] as String? ?? '';
    final code = map['countryCode'] as String? ?? '';
    if (!point.valid || !accuracy.isFinite || accuracy < 0 ||
        city.length > 160 || region.length > 100 || country.length > 100) {
      throw const FormatException('Localização inválida');
    }
    return LocationSuggestion(point,accuracy,city,region,country,code);
  }
}

class AutomationBridge {
  const AutomationBridge();
  static const _channel = MethodChannel('br.com.miau.viagens/automation');

  Future<LocationSuggestion> location() async {
    final data = await _channel.invokeMapMethod<String,dynamic>('location');
    if (data == null) throw StateError('Localização indisponível');
    return LocationSuggestion.fromMap(data);
  }

  Future<StorageUsage> storage() async {
    final data = await _channel.invokeMapMethod<String,dynamic>('storage')
      .timeout(const Duration(seconds: 30));
    if (data == null) throw StateError('Medição indisponível');
    return StorageUsage.fromMap(data);
  }

  Future<void> systemStorage() => _channel.invokeMethod<void>('systemStorage');
}

class StorageUsage {
  const StorageUsage(this.bytes, this.partial);
  static const categories = ['database','covers','maps','cache','other'];
  final Map<String,int> bytes;
  final bool partial;
  int get total => bytes.values.fold(0,(sum,n)=>sum+n);
  factory StorageUsage.fromMap(Map<String,dynamic> data) {
    final values = <String,int>{};
    for (final key in categories) {
      final value = data[key] as int;
      if (value < 0) throw const FormatException('Medição inválida');
      values[key] = value;
    }
    return StorageUsage(Map.unmodifiable(values),data['partial'] == true);
  }
}

abstract interface class StorageInspectionStore {
  Future<Map<String,int>> storagePayloads();
}
