import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';

import 'collaboration_cache.dart';
import 'collaboration_background.dart';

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
  const CoverCloudFailure(
    this.message, {
    this.transient = false,
    this.denied = false,
    this.busy = false,
    this.statusCode,
  });
  final String message;
  final bool transient;
  final bool denied;
  final bool busy;
  final int? statusCode;
}

/// Optional, dedicated Conta Miau OAuth session. Never use another app's
/// client ID or bundle service-role/AWS credentials in the APK.
class CoverCloud extends ChangeNotifier {
  static final instance = CoverCloud();
  static bool get configured => _enabled && _uuid.hasMatch(_client);
  static const _channel = MethodChannel('br.com.miau.viagens/cover-account');
  final _storage = const FlutterSecureStorage();
  Map<String, dynamic>? _session;
  String? _offlineOwner;
  String? _offlineSessionKey;
  int _collaborationRevision = 0;
  Future<void>? _proofInvalidation;

  /// The cloud owner remains available ONLY after online validation.
  /// The offline identity permits a bounded local replica read, never RPCs.
  String? get collaborationOwner => owner ?? _offlineOwner;
  String? get collaborationSessionKey =>
      _session?['collaboration_session'] as String? ?? _offlineSessionKey;
  int get collaborationRevision => _collaborationRevision;
  bool get collaborationConfigured => configured;

  /// Wired by the app to clear cached workspaces when authentication ends.
  Future<void> Function(String account)? purgeCollaborationCache;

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
    if (busy || _proofInvalidation != null) {
      throw const CoverCloudFailure(
        'Aguarde a operação em andamento.',
        busy: true,
      );
    }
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
    bool backupBody = false,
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
          req.headers.contentType = jsonBody
              ? ContentType.json
              : backupBody
              ? ContentType.binary
              : ContentType('image', 'jpeg');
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
          final status = res.statusCode;
          var rejectedRefresh = false;
          // OAuth refresh-token denial can arrive as 400 invalid_grant.
          // Do not treat that (or a membership 401/403) as offline access.
          if (status == 400 &&
              path == '/auth/v1/oauth/token' &&
              form?['grant_type'] == 'refresh_token') {
            try {
              final error = jsonDecode(utf8.decode(result.toBytes()));
              rejectedRefresh =
                  error is Map &&
                  (error['error'] == 'invalid_grant' ||
                      error['error_code'] == 'refresh_token_not_found' ||
                      error['error_code'] == 'refresh_token_already_used');
            } catch (_) {
              // Malformed response is a hard failure, not offline proof.
            }
          }
          throw CoverCloudFailure(
            switch (status) {
              401 || 403 =>
                'Acesso não autorizado. Verifique sua conta ou participação.',
              409 => 'Limite ou conflito na nuvem. A capa local foi mantida.',
              429 => 'Limite temporário. Tente novamente mais tarde.',
              503 => 'Nuvem temporariamente indisponível.',
              _ => 'Não foi possível concluir. A cópia local foi mantida.',
            },
            statusCode: status,
            denied: status == 401 || status == 403 || rejectedRefresh,
            transient: status == 408 || status == 429 || status >= 500,
          );
        }
        return result.takeBytes();
      })().timeout(const Duration(seconds: 45));
    } on SocketException {
      throw const CoverCloudFailure(
        'Sem conexão. Tente novamente quando estiver online.',
        transient: true,
      );
    } on TimeoutException {
      throw const CoverCloudFailure(
        'A conexão demorou demais.',
        transient: true,
      );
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

  Future<Uri> _beginLogin() async {
    if (collaborationOwner != null) {
      throw const CoverCloudFailure(
        'Saia da conta atual antes de entrar novamente.',
      );
    }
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
    return Uri.parse('$_origin/auth/v1/oauth/authorize').replace(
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
  }

  Future<void> _openLogin(Uri uri) async {
    try {
      await _channel.invokeMethod<void>('open', uri.toString());
      message = 'Conclua o acesso no navegador e retorne.';
    } catch (_) {
      await _storage.delete(key: '${_scope}_pending');
      rethrow;
    }
  }

  Future<Uri> beginLogin() => _run(_beginLogin);
  Future<void> openLogin(Uri uri) => _run(() => _openLogin(uri));
  Future<void> completeLogin(Uri uri) => _run(() => _callback(uri.toString()));
  Future<void> cancelLogin() => _run(() async {
    await _storage.delete(key: '${_scope}_pending');
    message = 'Acesso cancelado. Os dados locais foram mantidos.';
  });

  Future<void> startLogin() => _run(() async {
    if (collaborationOwner != null) return;
    await _openLogin(await _beginLogin());
  });

  Future<void> _accept(
    Map<String, dynamic> tokens, {
    String? expected,
    String? refresh,
    String? sessionKey,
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
      throw const CoverCloudFailure('Identidade não autorizada.', denied: true);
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
      'collaboration_session':
          sessionKey != null && validCollaborationSessionKey(sessionKey)
          ? sessionKey
          : _random(),
    };
    await _storage.write(key: '${_scope}_session', value: jsonEncode(session));
    _setSession(session);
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
        collaborationOwner != null) {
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

  void _setSession(
    Map<String, dynamic>? session, {
    String? offlineOwner,
    String? offlineKey,
  }) {
    final beforeOwner = collaborationOwner;
    final beforeKey = collaborationSessionKey;
    _session = session;
    _offlineOwner = offlineOwner;
    _offlineSessionKey = offlineKey;
    if (beforeOwner != collaborationOwner ||
        beforeKey != collaborationSessionKey) {
      _collaborationRevision++;
    }
  }

  bool _validPersistedSession(Map<String, dynamic> session) =>
      session['client'] == _client &&
      session['owner'] is String &&
      _uuid.hasMatch(session['owner'] as String) &&
      session['refresh_token'] is String &&
      (session['refresh_token'] as String).isNotEmpty &&
      session['access_token'] is String &&
      (session['access_token'] as String).isNotEmpty &&
      session['expiry'] is int;

  Future<void> _endLocalSession(String? account, String? sessionKey) async {
    // Hide immediately, even if a subsequent storage operation fails.
    _setSession(null);
    _initialized = true;
    notifyListeners();
    Object? failure;
    Future<void> attempt(Future<void> Function() action) async {
      try {
        await action();
      } catch (error) {
        failure ??= error;
      }
    }

    if (sessionKey != null && validCollaborationSessionKey(sessionKey)) {
      // If deleting persisted session is interrupted, cold restore cannot
      // treat that local identity as a still-valid offline grant.
      await attempt(
        () => _storage.write(key: '${_scope}_ended', value: sessionKey),
      );
    }
    // A failed tombstone must never suppress the independent deletion.
    await attempt(() => _storage.delete(key: '${_scope}_pending'));
    await attempt(() => _storage.delete(key: '${_scope}_session'));
    if (account != null) {
      await attempt(() async {
        await purgeCollaborationCache?.call(account);
      });
    }
    await attempt(CollaborationBackground.signedOut);
    if (failure != null) {
      throw const CoverCloudFailure(
        'A sessão foi bloqueada neste aparelho, mas a limpeza não foi confirmada.',
        denied: true,
      );
    }
  }

  /// If confirmed revocation could not remove the encrypted cache, invalidate
  /// this local offline lease for ALL replicas. Online credentials are not
  /// widened. Old copies cannot be opened after a new session key is persisted.
  Future<void> invalidateOfflineProof(String account, String expectedKey) {
    if (collaborationOwner != account ||
        collaborationSessionKey != expectedKey) {
      return Future.value();
    }
    final existing = _proofInvalidation;
    if (existing != null) return existing;
    // This rare path runs outside an RPC, once the UI knows authorization
    // ended but cache deletion failed. Exclude other session mutations while
    // waiting for any already-running request and performing the key rotation.
    final operation = Future<void>.microtask(() async {
      if (busy) {
        final idle = Completer<void>();
        void observe() {
          if (!busy && !idle.isCompleted) idle.complete();
        }

        addListener(observe);
        try {
          observe();
          await idle.future;
        } finally {
          removeListener(observe);
        }
      }
      await _rotateOfflineProof(account, expectedKey);
    });
    _proofInvalidation = operation;
    return operation.whenComplete(() {
      if (identical(_proofInvalidation, operation)) {
        _proofInvalidation = null;
        notifyListeners();
      }
    });
  }

  Future<void> _rotateOfflineProof(String account, String expectedKey) async {
    if (collaborationOwner != account ||
        collaborationSessionKey != expectedKey) {
      return;
    }
    try {
      final raw = await _storage.read(key: '${_scope}_session');
      if (raw == null) throw const FormatException('Sessão indisponível.');
      final saved = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      if (!_validPersistedSession(saved) ||
          saved['owner'] != account ||
          saved['collaboration_session'] != expectedKey ||
          collaborationOwner != account ||
          collaborationSessionKey != expectedKey) {
        throw const FormatException('Sessão alterada.');
      }
      // First tombstone the old identity. Even if the subsequent session
      // write fails, cold restore cannot use the revoked cache.
      await _storage.write(key: '${_scope}_ended', value: expectedKey);
      saved['collaboration_session'] = _random();
      await _storage.write(key: '${_scope}_session', value: jsonEncode(saved));
      if (collaborationOwner == account &&
          collaborationSessionKey == expectedKey) {
        _setSession(owner == account ? saved : null);
        _initialized = owner != null;
        notifyListeners();
        await CollaborationBackground.signedOut();
      }
    } catch (_) {
      if (collaborationOwner == account &&
          collaborationSessionKey == expectedKey) {
        try {
          await _endLocalSession(account, expectedKey);
        } catch (_) {
          // UI identity already cleared; never reopen old content in memory.
        }
      }
      rethrow;
    }
  }

  Future<void> _restore() async {
    if (_initialized) return;
    Map<String, dynamic>? old;
    try {
      final raw = await _storage.read(key: '${_scope}_session');
      if (raw == null) {
        _setSession(null);
        _initialized = true;
        return;
      }
      old = jsonDecode(raw) as Map<String, dynamic>;
      if (!_validPersistedSession(old)) {
        throw const FormatException('Sessão local inválida.');
      }
      final key = old['collaboration_session'];
      if (key != null &&
          (key is! String || !validCollaborationSessionKey(key))) {
        throw const FormatException('Identidade local inválida.');
      }
      if (key != null && await _storage.read(key: '${_scope}_ended') == key) {
        throw const CoverCloudFailure('Sessão encerrada.', denied: true);
      }

      // Verify or refresh before exposing any cloud photo or granting RPCs.
      if ((old['expiry'] as int) >
          DateTime.now().millisecondsSinceEpoch + 60000) {
        final identity = await _json(
          'GET',
          '/auth/v1/oauth/userinfo',
          token: old['access_token'] as String,
        );
        if (identity['sub'] != old['owner'] ||
            identity['email_verified'] != true) {
          throw const CoverCloudFailure(
            'Identidade não autorizada.',
            denied: true,
          );
        }
        if (key == null) {
          // Older builds had no local session identity. Add it only after
          // successful online verification, never on an offline restore.
          old['collaboration_session'] = _random();
          await _storage.write(
            key: '${_scope}_session',
            value: jsonEncode(old),
          );
        }
        _setSession(old);
      } else {
        await _refresh(old);
      }
      _initialized = true;
    } on CoverCloudFailure catch (error) {
      final account = old?['owner'];
      final key = old?['collaboration_session'];
      if (error.denied) {
        await _endLocalSession(
          account is String ? account : null,
          key is String ? key : null,
        );
      } else if (error.transient &&
          old != null &&
          _validPersistedSession(old) &&
          account is String &&
          key is String &&
          validCollaborationSessionKey(key)) {
        // No bearer token exposed. Only same-session encrypted cache may open.
        _setSession(null, offlineOwner: account, offlineKey: key);
      } else {
        _setSession(null);
      }
      rethrow;
    } catch (_) {
      _setSession(null);
      rethrow;
    }
  }

  Future<void> _refresh(Map<String, dynamic> old) async {
    try {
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
        sessionKey: old['collaboration_session'] as String?,
      );
    } on CoverCloudFailure catch (error) {
      // Cold restore performs its own invalidation. For an established
      // session, a rejected refresh must revoke local access immediately.
      if (error.denied && _session != null) {
        await _endLocalSession(
          old['owner'] as String,
          old['collaboration_session'] as String?,
        );
      }
      rethrow;
    }
  }

  /// Background worker cannot consume a pending interactive OAuth callback.
  Future<void> restoreForBackground() => _run(_restore);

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
    final oldOwner = collaborationOwner;
    final oldKey = collaborationSessionKey;
    try {
      await _endLocalSession(oldOwner, oldKey);
    } finally {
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
    }
  });
  Future<String> _access() async {
    await _restore();
    final session = _session;
    if (session == null) {
      throw const CoverCloudFailure(
        'Entre na Conta Miau em Ajustes.',
        denied: true,
      );
    }
    if ((session['expiry'] as int) <=
        DateTime.now().millisecondsSinceEpoch + 60000) {
      await _refresh(session);
    }
    return _token!;
  }

  Future<Map<String, dynamic>> collaboration(
    String expectedOwner,
    String action,
    Map<String, Object?> args,
  ) => _run(() async {
    // Snapshot the requested account/session before an asynchronous refresh.
    final expectedKey = collaborationSessionKey;
    if (collaborationOwner != expectedOwner || expectedKey == null) {
      throw const CoverCloudFailure(
        'A conta mudou. Abra a colaboração novamente.',
        denied: true,
      );
    }
    final token = await _access();
    if (owner != expectedOwner || collaborationSessionKey != expectedKey) {
      throw const CoverCloudFailure(
        'A conta mudou. Abra a colaboração novamente.',
        denied: true,
      );
    }
    Uint8List raw;
    try {
      raw = await _request(
        'POST',
        '/rest/v1/rpc/viagens_collaboration_v1',
        token: token,
        jsonBody: true,
        body: Uint8List.fromList(
          utf8.encode(jsonEncode({'action': action, 'args': args})),
        ),
        max: 512 * 1024,
      );
    } on CoverCloudFailure catch (error) {
      if (error.statusCode == 401) {
        await _endLocalSession(expectedOwner, expectedKey);
      }
      // A 403 can describe a particular group rather than the account;
      // the collaboration caller performs narrowly scoped cache revocation.
      rethrow;
    }
    if (owner != expectedOwner || collaborationSessionKey != expectedKey) {
      throw const CoverCloudFailure('A conta mudou.', denied: true);
    }
    final decoded = Map<String, dynamic>.from(
      jsonDecode(utf8.decode(raw)) as Map,
    );
    // A confirmed shared write remains successful even if delivery of the
    // wake hint fails. The Edge endpoint revalidates the accepted revision.
    if (action == 'push' &&
        decoded['accepted'] == true &&
        args['group'] is String &&
        args['operation'] is String) {
      unawaited(
        _sendCollaborationWake(
          token,
          args['group'] as String,
          args['operation'] as String,
        ),
      );
    }
    return decoded;
  });

  Future<void> _sendCollaborationWake(
    String token,
    String group,
    String operation,
  ) async {
    try {
      await _request(
        'POST',
        '/functions/v1/viagens-push-notify',
        token: token,
        jsonBody: true,
        max: 4096,
        body: Uint8List.fromList(
          utf8.encode(jsonEncode({'group': group, 'operation': operation})),
        ),
      );
    } catch (_) {
      // A push is best-effort; the periodic authorized pull is the fallback.
    }
  }

  Future<bool> bindCollaborationPush(
    String account,
    String session,
    String? deviceToken,
  ) => _run(() async {
    if (owner != account || collaborationSessionKey != session) return false;
    final token = await _access();
    if (owner != account || collaborationSessionKey != session) return false;
    final raw = await _request(
      'POST',
      '/rest/v1/rpc/viagens_push_bind_v1',
      token: token,
      jsonBody: true,
      max: 4096,
      body: Uint8List.fromList(
        utf8.encode(
          jsonEncode({'token': deviceToken, 'enabled': deviceToken != null}),
        ),
      ),
    );
    return owner == account &&
        collaborationSessionKey == session &&
        jsonDecode(utf8.decode(raw)) == true;
  });

  /// Backup uses the same OAuth authority but a dedicated endpoint and IAM
  /// prefix. No generic URL, bearer export or cover permission is exposed.
  Future<Uint8List> backupRequest(
    String expectedOwner,
    String expectedKey,
    String method, {
    Map<String, String>? query,
    Uint8List? body,
    int max = 65536,
  }) => _run(() async {
    if (collaborationOwner != expectedOwner ||
        collaborationSessionKey != expectedKey) {
      throw const CoverCloudFailure('A conta mudou.', denied: true);
    }
    final token = await _access();
    if (owner != expectedOwner || collaborationSessionKey != expectedKey) {
      throw const CoverCloudFailure('A conta mudou.', denied: true);
    }
    Uint8List result;
    try {
      result = await _request(
        method,
        '/functions/v1/miau-viagens-backup',
        query: query,
        token: token,
        body: body,
        backupBody: true,
        max: max,
      );
    } on CoverCloudFailure catch (error) {
      if (error.statusCode == 401) {
        await _endLocalSession(expectedOwner, expectedKey);
      }
      rethrow;
    }
    if (owner != expectedOwner || collaborationSessionKey != expectedKey) {
      throw const CoverCloudFailure('A conta mudou.', denied: true);
    }
    return result;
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
