import 'dart:typed_data';
import 'dart:async';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import 'packing.dart';
import 'trips.dart';
import 'cover_cloud_ui.dart';

typedef CoverPicker = Future<Uint8List?> Function();

Future<Uint8List?> pickLocalCover() {
  const channel = MethodChannel('br.com.miau.viagens/covers');
  return channel.invokeMethod<Uint8List>('pickCover');
}

class TripCover extends StatelessWidget {
  const TripCover({
    super.key,
    required this.style,
    this.image,
    this.height = 112,
  });

  final CoverStyle style;
  final Uint8List? image;
  final double height;

  @override
  Widget build(BuildContext context) {
    final bytes = image;
    Widget fallback() => ColoredBox(
      color: Color(style.color),
      child: Center(
        child: SvgPicture.asset(
          'assets/nana_viajante.svg',
          width: height * .78,
          height: height * .78,
          excludeFromSemantics: true,
        ),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: bytes == null
            ? fallback()
            : Image.memory(
                bytes,
                fit: BoxFit.cover,
                cacheWidth: 600,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => fallback(),
              ),
      ),
    );
  }
}

class TripSummary extends StatelessWidget {
  const TripSummary({
    super.key,
    required this.trip,
    required this.today,
    required this.onOpen,
    this.onItinerary,
    this.onFinance,
    this.onReservations,
    this.onPacking,
    this.onPlaces,
    this.onTravel,
    this.onDiary,
    this.onShareTrip,
    this.packingProgress,
    this.highlight = false,
  });

  final Trip trip;
  final DateTime today;
  final VoidCallback onOpen;
  final VoidCallback? onItinerary;
  final VoidCallback? onFinance;
  final VoidCallback? onReservations;
  final VoidCallback? onPacking;
  final VoidCallback? onPlaces;
  final VoidCallback? onTravel;
  final VoidCallback? onDiary;
  final VoidCallback? onShareTrip;
  final PackingProgress? packingProgress;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TripCover(style: trip.coverStyle, image: trip.cover),
            if (trip.coverUnavailable)
              const Text('Capa indisponível. Os dados da viagem estão preservados.'),
            const SizedBox(height: 12),
            Text(trip.title, style: theme.textTheme.titleLarge),
            const SizedBox(height: 4),
            Text('${trip.destination}, ${trip.country}'),
            const SizedBox(height: 8),
            Text('${trip.kind.label} · ${trip.status.label}'),
            if (trip.start != null) ...[
              Text('${formatDate(trip.start)} a ${formatDate(trip.end)}'),
              if (trip.status.active)
                Text(
                  countdown(trip, today),
                  style: theme.textTheme.titleMedium,
                ),
            ] else
              const Text('Datas a definir'),
            Text(
              trip.companions.isEmpty
                  ? 'Viagem solo'
                  : '${trip.companions.length} acompanhante(s)',
            ),
            if (highlight) ...[
              const SizedBox(height: 8),
              if (packingProgress != null && packingProgress!.total > 0) ...[
                Text(
                  'Bagagem: ${packingProgress!.packed} de ${packingProgress!.total} unidades guardadas',
                ),
                LinearProgressIndicator(value: packingProgress!.fraction),
              ] else
                const Text(
                  'Progresso da bagagem disponível após cadastrar itens.',
                ),
            ],
            const SizedBox(height: 12),
            if (onItinerary != null) ...[
              FilledButton(
                key: ValueKey('trip-itinerary-${trip.id}'),
                onPressed: onItinerary,
                child: const Text('Roteiro e calendário'),
              ),
              const SizedBox(height: 8),
            ],
            if (onFinance != null) ...[
              OutlinedButton(
                key: ValueKey('trip-finance-${trip.id}'),
                onPressed: onFinance,
                child: const Text('Orçamento e despesas'),
              ),
              const SizedBox(height: 8),
            ],
            if (onReservations != null) ...[
              OutlinedButton(
                key: ValueKey('trip-reservations-${trip.id}'),
                onPressed: onReservations,
                child: const Text('Reservas e documentos'),
              ),
              const SizedBox(height: 8),
            ],
            if (onPacking != null) ...[
              OutlinedButton(
                key: ValueKey('trip-packing-${trip.id}'),
                onPressed: onPacking,
                child: const Text('Bagagem e checklist'),
              ),
              const SizedBox(height: 8),
            ],
            if (onShareTrip != null) ...[
              OutlinedButton(
                onPressed: onShareTrip,
                child: const Text('Compartilhar viagem'),
              ),
              const SizedBox(height: 8),
            ],
            if (onDiary != null) ...[
              OutlinedButton(
                key: ValueKey('trip-diary-${trip.id}'),
                onPressed: onDiary,
                child: const Text('Diário e memórias'),
              ),
              const SizedBox(height: 8),
            ],
            if (onTravel != null) ...[
              FilledButton(
                key: ValueKey('trip-travel-${trip.id}'),
                onPressed: onTravel,
                child: const Text('Modo viagem'),
              ),
              const SizedBox(height: 8),
            ],
            if (onPlaces != null) ...[
              OutlinedButton(
                key: ValueKey('trip-places-${trip.id}'),
                onPressed: onPlaces,
                child: const Text('Lugares e mapas'),
              ),
              const SizedBox(height: 8),
            ],
            OutlinedButton(
              key: ValueKey('trip-open-${trip.id}'),
              onPressed: onOpen,
              child: const Text('Ver / editar viagem'),
            ),
          ],
        ),
      ),
    );
  }
}

class TripsPage extends StatefulWidget {
  const TripsPage({
    super.key,
    required this.trips,
    required this.today,
    required this.onAdd,
    required this.onOpen,
    this.onItinerary,
    this.onFinance,
    this.onReservations,
    this.onPacking,
    this.onPlaces,
    this.onTravel,
    this.onDiary,
    this.onShareTrip,
    this.onCollaboration,
  });

  final List<Trip> trips;
  final DateTime today;
  final VoidCallback onAdd;
  final ValueChanged<Trip> onOpen;
  final ValueChanged<Trip>? onItinerary;
  final ValueChanged<Trip>? onFinance;
  final ValueChanged<Trip>? onReservations;
  final ValueChanged<Trip>? onPacking;
  final ValueChanged<Trip>? onPlaces;
  final ValueChanged<Trip>? onTravel;
  final ValueChanged<Trip>? onDiary;
  final ValueChanged<Trip>? onShareTrip;
  final VoidCallback? onCollaboration;

  @override
  State<TripsPage> createState() => _TripsPageState();
}

class _TripsPageState extends State<TripsPage> {
  TripStatus? _filter;
  final _searchController = TextEditingController();
  String _search = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = normalizedSearch(_search);
    final visible = widget.trips.where((trip) {
      return (_filter == null || trip.status == _filter) &&
          normalizedSearch('${trip.title} ${trip.destination} ${trip.country}')
              .contains(query);
    }).toList();
    return ListView.builder(
      key: const PageStorageKey('trips-list'),
      primary: false,
      padding: const EdgeInsets.all(20),
      itemCount: visible.length + 1,
      findChildIndexCallback: (key) {
        if (key == const ValueKey('trip-list-header')) return 0;
        final index = visible.indexWhere((trip) => ValueKey(trip.id) == key);
        return index < 0 ? null : index + 1;
      },
      itemBuilder: (context, index) {
        if (index == 0) {
          return Column(
            key: const ValueKey('trip-list-header'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
                FilledButton(
                  key: const ValueKey('new-trip'),
                  onPressed: widget.onAdd,
                  child: const Text('Nova viagem'),
                ),
                if (widget.onCollaboration != null)
                  OutlinedButton(
                    onPressed: widget.onCollaboration,
                    child: const Text('Viagens compartilhadas'),
                  ),
                const SizedBox(height: 12),
                if (widget.trips.isEmpty)
                  const Text(
                    'Nenhuma viagem cadastrada. Adicione seu primeiro destino.',
                  )
                else ...[
                  TextField(
                    controller: _searchController,
                    onChanged: (value) => setState(() => _search = value),
                    decoration: const InputDecoration(labelText: 'Buscar viagem'),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ChoiceChip(
                        label: const Text('Todas'),
                        selected: _filter == null,
                        onSelected: (_) => setState(() => _filter = null),
                      ),
                      for (final status in TripStatus.values)
                        ChoiceChip(
                          label: Text(status.label),
                          selected: _filter == status,
                          onSelected: (selected) =>
                              setState(() => _filter = selected ? status : null),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (visible.isEmpty) const Text('Nenhuma viagem neste filtro.')
                ],
            ],
          );
        }
        final trip = visible[index - 1];
        return Padding(
          key: ValueKey(trip.id),
          padding: const EdgeInsets.only(bottom: 12),
          child: TripSummary(
              trip: trip,
              today: widget.today,
              onOpen: () => widget.onOpen(trip),
              onItinerary: widget.onItinerary == null
                  ? null
                  : () => widget.onItinerary!(trip),
              onFinance: widget.onFinance == null
                  ? null
                  : () => widget.onFinance!(trip),
              onReservations: widget.onReservations == null
                  ? null
                  : () => widget.onReservations!(trip),
              onPacking: widget.onPacking == null
                  ? null
                  : () => widget.onPacking!(trip),
              onPlaces: widget.onPlaces == null
                  ? null
                  : () => widget.onPlaces!(trip),
              onTravel: widget.onTravel == null
                  ? null
                  : () => widget.onTravel!(trip),
              onDiary: widget.onDiary == null
                  ? null
                  : () => widget.onDiary!(trip),
              onShareTrip: widget.onShareTrip == null
                  ? null
                  : () => widget.onShareTrip!(trip),

          ),
        );
      },
    );
  }
}

class TripChange {
  const TripChange.saved(this.trip) : deletedId = null;
  const TripChange.deleted(this.deletedId) : trip = null;

  final Trip? trip;
  final int? deletedId;
}

class TripEditor extends StatefulWidget {
  const TripEditor({
    super.key,
    required this.store,
    this.trip,
    this.pickCover = pickLocalCover,
  });

  final TripStore store;
  final Trip? trip;
  final CoverPicker pickCover;

  @override
  State<TripEditor> createState() => _TripEditorState();
}

class _TripEditorState extends State<TripEditor> with WidgetsBindingObserver {
  final _form = GlobalKey<FormState>();
  late final _title = TextEditingController(text: widget.trip?.title);
  late final _destination = TextEditingController(
    text: widget.trip?.destination,
  );
  late final _country = TextEditingController(
    text: widget.trip?.country ?? 'Brasil',
  );
  late final _start = TextEditingController(
    text: widget.trip?.start == null ? '' : formatDate(widget.trip!.start),
  );
  late final _end = TextEditingController(
    text: widget.trip?.end == null ? '' : formatDate(widget.trip!.end),
  );
  late final _companions = TextEditingController(
    text: widget.trip?.companions.join('\n'),
  );
  late TripKind _kind = widget.trip?.kind ?? TripKind.national;
  late TripStatus _status = widget.trip?.status ?? TripStatus.wished;
  late CoverStyle _style = widget.trip?.coverStyle ?? CoverStyle.lavender;
  late Uint8List? _cover = widget.trip?.cover;
  late bool _coverUnavailable = widget.trip?.coverUnavailable ?? false;
  bool _busy = false;
  bool _dirty = false;
  bool _allowPop = false;
  bool _confirming = false;
  String? _error;
  bool _restoring = false;
  bool _draftFailed = false;
  Future<void> _draftWrites = Future.value();
  TripDraftStore? get _drafts =>
      widget.store is TripDraftStore ? widget.store as TripDraftStore : null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_drafts != null) {
      _restoring = true;
      _restoreDraft();
    }
  }

  Future<void> _restoreDraft() async {
    try {
      final draft = await _drafts?.loadDraft(widget.trip?.id);
      if (!mounted) return;
      if (draft != null) {
        final m = draft.fields;
        _title.text = m['title'] ?? '';
        _destination.text = m['destination'] ?? '';
        _country.text = m['country'] ?? 'Brasil';
        _start.text = m['start'] ?? '';
        _end.text = m['end'] ?? '';
        _companions.text = m['companions'] ?? '';
        _kind = TripKind.values.byName(m['kind']!);
        _status = TripStatus.values.byName(m['status']!);
        _style = CoverStyle.values.byName(m['style']!);
        _cover = draft.cover;
        _coverUnavailable = m['coverUnavailable'] == 'true' && _cover == null;
        _dirty = true;
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _draftFailed = true;
          _error = 'Rascunho não pôde ser aberto. Nenhum dado foi apagado.';
        });
      }
    } finally {
      if (mounted) setState(() => _restoring = false);
    }
  }

  TripDraft _snapshotDraft() => TripDraft(
    fields: {
      'title': _title.text,
      'destination': _destination.text,
      'country': _country.text,
      'start': _start.text,
      'end': _end.text,
      'companions': _companions.text,
      'kind': _kind.name,
      'status': _status.name,
      'style': _style.name,
      'coverUnavailable': _coverUnavailable.toString(),
    },
    cover: _cover,
  );
  void _queueDraft() {
    if (_drafts == null || _restoring || _draftFailed || !_dirty) return;
    final draft = _snapshotDraft();
    _draftWrites = _draftWrites
        .then((_) => _drafts!.saveDraft(widget.trip?.id, draft))
        .catchError((Object _) {
          if (mounted) {
            setState(
              () => _error = 'Não foi possível guardar o rascunho. Salve a viagem antes de sair.',
            );
          }
        });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _queueDraft();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _title.dispose();
    _destination.dispose();
    _country.dispose();
    _start.dispose();
    _end.dispose();
    _companions.dispose();
    super.dispose();
  }

  void _changed() {
    if (_restoring || _draftFailed) return;
    if (!_dirty) setState(() => _dirty = true);
    _queueDraft();
  }

  Future<void> _leave() async {
    if (_busy || _confirming) return;
    _confirming = true;
    try {
      final leave =
          !_dirty ||
          await _confirm(
            'Descartar alterações?',
            'As alterações ainda não salvas serão descartadas.',
            'Descartar',
          );
      if (leave && mounted) {
        await _draftWrites;
        if (!_draftFailed) await _drafts?.clearDraft(widget.trip?.id);
        if (mounted) _finish(null);
      }
    } finally {
      _confirming = false;
    }
  }

  void _finish(TripChange? change) {
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop(change);
    });
  }

  Future<bool> _confirm(String title, String body, String action) async {
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            scrollable: true,
            title: Text(title),
            content: Text(body),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(action),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _pick() async {
    if (_busy || _restoring || _draftFailed) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // Commit entered fields before launching Android's document selector.
      if (_drafts != null) {
        await _draftWrites;
        await _drafts!.saveDraft(widget.trip?.id, _snapshotDraft());
      }
      final bytes = await widget.pickCover();
      if (!mounted || bytes == null) return;
      if (bytes.isEmpty || bytes.length > maxCoverBytes) {
        throw StateError('Capa inválida');
      }
      setState(() {
        _cover = bytes;
        _coverUnavailable = false;
        _dirty = true;
      });
      _queueDraft();
      await _draftWrites;
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Não foi possível importar a imagem. A capa foi mantida.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    if (_busy || _confirming || _restoring || _draftFailed) return;
    if (!_form.currentState!.validate()) {
      setState(() => _error = 'Revise os campos indicados antes de salvar.');
      return;
    }
    final start = fromBrazilianDate(_start.text);
    final end = fromBrazilianDate(_end.text);
    if ((_start.text.trim().isNotEmpty && start == null) ||
        (_end.text.trim().isNotEmpty && end == null)) {
      setState(() => _error = 'Informe datas válidas (dd/mm/aaaa).');
      return;
    }
    final trip = Trip(
      id: widget.trip?.id,
      title: _title.text.trim(),
      destination: _destination.text.trim(),
      country: _country.text.trim(),
      kind: _kind,
      status: _status,
      start: start,
      end: end,
      companions: normalizeCompanions(_companions.text),
      coverStyle: _style,
      cover: _cover,
      coverUnavailable: _coverUnavailable,
    );
    final error = trip.validate();
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _draftWrites;
      final saved = await widget.store.saveTrip(trip);
      if (mounted) _finish(TripChange.saved(saved));
    } catch (_) {
      if (mounted) {
        setState(() {
          _error =
              'Não foi possível salvar. Seus dados digitados foram mantidos.';
          _busy = false;
        });
      }
    }
  }

  Future<void> _delete() async {
    if (_busy || _confirming || widget.trip?.id == null) return;
    _confirming = true;
    final confirm = await _confirm(
      'Excluir viagem?',
      'A viagem, capa, roteiro, finanças, documentos, bagagem, diário, fotos e carimbos serão removidos. Os lugares salvos e espaços compartilhados independentes serão mantidos.',
      'Excluir',
    );
    _confirming = false;
    if (!confirm || !mounted || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _draftWrites;
      await widget.store.deleteTrip(widget.trip!.id!);
      if (mounted) _finish(TripChange.deleted(widget.trip!.id));
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Não foi possível excluir. A viagem foi mantida.';
          _busy = false;
        });
      }
    }
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    required String keyName,
    int? limit,
    bool date = false,
    bool multiline = false,
  }) {
    return TextFormField(
      key: ValueKey(keyName),
      controller: controller,
      enabled: !_busy,
      maxLength: limit,
      minLines: multiline ? 2 : 1,
      maxLines: multiline ? 5 : 1,
      keyboardType: date ? TextInputType.datetime : TextInputType.text,
      decoration: InputDecoration(
        labelText: label,
        hintText: date ? 'dd/mm/aaaa' : null,
      ),
      validator: (value) {
        final text = (value ?? '').trim();
        if (date) {
          return text.isNotEmpty && fromBrazilianDate(text) == null
              ? 'Use uma data válida (dd/mm/aaaa).'
              : null;
        }
        if (!multiline && text.isEmpty) return 'Preencha este campo.';
        return null;
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.trip != null;
    if (_restoring || _draftFailed) {
      return Scaffold(
        appBar: AppBar(title: Text(editing ? 'Editar viagem' : 'Nova viagem')),
        body: Center(
          child: _restoring
              ? const CircularProgressIndicator()
              : Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_error ?? 'Não foi possível abrir o rascunho.'),
                      OutlinedButton(
                        onPressed: () {
                          setState(() {
                            _restoring = true;
                            _draftFailed = false;
                          });
                          _restoreDraft();
                        },
                        child: const Text('Tentar novamente'),
                      ),
                    ],
                  ),
                ),
        ),
      );
    }
    return PopScope<TripChange>(
      canPop: _allowPop || (!_dirty && !_busy),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_busy) _leave();
      },
      child: Scaffold(
        appBar: AppBar(title: Text(editing ? 'Editar viagem' : 'Nova viagem')),
        body: SafeArea(
          child: Form(
            key: _form,
            onChanged: _changed,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TripCover(style: _style, image: _cover, height: 140),
                  if (_coverUnavailable)
                    const Text(
                      'A foto da capa está indisponível. Você pode editar a viagem sem perder a referência ou escolher outra foto/cor para substituí-la.',
                    ),
                  CloudCoverActions(
                    cover: _cover,
                    disabled: _busy,
                    onSelected: (value) {
                      if (!mounted || _busy) return;
                      setState(() {
                        _cover = value;
                        _coverUnavailable = false;
                        _dirty = true;
                      });
                      _queueDraft();
                    },
                  ),

                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final style in CoverStyle.values)
                        ChoiceChip(
                          label: Text(style.label),
                          selected: _style == style && _cover == null && !_coverUnavailable,
                          onSelected: _busy
                              ? null
                              : (_) {
                                  setState(() {
                                    _style = style;
                                    _cover = null;
                                    _coverUnavailable = false;
                                    _dirty = true;
                                  });
                                  _queueDraft();
                                },
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    onPressed: _busy ? null : _pick,
                    child: const Text('Escolher foto da capa'),
                  ),
                  const SizedBox(height: 16),
                  _field(
                    _title,
                    'Nome da viagem',
                    keyName: 'title',
                    limit: 120,
                  ),
                  const SizedBox(height: 12),
                  _field(
                    _destination,
                    'Destino (cidade ou região)',
                    keyName: 'destination',
                    limit: 160,
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final kind in TripKind.values)
                        ChoiceChip(
                          label: Text(kind.label),
                          selected: _kind == kind,
                          onSelected: _busy
                              ? null
                              : (_) {
                                  setState(() {
                                    _kind = kind;
                                    _dirty = true;
                                  });
                                  _queueDraft();
                                },
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _field(_country, 'País', keyName: 'country', limit: 100),
                  const SizedBox(height: 12),
                  Text(
                    'Status',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final status in TripStatus.values)
                        ChoiceChip(
                          label: Text(status.label),
                          selected: _status == status,
                          onSelected: _busy
                              ? null
                              : (_) {
                                  setState(() {
                                    _status = status;
                                    _dirty = true;
                                  });
                                  _queueDraft();
                                },
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text('Datas opcionais enquanto deseja ou planeja.'),
                  const SizedBox(height: 8),
                  _field(_start, 'Ida', keyName: 'start', date: true),
                  const SizedBox(height: 12),
                  _field(_end, 'Retorno', keyName: 'end', date: true),
                  const SizedBox(height: 12),
                  _field(
                    _companions,
                    'Acompanhantes (um nome por linha)',
                    keyName: 'companions',
                    multiline: true,
                  ),
                  const SizedBox(height: 12),
                  if (_error != null) ...[
                    Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (_busy) const LinearProgressIndicator(),
                  const SizedBox(height: 12),
                  FilledButton(
                    key: const ValueKey('save-trip'),
                    onPressed: _busy ? null : _save,
                    child: const Text('Salvar viagem'),
                  ),
                  const SizedBox(height: 8),
                  if (editing)
                    OutlinedButton(
                      onPressed: _busy ? null : _delete,
                      child: const Text('Excluir viagem'),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
