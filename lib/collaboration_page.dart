import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import 'collaboration.dart';
import 'collaboration_background.dart';
import 'collaboration_cache.dart';
import 'collaboration_storage.dart';
import 'collaboration_link.dart';
import 'collaboration_link_page.dart';
import 'cover_cloud.dart';
import 'itinerary.dart';
import 'trips.dart';

Future<bool> _confirm(
  BuildContext context,
  String title,
  String description,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Text(description),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirmar'),
          ),
        ],
      ),
    ) ??
    false;

CollaborationCacheStore? _cache(CollaborationStore store) =>
    store is CollaborationCacheStore ? store as CollaborationCacheStore : null;

Future<void> _forgetGroup(
  CollaborationStore store,
  String account,
  String id,
) async {
  await _cache(store)?.clearSharedCache(account, group: id);
  if (store is SharedLinkStore) {
    await store.clearSharedLinks(account, id);
  }
  await store.clearSharedDraft(account, id);
}

String _role(String role) => switch (role) {
  'owner' => 'Proprietário',
  'editor' => 'Editor',
  _ => 'Leitor',
};

Widget _accessEnded() => Scaffold(
  appBar: AppBar(title: const Text('Viagem compartilhada')),
  body: const SafeArea(
    child: Padding(
      padding: EdgeInsets.all(20),
      child: Text('A conta mudou. Volte e entre novamente.'),
    ),
  ),
);

class CollaborationPage extends StatefulWidget {
  const CollaborationPage({
    super.key,
    required this.store,
    this.trip,
    this.itinerary,
    this.cloud,
  });
  final CollaborationStore store;
  final Trip? trip;
  final ItineraryStore? itinerary;
  // Test seam; production uses the dedicated Conta Miau singleton.
  final CoverCloud? cloud;

  @override
  State<CollaborationPage> createState() => _CollaborationPageState();
}

class _CollaborationPageState extends State<CollaborationPage>
    with WidgetsBindingObserver {
  CoverCloud get _cloud => widget.cloud ?? CoverCloud.instance;
  bool _initializing = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_resume());
    });
  }

  Future<void> _resume() async {
    try {
      await _cloud.resume();
    } finally {
      if (mounted) setState(() => _initializing = false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _cloud.collaborationOwner == null) {
      unawaited(_resume());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Viagens compartilhadas')),
    body: SafeArea(
      child: ListenableBuilder(
        listenable: _cloud,
        builder: (context, _) {
          final account = _cloud.collaborationOwner;
          final session = _cloud.collaborationSessionKey;
          if (!_cloud.collaborationConfigured) {
            return const Padding(
              padding: EdgeInsets.all(20),
              child: Text(
                'A colaboração ainda não está habilitada neste APK. Suas viagens pessoais continuam disponíveis.',
              ),
            );
          }
          if (account == null || session == null) {
            if (_initializing || _cloud.busy) {
              return const Center(
                child: CircularProgressIndicator(
                  semanticsLabel: 'Verificando Conta Miau',
                ),
              );
            }
            return ListView(
              padding: const EdgeInsets.all(20),
              children: [
                const Text(
                  'Entre na Conta Miau para participar de viagens compartilhadas. Suas viagens pessoais não são enviadas automaticamente.',
                ),
                FilledButton(
                  onPressed: _cloud.busy
                      ? null
                      : () async {
                          try {
                            await _cloud.startLogin();
                          } catch (_) {}
                        },
                  child: const Text('Entrar na Conta Miau'),
                ),
                TextButton(
                  onPressed: _cloud.busy ? null : _resume,
                  child: const Text('Tentar reconectar'),
                ),
                if (_cloud.message != null) Text(_cloud.message!),
              ],
            );
          }
          return _Groups(
            key: ValueKey('$account:$session'),
            account: account,
            sessionKey: session,
            accountRevision: _cloud.collaborationRevision,
            cloud: _cloud,
            store: widget.store,
            trip: widget.trip,
            itinerary: widget.itinerary,
          );
        },
      ),
    ),
  );
}

class _Groups extends StatefulWidget {
  const _Groups({
    super.key,
    required this.account,
    required this.sessionKey,
    required this.accountRevision,
    required this.cloud,
    required this.store,
    this.trip,
    this.itinerary,
  });
  final String account, sessionKey;
  final int accountRevision;
  final CoverCloud cloud;
  final CollaborationStore store;
  final Trip? trip;
  final ItineraryStore? itinerary;
  @override
  State<_Groups> createState() => _GroupsState();
}

class _GroupsState extends State<_Groups> with WidgetsBindingObserver {
  List<SharedGroup>? _groups;
  List<SharedCacheEntry> _offlineEntries = const [];
  int _pending = 0;
  bool _busy = false, _online = false, _routeOpen = false;
  String? _error;
  Timer? _expiry;
  late final _title = TextEditingController(text: widget.trip?.title);
  final _code = TextEditingController();
  final _name = TextEditingController();
  String _createId = collaborationId();

  bool get _live =>
      mounted &&
      widget.cloud.collaborationOwner == widget.account &&
      widget.cloud.collaborationRevision == widget.accountRevision &&
      widget.cloud.collaborationSessionKey == widget.sessionKey;
  bool get _canAct => _live && _online && !_busy && !widget.cloud.busy;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    CollaborationBackground.instance.addListener(_backgroundChanged);
    // Initial cloud restore already encountered transient loss, so don't
    // repeat the failed request before opening the local cache.
    unawaited(_load(localFirst: widget.cloud.owner == null));
  }

  void _backgroundChanged() {
    if (_live &&
        !_busy &&
        !_routeOpen &&
        !widget.cloud.busy &&
        !CollaborationBackground.instance.configuring) {
      unawaited(_load());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _live && !_busy && !_routeOpen) {
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _expiry?.cancel();
    CollaborationBackground.instance.removeListener(_backgroundChanged);
    WidgetsBinding.instance.removeObserver(this);
    _title.dispose();
    _code.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<Map<String, dynamic>> _call(
    String action,
    Map<String, Object?> args,
  ) => widget.cloud.collaboration(widget.account, action, args);

  void _scheduleExpiry() {
    _expiry?.cancel();
    final now = DateTime.now();
    final entries = _offlineEntries
        .where((entry) => entry.usableAt(now, widget.sessionKey))
        .toList();
    if (entries.isEmpty) return;
    var first = entries.first.verifiedAt.add(sharedCacheMaxAge);
    for (final entry in entries) {
      final expires = entry.verifiedAt.add(sharedCacheMaxAge);
      if (expires.isBefore(first)) first = expires;
    }
    _expiry = Timer(
      first.difference(now) + const Duration(milliseconds: 10),
      () {
        if (!_live || _online) return;
        setState(
          () => _offlineEntries = _offlineEntries
              .where(
                (entry) => entry.usableAt(DateTime.now(), widget.sessionKey),
              )
              .toList(),
        );
        _scheduleExpiry();
      },
    );
  }

  Future<void> _showOffline() async {
    if (!_live) return;
    try {
      final cached =
          await _cache(widget.store)?.listSharedCache(widget.account) ??
          const <SharedCacheEntry>[];
      if (!_live) return;
      setState(() {
        _online = false;
        _groups = null;
        _offlineEntries = cached
            .where((entry) => entry.usableAt(DateTime.now(), widget.sessionKey))
            .toList();
        _error = _offlineEntries.isEmpty
            ? 'Sem conexão e sem uma cópia verificada recente. Reconecte para abrir os espaços.'
            : null;
      });
      _scheduleExpiry();
    } catch (_) {
      if (_live) {
        setState(() {
          _online = false;
          _groups = null;
          _offlineEntries = const [];
          _error = 'Não foi possível abrir a cópia protegida. Reconecte para verificar o acesso.';
        });
      }
    }
  }

  Future<void> _load({bool localFirst = false}) async {
    if (_busy || !_live) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final pending = await widget.store.listSharedDraftGroups(widget.account);
      if (!_live) return;
      setState(() => _pending = pending.length);
      if (localFirst && widget.cloud.owner == null) {
        await _showOffline();
        return;
      }
      final groups = verifiedSharedGroups(await _call('list', {}));
      if (!_live) return;
      final available = {for (final group in groups) group.id: group};
      List<SharedCacheEntry> cached;
      List<String> cachedIds;
      List<String> linkedIds;
      try {
        cached =
            await _cache(widget.store)?.listSharedCache(widget.account) ??
            const <SharedCacheEntry>[];
        cachedIds =
            await _cache(widget.store)?.listSharedCacheGroups(widget.account) ??
            const [];
        final store = widget.store;
        linkedIds = store is SharedLinkStore
            ? await store.listSharedLinkGroups(widget.account)
            : const [];
      } catch (_) {
        if (_live) {
          await widget.cloud.invalidateOfflineProof(
            widget.account,
            widget.sessionKey,
          );
        }
        rethrow;
      }
      if (!_live) return;
      final ids = {...pending, ...cachedIds, ...linkedIds};
      final revoked = ids.where((id) => !available.containsKey(id)).toList();
      try {
        for (final id in revoked) {
          if (!_live) return;
          await _forgetGroup(widget.store, widget.account, id);
        }
        // An explicit server role change invalidates that prior offline grant.
        for (final entry in cached) {
          final group = available[entry.workspace.group.id];
          if (group != null && group.role != entry.workspace.group.role) {
            if (!_live) return;
            await _cache(widget.store)
                ?.clearSharedCache(widget.account, group: group.id);
          }
        }
      } catch (_) {
        if (_live) {
          await widget.cloud.invalidateOfflineProof(
            widget.account,
            widget.sessionKey,
          );
        }
        rethrow;
      }
      if (_live) {
        _expiry?.cancel();
        setState(() {
          _online = true;
          _groups = groups;
          _offlineEntries = const [];
          _pending = pending.where(available.containsKey).length;
          if (revoked.isNotEmpty) _error = 'O acesso a um espaço foi encerrado. A cópia e a fila desse espaço foram removidas; viagens pessoais foram preservadas.';
        });
      }
    } on CoverCloudFailure catch (error) {
      if (!_live) return;
      if (error.transient) {
        await _showOffline();
      } else {
        if (error.denied) {
          try {
            await _cache(widget.store)?.clearSharedCache(widget.account);
          } catch (_) {
            if (_live) {
              try {
                await widget.cloud.invalidateOfflineProof(
                  widget.account,
                  widget.sessionKey,
                );
              } catch (_) {}
            }
          }
        }
        if (_live) {
          setState(() {
            _online = false;
            _groups = null;
            _offlineEntries = const [];
            _error = error.denied
                ? 'Acesso não autorizado. Não é possível abrir cópias offline.'
                : 'Não foi possível verificar o acesso. As alterações pendentes continuam guardadas.';
          });
        }
      }
    } catch (_) {
      if (_live) {
        setState(() {
          _online = false;
          _groups = null;
          _offlineEntries = const [];
          _error = 'Não foi possível verificar o acesso ou guardar a cópia. Reconecte para tentar novamente.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remember(SharedWorkspace workspace) async {
    if (!_live || widget.cloud.owner != widget.account) return;
    final entry = SharedCacheEntry(
      workspace,
      DateTime.now().toUtc(),
      widget.sessionKey,
    );
    if (!entry.valid) throw const FormatException('Espaço inválido.');
    await _cache(widget.store)?.saveSharedCache(widget.account, entry);
  }

  Future<void> _create() async {
    final title = _title.text.trim();
    if (!_canAct || title.isEmpty || title.length > 120) return;
    if (!await _confirm(
          context,
          'Criar viagem compartilhada?',
          'O nome será enviado à Conta Miau. Nenhum outro dado da viagem pessoal será enviado.',
        ) ||
        !_canAct) {
      return;
    }
    setState(() => _busy = true);
    SharedWorkspace? result;
    try {
      result = SharedWorkspace.fromJson(
        await _call('create', {'id': _createId, 'title': title}),
      );
      if (!_live) return;
      _createId = collaborationId();
      _title.clear();
      await _remember(result);
    } catch (_) {
      if (_live) {
        setState(
          () => _error = 'Não foi possível confirmar a criação ou guardar a cópia. Atualize a lista.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (_live && result != null) await _open(result.group);
  }

  Future<void> _join() async {
    final code = _code.text.trim().toLowerCase(), name = _name.text.trim();
    if (!_canAct ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(code) ||
        name.isEmpty ||
        name.length > 80) {
      if (_live) {
        setState(
          () => _error = 'Confira o código de convite e o nome de exibição.',
        );
      }
      return;
    }
    if (!await _confirm(
          context,
          'Aceitar convite?',
          'Seu nome de exibição será visível aos membros deste espaço.',
        ) ||
        !_canAct) {
      return;
    }
    setState(() => _busy = true);
    SharedWorkspace? result;
    try {
      result = SharedWorkspace.fromJson(
        await _call('join', {'code': code, 'name': name}),
      );
      if (!_live) return;
      _code.clear();
      _name.clear();
      await _remember(result);
    } catch (_) {
      if (_live) {
        setState(
          () => _error =
              'Convite indisponível. Atualize a lista se já tiver aceitado.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (_live && result != null) await _open(result.group);
  }

  Future<void> _open(SharedGroup group) async {
    if (_busy || _routeOpen || !_live) return;
    _routeOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => _Workspace(
            group: group,
            account: widget.account,
            sessionKey: widget.sessionKey,
            accountRevision: widget.accountRevision,
            cloud: widget.cloud,
            store: widget.store,
            trip: widget.trip,
            itinerary: widget.itinerary,
            localFirst: !_online,
          ),
        ),
      );
    } finally {
      _routeOpen = false;
    }
    if (_live) await _load(localFirst: !_online);
  }

  @override
  Widget build(BuildContext context) {
    if (!_live) {
      return const Padding(
        padding: EdgeInsets.all(20),
        child: Text('A conta mudou. Volte e entre novamente.'),
      );
    }
    final offline = _offlineEntries
        .where((entry) => entry.usableAt(DateTime.now(), widget.sessionKey))
        .toList();
    final visible = _online
        ? _groups ?? const <SharedGroup>[]
        : offline.map((entry) => entry.workspace.group).toList();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Só o que você compartilhar vai para o grupo. Cofre, diário e fotos ficam privados.',
        ),
        if (_busy)
          const LinearProgressIndicator(
            semanticsLabel: 'Verificando espaços compartilhados',
          ),
        if (_error != null) Semantics(liveRegion: true, child: Text(_error!)),
        Text('$_pending espaço(s) com alterações pendentes neste aparelho.'),
        TextButton(
          onPressed: _busy || widget.cloud.busy ? null : () => _load(),
          child: const Text('Atualizar viagens compartilhadas'),
        ),
        if (!_online && visible.isNotEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                'Offline · Somente leitura. Cópias verificadas nos últimos 7 dias; mudanças de acesso não podem ser conhecidas sem conexão.',
              ),
            ),
          ),
        for (final group in visible)
          Card(
            child: ListTile(
              title: Text(group.title),
              subtitle: Text(
                _online ? _role(group.role) : 'Offline · ${_role(group.role)}',
              ),
              onTap: _busy ? null : () => _open(group),
            ),
          ),
        if (_online && visible.isEmpty)
          const Text('Nenhuma viagem compartilhada.'),
        if (!_online && visible.isEmpty && !_busy)
          const Text('Nenhuma cópia autorizada disponível offline.'),
        if (_online) ...[
          const CollabBackgroundControls(),
          const SizedBox(height: 16),
          Text('Criar espaço', style: Theme.of(context).textTheme.titleLarge),
          TextField(
            controller: _title,
            maxLength: 120,
            enabled: _canAct,
            decoration: const InputDecoration(
              labelText: 'Nome da viagem compartilhada',
            ),
          ),
          FilledButton(
            onPressed: _canAct ? _create : null,
            child: const Text('Criar'),
          ),
          const SizedBox(height: 16),
          Text(
            'Participar por convite',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          TextField(
            controller: _code,
            maxLength: 64,
            enabled: _canAct,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(labelText: 'Código do convite'),
          ),
          TextField(
            controller: _name,
            maxLength: 80,
            enabled: _canAct,
            decoration: const InputDecoration(labelText: 'Seu nome no grupo'),
          ),
          FilledButton(
            onPressed: _canAct ? _join : null,
            child: const Text('Entrar na viagem'),
          ),
        ] else
          OutlinedButton(
            onPressed: widget.cloud.busy
                ? null
                : () async {
                    try {
                      await widget.cloud.signOut();
                    } catch (_) {}
                  },
            child: const Text('Sair da Conta Miau'),
          ),
      ],
    );
  }
}

class _Workspace extends StatefulWidget {
  const _Workspace({
    required this.group,
    required this.account,
    required this.sessionKey,
    required this.accountRevision,
    required this.cloud,
    required this.store,
    this.trip,
    this.itinerary,
    required this.localFirst,
  });
  final SharedGroup group;
  final String account, sessionKey;
  final int accountRevision;
  final CoverCloud cloud;
  final CollaborationStore store;
  final Trip? trip;
  final ItineraryStore? itinerary;
  final bool localFirst;
  @override
  State<_Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<_Workspace> with WidgetsBindingObserver {
  SharedWorkspace? _remote;
  SharedCacheEntry? _cached;
  SharedDraft? _draft;
  bool _busy = false, _online = false;
  bool _conflict = false, _routeOpen = false;
  String? _error;
  Timer? _expiry;
  String get _id => widget.group.id;
  bool get _sameAccount =>
      mounted &&
      widget.cloud.collaborationOwner == widget.account &&
      widget.cloud.collaborationSessionKey == widget.sessionKey &&
      widget.cloud.collaborationRevision == widget.accountRevision;
  bool get _editable =>
      _sameAccount && _online && _remote?.group.canEdit == true && !_conflict;
  bool get _adminOnline =>
      _sameAccount && _online && _remote?.group.isOwner == true && !_busy;
  List<SharedItem> get _items => _online
      ? (_draft?.items ?? _remote?.items ?? [])
      : (_remote?.items ?? []);
  Future<Map<String, dynamic>> _call(
    String action,
    Map<String, Object?> args,
  ) => widget.cloud.collaboration(widget.account, action, {
    'group': _id,
    ...args,
  });

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.cloud.addListener(_accountChanged);
    CollaborationBackground.instance.addListener(_backgroundChanged);
    unawaited(_load(localFirst: widget.localFirst));
  }

  void _accountChanged() {
    if (mounted && !_sameAccount) {
      setState(() {
        _online = false;
        _remote = null;
        _cached = null;
        _draft = null;
        _error = 'A conta foi alterada.';
      });
    }
  }

  void _backgroundChanged() {
    if (_sameAccount &&
        !_busy &&
        !_routeOpen &&
        !widget.cloud.busy &&
        !CollaborationBackground.instance.configuring) {
      unawaited(_load());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        !_busy &&
        !_routeOpen &&
        _sameAccount) {
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _expiry?.cancel();
    CollaborationBackground.instance.removeListener(_backgroundChanged);
    widget.cloud.removeListener(_accountChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Widget _guard(Widget child) => ListenableBuilder(
    listenable: widget.cloud,
    builder: (context, _) => _sameAccount ? child : _accessEnded(),
  );

  Future<void> _showOffline() async {
    try {
      final entry = await _cache(widget.store)
          ?.loadSharedCache(widget.account, _id);
      if (!_sameAccount) return;
      final usable =
          entry != null &&
          entry.workspace.group.id == _id &&
          entry.usableAt(DateTime.now(), widget.sessionKey);
      _expiry?.cancel();
      setState(() {
        _online = false;
        _draft = null;
        _conflict = false;
        _cached = usable ? entry : null;
        _remote = usable ? entry.workspace : null;
        _error = usable ? null : 'Sem conexão ou cópia verificada expirada. Reconecte para verificar o acesso.';
      });
      if (usable) {
        _expiry = Timer(
          entry.verifiedAt.add(sharedCacheMaxAge).difference(DateTime.now()) +
              const Duration(milliseconds: 10),
          () {
            if (!_sameAccount || _online) return;
            setState(() {
              _remote = null;
              _cached = null;
              _error = 'O prazo da cópia offline terminou. Reconecte para verificar o acesso.';
            });
          },
        );
      }
    } catch (_) {
      if (_sameAccount) {
        setState(() {
          _online = false;
          _remote = null;
          _cached = null;
          _draft = null;
          _conflict = false;
          _error = 'Não foi possível abrir a cópia protegida.';
        });
      }
    }
  }

  Future<void> _denied({required bool revoked}) async {
    if (!_sameAccount) return;
    // Hide before I/O. A 403 on a write may also mean downgrade rather than
    // membership loss; only a denied read removes the whole shared replica.
    _expiry?.cancel();
    setState(() {
      _online = false;
      _remote = null;
      _cached = null;
      _draft = null;
      _conflict = false;
      _error = revoked
          ? 'A participação não está autorizada. A cópia offline foi invalidada.'
          : 'A alteração não foi autorizada. Verifique sua participação novamente.';
    });
    try {
      if (revoked) {
        await _forgetGroup(widget.store, widget.account, _id);
        if (_sameAccount) {
          setState(
            () => _error = 'A participação não está autorizada. A cópia e a fila deste espaço foram removidas; viagens pessoais preservadas.',
          );
        }
      } else {
        await _cache(widget.store)
            ?.clearSharedCache(widget.account, group: _id);
      }
    } catch (_) {
      if (_sameAccount) {
        setState(
          () => _error = 'Acesso não autorizado. Não foi possível limpar a cópia local; o conteúdo não será exibido.',
        );
        try {
          await widget.cloud.invalidateOfflineProof(
            widget.account,
            widget.sessionKey,
          );
        } catch (_) {}
      }
    }
  }

  Future<void> _applyRemote(SharedWorkspace remote) async {
    if (!_sameAccount || widget.cloud.owner != widget.account) return;
    final entry = SharedCacheEntry(
      remote,
      DateTime.now().toUtc(),
      widget.sessionKey,
    );
    if (!entry.valid || remote.group.id != _id) {
      throw const FormatException('Espaço inválido.');
    }
    // A verified remote response may be used online even if caching fails.
    // Never manufacture an offline lease from a mere local draft.
    String? cacheError;
    try {
      await _cache(widget.store)?.saveSharedCache(widget.account, entry);
    } catch (_) {
      cacheError = 'O espaço foi verificado, mas a cópia offline não pôde ser atualizada.';
    }
    if (!_sameAccount) return;
    var draft = await widget.store.loadSharedDraft(widget.account, _id);
    if (!_sameAccount) return;
    final store = widget.store;
    if (draft == null && store is SharedLinkStore && remote.group.canEdit) {
      try {
        await SharedLinkService(store).reconcileExisting(
          account: widget.account,
          fresh: remote,
          current: () =>
              mounted && _sameAccount && widget.cloud.owner == widget.account,
        );
        if (!_sameAccount) return;
        draft = await widget.store.loadSharedDraft(widget.account, _id);
        if (draft != null) unawaited(CollaborationBackground.instance.kick());
      } catch (_) {
        if (!_sameAccount) return;
        cacheError = 'Não foi possível reconciliar os itens vinculados. Confira a vinculação.';
      }
    }
    if (!_sameAccount) return;
    _expiry?.cancel();
    setState(() {
      _online = true;
      _remote = remote;
      _cached = null;
      _draft = draft;
      _conflict = draft != null && draft.revision != remote.revision;
      _error = cacheError;
    });
  }

  Future<void> _load({bool localFirst = false}) async {
    if (_busy || !_sameAccount) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (localFirst) {
        await _showOffline();
        return;
      }
      final remote = SharedWorkspace.fromJson(await _call('get', {}));
      if (!_sameAccount) return;
      await _applyRemote(remote);
    } on CoverCloudFailure catch (error) {
      if (!_sameAccount) return;
      if (error.transient) {
        await _showOffline();
      } else if (error.denied) {
        await _denied(revoked: true);
      } else {
        setState(() {
          _online = false;
          _remote = null;
          _cached = null;
          _draft = null;
          _error = 'Não foi possível validar a participação. Reconecte para verificar o acesso.';
        });
      }
    } catch (_) {
      if (_sameAccount) {
        setState(() {
          _online = false;
          _remote = null;
          _cached = null;
          _draft = null;
          _error = 'Não foi possível validar o espaço. Reconecte para verificar o acesso.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stage(List<SharedItem> items, {bool rebase = false}) async {
    if (_busy ||
        !_sameAccount ||
        !_online ||
        _remote?.group.canEdit != true ||
        (!rebase && _conflict)) {
      return;
    }
    if (!validSharedItems(items)) {
      setState(
        () => _error = 'Limite de 200 itens ou tamanho do espaço excedido.',
      );
      return;
    }
    final remote = _remote!;
    final current = _draft;
    final draft = SharedDraft(
      _id,
      collaborationId(),
      rebase ? remote.revision : current?.revision ?? remote.revision,
      rebase ? remote.items : current?.base ?? remote.items,
      items,
    );
    setState(() => _busy = true);
    try {
      // Compare atomically with the operation currently in the durable queue.
      final store = widget.store;
      if (store is CollaborationCasStore) {
        if (!await (store as CollaborationCasStore)
            .replaceSharedDraftIfOperation(
              widget.account,
              current?.operation,
              draft,
            )) {
          if (_sameAccount) {
            setState(
              () => _error =
                  'A fila mudou. Atualize o espaço antes de editar novamente.',
            );
          }
          return;
        }
      } else {
        final durable = await store.loadSharedDraft(widget.account, _id);
        if (!_sameAccount) return;
        if (durable?.operation != current?.operation) {
          setState(
            () => _error =
                'A fila mudou. Atualize o espaço antes de editar novamente.',
          );
          return;
        }
        await store.saveSharedDraft(widget.account, draft);
      }
      if (_sameAccount) {
        setState(() {
          _draft = draft;
          _conflict = false;
          _error = null;
        });
        unawaited(CollaborationBackground.instance.kick());
      }
    } catch (_) {
      if (_sameAccount) {
        setState(
          () => _error = 'Não foi possível guardar a alteração. A fila anterior foi mantida.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sync() async {
    final draft = _draft;
    if (_busy ||
        draft == null ||
        !_sameAccount ||
        !_online ||
        _remote?.group.canEdit != true) {
      return;
    }
    setState(() => _busy = true);
    var verifyingMembership = false;
    try {
      // Retry the exact operation even if the server revision changed.
      final response = await _call('push', draft.pushArgs());
      if (!_sameAccount) return;
      if (response['accepted'] == true) {
        final store = widget.store;
        if (store is CollaborationCasStore) {
          await (store as CollaborationCasStore).clearSharedDraftIfOperation(
            widget.account,
            _id,
            draft.operation,
          );
        } else {
          // The production database implements CAS. Do not clear a newer
          // operation from a test/non-CAS store.
          final latest = await store.loadSharedDraft(widget.account, _id);
          if (latest?.operation == draft.operation) {
            await store.clearSharedDraft(widget.account, _id);
          }
        }
      }
      if (!_sameAccount) return;
      verifyingMembership = true;
      final remote = SharedWorkspace.fromJson(await _call('get', {}));
      if (!_sameAccount) return;
      await _applyRemote(remote);
      if (_sameAccount && response['accepted'] != true && _conflict) {
        setState(
          () => _error =
              'O grupo foi alterado. Revise o conflito antes de enviar.',
        );
      }
    } on CoverCloudFailure catch (error) {
      if (!_sameAccount) return;
      if (error.transient) {
        await _showOffline();
      } else if (error.denied) {
        await _denied(revoked: verifyingMembership);
      } else {
        setState(() {
          _online = false;
          _remote = null;
          _cached = null;
          _draft = null;
          _error = 'Envio não confirmado. A fila persistente será conferida novamente.';
        });
      }
    } catch (_) {
      if (_sameAccount) {
        setState(() {
          _online = false;
          _remote = null;
          _cached = null;
          _draft = null;
          _error = 'Envio não confirmado. Reconecte para verificar o acesso.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resolve() async {
    final draft = _draft, remote = _remote;
    if (draft == null ||
        remote == null ||
        _busy ||
        _routeOpen ||
        !_online ||
        !_sameAccount ||
        !remote.group.canEdit) {
      return;
    }
    final merge = mergeShared(draft.base, draft.items, remote.items);
    _routeOpen = true;
    try {
      final result = await Navigator.of(context).push<List<SharedItem>>(
        MaterialPageRoute(builder: (_) => _guard(_ConflictPage(merge: merge))),
      );
      if (_sameAccount && result != null) await _stage(result, rebase: true);
    } finally {
      _routeOpen = false;
    }
  }

  Future<void> _discard() async {
    final draft = _draft;
    if (_busy ||
        !_sameAccount ||
        !_online ||
        draft == null ||
        !await _confirm(
          context,
          'Descartar alterações pendentes?',
          'A versão do grupo será mantida. Suas alterações ainda não confirmadas serão removidas deste aparelho.',
        ) ||
        !_sameAccount ||
        !_online) {
      return;
    }
    setState(() => _busy = true);
    try {
      final store = widget.store;
      if (store is CollaborationCasStore) {
        await (store as CollaborationCasStore).clearSharedDraftIfOperation(
          widget.account,
          _id,
          draft.operation,
        );
      } else {
        final latest = await store.loadSharedDraft(widget.account, _id);
        if (latest?.operation == draft.operation) {
          await store.clearSharedDraft(widget.account, _id);
        }
      }
      final latest = await store.loadSharedDraft(widget.account, _id);
      if (_sameAccount) setState(() => _draft = latest);
    } catch (_) {
      if (_sameAccount) {
        setState(() => _error = 'Não foi possível remover a fila.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit([SharedItem? initial]) async {
    if (!_editable ||
        _busy ||
        _routeOpen ||
        (initial != null &&
            SharedProjection.isLinked(initial) &&
            SharedProjection.decode(initial) == null)) {
      return;
    }
    _routeOpen = true;
    try {
      final item = await Navigator.of(context).push<SharedItem>(
        MaterialPageRoute(
          builder: (_) => _guard(
            initial != null && SharedProjection.decode(initial) != null
                ? SharedProjectionEditor(
                    initial: initial,
                    current: () => _sameAccount && _online,
                  )
                : _ItemEditor(initial: initial),
          ),
        ),
      );
      if (_sameAccount && item != null) {
        await _stage([
          for (final old in _items)
            if (old.id != item.id) old,
          item,
        ]);
      }
    } finally {
      _routeOpen = false;
    }
  }

  Future<void> _import() async {
    if (!_editable ||
        _busy ||
        _routeOpen ||
        widget.trip?.id == null ||
        widget.itinerary == null) {
      return;
    }
    _routeOpen = true;
    try {
      final activities = await widget.itinerary!.listActivities(
        widget.trip!.id!,
      );
      if (!mounted || !_sameAccount) return;
      final selected = await Navigator.of(context).push<List<SharedItem>>(
        MaterialPageRoute(
          builder: (_) => _guard(_ImportPage(activities: activities)),
        ),
      );
      if (_sameAccount && selected != null) {
        await _stage([..._items, ...selected]);
      }
    } catch (_) {
      if (_sameAccount) {
        setState(() => _error = 'Não foi possível abrir o roteiro pessoal.');
      }
    } finally {
      _routeOpen = false;
    }
  }

  Future<void> _link() async {
    final remote = _remote, store = widget.store;
    if (!_editable ||
        _busy ||
        _routeOpen ||
        _draft != null ||
        remote == null ||
        widget.trip?.id == null ||
        store is! SharedLinkStore) {
      return;
    }
    _routeOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => _guard(
            SharedLinkPage(
              store: store,
              account: widget.account,
              trip: widget.trip!,
              workspace: remote,
              current: () => _sameAccount && _online,
              refresh: () async =>
                  SharedWorkspace.fromJson(await _call('get', {})),
            ),
          ),
        ),
      );
    } finally {
      _routeOpen = false;
    }
    if (_sameAccount) {
      await _load();
      unawaited(CollaborationBackground.instance.kick());
    }
  }

  Future<void> _invite(String role) async {
    if (!_adminOnline || _routeOpen) return;
    setState(() => _busy = true);
    try {
      final response = await _call('invite', {'role': role});
      if (!mounted || !_sameAccount) return;
      final code = response['code'] as String;
      await showDialog<void>(
        context: context,
        builder: (context) => ListenableBuilder(
          listenable: widget.cloud,
          builder: (context, _) => AlertDialog(
            scrollable: true,
            title: Text('Convite de ${_role(role)}'),
            content: _sameAccount
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Uso único, válido por 24 horas. Envie apenas à pessoa convidada.',
                      ),
                      SelectableText(code),
                    ],
                  )
                : const Text('A conta mudou.'),
            actions: [
              if (_sameAccount)
                TextButton(
                  onPressed: () async {
                    if (_sameAccount) {
                      await Clipboard.setData(ClipboardData(text: code));
                    }
                  },
                  child: const Text('Copiar código'),
                ),
              FilledButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Fechar'),
              ),
            ],
          ),
        ),
      );
    } on CoverCloudFailure catch (error) {
      if (error.denied) {
        await _denied(revoked: false);
      } else if (error.transient) {
        await _showOffline();
      } else if (_sameAccount) {
        setState(() => _error = 'Não foi possível gerar convite.');
      }
    } catch (_) {
      if (_sameAccount) {
        setState(() => _error = 'Não foi possível gerar convite.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _admin(
    String action,
    String label, {
    String? user,
    bool exit = false,
  }) async {
    if (_busy ||
        !_sameAccount ||
        !_online ||
        !await _confirm(
          context,
          label,
          'A alteração afeta o espaço compartilhado. As viagens pessoais não serão alteradas.',
        ) ||
        !_sameAccount ||
        !_online) {
      return;
    }
    setState(() => _busy = true);
    try {
      final result = await _call(action, {if (user != null) 'user': user});
      if (!_sameAccount) return;
      if (exit) {
        // The server confirmed membership ended. Hide immediately, even if
        // cleanup of the protected replica fails afterwards.
        _expiry?.cancel();
        setState(() {
          _online = false;
          _remote = null;
          _cached = null;
          _draft = null;
          _conflict = false;
        });
        try {
          await _forgetGroup(widget.store, widget.account, _id);
        } catch (_) {
          if (_sameAccount) {
            setState(
              () => _error = 'A participação terminou, mas não foi possível limpar a cópia local.',
            );
            try {
              await widget.cloud.invalidateOfflineProof(
                widget.account,
                widget.sessionKey,
              );
            } catch (_) {}
          }
          return;
        }
        if (mounted && _sameAccount) Navigator.pop(context);
      } else {
        await _applyRemote(SharedWorkspace.fromJson(result));
      }
    } on CoverCloudFailure catch (error) {
      if (error.denied) {
        await _denied(revoked: false);
      } else if (error.transient) {
        await _showOffline();
      } else if (_sameAccount) {
        setState(
          () => _error =
              'Não foi possível confirmar a alteração. Atualize o espaço.',
        );
      }
    } catch (_) {
      if (_sameAccount) {
        setState(
          () => _error =
              'Não foi possível confirmar a alteração. Atualize o espaço.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final expired =
        !_online &&
        (_cached?.usableAt(DateTime.now(), widget.sessionKey) != true);
    final remote = expired ? null : _remote;
    return Scaffold(
      appBar: AppBar(title: const Text('Espaço compartilhado')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (!_sameAccount)
              const Text('A conta mudou. Volte e entre novamente.')
            else ...[
              if (_busy)
                const LinearProgressIndicator(
                  semanticsLabel: 'Verificando participação',
                ),
              if (_error != null)
                Semantics(liveRegion: true, child: Text(_error!)),
              TextButton(
                onPressed: _busy || widget.cloud.busy ? null : () => _load(),
                child: const Text('Verificar acesso e atualizar'),
              ),
              if (remote != null) ...[
                Text(
                  remote.group.title,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                Text(
                  '${_role(remote.group.role)} · Revisão ${remote.revision}',
                ),
                if (!_online)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(12),
                      child: Text(
                        'Offline · Somente leitura. Última cópia verificada. Mudanças de acesso podem não aparecer; reconecte para editar. O acesso offline expira em até 7 dias.',
                      ),
                    ),
                  ),
                if (_online && _draft != null) ...[
                  const Text(
                    'Alterações guardadas neste aparelho, ainda não confirmadas no grupo.',
                  ),
                  FilledButton(
                    onPressed: _busy || !remote.group.canEdit ? null : _sync,
                    child: const Text('Sincronizar alterações'),
                  ),
                  if (_conflict)
                    OutlinedButton(
                      onPressed: _busy || !remote.group.canEdit
                          ? null
                          : _resolve,
                      child: const Text('Revisar conflito'),
                    ),
                  TextButton(
                    onPressed: _busy ? null : _discard,
                    child: const Text('Descartar alterações pendentes'),
                  ),
                ],
                if (_online && remote.group.canEdit) ...[
                  FilledButton(
                    onPressed: _busy || !_editable ? null : () => _edit(),
                    child: const Text('Adicionar item compartilhado'),
                  ),
                  if (widget.trip != null && widget.itinerary != null)
                    OutlinedButton(
                      onPressed: _busy || !_editable ? null : _import,
                      child: const Text('Copiar atividades do roteiro pessoal'),
                    ),
                  if (widget.trip?.id != null &&
                      widget.store is SharedLinkStore)
                    OutlinedButton(
                      onPressed: _busy || !_editable || _draft != null
                          ? null
                          : _link,
                      child: const Text(
                        'Vincular roteiro, orçamento e bagagem',
                      ),
                    ),
                ],
                if (_items.isEmpty) const Text('Nenhum item compartilhado.'),
                for (final kind in SharedKind.values) ...[
                  if (_items.any((i) => i.kind == kind))
                    Text(
                      kind.label,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  for (final item in _items.where((i) => i.kind == kind))
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              item.title,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            if (item.day != null) Text(formatDate(item.day)),
                            if (SharedProjection.summary(item)
                                case final summary?)
                              Text(summary)
                            else if (item.detail.isNotEmpty &&
                                !SharedProjection.isLinked(item))
                              Text(item.detail),
                            CheckboxListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Concluído'),
                              value: item.done,
                              onChanged:
                                  _busy ||
                                      !_editable ||
                                      SharedProjection.isLinked(item)
                                  ? null
                                  : (v) => _stage([
                                      for (final old in _items)
                                        if (old.id == item.id)
                                          SharedItem(
                                            id: old.id,
                                            kind: old.kind,
                                            title: old.title,
                                            day: old.day,
                                            detail: old.detail,
                                            done: v == true,
                                          )
                                        else
                                          old,
                                    ]),
                            ),
                            if (_online && remote.group.canEdit)
                              Wrap(
                                spacing: 8,
                                children: [
                                  if (!SharedProjection.isLinked(item) ||
                                      SharedProjection.decode(item) != null)
                                    TextButton(
                                      onPressed: _busy || !_editable
                                          ? null
                                          : () => _edit(item),
                                      child: const Text('Editar'),
                                    ),
                                  TextButton(
                                    onPressed: _busy || !_editable
                                        ? null
                                        : () async {
                                            if (await _confirm(
                                                  context,
                                                  'Remover item?',
                                                  'A exclusão será enviada ao grupo ao sincronizar. Registros de viagens pessoais serão preservados.',
                                                ) &&
                                                _sameAccount) {
                                              await _stage(
                                                _items
                                                    .where(
                                                      (i) => i.id != item.id,
                                                    )
                                                    .toList(),
                                              );
                                            }
                                          },
                                    child: const Text('Remover'),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ),
                    ),
                ],
                const SizedBox(height: 16),
                ExpansionTile(
                  key: const PageStorageKey('shared-participants'),
                  title: const Text('Participantes e permissões'),
                  children: [
                    const Text('Proprietário · controle de acesso'),
                    for (final member in remote.members)
                      Card(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ListTile(
                              title: Text(member['name'] as String),
                              subtitle: Text(_role(member['role'] as String)),
                            ),
                            if (_online && remote.group.isOwner)
                              TextButton(
                                onPressed: _busy
                                    ? null
                                    : () => _admin(
                                        'revoke',
                                        'Revogar participante?',
                                        user: member['id'] as String,
                                      ),
                                child: const Text('Revogar acesso'),
                              ),
                          ],
                        ),
                      ),
                    if (_online) ...[
                      if (remote.group.isOwner) ...[
                        OutlinedButton(
                          onPressed: _busy ? null : () => _invite('editor'),
                          child: const Text('Convidar editor'),
                        ),
                        OutlinedButton(
                          onPressed: _busy ? null : () => _invite('viewer'),
                          child: const Text('Convidar leitor'),
                        ),
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => _admin(
                                  'cancel_invites',
                                  'Cancelar todos os convites?',
                                ),
                          child: const Text('Cancelar convites ativos'),
                        ),
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => _admin(
                                  'delete',
                                  'Excluir espaço para todos?',
                                  exit: true,
                                ),
                          child: const Text('Excluir espaço compartilhado'),
                        ),
                      ] else
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => _admin(
                                  'leave',
                                  'Sair deste espaço?',
                                  exit: true,
                                ),
                          child: const Text('Sair da viagem compartilhada'),
                        ),
                    ],
                  ],
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _ItemEditor extends StatefulWidget {
  const _ItemEditor({this.initial});
  final SharedItem? initial;
  @override
  State<_ItemEditor> createState() => _ItemEditorState();
}

class _ItemEditorState extends State<_ItemEditor> {
  late final _title = TextEditingController(text: widget.initial?.title);
  late final _day = TextEditingController(
    text: widget.initial?.day == null ? '' : formatDate(widget.initial!.day),
  );
  late final _detail = TextEditingController(text: widget.initial?.detail);
  late SharedKind _kind = widget.initial?.kind ?? SharedKind.activity;
  String? _error;
  @override
  void dispose() {
    _title.dispose();
    _day.dispose();
    _detail.dispose();
    super.dispose();
  }

  void _save() {
    final day = fromBrazilianDate(_day.text);
    final item = SharedItem(
      id: widget.initial?.id ?? collaborationId(),
      kind: _kind,
      title: _title.text.trim(),
      day: day,
      detail: _detail.text.trim(),
      done: widget.initial?.done ?? false,
    );
    if (!item.valid || (_day.text.trim().isNotEmpty && day == null)) {
      setState(() => _error = 'Confira título, data e detalhes.');
      return;
    }
    Navigator.pop(context, item);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Item compartilhado')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Visível para todos os participantes. Não inclua documentos, dados de saúde, códigos de reserva ou informações bancárias.',
          ),
          DropdownButton<SharedKind>(
            value: _kind,
            isExpanded: true,
            itemHeight: null,
            items: [
              for (final kind in SharedKind.values)
                DropdownMenuItem(value: kind, child: Text(kind.label)),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _kind = v);
            },
          ),
          TextField(
            controller: _title,
            maxLength: 120,
            decoration: const InputDecoration(labelText: 'Título'),
          ),
          TextField(
            controller: _day,
            decoration: const InputDecoration(
              labelText: 'Data opcional (dd/mm/aaaa)',
            ),
          ),
          TextField(
            controller: _detail,
            maxLength: 500,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: 'Detalhes compartilhados',
            ),
          ),
          if (_kind == SharedKind.expense)
            const Text(
              'Anotação de despesa, não altera os saldos ou pagamentos pessoais.',
            ),
          if (_error != null) Text(_error!),
          FilledButton(
            onPressed: _save,
            child: const Text('Guardar alteração local'),
          ),
        ],
      ),
    ),
  );
}

class _ImportPage extends StatefulWidget {
  const _ImportPage({required this.activities});
  final List<ItineraryActivity> activities;
  @override
  State<_ImportPage> createState() => _ImportPageState();
}

class _ImportPageState extends State<_ImportPage> {
  final _selected = <int>{};
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Selecionar atividades')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Somente título, data e horário das atividades selecionadas serão copiados. Local, notas e documentos não serão enviados. As cópias não alteram o roteiro pessoal.',
          ),
          for (var i = 0; i < widget.activities.length; i++)
            CheckboxListTile(
              title: Text(widget.activities[i].title),
              subtitle: Text(formatDate(widget.activities[i].day)),
              value: _selected.contains(i),
              onChanged: (v) => setState(() {
                if (v == true) {
                  _selected.add(i);
                } else {
                  _selected.remove(i);
                }
              }),
            ),
          FilledButton(
            onPressed: _selected.isEmpty
                ? null
                : () => Navigator.pop(context, [
                    for (final i in _selected)
                      SharedItem(
                        id: collaborationId(),
                        kind: SharedKind.activity,
                        title: widget.activities[i].title,
                        day: widget.activities[i].day,
                        detail: formatClock(widget.activities[i].minute),
                      ),
                  ]),
            child: const Text('Copiar seleção para a fila'),
          ),
        ],
      ),
    ),
  );
}

class _ConflictPage extends StatefulWidget {
  const _ConflictPage({required this.merge});
  final SharedMerge merge;
  @override
  State<_ConflictPage> createState() => _ConflictPageState();
}

class _ConflictPageState extends State<_ConflictPage> {
  final _choices = <String, bool>{};
  String _describe(SharedItem? i) => i == null
      ? 'Item excluído'
      : '${i.title}\n${i.kind.label} · ${i.day ?? 'Sem data'}\n${i.detail}\n${i.done ? 'Concluído' : 'Pendente'}';
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Revisar alterações')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            '${widget.merge.items.length} item(ns) mesclado(s) sem conflito. Escolha a versão de cada item conflitante.',
          ),
          for (final c in widget.merge.conflicts)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('Sua versão:\n${_describe(c.local)}'),
                    OutlinedButton(
                      onPressed: () => setState(() => _choices[c.id] = true),
                      child: Text(
                        _choices[c.id] == true
                            ? 'Sua versão selecionada'
                            : 'Manter sua versão',
                      ),
                    ),
                    Text('Versão do grupo:\n${_describe(c.remote)}'),
                    OutlinedButton(
                      onPressed: () => setState(() => _choices[c.id] = false),
                      child: Text(
                        _choices[c.id] == false
                            ? 'Versão do grupo selecionada'
                            : 'Manter versão do grupo',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          FilledButton(
            onPressed: _choices.length != widget.merge.conflicts.length
                ? null
                : () {
                    final items = [...widget.merge.items];
                    for (final c in widget.merge.conflicts) {
                      final item = _choices[c.id] == true ? c.local : c.remote;
                      if (item != null) items.add(item);
                    }
                    Navigator.pop(context, items);
                  },
            child: const Text('Guardar resolução para sincronizar'),
          ),
        ],
      ),
    ),
  );
}
