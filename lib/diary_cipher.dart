import 'package:flutter/services.dart';

/// Diary content is encrypted independently of the locked document vault.
/// Never store plaintext or silently fall back if the device key is unavailable.
abstract interface class DiaryCipher {
  Future<void> ensureKey({required bool hasRecords});
  Future<Uint8List> seal(String scope, Uint8List bytes);
  Future<Uint8List> open(String scope, Uint8List bytes);
}

class AndroidDiaryCipher implements DiaryCipher {
  const AndroidDiaryCipher();

  static const _channel = MethodChannel('br.com.miau.viagens/diary-cipher');

  @override
  Future<void> ensureKey({required bool hasRecords}) =>
      _channel.invokeMethod<void>('ensureKey', hasRecords);

  @override
  Future<Uint8List> seal(String scope, Uint8List bytes) async => (await _channel
      .invokeMethod<Uint8List>('seal', {'scope': scope, 'bytes': bytes}))!;

  @override
  Future<Uint8List> open(String scope, Uint8List bytes) async => (await _channel
      .invokeMethod<Uint8List>('open', {'scope': scope, 'bytes': bytes}))!;
}

const diaryCipherOverhead = 29;
