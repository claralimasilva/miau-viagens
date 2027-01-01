import 'dart:convert';

import 'package:material_ui/material_ui.dart';

/// Drafts belong to a particular packing form, not the saved checklist.
abstract interface class PackingDraftStore {
  Future<Map<String, dynamic>?> loadPackingDraft(String key);
  Future<void> savePackingDraft(String key, Map<String, dynamic> fields);

  /// The final write and draft removal must commit together.
  Future<R> finishPackingDraft<R>(String key, Future<R> Function() save);
}

PackingDraftStore? packingDraftStore(Object store) =>
    store is PackingDraftStore ? store : null;

String packingTripDraftKey(int tripId, String suffix) =>
    'packing:trip:$tripId/$suffix';
String packingTemplateDraftKey(String id) => 'packing:template:$id';

/// Form state that survives a process restart, including incomplete text input.
/// Every change is queued immediately, not only when Android pauses the app.
/// The store remains the source of truth; a failed load never overwrites it.
mixin PackingDraftForm<T extends StatefulWidget> on State<T> {
  PackingDraftStore? get draftStore;
  String get draftKey;
  Map<String, dynamic> snapshotDraft();
  void restoreDraft(Map<String, dynamic> fields);

  bool draftDirty = false;
  bool _draftLoading = false;
  bool _draftLoadFailed = false;
  bool _draftWriteFailed = false;
  bool _draftRecovered = false;
  int _draftRevision = 0;
  Future<void> _draftWrites = Future.value();

  @override
  void initState() {
    super.initState();
    if (draftStore != null) {
      _draftLoading = true;
      _loadPackingDraft();
    }
  }

  Future<void> _loadPackingDraft() async {
    try {
      final fields = await draftStore!.loadPackingDraft(draftKey);
      if (!mounted) return;
      if (fields != null) {
        restoreDraft(fields);
        draftDirty = true;
        _draftRecovered = true;
      }
      _draftLoadFailed = false;
    } catch (_) {
      _draftLoadFailed = true;
    } finally {
      if (mounted) setState(() => _draftLoading = false);
    }
  }

  /// Call inside the same setState that changes a field/selection.
  void draftChanged() {
    draftDirty = true;
    final store = draftStore;
    if (store == null || _draftLoading || _draftLoadFailed) return;
    final key = draftKey;
    // Freeze the snapshot before awaiting; controllers may be disposed later.
    final fields =
        jsonDecode(jsonEncode(snapshotDraft())) as Map<String, dynamic>;
    final revision = ++_draftRevision;
    _draftWrites = _draftWrites.then((_) async {
      try {
        await store.savePackingDraft(key, fields);
        if (mounted && revision == _draftRevision && _draftWriteFailed) {
          setState(() => _draftWriteFailed = false);
        }
      } catch (_) {
        if (mounted && revision == _draftRevision) {
          setState(() => _draftWriteFailed = true);
        }
      }
    });
  }

  /// Flush before opening a child editor; the parent is recoverable even
  /// when the child is the first edit. Retry the latest snapshot if needed.
  Future<void> flushDraft() async {
    await _draftWrites;
    if (_draftWriteFailed && draftStore != null) {
      await draftStore!.savePackingDraft(draftKey, snapshotDraft());
      if (mounted) setState(() => _draftWriteFailed = false);
    }
  }

  /// Save a new parent snapshot from a nested editor's commit transaction.
  /// The parent must await [flushDraft] before navigating to the child.
  Future<void> persistDraftSnapshot(Map<String, dynamic> fields) async {
    await draftStore?.savePackingDraft(draftKey, fields);
  }

  Future<R> commitDraft<R>(Future<R> Function() save) async {
    if (_draftLoading || _draftLoadFailed) {
      throw StateError('Rascunho indisponível');
    }
    await _draftWrites;
    final store = draftStore;
    if (store == null) return save();
    return store.finishPackingDraft(draftKey, save);
  }

  Future<void> discardDraft() async {
    await _draftWrites;
    await draftStore?.finishPackingDraft(draftKey, () async {});
    if (mounted) {
      setState(() {
        draftDirty = false;
        _draftRecovered = false;
        _draftWriteFailed = false;
      });
    }
  }

  Widget draftNotice() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_draftRecovered) const Text('Rascunho recuperado.'),
      if (_draftWriteFailed)
        Text(
          'Não foi possível guardar o rascunho. Salve antes de sair.',
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
    ],
  );

  /// Keep an unreadable draft intact unless the user explicitly discards it.
  Widget draftGuard(Widget child) {
    if (!_draftLoading && !_draftLoadFailed) return child;
    return Scaffold(
      appBar: AppBar(title: const Text('Rascunho')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if (_draftLoading)
              const LinearProgressIndicator()
            else ...[
              const Text(
                'Não foi possível recuperar o rascunho. Nenhum dado foi apagado.',
              ),
              FilledButton(
                onPressed: () {
                  setState(() => _draftLoading = true);
                  _loadPackingDraft();
                },
                child: const Text('Tentar novamente'),
              ),
              TextButton(
                onPressed: () async {
                  final confirmed = await showDialog<bool>(
                    context: context,
                    builder: (context) => AlertDialog(
                      scrollable: true,
                      title: const Text('Descartar rascunho?'),
                      content: const Text(
                        'Somente o rascunho não salvo será removido.',
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: const Text('Cancelar'),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(context, true),
                          child: const Text('Descartar'),
                        ),
                      ],
                    ),
                  );
                  if (confirmed != true || !mounted) return;
                  setState(() => _draftLoading = true);
                  try {
                    await discardDraft();
                    // Reopen the form cleanly rather than using any partial
                    // state left by the failed decoder.
                    if (mounted) Navigator.of(context).pop();
                  } catch (_) {
                    if (mounted) setState(() => _draftLoading = false);
                  }
                },
                child: const Text('Descartar rascunho'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
