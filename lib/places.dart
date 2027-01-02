import 'dart:math';

import 'trips.dart';

enum PlaceKind {
  destination('Destino'),
  attraction('Atração'),
  food('Restaurante ou café'),
  lodging('Hospedagem'),
  transport('Transporte'),
  nature('Natureza'),
  other('Outro');

  const PlaceKind(this.label);
  final String label;
}

class Coordinates {
  const Coordinates(this.latitude, this.longitude);
  final double latitude;
  final double longitude;

  bool get valid =>
      latitude.isFinite &&
      longitude.isFinite &&
      latitude >= -90 &&
      latitude <= 90 &&
      longitude >= -180 &&
      longitude <= 180;

  bool get mapSupported => valid && latitude.abs() <= 85.05112878;

  String get display =>
      '${latitude.toStringAsFixed(6)}, ${longitude.toStringAsFixed(6)}';

  static Coordinates? parse(String lat, String lon) {
    final a = double.tryParse(lat.trim().replaceAll(',', '.'));
    final b = double.tryParse(lon.trim().replaceAll(',', '.'));
    if (a == null || b == null) return null;
    final point = Coordinates(a, b);
    return point.valid ? point : null;
  }

  Map<String, Object> toJson() => {'lat': latitude, 'lon': longitude};

  factory Coordinates.fromJson(Map<String, dynamic> json) => Coordinates(
    (json['lat'] as num).toDouble(),
    (json['lon'] as num).toDouble(),
  );
}

double distanceKm(Coordinates a, Coordinates b) {
  if (!a.valid || !b.valid) throw ArgumentError('Coordenadas inválidas');
  const rad = pi / 180;
  final lat = (b.latitude - a.latitude) * rad;
  final lon = (b.longitude - a.longitude) * rad;
  final h =
      pow(sin(lat / 2), 2) +
      cos(a.latitude * rad) * cos(b.latitude * rad) * pow(sin(lon / 2), 2);
  return 6371.0088 * 2 * asin(sqrt(h.clamp(0.0, 1.0)));
}

String placeId() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256),
  ).map((value) => value.toRadixString(16).padLeft(2, '0')).join();
}

bool validPlaceId(String value) => RegExp(r'^[a-f0-9]{32}$').hasMatch(value);

class SavedPlace {
  const SavedPlace({
    required this.id,
    required this.name,
    required this.kind,
    this.address = '',
    this.point,
    this.notes = '',
    this.favorite = false,
    this.wished = false,
    this.visited = false,
    this.source = 'manual',
    this.externalId,
  });

  final String id;
  final String name;
  final PlaceKind kind;
  final String address;
  final Coordinates? point;
  final String notes;
  final bool favorite;
  final bool wished;
  final bool visited;
  final String source;
  final String? externalId;

  SavedPlace withFavorite(bool value) => SavedPlace(
    id: id,
    name: name,
    kind: kind,
    address: address,
    point: point,
    notes: notes,
    favorite: value,
    wished: wished,
    visited: visited,
    source: source,
    externalId: externalId,
  );

  String? validate() {
    if (!validPlaceId(id) || name.trim().isEmpty || name.length > 120) {
      return 'Informe um nome de até 120 caracteres.';
    }
    if (address.length > 400 ||
        notes.length > 1000 ||
        point?.valid == false ||
        !const ['manual', 'android', 'geonames'].contains(source) ||
        (source == 'geonames'
            ? !validGeoNamesId(externalId)
            : externalId != null)) {
      return 'Confira o endereço, as coordenadas e as observações.';
    }
    return null;
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'kind': kind.name,
    'address': address,
    'point': point?.toJson(),
    'notes': notes,
    'favorite': favorite,
    'wished': wished,
    'visited': visited,
    'source': source,
    if (externalId != null) 'externalId': externalId,
  };

  factory SavedPlace.fromJson(Map<String, dynamic> json) => SavedPlace(
    id: json['id'] as String,
    name: json['name'] as String,
    kind: PlaceKind.values.byName(json['kind'] as String),
    address: json['address'] as String,
    point: json['point'] == null
        ? null
        : Coordinates.fromJson(Map<String, dynamic>.from(json['point'] as Map)),
    notes: json['notes'] as String,
    favorite: json['favorite'] as bool,
    wished: json['wished'] as bool,
    visited: json['visited'] as bool,
    source: json['source'] as String,
    externalId: json['externalId'] as String?,
  );
}

bool validGeoNamesId(String? value) =>
    value != null && RegExp(r'^[1-9][0-9]{0,11}$').hasMatch(value);

class PlaceMatch {
  const PlaceMatch(
    this.name,
    this.address,
    this.point, {
    this.source = 'android',
    this.externalId,
  });
  final String name;
  final String address;
  final Coordinates point;
  final String source;
  final String? externalId;

  bool get valid =>
      name.trim().isNotEmpty &&
      name.length <= 120 &&
      address.length <= 400 &&
      point.valid &&
      (source == 'android' && externalId == null ||
          source == 'geonames' && validGeoNamesId(externalId));

  Map<String, Object> toJson() => {
    'name': name,
    'address': address,
    'point': point.toJson(),
    if (source != 'android') 'source': source,
    if (externalId != null) 'externalId': externalId!,
  };
  factory PlaceMatch.fromJson(Map<String, dynamic> json) => PlaceMatch(
    json['name'] as String,
    json['address'] as String,
    Coordinates.fromJson(Map<String, dynamic>.from(json['point'] as Map)),
    source: json['source'] as String? ?? 'android',
    externalId: json['externalId'] as String?,
  );
}

class PlaceSearchCache {
  const PlaceSearchCache(this.checked, this.matches);
  final DateTime checked;
  final List<PlaceMatch> matches;
  bool fresh(DateTime now) =>
      !now.isBefore(checked) &&
      now.difference(checked) < const Duration(days: 7);
}

class ActivityPin {
  const ActivityPin(this.activityId, this.placeId);
  final int activityId;
  final String placeId;
}

class MapPin {
  const MapPin(this.name, this.point);
  final String name;
  final Coordinates point;
  Map<String, Object> toJson() => {'name': name, ...point.toJson()};
}

abstract interface class PlaceStore {
  Future<List<SavedPlace>> listPlaces();
  Future<void> savePlace(SavedPlace place, {required bool editing});
  Future<void> deletePlace(String id);
  Future<List<String>> listTripPlaces(int tripId);
  Future<void> linkTripPlace(int tripId, String id, bool linked);
  Future<List<ActivityPin>> listActivityPins(int tripId);
  Future<void> linkActivityPin(int tripId, int activityId, String? placeId);
  Future<PlaceSearchCache?> loadPlaceSearch(String query);
  Future<void> savePlaceSearch(String query, PlaceSearchCache cache);
  Future<void> clearPlaceSearch();
}

List<SavedPlace> filterPlaces(Iterable<SavedPlace> items, String query) {
  final key = normalizedSearch(query);
  return items
      .where(
        (p) =>
            normalizedSearch('${p.name} ${p.address} ${p.kind.label}')
                .contains(key),
      )
      .toList();
}

String normalizedPlaceQuery(String value) =>
    value.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

Uri directionsUri(SavedPlace place) {
  final destination =
      place.point?.display ??
      (place.address.isEmpty ? place.name : place.address);
  return Uri.https('www.google.com', '/maps/dir/', {
    'api': '1',
    'destination': destination,
  });
}

Uri externalSearchUri(String text) =>
    Uri.https('www.google.com', '/maps/search/', {'api': '1', 'query': text});
