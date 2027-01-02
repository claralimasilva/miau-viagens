import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/services.dart' show rootBundle;

import 'passport.dart';
import 'places.dart';
import 'trips.dart';

/// Conservative exact matching. No substring search, geocoding, GPS lookup,
/// or inferred visits. Colliding aliases deliberately remain ambiguous.
String territoryKey(String value) =>
    normalizedSearch(value)
        .replaceAll(RegExp(r"['’]"), '')
        .replaceAll(RegExp(r'[\s.,_\-]+'), ' ')
        .trim();

class TerritoryBoundary {
  const TerritoryBoundary(
    this.id,
    this.country,
    this.label,
    this.aliases,
    this.polygons,
  );
  final String id;
  final String? country;
  final String label;
  final List<String> aliases;

  /// Multipolygon > polygon > rings. Each ring is a flat sequence of lon/lat
  /// in thousandths of a degree. Interior rings remain holes.
  final List<List<Int32List>> polygons;
}

class PassportAtlas {
  PassportAtlas._(
    List<TerritoryBoundary> countries,
    List<TerritoryBoundary> regions,
    this._regionFiles,
  ) : countries = List.unmodifiable(countries),
      regions = List.unmodifiable(regions) {
    for (final item in countries) {
      _countries[item.id] = item;
      for (final key
          in item.aliases.map(territoryKey).where((s) => s.isNotEmpty)) {
        (_countryAliases[key] ??= <String>{}).add(item.id);
      }
    }
    for (final item in regions) {
      (_regionsByCountry[item.country!] ??= []).add(item);
      final names = _regionAliases[item.country!] ??= {};
      for (final key
          in item.aliases.map(territoryKey).where((s) => s.isNotEmpty)) {
        (names[key] ??= <String>{}).add(item.id);
      }
    }
  }

  final List<TerritoryBoundary> countries, regions;
  final Map<String, List<String>> _regionFiles;
  final _countries = <String, TerritoryBoundary>{};
  final _regionsByCountry = <String, List<TerritoryBoundary>>{};
  final _countryAliases = <String, Set<String>>{};
  final _regionAliases = <String, Map<String, Set<String>>>{};

  TerritoryBoundary? country(String id) => _countries[id];
  List<TerritoryBoundary> regionsOf(String country) =>
      List.unmodifiable(_regionsByCountry[country] ?? const []);
  String? resolveCountry(String name) {
    final ids = _countryAliases[territoryKey(name)];
    return ids?.length == 1 ? ids!.single : null;
  }

  String? resolveRegion(String parent, String name) {
    final ids = _regionAliases[parent]?[territoryKey(name)];
    return ids?.length == 1 ? ids!.single : null;
  }

  static Future<PassportAtlas>? _cached;
  static Future<PassportAtlas> load() async {
    final future = _cached ??= _loadAssets();
    try {
      return await future;
    } catch (_) {
      if (identical(_cached, future)) _cached = null;
      rethrow;
    }
  }

  static Future<PassportAtlas> _loadAssets() async {
    final manifest = await rootBundle.loadString(
      'assets/passport/index.json',
      cache: false,
    );
    final index = jsonDecode(manifest) as Map<String, dynamic>;
    final paths = _paths(index['countries'], 'country');
    final chunks = <String>[manifest];
    for (final name in paths) {
      chunks.add(
        await rootBundle.loadString('assets/passport/$name', cache: false),
      );
    }
    return compute(decodePassportAssetChunks, chunks);
  }

  Future<List<TerritoryBoundary>> loadRegionBoundaries(String country) async {
    final files = _regionFiles[country];
    if (files == null) return regionsOf(country);
    final chunks = <String>[];
    for (final name in files) {
      chunks.add(
        await rootBundle.loadString('assets/passport/$name', cache: false),
      );
    }
    final result = await compute(decodePassportRegionChunks, chunks);
    final expected = regionsOf(country).map((r) => r.id).toSet();
    if (result.length != expected.length ||
        result.any((r) => r.country != country || !expected.contains(r.id)) ||
        result.map((r) => r.id).toSet().length != result.length) {
      throw const FormatException('Regiões sem correspondência');
    }
    return result;
  }
}

List<String> _paths(Object? value, String prefix) {
  final names = List<String>.from(value as List);
  if (names.isEmpty ||
      names.length > 20 ||
      names.any((n) => !RegExp('^$prefix-[0-9]{2}\\.json\$').hasMatch(n))) {
    throw const FormatException('Arquivos de mapa inválidos');
  }
  return names;
}

List<dynamic> _rows(String raw) {
  if (raw.length > 184320) {
    throw const FormatException('Arquivo de mapa grande demais');
  }
  return jsonDecode(raw) as List;
}

PassportAtlas decodePassportAssetChunks(List<String> chunks) {
  final index = jsonDecode(chunks.first) as Map<String, dynamic>;
  final files = Map<String, dynamic>.from(index['regionFiles'] as Map);
  final parents = <String, List<String>>{};
  for (final entry in files.entries) {
    if (!RegExp(r'^[A-Z0-9]{3}$').hasMatch(entry.key)) {
      throw const FormatException('País inválido');
    }
    parents[entry.key] = _paths(
      entry.value,
      'region-${entry.key.toLowerCase()}',
    );
  }
  return _decodeAtlas({
    'version': index['version'],
    'countries': [for (final chunk in chunks.skip(1)) ..._rows(chunk)],
    'regions': index['regions'],
  }, parents);
}

List<TerritoryBoundary> decodePassportRegionChunks(List<String> chunks) {
  final decoder = _BoundaryDecoder();
  return [
    for (final chunk in chunks)
      for (final row in _rows(chunk)) decoder.boundary(row, region: true),
  ];
}

PassportAtlas decodePassportAtlas(String raw) {
  if (raw.length > 3000000) throw const FormatException('Mapa grande demais');
  return _decodeAtlas(jsonDecode(raw) as Map<String, dynamic>, const {});
}

class _BoundaryDecoder {
  int points = 0;
  TerritoryBoundary boundary(
    Object? value, {
    required bool region,
    bool metadata = false,
  }) {
    final row = value as List;
    if (row.length != (metadata ? 4 : 5)) {
      throw const FormatException('Registro de mapa inválido');
    }
    final id = row[0] as String;
    final country = row[1] as String?;
    final label = row[2] as String;
    final aliases = List<String>.from(row[3] as List);
    if (id.isEmpty ||
        label.isEmpty ||
        aliases.isEmpty ||
        region != (country != null)) {
      throw const FormatException('Identidade de mapa inválida');
    }
    if (metadata) {
      return TerritoryBoundary(
        id,
        country,
        label,
        List.unmodifiable(aliases),
        const [],
      );
    }
    final polygons = <List<Int32List>>[];
    for (final polygon in row[4] as List) {
      final rings = <Int32List>[];
      for (final ring in polygon as List) {
        final raw = ring as List;
        if (raw.length < 8 || raw.length.isOdd) {
          throw const FormatException('Limite de mapa inválido');
        }
        points += raw.length ~/ 2;
        if (points > 200000) {
          throw const FormatException('Limite de pontos excedido');
        }
        final coordinates = Int32List(raw.length);
        for (var i = 0; i < raw.length; i += 2) {
          final lon = raw[i] as int, lat = raw[i + 1] as int;
          if (lon.abs() > 180000 || lat.abs() > 90000) {
            throw const FormatException('Coordenada de mapa inválida');
          }
          coordinates[i] = lon;
          coordinates[i + 1] = lat;
        }
        if (coordinates[0] != coordinates[coordinates.length - 2] ||
            coordinates[1] != coordinates.last) {
          throw const FormatException('Polígono aberto');
        }
        rings.add(coordinates);
      }
      if (rings.isEmpty) throw const FormatException('Polígono vazio');
      polygons.add(List.unmodifiable(rings));
    }
    if (polygons.isEmpty) throw const FormatException('Território vazio');
    return TerritoryBoundary(
      id,
      country,
      label,
      List.unmodifiable(aliases),
      List.unmodifiable(polygons),
    );
  }
}

PassportAtlas _decodeAtlas(
  Map<String, dynamic> data,
  Map<String, List<String>> regionFiles,
) {
  if (data['version'] != 1) {
    throw const FormatException('Versão de mapa inválida');
  }
  final decoder = _BoundaryDecoder();
  final countryRows = data['countries'] as List;
  final regionRows = data['regions'] as List;
  if (countryRows.length > 300 || regionRows.length > 400) {
    throw const FormatException('Limite de territórios excedido');
  }
  final countries = [
    for (final row in countryRows) decoder.boundary(row, region: false),
  ];
  final regions = [
    for (final row in regionRows)
      decoder.boundary(row, region: true, metadata: regionFiles.isNotEmpty),
  ];
  final countryIds = countries.map((c) => c.id).toSet();
  if (countryIds.length != countries.length ||
      regions.map((r) => r.id).toSet().length != regions.length ||
      regions.any((r) => !countryIds.contains(r.country)) ||
      (regionFiles.isNotEmpty &&
          (regionFiles.keys.any((id) => !countryIds.contains(id)) ||
              regions.any((r) => !regionFiles.containsKey(r.country))))) {
    throw const FormatException('Territórios duplicados ou sem país');
  }
  return PassportAtlas._(countries, regions, regionFiles);
}

class PassportMapPin {
  const PassportMapPin(this.city, this.country, this.point);
  final String city;
  final String? country;
  final Coordinates point;
}

class PassportTerritories {
  PassportTerritories(PassportAtlas atlas, Iterable<PassportVisit> visits) {
    final uniquePins = <String>{};
    for (final visit in visits) {
      final country = atlas.resolveCountry(visit.country);
      if (country == null) {
        unmatchedCountries.add(visit.country);
      } else {
        countries.add(country);
      }
      if (visit.region.trim().isNotEmpty) {
        final region = country == null
            ? null
            : atlas.resolveRegion(country, visit.region);
        if (region == null) {
          unmatchedRegions.add('${visit.region} · ${visit.country}');
        } else {
          regions.add(region);
        }
      }
      // An explicit pin never grants a visited country/region, including when
      // its position differs from the manually named country.
      final point = visit.point;
      if (point != null && point.valid && uniquePins.add(visit.cityKey)) {
        pins.add(PassportMapPin(visit.city, country, point));
      }
    }
  }

  final countries = <String>{};
  final regions = <String>{};
  final unmatchedCountries = <String>{};
  final unmatchedRegions = <String>{};
  final pins = <PassportMapPin>[];
}
