import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';

import 'collaboration.dart';
import 'collaboration_cache.dart';
import 'collaboration_link.dart';
import 'collaboration_storage.dart';
import 'cover_cloud.dart';

typedef SharedRequest = Future<Map<String, dynamic>> Function(
  String action,
  Map<String, Object?> args,
);

/// Metadata only; no participant names or content enter notifications.
class CollaborationBackgroundGroup {
  const CollaborationBackgroundGroup(
    this.id,
    this.revision,
    this.peerRevision,
    this.canEdit,
  );
  final String id;
  final int revision;
  final int peerRevision;
  final bool canEdit;

  factory CollaborationBackgroundGroup.fromJson(Map<String, dynamic> json) {
    final group = SharedGroup.fromJson(json);
    final revision = json['revision'];
    final peerRevision = json['peerRevision'];
    if (!validSharedGroup(group) ||
        revision is! int ||
        peerRevision is! int ||
        revision < 0 ||
        revision > 2147483647 ||
        peerRevision < 0 ||
        peerRevision > revision) {
      throw const FormatException('Resposta de sincronização inválida.');
    }
    return CollaborationBackgroundGroup(
      group.id,
      revision,
      peerRevision,
      group.canEdit,
    );
  }
}

/// Tracks the last verified revisions for generic notifications. A new space
/// is baselined (joining an existing group is not an edit notification).
class CollaborationWatermark {
  const CollaborationWatermark(this.revisions);
  final Map<String, int> revisions;

  bool hasNewPeerChange(CollaborationBackgroundGroup group) =>
      revisions.containsKey(group.id) &&
      group.peerRevision > revisions[group.id]!;

  CollaborationWatermark observe(List<CollaborationBackgroundGroup> groups) =>
      CollaborationWatermark({
        for (final group in groups)
          group.id: (revisions[group.id] ?? 0) > group.peerRevision
              ? revisions[group.id]!
              : group.peerRevision,
      });
}

/// Performs one bounded authorized pass. Never replaces pending operations,
/// never resolves a conflict automatically, never turns a transport failure
/// into access denial. A pull is attempted even if the send failed.
class CollaborationBackgroundPass {
  const CollaborationBackgroundPass({
    required this.store,
    required this.cache,
    required this.cas,
    required this.account,
    required this.sessionKey,
    required this.request,
    required this.active,
    required this.denied,
    required this.now,
    this.onPurgeFailure,
  });

  final CollaborationStore store;
  final CollaborationCacheStore cache;
  final CollaborationCasStore cas;
  final String account;
  final String sessionKey;
  final SharedRequest request;
  final Future<bool> Function() active;
  final bool Function(Object) denied;
  final DateTime Function() now;
  final Future<void> Function()? onPurgeFailure;

  Future<void> _purge(String group) async {
    try {
      await cache.clearSharedCache(account, group: group);
      await store.clearSharedDraft(account, group);
      final links = store;
      if (links is SharedLinkStore) {
        await links.clearSharedLinks(account, group);
      }
    } catch (_) {
      // A confirmed revocation must not become an offline access grant
      // merely because encrypted local cleanup failed.
      await onPurgeFailure?.call();
      rethrow;
    }
  }

  Future<
    ({List<CollaborationBackgroundGroup> groups, bool changed, bool retry})
  >
  run(CollaborationWatermark previous) async {
    if (!await active()) {
      throw StateError('Sincronização interrompida.');
    }
    final response = await request('list', {});
    if (!await active()) {
      throw StateError('Sincronização interrompida.');
    }
    final raw = response['groups'];
    if (raw is! List || raw.length > 80) {
      throw const FormatException('Lista de espaços inválida.');
    }
    final groups = raw
        .map(
          (g) => CollaborationBackgroundGroup.fromJson(
            Map<String, dynamic>.from(g as Map),
          ),
        )
        .toList();
    final available = groups.map((g) => g.id).toSet();
    if (available.length != groups.length) {
      throw const FormatException('Espaços duplicados.');
    }

    final draftGroups = await store.listSharedDraftGroups(account);
    final links = store;
    final known = {
      ...draftGroups,
      ...await cache.listSharedCacheGroups(account),
      if (links is SharedLinkStore)
        ...await links.listSharedLinkGroups(account),
    };
    for (final missing in known.difference(available)) {
      if (!await active()) {
        throw StateError('Sincronização interrompida.');
      }
      await _purge(missing);
    }

    var retry = false;
    var changed = false;
    // A cached workspace with an unchanged revision need not be fetched on
    // every interval. Pending drafts always have priority. Fresh spaces and
    // those with another revision are pulled incrementally.
    final cachedById = <String, SharedCacheEntry>{};
    for (final group in groups) {
      try {
        final value = await cache.loadSharedCache(account, group.id);
        if (value != null) cachedById[group.id] = value;
      } catch (_) {
        // Don't let an unreadable record block the other authorized groups.
        retry = true;
      }
    }
    final pending = draftGroups.toSet();
    final selected = groups.where((group) {
      final old = cachedById[group.id];
      return pending.contains(group.id) ||
          old == null ||
          old.workspace.revision != group.revision ||
          !old.usableAt(now(), sessionKey) ||
          old.workspace.group.canEdit != group.canEdit;
    }).toList();
    selected.sort((a, b) {
      // Least-recently verified first, so permanent conflicts cannot starve
      // the other groups on a device with more than four spaces.
      final aAt = cachedById[a.id]?.verifiedAt.millisecondsSinceEpoch ?? 0;
      final bAt = cachedById[b.id]?.verifiedAt.millisecondsSinceEpoch ?? 0;
      final age = aAt.compareTo(bAt);
      if (age != 0) return age;
      final priority = (pending.contains(b.id) ? 1 : 0).compareTo(
        pending.contains(a.id) ? 1 : 0,
      );
      return priority != 0 ? priority : a.id.compareTo(b.id);
    });

    // Bound expensive requests. The next job naturally continues outstanding
    // stale snapshots; already-fetched unchanged groups are skipped.
    for (final group in selected.take(4)) {
      if (!await active()) {
        retry = true;
        break;
      }
      if (group.canEdit && pending.contains(group.id)) {
        try {
          final draft = await store.loadSharedDraft(account, group.id);
          if (draft != null && await active()) {
            final pushed = await request('push', draft.pushArgs());
            if (pushed['accepted'] == true &&
                pushed['revision'] is int &&
                (pushed['revision'] as int) >= draft.revision &&
                await active()) {
              // A foreground edit may have saved a different operation while
              // the network was busy. Only clear the exact acknowledged one.
              await cas.clearSharedDraftIfOperation(
                account,
                group.id,
                draft.operation,
              );
            }
          }
        } on Object {
          // Do not block receipt of changes by other participants.
          retry = true;
        }
      }
      if (!await active()) {
        retry = true;
        break;
      }
      try {
        final workspace = SharedWorkspace.fromJson(
          await request('get', {'group': group.id}),
        );
        if (workspace.group.id != group.id ||
            workspace.revision < group.revision) {
          throw const FormatException('Revisão de espaço inválida.');
        }
        if (await active()) {
          await cache.saveSharedCache(
            account,
            SharedCacheEntry(workspace, now(), sessionKey),
          );
          // Observe peer changes only when the corresponding group revision
          // was actually validated and pulled in this pass.
          changed |= previous.hasNewPeerChange(group);
        }
      } catch (error) {
        if (denied(error) && await active()) {
          await _purge(group.id);
        } else {
          retry = true;
        }
      }
    }
    // A successful bounded page isn't a transport failure. Remaining groups
    // get the next regular job, not exponential-backoff error retries.
    // Unfetched groups can still report a new peer revision via authenticated
    // list, but retain their previous watermark until a future pull.
    final processed = <CollaborationBackgroundGroup>[];
    for (final group in groups) {
      SharedCacheEntry? updated;
      try {
        updated = await cache.loadSharedCache(account, group.id);
      } catch (_) {
        retry = true;
      }
      if (updated != null &&
          updated.usableAt(now(), sessionKey) &&
          updated.workspace.revision >= group.revision) {
        changed |= previous.hasNewPeerChange(group);
        processed.add(group);
      } else {
        processed.add(
          CollaborationBackgroundGroup(
            group.id,
            group.revision,
            previous.revisions[group.id] ?? group.peerRevision,
            group.canEdit,
          ),
        );
      }
    }
    return (groups: processed, changed: changed, retry: retry);
  }
}

/// Shared by the foreground Flutter engine and (only when there is no
/// foreground engine) the Android headless entrypoint.
class CollaborationBackground extends ChangeNotifier {
  static final instance = CollaborationBackground();
  static const _channel = MethodChannel(
    'br.com.miau.viagens/collaboration-background',
  );
  static const _storage = FlutterSecureStorage();
  static const _key = 'miau_viagens_collaboration_background_v1';

  final _cloud = CoverCloud.instance;
  CollaborationStore? _store;
  bool _running = false;
  bool _enabled = false;
  bool _notifications = false;
  bool _loaded = false;
  bool _configuring = false;
  String? _sessionKey;
  String? _account;
  String? _message;
  bool? _pushRegistered;

  bool get enabled => _enabled;
  bool get notifications => _notifications;
  bool get loaded => _loaded;
  bool get configuring => _configuring || _running;
  String? get message => _message;
  bool? get pushRegistered => _pushRegistered;

  /// Wait for an exclusive headless job already using SQLite / OAuth. The
  /// host registers the foreground engine before Dart begins database I/O.
  static Future<void> awaitForeground() async {
    try {
      await _channel.invokeMethod<void>('awaitForeground');
    } on MissingPluginException {
      // Unit tests and non-Android builds have no background scheduler.
      // On Android, a missing bridge must never bypass the engine lease.
      if (Platform.isAndroid) rethrow;
    }
  }

  Future<void> initialize(CollaborationStore store) async {
    _store = store;
    _cloud.removeListener(_identityChanged);
    _cloud.addListener(_identityChanged);
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'run') {
        return await runOnce();
      }
      return null;
    });
    try {
      await _channel.invokeMethod<void>('ready');
    } catch (_) {
      // The foreground app stays usable if background scheduling fails.
      _message = 'Sincronização em segundo plano indisponível.';
    }
    unawaited(_loadSettings());
    unawaited(_cloud.resume());
  }

  void detach(CollaborationStore store) {
    if (!identical(_store, store)) return;
    _cloud.removeListener(_identityChanged);
    _store = null;
    _channel.setMethodCallHandler(null);
  }

  void _identityChanged() {
    if (_cloud.busy) return;
    final identity = _cloud.collaborationOwner;
    final session = _cloud.collaborationSessionKey;
    if (!_loaded || identity != _account || session != _sessionKey) {
      unawaited(_loadSettings());
    }
  }

  Future<Map<String, dynamic>?> _read() async {
    final raw = await _storage.read(key: _key);
    if (raw == null) return null;
    final value = jsonDecode(raw);
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Preferência inválida.');
    }
    return value;
  }

  Future<void> _loadSettings() async {
    if (_configuring) return;
    final account = _cloud.collaborationOwner;
    final session = _cloud.collaborationSessionKey;
    // During restoration don't erase settings simply because the in-memory
    // authenticated session hasn't been loaded.
    if (account == null || session == null) {
      _loaded = true;
      _account = null;
      _sessionKey = null;
      _enabled = false;
      _notifications = false;
      _pushRegistered = null;
      notifyListeners();
      return;
    }
    _configuring = true;
    try {
      final value = await _read();
      if (_cloud.collaborationOwner != account ||
          _cloud.collaborationSessionKey != session) {
        return;
      }
      final valid =
          value?['account'] == account &&
          value?['session'] == session &&
          value?['enabled'] == true;
      _account = account;
      _sessionKey = session;
      _enabled = valid;
      _notifications = valid && value?['notifications'] == true;
      _loaded = true;
      final scheduled = await _channel.invokeMethod<bool>('schedule', valid);
      final push = await _channel.invokeMethod<bool>(
        'pushEnabled',
        _notifications,
      );
      _pushRegistered = push == true ? null : false;
      _message = valid && scheduled != true
          ? 'Android não aceitou o agendamento. Tente novamente.'
          : null;
    } catch (_) {
      _enabled = false;
      _notifications = false;
      _message = 'Não foi possível preparar a sincronização.';
      _loaded = true;
    } finally {
      _configuring = false;
      notifyListeners();
      if (_cloud.collaborationOwner != account ||
          _cloud.collaborationSessionKey != session) {
        unawaited(_loadSettings());
      } else if (_enabled && _notifications && _cloud.owner == account) {
        unawaited(kick());
      }
    }
  }

  Future<void> configure({
    required bool enabled,
    required bool notifications,
  }) async {
    if (_configuring || _running) return;
    final account = _cloud.owner;
    final session = _cloud.collaborationSessionKey;
    if (account == null || session == null) return;
    if (notifications && !enabled) return;
    _configuring = true;
    _message = null;
    notifyListeners();
    try {
      final old = await _read();
      final valid = old?['account'] == account && old?['session'] == session;
      await _storage.write(
        key: _key,
        value: jsonEncode({
          'account': account,
          'session': session,
          'enabled': enabled,
          'notifications': notifications,
          'revisions': valid ? (old?['revisions'] ?? {}) : {},
        }),
      );
      if (_cloud.owner != account ||
          _cloud.collaborationSessionKey != session) {
        throw StateError('A conta mudou.');
      }
      final scheduled = await _channel.invokeMethod<bool>('schedule', enabled);
      _enabled = enabled;
      _notifications = notifications;
      _account = account;
      _sessionKey = session;
      if (enabled && scheduled != true) {
        _message = 'Android não aceitou o agendamento. Tente novamente.';
      }
      if (notifications) {
        final allowed =
            await _channel.invokeMethod<bool>('permission') ?? false;
        if (!allowed) {
          _message = 'Permita notificações nos ajustes do Android.';
        }
      } else {
        await _channel.invokeMethod<void>('cancelNotification');
      }
      final pushAllowed = await _channel.invokeMethod<bool>(
        'pushEnabled',
        notifications,
      );
      _pushRegistered = pushAllowed == true ? null : false;
      if (!notifications || pushAllowed != true) {
        // Native gating is immediate, and the backend lease is removed
        // if reachable. An offline registration expires automatically.
        try {
          await _cloud.bindCollaborationPush(account, session, null);
        } catch (_) {
          /* local gate + bounded lease */
        }
      }
    } catch (_) {
      _message = 'Não foi possível atualizar a sincronização automática.';
    } finally {
      _configuring = false;
      notifyListeners();
      if (_enabled &&
          _cloud.owner == account &&
          _cloud.collaborationSessionKey == session) {
        unawaited(kick());
      }
    }
  }

  /// Explicit sign-out invalidation. No other account inherits this consent.
  static Future<void> signedOut() async {
    try {
      await _storage.delete(key: _key);
    } finally {
      try {
        await _channel.invokeMethod<bool>('schedule', false);
      } on MissingPluginException {
        // No native scheduler on non-Android platforms.
      }
    }
    instance._enabled = false;
    instance._notifications = false;
    instance._pushRegistered = null;
    instance._account = null;
    instance._sessionKey = null;
    instance.notifyListeners();
  }

  Future<void> kick() async {
    if (!_enabled) return;
    try {
      await _channel.invokeMethod<void>('kick');
    } catch (_) {
      // Periodic task remains scheduled.
    }
  }

  /// True means an Android retry is useful. The job does not refresh tokens
  /// using a second engine while the foreground engine exists.
  Future<bool> runOnce({CollaborationStore? headlessStore}) async {
    if (_running || _configuring) return true;
    final store = headlessStore ?? _store;
    if (store is! CollaborationCacheStore ||
        store is! CollaborationCasStore ||
        store == null) {
      return false;
    }
    _running = true;
    if (headlessStore == null) notifyListeners();
    final cache = store as CollaborationCacheStore;
    final cas = store as CollaborationCasStore;
    try {
      final config = await _read();
      if (config?['enabled'] != true) return false;
      final account = config!['account'];
      final session = config['session'];
      if (account is! String ||
          session is! String ||
          !validCollaborationSessionKey(session) ||
          !collaborationUuid(account)) {
        return false;
      }
      if (_cloud.busy) return true;
      final deadline = DateTime.now().add(const Duration(seconds: 75));
      await _cloud.restoreForBackground();
      final revision = _cloud.collaborationRevision;
      Future<bool> active() async {
        if (DateTime.now().isAfter(deadline) ||
            _cloud.owner != account ||
            _cloud.collaborationSessionKey != session ||
            _cloud.collaborationRevision != revision ||
            (_store == null && headlessStore == null)) {
          return false;
        }
        return await _channel.invokeMethod<bool>('shouldContinue') ?? false;
      }

      if (!await active()) return false;
      final raw = config['revisions'];
      final watermarks = <String, int>{};
      if (raw is Map) {
        for (final entry in raw.entries) {
          final key = entry.key;
          final value = entry.value;
          if (key is String &&
              collaborationUuid(key) &&
              value is int &&
              value >= 0) {
            watermarks[key] = value;
          }
        }
      }
      final previous = CollaborationWatermark(watermarks);
      final result = await CollaborationBackgroundPass(
        store: store,
        cache: cache,
        cas: cas,
        account: account,
        sessionKey: session,
        request: (action, args) => _cloud.collaboration(account, action, args),
        active: active,
        denied: (error) => error is CoverCloudFailure && error.denied,
        now: DateTime.now,
        onPurgeFailure: () => _cloud.invalidateOfflineProof(account, session),
      ).run(previous);
      if (!await active()) return true;
      // Don't overwrite a consent change made while the network was running.
      final current = await _read();
      if (current?['session'] != session ||
          current?['account'] != account ||
          current?['enabled'] != true) {
        return false;
      }
      await _storage.write(
        key: _key,
        value: jsonEncode({
          ...current!,
          'revisions': previous.observe(result.groups).revisions,
        }),
      );
      if (result.changed &&
          current['notifications'] == true &&
          await active()) {
        await _channel.invokeMethod<void>('notify');
      }
      // Bind only after a successful authorized list and watermark write:
      // first-time registration must not turn an existing group into a
      // notification, and an old session cannot register after logout.
      if (current['notifications'] == true && await active()) {
        try {
          final allowed = await _channel.invokeMethod<bool>(
            'pushEnabled',
            true,
          );
          final token = allowed == true
              ? await _channel
                    .invokeMethod<String>('pushToken')
                    .timeout(const Duration(seconds: 12))
              : null;
          if (token == null || !await active()) {
            _pushRegistered = false;
          } else {
            final digest = sha256.convert(utf8.encode(token)).toString();
            final last = current['pushBoundAt'];
            final now = DateTime.now().millisecondsSinceEpoch;
            final recent =
                current['pushDigest'] == digest &&
                last is int &&
                last <= now &&
                now - last < const Duration(days: 1).inMilliseconds;
            _pushRegistered =
                recent ||
                await _cloud.bindCollaborationPush(account, session, token);
            if (!recent && _pushRegistered == true && await active()) {
              final latest = await _read();
              if (latest?['account'] == account &&
                  latest?['session'] == session &&
                  latest?['enabled'] == true &&
                  latest?['notifications'] == true) {
                await _storage.write(
                  key: _key,
                  value: jsonEncode({
                    ...latest!,
                    'pushDigest': digest,
                    'pushBoundAt': now,
                  }),
                );
              }
            }
          }
        } catch (_) {
          _pushRegistered = false;
        }
      }
      return result.retry;
    } on CoverCloudFailure catch (error) {
      // An OAuth failure is not a successful list; never purge drafts for
      // transient failures. Access revocation is handled by the verified
      // account/session logic and the per-group check.
      return !error.denied;
    } catch (_) {
      return true;
    } finally {
      _running = false;
      if (headlessStore == null) notifyListeners();
    }
  }
}

/// Explicit controls; no permission is requested on application startup.
class CollabBackgroundControls extends StatelessWidget {
  const CollabBackgroundControls({super.key});

  @override
  Widget build(BuildContext context) {
    final state = CollaborationBackground.instance;
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Sincronização automática'),
            subtitle: const Text(
              'Envia alterações pendentes e busca novidades quando houver internet. O Android pode atrasar o trabalho em segundo plano.',
            ),
            value: state.enabled,
            onChanged:
                !state.loaded ||
                    state.configuring ||
                    CoverCloud.instance.owner == null
                ? null
                : (value) => state.configure(
                    enabled: value,
                    notifications: value && state.notifications,
                  ),
          ),
          if (state.enabled)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Notificações de alterações'),
              subtitle: const Text(
                'Avisos push genéricos, sem nome da viagem ou detalhes dos participantes. A sincronização periódica continua como reserva.',
              ),
              value: state.notifications,
              onChanged: state.configuring || CoverCloud.instance.owner == null
                  ? null
                  : (value) =>
                        state.configure(enabled: true, notifications: value),
            ),
          if (state.enabled && state.notifications)
            Text(switch (state.pushRegistered) {
              true => 'Notificações push configuradas.',
              false => 'Push indisponível no momento. A sincronização periódica continua.',
              null => 'Ativação do push pendente de sincronização.',
            }, style: Theme.of(context).textTheme.bodySmall),
          if (state._running)
            const Text('Sincronizando alterações compartilhadas…'),
          if (state.message case final message?)
            Text(message, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}
