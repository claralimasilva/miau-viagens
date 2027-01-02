import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'miau_glyph.dart';

import 'diary.dart';
import 'diary_drafts.dart';
import 'diary_bridge.dart';
import 'diary_pdf.dart';
import 'itinerary.dart' show civilIso;
import 'trips.dart';

class DiaryIndex extends StatelessWidget {
  const DiaryIndex({super.key, required this.trips, required this.open});
  final List<Trip> trips;
  final ValueChanged<Trip> open;

  @override
  Widget build(BuildContext context) {
    final visible = trips.where((t) => t.id != null).toList()
      ..sort((a, b) => (b.start ?? '').compareTo(a.start ?? ''));
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'Memórias de viagem',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 8),
        const Text(
          'Escolha uma viagem para registrar momentos, fotos e avaliações, ou rever sua retrospectiva.',
        ),
        if (visible.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Text(
              'Crie uma viagem na aba Viagens para começar seu diário.',
            ),
          ),
        for (final trip in visible)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    trip.title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text('${trip.destination}, ${trip.country}'),
                  Text(trip.status.label),
                  if (trip.start != null)
                    Text('${formatDate(trip.start)} – ${formatDate(trip.end)}'),
                  OutlinedButton(
                    onPressed: () => open(trip),
                    child: const Text('Abrir diário'),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class DiaryPage extends StatefulWidget {
  const DiaryPage({
    super.key,
    required this.trip,
    required this.store,
    this.bridge = const DiaryBridge(),
  });
  final Trip trip;
  final DiaryStore store;
  final DiaryBridge bridge;
  @override
  State<DiaryPage> createState() => _DiaryPageState();
}

class _DiaryPageState extends State<DiaryPage> {
  List<DiaryEntry>? _entries;
  DiarySummary? _summary;
  bool _busy = false;
  bool _routeOpen = false;
  bool _favorites = false;
  MemoryKind? _kind;
  String _query = '';
  String? _error;
  int _limit = 30;
  int get _tripId => widget.trip.id!;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final entries = await widget.store.listDiary(_tripId);
      final summary = await widget.store.diarySummary(_tripId);
      if (mounted) {
        setState(() {
          _entries = entries;
          _summary = summary;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Não foi possível abrir o diário. Seus registros foram preservados.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _new() async {
    if (_busy || _routeOpen || _entries == null) return;
    _routeOpen = true;
    try {
      final entry = await Navigator.of(context).push<DiaryEntry>(
        MaterialPageRoute(
          builder: (_) => _DiaryEditor(trip: widget.trip, store: widget.store),
        ),
      );
      if (!mounted || entry == null) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => _DiaryDetail(
            trip: widget.trip,
            entry: entry,
            store: widget.store,
            bridge: widget.bridge,
          ),
        ),
      );
      if (mounted) await _load();
    } finally {
      _routeOpen = false;
    }
  }

  Future<void> _open(DiaryEntry entry) async {
    if (_busy || _routeOpen) return;
    _routeOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => _DiaryDetail(
            trip: widget.trip,
            entry: entry,
            store: widget.store,
            bridge: widget.bridge,
          ),
        ),
      );
      if (mounted) await _load();
    } finally {
      _routeOpen = false;
    }
  }

  Future<void> _favorite(DiaryEntry entry) async {
    if (_busy || _routeOpen) return;
    setState(() => _busy = true);
    try {
      await widget.store.saveDiary(
        entry.withFavorite(!entry.favorite),
        editing: true,
      );
      if (mounted) {
        setState(() {
          _entries = [
            for (final old in _entries!)
              if (old.id == entry.id)
                entry.withFavorite(!entry.favorite)
              else
                old,
          ];
          _summary = DiarySummary(
            _entries!,
            _summary?.photos ?? 0,
            _summary?.bytes ?? 0,
          );
          _error = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Não foi possível atualizar o favorito.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _retrospective() async {
    if (_busy || _routeOpen || _summary == null) return;
    _routeOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => _Retrospective(
            trip: widget.trip,
            entries: _entries!,
            summary: _summary!,
            bridge: widget.bridge,
            store: widget.store,
          ),
        ),
      );
    } finally {
      _routeOpen = false;
    }
  }

  Widget _card(DiaryEntry entry) => Card(
    key: ValueKey(entry.id),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  entry.title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              IconButton(
                tooltip: entry.favorite
                    ? 'Remover favorito'
                    : 'Favoritar memória',
                onPressed: _busy ? null : () => _favorite(entry),
                icon: MiauGlyph(entry.favorite ? 'heart-fill' : 'heart'),
              ),
            ],
          ),
          Text('${formatDate(entry.day)} · ${entry.kind.label}'),
          if (entry.place.isNotEmpty) Text(entry.place),
          if (entry.rating != null) Text('Avaliação: ${entry.rating}/5'),
          if (entry.story.isNotEmpty)
            Text(entry.story, maxLines: 3, overflow: TextOverflow.ellipsis),
          OutlinedButton(
            onPressed: _busy ? null : () => _open(entry),
            child: const Text('Ver memória'),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final visible = filterDiary(
      _entries ?? [],
      _query,
      favorites: _favorites,
      kind: _kind,
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Diário de viagem')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              widget.trip.title,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: _busy || _entries == null ? null : _new,
              child: const Text('Nova memória'),
            ),
            OutlinedButton(
              onPressed: _busy || _summary == null ? null : _retrospective,
              child: const Text('Retrospectiva da viagem'),
            ),
            if (_summary != null)
              Text(
                '${_summary!.memories} memória(s) · ${_summary!.photos} foto(s)',
              ),
            if (_busy) const LinearProgressIndicator(),
            if (_error != null) ...[
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              TextButton(
                onPressed: _busy ? null : _load,
                child: const Text('Tentar novamente'),
              ),
            ],
            if (_entries != null) ...[
              const SizedBox(height: 12),
              TextField(
                decoration: const InputDecoration(
                  labelText: 'Buscar no diário',
                  prefixIcon: MiauGlyph('magnifying-glass'),
                ),
                onChanged: (value) => setState(() {
                  _query = value;
                  _limit = 30;
                }),
              ),
              const SizedBox(height: 8),
              DropdownButton<MemoryKind?>(
                isExpanded: true,
                itemHeight: null,
                value: _kind,
                items: [
                  const DropdownMenuItem<MemoryKind?>(
                    value: null,
                    child: Text('Todas as categorias'),
                  ),
                  for (final kind in MemoryKind.values)
                    DropdownMenuItem<MemoryKind?>(
                      value: kind,
                      child: Text(kind.label),
                    ),
                ],
                onChanged: (value) => setState(() {
                  _kind = value;
                  _limit = 30;
                }),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Somente favoritas'),
                value: _favorites,
                onChanged: (value) => setState(() {
                  _favorites = value;
                  _limit = 30;
                }),
              ),
              if (visible.isEmpty) const Text('Nenhuma memória neste filtro.'),
              for (final entry in visible.take(_limit)) _card(entry),
              if (visible.length > _limit)
                OutlinedButton(
                  onPressed: () => setState(() => _limit += 30),
                  child: const Text('Mostrar mais memórias'),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _DiaryEditor extends StatefulWidget {
  const _DiaryEditor({required this.trip, required this.store, this.initial});
  final Trip trip;
  final DiaryStore store;
  final DiaryEntry? initial;
  @override
  State<_DiaryEditor> createState() => _DiaryEditorState();
}

class _DiaryEditorState extends State<_DiaryEditor>
    with WidgetsBindingObserver {
  late String _id = widget.initial?.id ?? diaryId();
  late final _title = TextEditingController(text: widget.initial?.title);
  late final _date = TextEditingController(
    text: formatDate(widget.initial?.day ?? civilIso(DateTime.now())),
  );
  late final _place = TextEditingController(text: widget.initial?.place);
  late final _story = TextEditingController(text: widget.initial?.story);
  late MemoryKind _kind = widget.initial?.kind ?? MemoryKind.moment;
  late int? _rating = widget.initial?.rating;
  late bool _favorite = widget.initial?.favorite ?? false;
  late DiaryDraftFields? _baseline = widget.initial == null
      ? null
      : DiaryDraftFields.fromEntry(widget.initial!);
  DiaryDraftWriter? _writer;
  DiaryDraftRecovery? _pendingRecovery;
  bool _loadingDraft = false;
  bool _draftLoadFailed = false;
  bool _draftIssue = false;
  bool _recoveredDraft = false;
  bool _dirty = false;
  bool _busy = false;
  bool _allowPop = false;
  bool _confirming = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final Object store = widget.store;
    if (store is DiaryDraftStore) {
      _writer = DiaryDraftWriter(
        store,
        widget.trip.id!,
        widget.initial?.id,
        () {
          if (mounted) setState(() {});
        },
      );
      _loadingDraft = true;
      unawaited(_restoreDraft());
    }
  }

  DiaryDraftSnapshot _snapshot() => DiaryDraftSnapshot(
    tripId: widget.trip.id!,
    id: _id,
    editId: widget.initial?.id,
    baseline: _baseline,
    fields: DiaryDraftFields(
      title: _title.text,
      date: _date.text,
      place: _place.text,
      story: _story.text,
      kind: _kind,
      rating: _rating,
      favorite: _favorite,
    ),
  );

  void _applyRecovery(DiaryDraftRecovery recovery) {
    final fields = recovery.fields;
    _title.text = fields.title;
    _date.text = fields.date;
    _place.text = fields.place;
    _story.text = fields.story;
    _kind = fields.kind;
    _rating = fields.rating;
    _favorite = fields.favorite;
    _baseline = recovery.baseline;
    _dirty = true;
    _recoveredDraft = true;
    _pendingRecovery = null;
  }

  Future<void> _restoreDraft() async {
    final writer = _writer!;
    try {
      final json = await writer.store.loadDiaryDraft(
        widget.trip.id!,
        widget.initial?.id,
      );
      if (!mounted) return;
      if (json == null) {
        setState(() {
          _loadingDraft = false;
          _draftLoadFailed = false;
        });
        return;
      }
      final draft = DiaryDraftSnapshot.fromJson(
        json,
        tripId: widget.trip.id!,
        editId: widget.initial?.id,
      );
      final recovery = draft.recover(widget.initial);
      if (!mounted) return;
      setState(() {
        _id = draft.id;
        _loadingDraft = false;
        _draftLoadFailed = false;
        // Do not persist a rebased conflicting value without the user's
        // explicit review. The original encrypted draft remains intact.
        if (recovery.conflicts.isNotEmpty) {
          _pendingRecovery = recovery;
        } else {
          _applyRecovery(recovery);
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loadingDraft = false;
          _draftLoadFailed = true;
        });
      }
    }
  }

  void _queueDraft() {
    final writer = _writer;
    if (writer == null ||
        _loadingDraft ||
        _draftLoadFailed ||
        _pendingRecovery != null ||
        _allowPop) {
      return;
    }
    try {
      writer.enqueue(_snapshot());
      if (_draftIssue) setState(() => _draftIssue = false);
    } catch (_) {
      setState(() => _draftIssue = true);
    }
  }

  void _changed() {
    setState(() {
      _dirty = true;
      _error = null;
    });
    _queueDraft();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Keystrokes already enqueue immediately. Retry a failed latest write
    // once when leaving foreground, without touching an unreadable draft.
    if ((state == AppLifecycleState.hidden ||
            state == AppLifecycleState.paused) &&
        _dirty &&
        !_busy &&
        (_draftIssue || _writer?.failed == true)) {
      _queueDraft();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final controller in [_title, _date, _place, _story]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _finish(DiaryEntry? entry) {
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop(entry);
    });
  }

  Future<void> _save() async {
    if (_busy ||
        _confirming ||
        _loadingDraft ||
        _draftLoadFailed ||
        _pendingRecovery != null) {
      return;
    }
    final day = fromBrazilianDate(_date.text);
    if (day == null) {
      setState(() => _error = 'Informe uma data válida em dd/mm/aaaa.');
      return;
    }
    final entry = DiaryEntry(
      id: _id,
      tripId: widget.trip.id!,
      day: day,
      title: _title.text.trim(),
      kind: _kind,
      story: _story.text.trim(),
      place: _place.text.trim(),
      rating: _rating,
      favorite: _favorite,
    );
    final error = entry.validate();
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final writer = _writer;
      Future<void> commit() =>
          widget.store.saveDiary(entry, editing: widget.initial != null);
      if (writer == null) {
        await commit();
      } else {
        await writer.flush(_snapshot());
        // Same SQLite transaction for the encrypted entry and draft deletion.
        await writer.finish(commit);
      }
      if (mounted) _finish(entry);
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Não foi possível salvar. Os campos foram mantidos.';
        });
      }
    }
  }

  Future<void> _discard() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _writer?.finish(() async {});
      if (mounted) _finish(null);
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Não foi possível descartar o rascunho. Nenhum registro foi apagado.';
        });
      }
    }
  }

  Future<void> _confirmDiscard() async {
    if (_busy || _confirming) return;
    _confirming = true;
    try {
      final ok = await _confirm(
        context,
        'Descartar rascunho?',
        'Somente o rascunho não salvo será removido. A versão salva permanece intacta.',
        'Descartar',
      );
      if (ok && mounted) await _discard();
    } finally {
      _confirming = false;
    }
  }

  Future<void> _leave() async {
    if (_busy || _confirming) return;
    _confirming = true;
    try {
      if (_writer == null) {
        final ok = await _confirm(
          context,
          'Descartar alterações?',
          'O relato ainda não foi salvo.',
          'Descartar',
        );
        if (ok && mounted) _finish(null);
        return;
      }
      final choice = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          scrollable: true,
          title: const Text('Sair da memória?'),
          content: const Text(
            'Você pode guardar o rascunho para continuar depois, sem alterar a memória salva.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Continuar editando'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop('discard'),
              child: const Text('Descartar rascunho'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop('keep'),
              child: const Text('Guardar rascunho'),
            ),
          ],
        ),
      );
      if (!mounted || choice == null) return;
      if (choice == 'discard') {
        await _discard();
      } else if (choice == 'keep') {
        setState(() {
          _busy = true;
          _error = null;
        });
        try {
          await _writer!.flush(_snapshot());
          if (mounted) _finish(null);
        } catch (_) {
          if (mounted) {
            setState(() {
              _busy = false;
              _draftIssue = true;
              _error = 'Não foi possível guardar o rascunho. Os campos continuam aqui.';
            });
          }
        }
      }
    } finally {
      _confirming = false;
    }
  }

  Widget _draftGuard() {
    final recovery = _pendingRecovery;
    return PopScope<DiaryEntry>(
      canPop: _allowPop || !_busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Rascunho da memória')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              if (_loadingDraft)
                const LinearProgressIndicator(
                  semanticsLabel: 'Recuperando rascunho',
                ),
              if (_draftLoadFailed) ...[
                const Text(
                  'Não foi possível abrir o rascunho. Nenhum dado foi apagado.',
                ),
                FilledButton(
                  onPressed: _busy
                      ? null
                      : () {
                          setState(() {
                            _loadingDraft = true;
                            _draftLoadFailed = false;
                            _error = null;
                          });
                          unawaited(_restoreDraft());
                        },
                  child: const Text('Tentar novamente'),
                ),
                TextButton(
                  onPressed: _busy ? null : _confirmDiscard,
                  child: const Text('Descartar rascunho'),
                ),
              ],
              if (recovery != null) ...[
                const Text('A memória salva mudou desde o rascunho.'),
                Text(
                  'Confira estes campos antes de substituir a versão salva: ${recovery.conflicts.join(', ')}.',
                ),
                const Text(
                  'As mudanças sem conflito serão mantidas. O rascunho permanece intacto até você escolher.',
                ),
                FilledButton(
                  onPressed: _busy
                      ? null
                      : () {
                          setState(() => _applyRecovery(recovery));
                          _queueDraft();
                        },
                  child: const Text('Revisar rascunho'),
                ),
                TextButton(
                  onPressed: _busy ? null : _confirmDiscard,
                  child: const Text('Descartar rascunho'),
                ),
              ],
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              if (_busy) const LinearProgressIndicator(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    int? max,
    int lines = 1,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: controller,
      enabled: !_busy,
      maxLength: max,
      maxLines: lines,
      keyboardType: lines > 1 ? TextInputType.multiline : TextInputType.text,
      textInputAction: lines > 1
          ? TextInputAction.newline
          : TextInputAction.next,
      textCapitalization: TextCapitalization.sentences,
      decoration: InputDecoration(labelText: label),
      onChanged: (_) => _changed(),
    ),
  );

  Widget _draftStatus() {
    final writer = _writer;
    if (writer == null || !_dirty) return const SizedBox.shrink();
    final failed = _draftIssue || writer.failed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_recoveredDraft) const Text('Rascunho recuperado.'),
        Text(
          failed
              ? 'Não foi possível guardar o rascunho. Seus campos ainda estão aqui.'
              : writer.writing
              ? 'Guardando rascunho…'
              : 'Rascunho guardado no aparelho.',
          style: failed
              ? TextStyle(color: Theme.of(context).colorScheme.error)
              : null,
        ),
        if (failed)
          TextButton(
            onPressed: _busy ? null : _queueDraft,
            child: const Text('Tentar guardar rascunho novamente'),
          ),
        const SizedBox(height: 8),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loadingDraft || _draftLoadFailed || _pendingRecovery != null) {
      return _draftGuard();
    }
    return PopScope<DiaryEntry>(
      canPop: _allowPop || (!_dirty && !_busy),
      onPopInvokedWithResult: (didPop, _) async {
        if (!didPop) await _leave();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            widget.initial == null ? 'Nova memória' : 'Editar memória',
          ),
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              _draftStatus(),
              _field(_title, 'Título', max: 120),
              _field(_date, 'Data (dd/mm/aaaa)', max: 64),
              DropdownButton<MemoryKind>(
                isExpanded: true,
                itemHeight: null,
                value: _kind,
                items: [
                  for (final kind in MemoryKind.values)
                    DropdownMenuItem(value: kind, child: Text(kind.label)),
                ],
                onChanged: _busy
                    ? null
                    : (value) {
                        if (value != null) {
                          setState(() => _kind = value);
                          _changed();
                        }
                      },
              ),
              const SizedBox(height: 12),
              _field(_place, 'Local (opcional)', max: 200),
              _field(
                _story,
                'Relato ou avaliação (opcional)',
                max: 8000,
                lines: 6,
              ),
              Text(
                'Avaliação pessoal',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Wrap(
                spacing: 8,
                children: [
                  for (var i = 1; i <= 5; i++)
                    IconButton(
                      tooltip: 'Avaliar com $i estrela(s)',
                      onPressed: _busy
                          ? null
                          : () {
                              setState(() => _rating = i);
                              _changed();
                            },
                      icon: MiauGlyph(
                        i <= (_rating ?? 0) ? 'star-fill' : 'star',
                      ),
                    ),
                ],
              ),
              Text(
                _rating == null ? 'Sem avaliação' : '$_rating de 5 estrelas',
              ),
              TextButton(
                onPressed: _busy
                    ? null
                    : () {
                        setState(() => _rating = null);
                        _changed();
                      },
                child: const Text('Sem avaliação'),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Memória favorita'),
                value: _favorite,
                onChanged: _busy
                    ? null
                    : (value) {
                        setState(() => _favorite = value == true);
                        _changed();
                      },
              ),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              if (_busy) const LinearProgressIndicator(),
              FilledButton(
                onPressed: _busy ? null : _save,
                child: const Text('Salvar memória'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<bool> _confirm(
  BuildContext context,
  String title,
  String content,
  String action,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Text(content),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

class _DiaryDetail extends StatefulWidget {
  const _DiaryDetail({
    required this.trip,
    required this.entry,
    required this.store,
    required this.bridge,
  });
  final Trip trip;
  final DiaryEntry entry;
  final DiaryStore store;
  final DiaryBridge bridge;
  @override
  State<_DiaryDetail> createState() => _DiaryDetailState();
}

class _DiaryDetailState extends State<_DiaryDetail> {
  late DiaryEntry _entry = widget.entry;
  List<DiaryPhoto>? _photos;
  int? _usage;
  bool _busy = false;
  bool _routeOpen = false;
  bool _allowPop = false;
  String? _error;
  int get _id => _entry.tripId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final photos = await widget.store.listDiaryPhotos(_id, _entry.id);
      final summary = await widget.store.diarySummary(_id);
      if (mounted) {
        setState(() {
          _photos = photos;
          _usage = summary.bytes;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Não foi possível abrir as fotos.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addPhoto() async {
    if (_busy || _routeOpen || _photos == null || _usage == null) return;
    if (_photos!.length >= diaryPhotosPerEntry || _usage! >= diaryTripLimit) {
      setState(
        () => _error =
            'Limite de fotos atingido. Remova uma foto antes de importar.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    var saved = false;
    var picked = false;
    try {
      final photo = await widget.bridge.pick();
      if (!mounted || photo == null) return;
      picked = true;
      if (_usage! + photo.bytes.length + photo.thumbnail.length >
          diaryTripLimit) {
        setState(
          () => _error = 'A foto excede o espaço disponível nesta viagem. O original não foi alterado.',
        );
        return;
      }
      await widget.store.addDiaryPhoto(_id, _entry.id, photo);
      saved = true;
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = picked
              ? 'Não foi possível guardar a foto protegida. Confira o espaço disponível e tente novamente. O original foi preservado.'
              : 'Não foi possível abrir a foto. Use JPEG, PNG ou WebP de até 40 MiB. O original foi preservado.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (saved && mounted) await _load();
  }

  Future<void> _edit() async {
    if (_busy || _routeOpen) return;
    _routeOpen = true;
    try {
      final updated = await Navigator.of(context).push<DiaryEntry>(
        MaterialPageRoute(
          builder: (_) => _DiaryEditor(
            trip: widget.trip,
            store: widget.store,
            initial: _entry,
          ),
        ),
      );
      if (mounted && updated != null) setState(() => _entry = updated);
    } finally {
      _routeOpen = false;
    }
  }

  Future<void> _delete() async {
    if (_busy || _routeOpen) return;
    _routeOpen = true;
    try {
      if (!await _confirm(
            context,
            'Excluir memória?',
            'O relato e todas as suas fotos locais serão removidos. Os arquivos originais não serão alterados.',
            'Excluir',
          ) ||
          !mounted) {
        return;
      }
      setState(() => _busy = true);
      try {
        await widget.store.deleteDiary(_id, _entry.id);
        if (mounted) {
          setState(() => _allowPop = true);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) Navigator.of(context).pop();
          });
        }
      } catch (_) {
        if (mounted) {
          setState(() {
            _busy = false;
            _error = 'Não foi possível excluir a memória.';
          });
        }
      }
    } finally {
      _routeOpen = false;
    }
  }

  Future<void> _removePhoto(DiaryPhoto photo) async {
    if (_busy || _routeOpen) return;
    _routeOpen = true;
    try {
      if (!await _confirm(
            context,
            'Excluir foto?',
            'A cópia do diário será removida. O arquivo original será mantido.',
            'Excluir',
          ) ||
          !mounted) {
        return;
      }
      setState(() => _busy = true);
      try {
        await widget.store.deleteDiaryPhoto(_id, _entry.id, photo.id);
        if (mounted) {
          setState(() {
            _photos!.removeWhere((p) => p.id == photo.id);
            _usage = _usage! - photo.size;
            _error = null;
          });
        }
      } catch (_) {
        if (mounted) {
          setState(() => _error = 'Não foi possível excluir a foto.');
        }
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    } finally {
      _routeOpen = false;
    }
  }

  Future<void> _view(DiaryPhoto photo) async {
    if (_busy || _routeOpen) return;
    _routeOpen = true;
    setState(() => _busy = true);
    try {
      final bytes = await widget.store.readDiaryPhoto(_id, _entry.id, photo.id);
      if (!mounted) return;
      setState(() => _busy = false);
      await Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => _PhotoViewer(bytes: bytes)),
      );
    } catch (_) {
      if (mounted) setState(() => _error = 'Não foi possível abrir a foto.');
    } finally {
      _routeOpen = false;
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _share([DiaryPhoto? photo]) async {
    if (_busy || _routeOpen) return;
    _routeOpen = true;
    try {
      final confirmed = await _confirm(
        context,
        'Compartilhar memória?',
        photo == null
            ? 'O título, relato, data, local e avaliação serão enviados ao aplicativo que você escolher.'
            : 'O relato e a foto selecionada serão enviados ao aplicativo que você escolher. A cópia temporária é privada até você compartilhar.',
        'Abrir compartilhamento',
      );
      if (!confirmed || !mounted) return;
      setState(() => _busy = true);
      final bytes = photo == null
          ? null
          : await widget.store.readDiaryPhoto(_id, _entry.id, photo.id);
      if (!mounted) return;
      await widget.bridge.share(_entry.shareText(), photo: bytes);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Não foi possível abrir o compartilhamento.');
      }
    } finally {
      _routeOpen = false;
      if (mounted) setState(() => _busy = false);
    }
  }

  String _mib(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(2);

  @override
  Widget build(BuildContext context) => PopScope<void>(
    canPop: _allowPop || !_busy,
    child: Scaffold(
      appBar: AppBar(title: const Text('Memória')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              _entry.title,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            Text('${formatDate(_entry.day)} · ${_entry.kind.label}'),
            if (_entry.place.isNotEmpty) Text(_entry.place),
            if (_entry.favorite) const Text('Memória favorita'),
            if (_entry.rating != null) Text('Avaliação: ${_entry.rating}/5'),
            if (_entry.story.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(_entry.story),
              ),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton(
                  onPressed: _busy ? null : _edit,
                  child: const Text('Editar'),
                ),
                TextButton(
                  onPressed: _busy ? null : () => _share(),
                  child: const Text('Compartilhar relato'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text('Fotografias', style: Theme.of(context).textTheme.titleLarge),
            FilledButton(
              onPressed: _busy || _photos == null ? null : _addPhoto,
              child: const Text('Adicionar foto'),
            ),
            if (_usage != null)
              Text(
                '${_photos!.length}/$diaryPhotosPerEntry fotos nesta memória · ${_mib(_usage!)} de ${_mib(diaryTripLimit)} MiB na viagem',
              ),
            const Text(
              'Cópias de até 3.000 px, sem dados de localização. As fotos originais não são modificadas.',
            ),
            if (_busy) const LinearProgressIndicator(),
            if (_error != null) ...[
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              TextButton(
                onPressed: _busy ? null : _load,
                child: const Text('Tentar novamente'),
              ),
            ],
            if (_photos?.isEmpty == true)
              const Text('Nenhuma foto nesta memória.'),
            LayoutBuilder(
              builder: (context, box) {
                final columns = MediaQuery.textScalerOf(context).scale(14) > 20
                    ? 1
                    : box.maxWidth >= 500
                    ? 3
                    : 2;
                final width = (box.maxWidth - (columns - 1) * 8) / columns;
                return Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final photo in _photos ?? <DiaryPhoto>[])
                      SizedBox(
                        key: ValueKey(photo.id),
                        width: width,
                        child: Card(
                          clipBehavior: Clip.antiAlias,
                          child: Column(
                            children: [
                              Semantics(
                                button: true,
                                label: 'Ampliar fotografia',
                                child: InkWell(
                                  onTap: _busy ? null : () => _view(photo),
                                  child: SizedBox(
                                    height: 144,
                                    width: double.infinity,
                                    child: Image.memory(
                                      photo.thumbnail,
                                      fit: BoxFit.contain,
                                      excludeFromSemantics: true,
                                      errorBuilder: (_, _, _) => const Center(
                                        child: Text('Miniatura indisponível'),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              PopupMenuButton<String>(
                                enabled: !_busy,
                                tooltip: 'Opções da fotografia',
                                onSelected: (value) {
                                  if (value == 'share') {
                                    _share(photo);
                                  } else {
                                    _removePhoto(photo);
                                  }
                                },
                                itemBuilder: (_) => const [
                                  PopupMenuItem(
                                    value: 'share',
                                    child: Text('Compartilhar foto'),
                                  ),
                                  PopupMenuItem(
                                    value: 'delete',
                                    child: Text('Excluir foto'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
            TextButton(
              onPressed: _busy ? null : _delete,
              child: const Text('Excluir memória'),
            ),
          ],
        ),
      ),
    ),
  );
}

class _PhotoViewer extends StatelessWidget {
  const _PhotoViewer({required this.bytes});
  final Uint8List bytes;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Fotografia')),
    body: SafeArea(
      child: Center(
        child: InteractiveViewer(
          minScale: 1,
          maxScale: 5,
          child: Image.memory(
            bytes,
            fit: BoxFit.contain,
            semanticLabel: 'Foto da memória',
            errorBuilder: (_, _, _) => const Text('Imagem indisponível'),
          ),
        ),
      ),
    ),
  );
}

class _Retrospective extends StatefulWidget {
  const _Retrospective({
    required this.trip,
    required this.entries,
    required this.summary,
    required this.bridge,
    required this.store,
  });
  final Trip trip;
  final List<DiaryEntry> entries;
  final DiarySummary summary;
  final DiaryBridge bridge;
  final DiaryStore store;
  @override
  State<_Retrospective> createState() => _RetrospectiveState();
}

class _RetrospectiveState extends State<_Retrospective> {
  bool _busy = false;
  bool _cancelled = false;
  int _exported = 0;
  int _exportTotal = 0;
  String? _error;
  String get _rating => widget.summary.average == null
      ? 'Sem avaliações'
      : '${widget.summary.average!.toStringAsFixed(1)} de 5 (${widget.summary.rated} avaliação(ões))';
  String get _text => [
    'Retrospectiva: ${widget.trip.title}',
    '${widget.trip.destination}, ${widget.trip.country}',
    '${widget.summary.memories} memórias',
    '${widget.summary.recordedDays} dias registrados',
    '${widget.summary.photos} fotos',
    '${widget.summary.favorites} favoritas',
    _rating,
  ].join('\n');
  Future<void> _share() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (!await _confirm(
            context,
            'Compartilhar retrospectiva?',
            'Serão compartilhados somente destino e totais do diário, não os relatos nem as fotos.',
            'Compartilhar',
          ) ||
          !mounted) {
        return;
      }
      await widget.bridge.share(_text);
    } catch (_) {
      if (mounted) setState(() => _error = 'Compartilhamento indisponível.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pdf({required bool saveLocal}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _cancelled = false;
      _exported = 0;
      _exportTotal = 0;
    });
    try {
      if (!await _confirm(
            context,
            'Exportar álbum em PDF?',
            'O PDF incluirá todos os relatos e todas as fotografias desta viagem, inclusive as que não estão visíveis no diário. Ele será criado no aparelho. Escolha onde compartilhar ou salvar; o arquivo exportado deixará de ter as proteções do diário.',
            'Gerar PDF',
          ) ||
          !mounted) {
        return;
      }
      setState(
        () => _exportTotal = widget.summary.memories + widget.summary.photos,
      );
      await const DiaryPdfExport().share(
        trip: widget.trip,
        store: widget.store,
        entries: widget.entries,
        summary: widget.summary,
        introduction: _text,
        saveLocal: saveLocal,
        active: () => mounted && !_cancelled,
        progress: (done, total) {
          if (mounted) setState(() => _exported = done);
        },
      );
    } catch (_) {
      if (mounted && !_cancelled) {
        setState(
          () => _error = 'Não foi possível exportar o álbum completo. Confira o destino e tente novamente. O diário foi preservado.',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _exportTotal = 0;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final summary = widget.summary;
    final favorites = filterDiary(widget.entries, '', favorites: true);
    return PopScope<void>(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Retrospectiva')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                widget.trip.title,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              Text('${widget.trip.destination}, ${widget.trip.country}'),
              if (widget.trip.start != null)
                Text(
                  '${formatDate(widget.trip.start)} – ${formatDate(widget.trip.end)}',
                ),
              const SizedBox(height: 12),
              const Text('Sua viagem em registros reais'),
              for (final item in [
                ('Memórias', summary.memories.toString()),
                ('Dias com registros', summary.recordedDays.toString()),
                ('Fotografias', summary.photos.toString()),
                ('Favoritas', summary.favorites.toString()),
                ('Avaliação média', _rating),
              ])
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(item.$1),
                        Text(
                          item.$2,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ],
                    ),
                  ),
                ),
              if (_error != null) Text(_error!),
              FilledButton(
                onPressed: _busy ? null : () => _pdf(saveLocal: true),
                child: const Text('Salvar álbum e retrospectiva em PDF'),
              ),
              OutlinedButton(
                onPressed: _busy ? null : () => _pdf(saveLocal: false),
                child: const Text('Compartilhar PDF'),
              ),
              OutlinedButton(
                onPressed: _busy ? null : _share,
                child: const Text('Compartilhar resumo'),
              ),
              if (_busy && _exportTotal > 0) ...[
                LinearProgressIndicator(value: _exported / _exportTotal),
                Text('Preparando álbum: $_exported de $_exportTotal'),
                if (_exported < _exportTotal)
                  TextButton(
                    onPressed: _cancelled
                        ? null
                        : () => setState(() => _cancelled = true),
                    child: const Text('Cancelar exportação'),
                  )
                else
                  const Text('Finalizando o PDF…'),
              ],
              const SizedBox(height: 12),
              Text(
                'Memórias favoritas',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              if (favorites.isEmpty) const Text('Nenhuma favorita registrada.'),
              for (final item in favorites.take(12))
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.title,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text(formatDate(item.day)),
                        if (item.story.isNotEmpty)
                          Text(
                            item.story,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                  ),
                ),
              if (favorites.length > 12)
                Text('Mais ${favorites.length - 12} favoritas no diário.'),
            ],
          ),
        ),
      ),
    );
  }
}
