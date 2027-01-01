import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel;

class VaultPreview {
  const VaultPreview(this.bytes, this.pages);
  final Uint8List bytes;
  final int pages;
}

abstract interface class VaultBridge {
  Future<void> secure(bool active);
  Future<bool> unlock({required bool hasRecords});
  Future<void> lock();
  Future<Uint8List> seal(String scope, Uint8List bytes);
  Future<Uint8List> open(String scope, Uint8List bytes);
  Future<Uint8List?> pick();
  Future<VaultPreview> preview(String scope, Uint8List bytes, int page);
}

class AndroidVaultBridge implements VaultBridge {
  const AndroidVaultBridge();

  static const _channel = MethodChannel('br.com.miau.viagens/vault');

  @override
  Future<void> secure(bool active) => _channel.invokeMethod<void>('secure', active);

  @override
  Future<bool> unlock({required bool hasRecords}) async =>
      await _channel.invokeMethod<bool>('unlock', hasRecords) ?? false;

  @override
  Future<void> lock() => _channel.invokeMethod<void>('lock');

  @override
  Future<Uint8List> seal(String scope, Uint8List bytes) async =>
      (await _channel.invokeMethod<Uint8List>('seal', {
        'scope': scope,
        'bytes': bytes,
      }))!;

  @override
  Future<Uint8List> open(String scope, Uint8List bytes) async =>
      (await _channel.invokeMethod<Uint8List>('open', {
        'scope': scope,
        'bytes': bytes,
      }))!;

  @override
  Future<Uint8List?> pick() => _channel.invokeMethod<Uint8List>('pick');

  @override
  Future<VaultPreview> preview(String scope, Uint8List bytes, int page) async {
    final result = (await _channel.invokeMapMethod<String, Object>('preview', {
      'scope': scope,
      'bytes': bytes,
      'page': page,
    }))!;
    return VaultPreview(result['image'] as Uint8List, result['pages'] as int);
  }
}
