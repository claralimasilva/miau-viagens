import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';

const _origin = 'https://gpdlrimrskohvgcanuod.supabase.co';
const _publishable = 'sb_publishable_s_rss8MaInl5RhnhbaltRQ_ey0oqBMM';
const _redirect = 'https://miau-conta.vercel.app/callback/miau-viagens';
const _client = String.fromEnvironment('MIAU_VIAGENS_OAUTH_CLIENT_ID');
const _enabled = bool.fromEnvironment('MIAU_VIAGENS_COVER_CLOUD');
const _scope = 'miau_viagens_cover';
final _hex = RegExp(r'^[a-f0-9]{64}$');
final _uuid = RegExp(
  r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$',
);

class CloudCoverRecord {
  const CloudCoverRecord(this.digest, this.state);
  final String digest;
  final String state;
  bool get ready => state == 'ready';
}

class CoverCloudFailure implements Exception {
  const CoverCloudFailure(this.message);
  final String message;
}

/// Optional, dedicated Conta Miau OAuth session. Never use another app's
/// client ID or bundle service-role/AWS credentials in the APK.
class CoverCloud extends ChangeNotifier {
  static final instance = CoverCloud();
  static bool get configured => _enabled && _uuid.hasMatch(_client);
  static const _channel = MethodChannel('br.com.miau.viagens/cover-account');
  final _storage = const FlutterSecureStorage();
  Map<String, dynamic>? _session;
  bool busy = false;
  bool _initialized = false;
  bool _resumeQueued = false;
  String? message;
  String? get owner => _session?['owner'] as String?;
  String? get email => _session?['email'] as String?;
  String? get _token => _session?['access_token'] as String?;

  Future<T> _run<T>(Future<T> Function() action) async {
    if (!configured) {
      throw const CoverCloudFailure('Nuvem ainda não habilitada.');
    }
    if (busy) throw const CoverCloudFailure('Aguarde a operação em andamento.');
    busy = true;
    message = null;
    notifyListeners();
    try {
      return await action();
    } on CoverCloudFailure catch (e) {
      message = e.message;
      rethrow;
    } catch (_) {
      message = 'Não foi possível acessar a nuvem. A cópia local foi mantida.';
      throw CoverCloudFailure(message!);
    } finally {
      busy = false;
      notifyListeners();
      if (_resumeQueued) {
        _resumeQueued = false;
        unawaited(resume());
      }
    }
  }

  Future<Uint8List> _request(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, String>? form,
    Uint8List? body,
    bool jsonBody = false,
    String? token,
    int max = 1024 * 1024,
  }) async {
    final http = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    try {
      return await (() async {
        final uri = Uri.parse('$_origin$path').replace(queryParameters: query);
        final req = await http.openUrl(method, uri);
        req.followRedirects = false;
        req.headers.set('apikey', _publishable);
        if (token != null) req.headers.set('Authorization', 'Bearer $token');
        if (form != null) {
          req.headers.contentType = ContentType.parse(
            'application/x-www-form-urlencoded',
          );
          req.write(Uri(queryParameters: form).query);
        }
        if (body != null) {
          req.headers.contentType = jsonBody ? ContentType.json : ContentType('image', 'jpeg');
          req.contentLength = body.length;
          req.add(body);
        }
        final res = await req.close();
        final result = BytesBuilder(copy: false);
        await for (final chunk in res) {
          if (result.length + chunk.length > max) {
            throw const CoverCloudFailure('Resposta acima do limite.');
          }
          result.add(chunk);
        }
        if (res.statusCode < 200 || res.statusCode >= 300) {
          throw CoverCloudFailure(switch (res.statusCode) {
            401 || 403 => 'Acesso expirado. Entre novamente na Conta Miau.',
            409 => 'Limite ou conflito na nuvem. A capa local foi mantida.',
            429 => 'Limite temporário. Tente novamente mais tarde.',
            503 => 'Nuvem temporariamente indisponível.',
            _ => 'Não foi possível concluir. A capa local foi mantida.',
          });
        }
        return result.takeBytes();
      })().timeout(const Duration(seconds: 45));
    } finally {
      http.close(force: true);
    }
  }

  Future<Map<String, dynamic>> _json(
    String method,
    String path, {
    Map<String, String>? form,
    String? token,
  }) async {
    final result = await _request(
      method,
      path,
      form: form,
      token: token,
      max: 64 * 1024,
    );
    final object = jsonDecode(utf8.decode(result));
    if (object is! Map<String, dynamic>) throw StateError('Invalid response');
    return object;
  }

  String _random() => base64Url
      .encode(List<int>.generate(32, (_) => Random.secure().nextInt(256)))
      .replaceAll('=', '');

  Future<void> startLogin() => _run(() async {
    if (owner != null) return;
    final state = _random(), verifier = _random();
    final challenge = base64Url
        .encode(sha256.convert(ascii.encode(verifier)).bytes)
        .replaceAll('=', '');
    await _storage.write(
      key: '${_scope}_pending',
      value: jsonEncode({
        'state': state,
        'verifier': verifier,
        'at': DateTime.now().millisecondsSinceEpoch,
        'client': _client,
      }),
    );
    final uri = Uri.parse('$_origin/auth/v1/oauth/authorize').replace(
      queryParameters: {
        'response_type': 'code',
        'client_id': _client,
        'redirect_uri': _redirect,
        'scope': 'email',
        'state': state,
        'code_challenge': challenge,
        'code_challenge_method': 'S256',
      },
    );
    try {
      await _channel.invokeMethod<void>('open', uri.toString());
      message = 'Conclua o acesso no navegador e retorne.';
    } catch (_) {
      await _storage.delete(key: '${_scope}_pending');
      rethrow;
    }
  });

  Future<void> _accept(
    Map<String, dynamic> tokens, {
    String? expected,
    String? refresh,
  }) async {
    final access = tokens['access_token'];
    final renewed = tokens['refresh_token'] ?? refresh;
    if (access is! String ||
        access.isEmpty ||
        renewed is! String ||
        renewed.isEmpty) {
      throw StateError('Invalid session');
    }
    final identity = await _json(
      'GET',
      '/auth/v1/oauth/userinfo',
      token: access,
    );
    final subject = identity['sub'];
    if (subject is! String ||
        !_uuid.hasMatch(subject) ||
        identity['email_verified'] != true ||
        (expected != null && subject != expected)) {
      throw StateError('Invalid identity');
    }
    final seconds = tokens['expires_in'];
    if (seconds is! num || seconds < 1 || seconds > 86400) {
      throw StateError('Invalid expiry');
    }
    final session = <String, dynamic>{
      'owner': subject,
      'email': identity['email'],
      'access_token': access,
      'refresh_token': renewed,
      'expiry': DateTime.now().millisecondsSinceEpoch + seconds.toInt() * 1000,
      'client': _client,
    };
    await _storage.write(key: '${_scope}_session', value: jsonEncode(session));
    _session = session;
  }

  Future<void> _callback(String raw) async {
    final uri = Uri.parse(raw);
    if (uri.hasFragment ||
        uri.replace(query: '').toString().replaceFirst(RegExp(r'\?$'), '') !=
            _redirect) {
      throw StateError('Invalid callback');
    }
    final saved = await _storage.read(key: '${_scope}_pending');
    if (saved == null) return; // duplicate callback after a completed request
    final pending = jsonDecode(saved) as Map<String, dynamic>;
    final q = uri.queryParametersAll;
    final age = DateTime.now().millisecondsSinceEpoch - (pending['at'] as int);
    if (age < 0 ||
        age > 600000 ||
        pending['client'] != _client ||
        q['state']?.length != 1 ||
        q['state']!.single != pending['state'] ||
        owner != null) {
      throw StateError('Invalid callback');
    }
    await _storage.delete(key: '${_scope}_pending');
    if (q['code']?.length != 1 ||
        q['code']!.single.isEmpty ||
        q.containsKey('error')) {
      throw StateError('Authorization rejected');
    }
    await _accept(
      await _json(
        'POST',
        '/auth/v1/oauth/token',
        form: {
          'grant_type': 'authorization_code',
          'client_id': _client,
          'redirect_uri': _redirect,
          'code': q['code']!.single,
          'code_verifier': pending['verifier'] as String,
        },
      ),
    );
    message = 'Conta Miau conectada.';
  }

  Future<void> _restore() async {
    if (_initialized) return;
    final raw = await _storage.read(key: '${_scope}_session');
    if (raw != null) {
      final old = jsonDecode(raw) as Map<String, dynamic>;
      if (old['client'] != _client ||
          old['owner'] is! String ||
          old['refresh_token'] is! String) {
        throw StateError('Invalid session');
      }
      // Verify or refresh before exposing any cloud photo.
      if ((old['expiry'] as int) >
          DateTime.now().millisecondsSinceEpoch + 60000) {
        final identity = await _json(
          'GET',
          '/auth/v1/oauth/userinfo',
          token: old['access_token'] as String,
        );
        if (identity['sub'] != old['owner'] ||
            identity['email_verified'] != true) {
          throw StateError('Invalid identity');
        }
        _session = old;
      } else {
        await _refresh(old);
      }
    }
    _initialized = true;
  }

  Future<void> _refresh(Map<String, dynamic> old) async {
    await _accept(
      await _json(
        'POST',
        '/auth/v1/oauth/token',
        form: {
          'grant_type': 'refresh_token',
          'client_id': _client,
          'refresh_token': old['refresh_token'] as String,
        },
      ),
      expected: old['owner'] as String,
      refresh: old['refresh_token'] as String,
    );
  }

  Future<void> resume() async {
    if (!configured) return;
    if (busy) {
      _resumeQueued = true;
      return;
    }
    try {
      await _run(() async {
        await _restore();
        final raw = await _channel.invokeMethod<String>('takeCallback');
        if (raw != null) await _callback(raw);
      });
    } catch (_) {
      /* surfaced by message; no navigation or silent upload */
    }
  }

  Future<void> signOut() => _run(() async {
    final token = _token;
    await _storage.delete(key: '${_scope}_pending');
    await _storage.delete(key: '${_scope}_session');
    _session = null;
    _initialized = true;
    if (token != null) {
      try {
        await _request(
          'POST',
          '/auth/v1/logout',
          query: {'scope': 'local'},
          token: token,
          max: 65536,
        );
      } catch (_) {}
    }
  });
  Future<String> _access() async {
    await _restore();
    final session = _session;
    if (session == null) {
      throw const CoverCloudFailure('Entre na Conta Miau em Ajustes.');
    }
    if ((session['expiry'] as int) <=
        DateTime.now().millisecondsSinceEpoch + 60000) {
      await _refresh(session);
    }
    return _token!;
  }

  Future<Map<String, dynamic>> collaboration(
    String expectedOwner, String action, Map<String, Object?> args,
  ) => _run(() async {
    final token = await _access();
    if (owner != expectedOwner) {
      throw const CoverCloudFailure('A conta mudou. Abra a colaboração novamente.');
    }
    final raw = await _request(
      'POST', '/rest/v1/rpc/viagens_collaboration_v1',
      token: token, jsonBody: true,
      body: Uint8List.fromList(utf8.encode(jsonEncode({'action': action, 'args': args}))),
      max: 512 * 1024,
    );
    if (owner != expectedOwner) throw const CoverCloudFailure('A conta mudou.');
    return Map<String, dynamic>.from(jsonDecode(utf8.decode(raw)) as Map);
  });

  Future<void> saveCover(Uint8List bytes) => _run(() async {
    if (bytes.isEmpty || bytes.length > 1024 * 1024) {
      throw const CoverCloudFailure('A capa deve ter até 1 MB.');
    }
    final digest = sha256.convert(bytes).toString();
    final result = await _request(
      'PUT',
      '/functions/v1/miau-viagens-covers',
      query: {'sha256': digest},
      token: await _access(),
      body: bytes,
      max: 65536,
    );
    final data = jsonDecode(utf8.decode(result));
    if (data is! Map ||
        data['sha256'] != digest ||
        data['bytes'] != bytes.length) {
      throw StateError('Invalid upload');
    }
    message = 'Capa guardada na nuvem.';
  });
  Future<List<CloudCoverRecord>> listCovers() => _run(() async {
    final data = await _json(
      'GET',
      '/functions/v1/miau-viagens-covers',
      token: await _access(),
    );
    final records = data['covers'];
    if (records is! List || records.length > 50) {
      throw StateError('Invalid list');
    }
    return [
      for (final row in records)
        if (row is Map &&
            row['digest'] is String &&
            _hex.hasMatch(row['digest']) &&
            const ['ready', 'pending', 'deleting'].contains(row['state']))
          CloudCoverRecord(row['digest'] as String, row['state'] as String),
    ];
  });
  Future<void> removeCover(String digest) => _run(() async {
    if (!_hex.hasMatch(digest)) throw StateError('Invalid cover');
    final bytes = await _request(
      'DELETE',
      '/functions/v1/miau-viagens-covers',
      query: {'sha256': digest},
      token: await _access(),
      max: 65536,
    );
    final result = jsonDecode(utf8.decode(bytes));
    if (result is! Map ||
        result['removed'] != true ||
        result['sha256'] != digest) {
      throw StateError('Removal incomplete');
    }
    message = 'Capa excluída da nuvem. Cópia local mantida.';
  });
  Future<Uint8List> getCover(String digest) => _run(() async {
    if (!_hex.hasMatch(digest)) throw StateError('Invalid cover');
    final bytes = await _request(
      'GET',
      '/functions/v1/miau-viagens-covers',
      query: {'sha256': digest},
      token: await _access(),
    );
    if (sha256.convert(bytes).toString() != digest) {
      throw StateError('Invalid cover hash');
    }
    return bytes;
  });
}
