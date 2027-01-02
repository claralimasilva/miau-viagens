import 'package:flutter/services.dart' show MethodChannel;

import 'places.dart';

abstract interface class PlaceBridge {
  Future<List<PlaceMatch>> search(String query);
  Future<void> openMap(List<MapPin> pins, {required bool dark});
  Future<void> openExternal(Uri uri);
}

class AndroidPlaceBridge implements PlaceBridge {
  const AndroidPlaceBridge();
  static const _channel = MethodChannel('br.com.miau.viagens/places');

  @override
  Future<List<PlaceMatch>> search(String query) async {
    final result = await _channel
        .invokeListMethod<Object?>('search', query)
        .timeout(const Duration(seconds: 15));
    return [
      for (final raw in result ?? [])
        PlaceMatch.fromJson(Map<String, dynamic>.from(raw as Map)),
    ].where((match) => match.valid).take(8).toList();
  }

  @override
  Future<void> openMap(List<MapPin> pins, {required bool dark}) async {
    final visible = pins.where((p) => p.point.mapSupported).take(300).toList();
    await _channel.invokeMethod<void>('map', {
      'pins': visible.map((p) => p.toJson()).toList(),
      'dark': dark,
    });
  }

  @override
  Future<void> openExternal(Uri uri) =>
      _channel.invokeMethod<void>('external', uri.toString());
}

class PlaceSearchResult {
  const PlaceSearchResult(
    this.matches, {
    required this.cached,
    required this.stale,
  });
  final List<PlaceMatch> matches;
  final bool cached;
  final bool stale;
}

class PlaceSearchRepository {
  PlaceSearchRepository(this.store, this.bridge);
  final PlaceStore store;
  final PlaceBridge bridge;
  bool _busy = false;
  DateTime? _last;

  Future<PlaceSearchResult> search(
    String raw, {
    DateTime? now,
    bool refresh = false,
  }) async {
    final query = normalizedPlaceQuery(raw);
    if (query.length < 3 || query.length > 200) {
      throw ArgumentError('Use de 3 a 200 caracteres.');
    }
    if (_busy) throw StateError('Consulta em andamento');
    _busy = true;
    try {
      final time = now ?? DateTime.now().toUtc();
      final cache = await store.loadPlaceSearch(query);
      if (!refresh && cache != null && cache.fresh(time)) {
        return PlaceSearchResult(cache.matches, cached: true, stale: false);
      }
      if (_last != null &&
          time.difference(_last!) < const Duration(seconds: 2)) {
        if (cache != null) {
          return PlaceSearchResult(
            cache.matches,
            cached: true,
            stale: !cache.fresh(time),
          );
        }
        throw StateError('Aguarde dois segundos entre consultas.');
      }
      _last = time;
      try {
        final matches = await bridge.search(raw.trim());
        await store.savePlaceSearch(query, PlaceSearchCache(time, matches));
        return PlaceSearchResult(matches, cached: false, stale: false);
      } catch (_) {
        if (cache != null) {
          return PlaceSearchResult(
            cache.matches,
            cached: true,
            stale: !cache.fresh(time),
          );
        }
        rethrow;
      }
    } finally {
      _busy = false;
    }
  }
}
