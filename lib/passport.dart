import 'dart:convert';

import 'places.dart';
import 'trips.dart';

String passportKey(String value) =>
    normalizedSearch(value).replaceAll(RegExp(r'\s+'), ' ');

class PassportVisit {
  const PassportVisit({
    required this.id,
    required this.tripId,
    required this.day,
    required this.country,
    required this.city,
    this.region = '',
    this.point,
  });

  final String id;
  final int tripId;
  final String day;
  final String country;
  final String city;
  final String region;
  final Coordinates? point;

  String get countryKey => passportKey(country);
  String get regionKey => jsonEncode([countryKey, passportKey(region)]);
  String get cityKey =>
      jsonEncode([countryKey, passportKey(region), passportKey(city)]);
  String get uniqueKey => jsonEncode([tripId, day, cityKey]);

  String? validate(DateTime today) {
    if (!validPlaceId(id) ||
        tripId <= 0 ||
        parseCivilDate(day) == null ||
        daysUntil(day, today) > 0) {
      return 'Informe uma data de visita válida, sem datas futuras.';
    }
    if (country.trim().isEmpty ||
        country.length > 100 ||
        city.trim().isEmpty ||
        city.length > 160 ||
        region.length > 100 ||
        point?.valid == false) {
      return 'Confira país, cidade, estado/região e coordenadas.';
    }
    return null;
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'tripId': tripId,
    'day': day,
    'country': country.trim(),
    'city': city.trim(),
    'region': region.trim(),
    'point': point?.toJson(),
  };

  factory PassportVisit.fromJson(Map<String, dynamic> json) => PassportVisit(
    id: json['id'] as String,
    tripId: json['tripId'] as int,
    day: json['day'] as String,
    country: json['country'] as String,
    city: json['city'] as String,
    region: json['region'] as String,
    point: json['point'] == null
        ? null
        : Coordinates.fromJson(Map<String, dynamic>.from(json['point'] as Map)),
  );
}

class PassportStats {
  PassportStats(List<PassportVisit> visits, {int? year})
    : visits = visits
          .where((v) => year == null || parseCivilDate(v.day)?.year == year)
          .toList();
  final List<PassportVisit> visits;

  int get countries => visits.map((v) => v.countryKey).toSet().length;
  int get regions => visits
      .where((v) => v.region.trim().isNotEmpty)
      .map((v) => v.regionKey)
      .toSet()
      .length;
  int get cities => visits.map((v) => v.cityKey).toSet().length;
  int get days => visits.map((v) => v.day).toSet().length;
  int get trips => visits.map((v) => v.tripId).toSet().length;
  List<MapPin> get pins {
    final unique = <String, MapPin>{};
    for (final visit in visits) {
      final point = visit.point;
      if (point == null || !point.mapSupported) continue;
      unique.putIfAbsent(visit.cityKey, () => MapPin(visit.city, point));
    }
    return unique.values.toList();
  }
}

class PassportAward {
  const PassportAward(this.title, this.description, this.progress, this.target);
  final String title, description;
  final int progress, target;
  bool get earned => progress >= target;
}

List<PassportAward> passportAwards(PassportStats stats) => [
  PassportAward(
    'Primeiro carimbo',
    'Confirme sua primeira visita.',
    stats.visits.length,
    1,
  ),
  PassportAward(
    'Explorador de cidades',
    'Visite 5 cidades diferentes.',
    stats.cities,
    5,
  ),
  PassportAward(
    'Além das fronteiras',
    'Visite 2 países diferentes.',
    stats.countries,
    2,
  ),
  PassportAward(
    'Colecionador de carimbos',
    'Registre 10 visitas.',
    stats.visits.length,
    10,
  ),
  PassportAward(
    'Miau aventureiro',
    'Registre visitas em 5 viagens.',
    stats.trips,
    5,
  ),
];

abstract interface class PassportStore {
  Future<List<PassportVisit>> listPassportVisits();
  Future<void> savePassportVisit(PassportVisit visit, {required bool editing});
  Future<void> deletePassportVisit(String id);
}
