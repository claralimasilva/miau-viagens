import 'package:flutter/services.dart' show MethodChannel;

import 'travel_mode.dart';

class TravelBridge {
  const TravelBridge();
  static const _channel = MethodChannel('br.com.miau.viagens/travel');

  void onTap(void Function()? callback) {
    _channel.setMethodCallHandler(
      callback == null
          ? null
          : (call) async {
              if (call.method == 'tapReady') callback();
            },
    );
  }

  Future<String> deviceZone() async =>
      (await _channel.invokeMethod<String>('zone'))!;

  Future<String?> civilDay(String zone, DateTime instant) =>
      _channel.invokeMethod<String>('day', {
        'zone': zone,
        'at': instant.millisecondsSinceEpoch,
      });

  Future<DateTime?> resolve(String day, int minute, String zone) async {
    final value = await _channel.invokeMethod<int>('resolve', {
      'day': day,
      'minute': minute,
      'zone': zone,
    });
    return value == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(value, isUtc: true);
  }

  Future<bool> permission({bool request = false}) async =>
      await _channel.invokeMethod<bool>(request ? 'permission' : 'allowed') ??
      false;

  Future<List<TripReminder>> list(int tripId) async {
    final rows = await _channel.invokeListMethod<Object?>('list', tripId);
    return [
      for (final row in rows ?? [])
        TripReminder.fromJson(Map<String, dynamic>.from(row as Map)),
    ];
  }

  Future<void> schedule(TripReminder reminder) =>
      _channel.invokeMethod<void>('schedule', reminder.toJson());

  Future<void> remove(String key) => _channel.invokeMethod<void>('remove', key);

  Future<void> retainTrips(List<int> tripIds) =>
      _channel.invokeMethod<void>('retain', tripIds);

  Future<Map<String, dynamic>?> takeTap() async =>
      _channel.invokeMapMethod<String, dynamic>('tap');

  Future<void> settings() => _channel.invokeMethod<void>('settings');

  Future<void> attribution() => _channel.invokeMethod<void>('attribution');
}
