import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_sdk/miau_sdk.dart';

import 'cover_cloud.dart';

class CoverCloudSettings extends StatefulWidget {
  const CoverCloudSettings({super.key});
  @override
  State<CoverCloudSettings> createState() => _CoverCloudSettingsState();
}

class _CoverCloudSettingsState extends State<CoverCloudSettings>
    with WidgetsBindingObserver {
  final cloud = CoverCloud.instance;
  String? _accountError;
  Never _unsupported() =>
      throw const MiauAccountFailure(MiauAccountError.actionUnavailable);
  late final _account = MiauAccountController(
    MiauAccountHooks(
      readSession: () async {
        final id = cloud.owner;
        return id == null
            ? null
            : MiauAccountIdentity(id: id, email: cloud.email);
      },
      signIn: (_, _) async => _unsupported(),
      signUp: (_, _) async => _unsupported(),
      confirmSignup: (_, _) async => _unsupported(),
      resendSignup: (_) async => _unsupported(),
      requestRecovery: (_) async => _unsupported(),
      resetPassword: (_, _, _) async => _unsupported(),
      signOut: cloud.signOut,
      browser: MiauAccountBrowserHooks(
        begin: cloud.beginLogin,
        complete: cloud.completeLogin,
        cancel: cloud.cancelLogin,
      ),
    ),
  );
  Future<void> _login() async {
    final uri = await _account.beginBrowserSignIn();
    await cloud.openLogin(uri);
  }

  Future<void> _logout() async {
    await _account.signOut();
  }

  Future<void> _guest() async {
    await _account.continueAsGuest();
  }

  static const _channel = MethodChannel('br.com.miau.viagens/cover-account');
  @override
  void initState() {
    super.initState();
    if (!CoverCloud.configured) return;
    WidgetsBinding.instance.addObserver(this);
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'callbackReady') await cloud.resume();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(cloud.resume());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(cloud.resume());
  }

  @override
  void dispose() {
    if (CoverCloud.configured) {
      _channel.setMethodCallHandler(null);
      WidgetsBinding.instance.removeObserver(this);
    }
    super.dispose();
  }

  Future<void> _action(Future<void> Function() action) async {
    try {
      await action();
    } on CoverCloudFailure {
      /* controller exposes error */
    } catch (_) {
      if (mounted) {
        setState(
          () =>
              _accountError = 'Não foi possível concluir a operação de conta.',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!CoverCloud.configured) {
      return const Text(
        'Conta Miau indisponível nesta versão. O modo visitante continua disponível.',
      );
    }
    return ListenableBuilder(
      listenable: cloud,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Conta Miau', style: Theme.of(context).textTheme.titleLarge),
          const Text(
            'Conta opcional para colaboração e capas na nuvem. Entre pelo portal da Conta Miau (Google ou e-mail conforme as opções disponíveis). Viagens pessoais não são enviadas automaticamente.',
          ),
          if (_accountError != null) Text(_accountError!),
          if (cloud.message != null)
            Semantics(liveRegion: true, child: Text(cloud.message!)),
          if (cloud.collaborationOwner == null) ...[
            FilledButton.tonal(
              onPressed: cloud.busy ? null : () => _action(_login),
              child: const Text('Continuar com Conta Miau'),
            ),
            TextButton(
              onPressed: cloud.busy ? null : () => _action(_guest),
              child: const Text('Continuar como visitante / cancelar acesso'),
            ),
          ] else ...[
            Text(
              cloud.owner == null
                  ? 'Conta Miau neste aparelho, aguardando conexão.'
                  : cloud.email ?? 'Conta Miau conectada',
            ),
            OutlinedButton(
              onPressed: cloud.busy ? null : () => _action(_logout),
              child: const Text('Sair da Conta Miau'),
            ),
          ],
          if (cloud.busy) const LinearProgressIndicator(),
        ],
      ),
    );
  }
}

class CloudCoverActions extends StatefulWidget {
  const CloudCoverActions({
    super.key,
    required this.cover,
    required this.onSelected,
    required this.disabled,
  });
  final Uint8List? cover;
  final ValueChanged<Uint8List> onSelected;
  final bool disabled;
  @override
  State<CloudCoverActions> createState() => _CloudCoverActionsState();
}

class _CloudCoverActionsState extends State<CloudCoverActions> {
  final cloud = CoverCloud.instance;
  String? _message;
  Future<void> _save() async {
    final bytes = widget.cover;
    if (bytes == null || cloud.busy || widget.disabled) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('Guardar capa na nuvem?'),
        content: const Text(
          'Uma cópia da capa será enviada ao armazenamento privado da sua Conta Miau. A cópia local será mantida.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Guardar capa'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    try {
      await cloud.saveCover(bytes);
      if (mounted) setState(() => _message = 'Capa guardada na nuvem.');
    } on CoverCloudFailure catch (e) {
      if (mounted) setState(() => _message = e.message);
    }
  }

  Future<void> _pick() async {
    if (cloud.busy || widget.disabled) return;
    try {
      final owner = cloud.owner;
      final items = await cloud.listCovers();
      if (!mounted || owner == null || owner != cloud.owner) return;
      if (items.isEmpty) {
        setState(() => _message = 'Nenhuma capa guardada na nuvem.');
        return;
      }
      final selected = await showDialog<Uint8List>(
        context: context,
        builder: (ctx) =>
            _CoverGallery(cloud: cloud, owner: owner, items: items),
      );
      if (!mounted || selected == null || cloud.owner != owner) return;
      if (mounted && cloud.owner == owner) {
        widget.onSelected(selected);
        setState(() => _message = 'Capa recuperada da nuvem.');
      }
    } on CoverCloudFailure catch (e) {
      if (mounted) setState(() => _message = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!CoverCloud.configured) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: cloud,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (cloud.owner == null)
            const Text(
              'Conecte a Conta Miau em Ajustes para guardar capas na nuvem.',
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  onPressed:
                      widget.cover == null || widget.disabled || cloud.busy
                      ? null
                      : _save,
                  child: const Text('Guardar capa na nuvem'),
                ),
                OutlinedButton(
                  onPressed: widget.disabled || cloud.busy ? null : _pick,
                  child: const Text('Capas da nuvem'),
                ),
              ],
            ),
          if (_message != null)
            Semantics(liveRegion: true, child: Text(_message!)),
        ],
      ),
    );
  }
}

class _CoverGallery extends StatefulWidget {
  const _CoverGallery({
    required this.cloud,
    required this.owner,
    required this.items,
  });
  final CoverCloud cloud;
  final String owner;
  final List<CloudCoverRecord> items;
  @override
  State<_CoverGallery> createState() => _CoverGalleryState();
}

class _CoverGalleryState extends State<_CoverGallery> {
  // Fetch only on explicit tap; avoid requesting fifty files automatically.
  late List<CloudCoverRecord> _items = List.of(widget.items);
  Uint8List? _preview;
  String? _selected;
  String? _error;
  bool _busy = false;
  Future<void> _load(String digest) async {
    if (_busy || widget.cloud.owner != widget.owner) return;
    setState(() {
      _busy = true;
      _preview = null;
      _selected = null;
      _error = null;
    });
    try {
      final bytes = await widget.cloud.getCover(digest);
      if (mounted && widget.cloud.owner == widget.owner) {
        setState(() {
          _preview = bytes;
          _selected = digest;
        });
      }
    } on CoverCloudFailure catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove(CloudCoverRecord item) async {
    if (_busy || widget.cloud.owner != widget.owner) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('Excluir capa da nuvem?'),
        content: const Text(
          'A foto será removida do armazenamento da sua Conta Miau. As cópias que já estão neste celular serão mantidas.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Excluir da nuvem'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || widget.cloud.owner != widget.owner) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      if (_selected == item.digest) {
        _preview = null;
        _selected = null;
      }
    });
    try {
      await widget.cloud.removeCover(item.digest);
      if (mounted) {
        setState(() => _items.removeWhere((x) => x.digest == item.digest));
      }
    } on CoverCloudFailure catch (e) {
      if (mounted) setState(() => _error = e.message);
      try {
        final refreshed = await widget.cloud.listCovers();
        if (mounted && widget.cloud.owner == widget.owner) {
          setState(() => _items = refreshed);
        }
      } on CoverCloudFailure {
        /* keep error visible */
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Capas da nuvem'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_error != null) Text(_error!),
        if (_busy) const LinearProgressIndicator(),
        if (_preview != null)
          Image.memory(_preview!, height: 140, fit: BoxFit.contain),
        if (_items.isEmpty) const Text('Nenhuma capa na nuvem.'),
        for (var i = 0; i < _items.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  _items[i].ready
                      ? 'Capa ${i + 1}'
                      : _items[i].state == 'deleting'
                      ? 'Exclusão pendente'
                      : 'Envio pendente',
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (_items[i].ready)
                      OutlinedButton(
                        onPressed: _busy ? null : () => _load(_items[i].digest),
                        child: const Text('Visualizar'),
                      ),
                    TextButton(
                      onPressed: _busy ? null : () => _remove(_items[i]),
                      child: Text(
                        _items[i].state == 'deleting'
                            ? 'Concluir exclusão'
                            : 'Remover',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: _selected == null || _busy
            ? null
            : () => Navigator.pop(context, _preview),
        child: const Text('Usar capa'),
      ),
    ],
  );
}
