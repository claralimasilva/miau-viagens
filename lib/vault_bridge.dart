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
  Future<Uint8List> importUrl(String url, int maxBytes);
  Future<Uint8List> generateQr(String text, int maxBytes);
  Future<String?> scanQr();
  Future<VaultPreview> preview(
    String scope,
    Uint8List bytes,
    int page, {
    String? password,
  });
}

class AndroidVaultBridge implements VaultBridge {
  const AndroidVaultBridge();

  static const _channel = MethodChannel('br.com.miau.viagens/vault');

  @override
  Future<void> secure(bool active) =>
      _channel.invokeMethod<void>('secure', active);

  @override
  Future<bool> unlock({required bool hasRecords}) async =>
      await _channel.invokeMethod<bool>('unlock', hasRecords) ?? false;

  @override
  Future<void> lock() => _channel.invokeMethod<void>('lock');

  @override
  Future<Uint8List> seal(String scope, Uint8List bytes) async => (await _channel
      .invokeMethod<Uint8List>('seal', {'scope': scope, 'bytes': bytes}))!;

  @override
  Future<Uint8List> open(String scope, Uint8List bytes) async => (await _channel
      .invokeMethod<Uint8List>('open', {'scope': scope, 'bytes': bytes}))!;

  @override
  Future<Uint8List?> pick() => _channel.invokeMethod<Uint8List>('pick');

  @override
  Future<Uint8List> importUrl(String url, int maxBytes) async =>
      (await _channel.invokeMethod<Uint8List>('importUrl', {
        'text': url,
        'maxBytes': maxBytes,
      }))!;

  @override
  Future<Uint8List> generateQr(String text, int maxBytes) async =>
      (await _channel.invokeMethod<Uint8List>('generateQr', {
        'text': text,
        'maxBytes': maxBytes,
      }))!;

  @override
  Future<String?> scanQr() => _channel.invokeMethod<String>('scanQr');

  @override
  Future<VaultPreview> preview(
    String scope,
    Uint8List bytes,
    int page, {
    String? password,
  }) async {
    final result = (await _channel.invokeMapMethod<String, Object>('preview', {
      'scope': scope,
      'bytes': bytes,
      'page': page,
      if (password != null) 'password': password,
    }))!;
    return VaultPreview(result['image'] as Uint8List, result['pages'] as int);
  }
}
