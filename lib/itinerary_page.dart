import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'miau_glyph.dart';

import 'itinerary.dart';
import 'calendar_sync.dart';
import 'linked_reminders.dart';
import 'travel_bridge.dart';
import 'travel_mode.dart';
import 'places.dart';
import 'places_page.dart';
import 'trips.dart';

class ItineraryPage extends StatefulWidget {
  const ItineraryPage({super.key, required this.trip, required this.store});

  final Trip trip;
  final ItineraryStore store;

  @override
  State<ItineraryPage> createState() => _ItineraryPageState();
}

class _ItineraryPageState extends State<ItineraryPage>
    with WidgetsBindingObserver {
  List<ItineraryActivity>? _activities;
  late String _day = widget.trip.start ?? civilIso(DateTime.now());
  bool _calendar = false;
  bool _busy = false;
  bool _loading = false;
  bool _editorOpen = false;
  Timer? _calendarTimer;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _syncCalendar();
    _calendarTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        unawaited(_syncCalendar());
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _syncCalendar();
  }

  @override
  void dispose() {
    _calendarTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _syncCalendar() async {
    final store = widget.store;
    if (_editorOpen || _busy || store is! TripStore) return;
    setState(() => _busy = true);
    try {
      await CalendarSync.instance.synchronize(store as TripStore, store);
      if (mounted && !_editorOpen) await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await widget.store.listActivities(widget.trip.id!);
      if (mounted) setState(() => _activities = data);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Não foi possível abrir o roteiro.');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<ItineraryActivity> get _selected =>
      (_activities ?? []).where((a) => a.day == _day).toList();

  void _shift(int days) {
    final date = parseCivilDate(_day)!.add(Duration(days: days));
    if (date.year < 1900 || date.year > 2200) return;
    setState(() => _day = civilIso(date));
  }

  Future<void> _edit([ItineraryActivity? activity]) async {
    if (_busy || _editorOpen || _activities == null) return;
    _editorOpen = true;
    try {
      final changed = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => ActivityEditor(
            trip: widget.trip,
            store: widget.store,
            day: _day,
            initial: activity,
          ),
        ),
      );
      if (mounted && changed == true) await _load();
    } finally {
      _editorOpen = false;
      if (mounted) await _syncCalendar();
    }
  }

  Future<void> _map() async {
    final Object store = widget.store;
    if (store is! PlaceStore || _editorOpen || _busy || _activities == null) {
      return;
    }
    _editorOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => ItineraryPinsPage(
            tripId: widget.trip.id!,
            store: store,
            activities: _activities!,
          ),
        ),
      );
    } finally {
      _editorOpen = false;
    }
  }

  Future<void> _reorder(int oldIndex, int newIndex) async {
    if (_busy || _loading) return;
    final items = _selected;
    if (oldIndex < 0 ||
        oldIndex >= items.length ||
        newIndex < 0 ||
        newIndex >= items.length ||
        oldIndex == newIndex) {
      return;
    }
    final day = _day;
    items.insert(newIndex, items.removeAt(oldIndex));
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.store.reorderActivities(
        widget.trip.id!,
        day,
        items.map((a) => a.id!).toList(),
      );
      if (!mounted) return;
      final ordered = [
        for (var i = 0; i < items.length; i++)
          items[i].withIdentity(items[i].id!, i),
      ];
      setState(() {
        _activities =
            [
              for (final a in _activities!)
                if (a.day != day) a,
              ...ordered,
            ]..sort((a, b) {
              final date = a.day.compareTo(b.day);
              return date == 0 ? a.position.compareTo(b.position) : date;
            });
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'A ordem anterior foi mantida. Tente novamente.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _calendarView() {
    final date = parseCivilDate(_day)!;
    final first = DateTime.utc(date.year, date.month);
    final count = DateTime.utc(date.year, date.month + 1, 0).day;
    final counts = <String, int>{};
    for (final a in _activities ?? <ItineraryActivity>[]) {
      counts.update(a.day, (n) => n + 1, ifAbsent: () => 1);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            TextButton(
              onPressed: _busy
                  ? null
                  : () {
                      final prev = DateTime.utc(date.year, date.month - 1);
                      if (prev.year >= 1900) {
                        setState(() => _day = civilIso(prev));
                      }
                    },
              child: const Text('Mês anterior'),
            ),
            Text('${date.month.toString().padLeft(2, '0')}/${date.year}'),
            TextButton(
              onPressed: _busy
                  ? null
                  : () {
                      final next = DateTime.utc(date.year, date.month + 1);
                      if (next.year <= 2200) {
                        setState(() => _day = civilIso(next));
                      }
                    },
              child: const Text('Próximo mês'),
            ),
          ],
        ),
        // An accessible, reflowing month calendar rather than tiny grid cells.
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (var n = 1; n <= count; n++)
              ChoiceChip(
                key: ValueKey('calendar-$n'),
                label: Text(
                  '$n • ${_weekday(first.add(Duration(days: n - 1)))}'
                  '${counts[civilIso(DateTime.utc(date.year, date.month, n))] == null ? '' : ' · ${counts[civilIso(DateTime.utc(date.year, date.month, n))]}'}',
                ),
                selected: date.day == n,
                onSelected: _busy
                    ? null
                    : (_) => setState(() {
                        _day = civilIso(DateTime.utc(date.year, date.month, n));
                      }),
              ),
          ],
        ),
      ],
    );
  }

  String _weekday(DateTime date) =>
      const ['seg', 'ter', 'qua', 'qui', 'sex', 'sáb', 'dom'][date.weekday - 1];

  @override
  Widget build(BuildContext context) {
    final selected = _selected;
    final overlap = conflicts(_activities ?? []);
    final ready = _activities != null && !_busy && !_loading;
    return Scaffold(
      appBar: AppBar(title: const Text('Roteiro')),
      body: SafeArea(
        child: ReorderableListView.builder(
          key: ValueKey('itinerary-$_day'),
          padding: const EdgeInsets.all(16),
          buildDefaultDragHandles: false,
          onReorderItem: _reorder,
          header: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.trip.title,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              Text('${widget.trip.destination}, ${widget.trip.country}'),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('Por dia'),
                    selected: !_calendar,
                    onSelected: (_) => setState(() => _calendar = false),
                  ),
                  ChoiceChip(
                    label: const Text('Calendário'),
                    selected: _calendar,
                    onSelected: (_) => setState(() => _calendar = true),
                  ),
                ],
              ),
              if (_calendar) _calendarView(),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  OutlinedButton(
                    onPressed: _busy ? null : () => _shift(-1),
                    child: const Text('Dia anterior'),
                  ),
                  OutlinedButton(
                    onPressed: _busy ? null : () => _shift(1),
                    child: const Text('Próximo dia'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                formatDate(_day),
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              if (!isWithinTrip(widget.trip, _day))
                const Text('Dia fora do período cadastrado da viagem.'),
              const Text(
                'Horários locais de cada lugar. Arraste para mudar a ordem, sem alterar os horários.',
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: ready ? () => _edit() : null,
                child: const Text('Adicionar atividade'),
              ),
              if (widget.store is PlaceStore)
                OutlinedButton(
                  onPressed: ready ? _map : null,
                  child: const Text('Mapa do roteiro'),
                ),
              if (_loading || _busy) const LinearProgressIndicator(),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                OutlinedButton(
                  onPressed: _busy ? null : _load,
                  child: const Text('Tentar novamente'),
                ),
              ],
              if (_activities != null && selected.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text('Nenhuma atividade neste dia.'),
                ),
              const SizedBox(height: 12),
            ],
          ),
          itemCount: selected.length,
          itemBuilder: (context, index) {
            final item = selected[index];
            return Card(
              key: ValueKey(item.id),
              margin: const EdgeInsets.only(bottom: 12),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      item.title,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text('${item.kind.label} · ${formatClock(item.minute)}'),
                    if (item.duration != null) Text('${item.duration} min'),
                    if (item.place.isNotEmpty) Text(item.place),
                    if (item.zone.isNotEmpty) Text('Fuso/local: ${item.zone}'),
                    if (overlap.contains(item.id))
                      Text(
                        'Conflito de horário',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        TextButton(
                          onPressed: ready ? () => _edit(item) : null,
                          child: const Text('Editar'),
                        ),
                        if (ready) ...[
                          ReorderableDragStartListener(
                            index: index,
                            child: const Tooltip(
                              message: 'Arrastar para reordenar',
                              child: SizedBox(
                                width: 48,
                                height: 48,
                                child: MiauGlyph('dots-six-vertical'),
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: index > 0
                                ? () => _reorder(index, index - 1)
                                : null,
                            child: const Text('Subir'),
                          ),
                          TextButton(
                            onPressed: index < selected.length - 1
                                ? () => _reorder(index, index + 1)
                                : null,
                            child: const Text('Descer'),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class ActivityEditor extends StatefulWidget {
  const ActivityEditor({
    super.key,
    required this.trip,
    required this.store,
    required this.day,
    this.initial,
  });

  final Trip trip;
  final ItineraryStore store;
  final String day;
  final ItineraryActivity? initial;

  @override
  State<ActivityEditor> createState() => _ActivityEditorState();
}

class _ActivityEditorState extends State<ActivityEditor> {
  late final _title = TextEditingController(text: widget.initial?.title);
  late final _day = TextEditingController(
    text: formatDate(widget.initial?.day ?? widget.day),
  );
  late final _time = TextEditingController(
    text: widget.initial?.minute == null
        ? ''
        : formatClock(widget.initial!.minute),
  );
  late final _duration = TextEditingController(
    text: widget.initial?.duration?.toString(),
  );
  late final _place = TextEditingController(text: widget.initial?.place);
  late final _zone = TextEditingController(text: widget.initial?.zone);
  late final _notes = TextEditingController(text: widget.initial?.notes);
  late ActivityKind _kind = widget.initial?.kind ?? ActivityKind.attraction;
  bool _busy = false;
  bool _dirty = false;
  bool _allowPop = false;
  bool _confirming = false;
  String? _error;

  @override
  void dispose() {
    for (final field in [
      _title,
      _day,
      _time,
      _duration,
      _place,
      _zone,
      _notes,
    ]) {
      field.dispose();
    }
    super.dispose();
  }

  void _finish(bool changed) {
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop(changed);
    });
  }

  Future<bool> _confirm(String title, String detail, String action) async {
    if (_confirming) return false;
    _confirming = true;
    try {
      return await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              scrollable: true,
              title: Text(title),
              content: Text(detail),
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
    } finally {
      _confirming = false;
    }
  }

  Future<void> _save() async {
    if (_busy || _confirming) return;
    final day = fromBrazilianDate(_day.text);
    final minute = parseClock(_time.text);
    final duration = int.tryParse(_duration.text.trim());
    if (day == null ||
        (_time.text.trim().isNotEmpty && minute == null) ||
        (_duration.text.trim().isNotEmpty && duration == null)) {
      setState(() => _error = 'Revise a data, o horário e a duração.');
      return;
    }
    final activity = ItineraryActivity(
      id: widget.initial?.id,
      tripId: widget.trip.id!,
      day: day,
      title: _title.text.trim(),
      kind: _kind,
      minute: minute,
      duration: duration,
      place: _place.text.trim(),
      zone: _zone.text.trim(),
      notes: _notes.text.trim(),
    );
    final error = activity.validate();
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    if (!isWithinTrip(widget.trip, day)) {
      final accepted = await _confirm(
        'Dia fora da viagem',
        'A atividade será mantida no roteiro mesmo fora do período cadastrado.',
        'Salvar mesmo assim',
      );
      if (!accepted || !mounted) return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final coordinator = linkedReminderCoordinator(
        widget.store,
        const TravelBridge(),
      );
      final old = widget.initial;
      if (coordinator != null &&
          old?.id != null &&
          (old!.day != activity.day ||
              old.minute != activity.minute ||
              old.zone.trim() != activity.zone.trim())) {
        await coordinator.change(
          activity.tripId,
          (link) =>
              link.category == ReminderCategory.itinerary &&
              link.sourceId == old.id.toString(),
          () => widget.store.saveActivity(activity),
        );
      } else {
        await widget.store.saveActivity(activity);
      }
      if (mounted) _finish(true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Não foi possível salvar. Os campos foram mantidos.';
        });
      }
    }
  }

  Future<void> _delete() async {
    if (_busy || _confirming || widget.initial?.id == null) return;
    final accepted = await _confirm(
      'Excluir atividade?',
      'A atividade será removida deste roteiro.',
      'Excluir',
    );
    if (!accepted || !mounted) return;
    setState(() => _busy = true);
    try {
      final id = widget.initial!.id!;
      final tripId = widget.trip.id!;
      final coordinator = linkedReminderCoordinator(
        widget.store,
        const TravelBridge(),
      );
      if (coordinator != null) {
        await coordinator.change(
          tripId,
          (link) =>
              link.category == ReminderCategory.itinerary &&
              link.sourceId == id.toString(),
          () => widget.store.deleteActivity(tripId, id),
        );
      } else {
        await widget.store.deleteActivity(tripId, id);
      }
      if (mounted) _finish(true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Não foi possível excluir. A atividade foi mantida.';
        });
      }
    }
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    int? limit,
    String? hint,
    bool numeric = false,
    bool multiline = false,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: controller,
      enabled: !_busy,
      onChanged: (_) => setState(() => _dirty = true),
      maxLength: limit,
      maxLines: multiline ? 4 : 1,
      keyboardType: multiline
          ? TextInputType.multiline
          : numeric
          ? TextInputType.number
          : TextInputType.text,
      textInputAction: multiline
          ? TextInputAction.newline
          : TextInputAction.next,
      decoration: InputDecoration(labelText: label, hintText: hint),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return PopScope<bool>(
      canPop: _allowPop || (!_dirty && !_busy),
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _busy) return;
        final accepted = await _confirm(
          'Descartar alterações?',
          'A atividade ainda não foi salva.',
          'Descartar',
        );
        if (accepted && mounted) _finish(false);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            widget.initial == null ? 'Nova atividade' : 'Editar atividade',
          ),
        ),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _field(_title, 'Título', limit: 120),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final kind in ActivityKind.values)
                      ChoiceChip(
                        label: Text(kind.label),
                        selected: _kind == kind,
                        onSelected: _busy
                            ? null
                            : (_) => setState(() {
                                _kind = kind;
                                _dirty = true;
                              }),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                _field(_day, 'Dia', hint: 'dd/mm/aaaa'),
                _field(_time, 'Horário (opcional)', hint: 'hh:mm'),
                _field(_duration, 'Duração estimada em minutos', numeric: true),
                _field(_place, 'Local ou endereço', limit: 200),
                _field(_zone, 'Fuso/local do horário (opcional)', limit: 80),
                _field(_notes, 'Observações', limit: 2000, multiline: true),
                if (_error != null)
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                if (_busy) const LinearProgressIndicator(),
                const SizedBox(height: 12),
                FilledButton(
                  key: const ValueKey('save-activity'),
                  onPressed: _busy ? null : _save,
                  child: const Text('Salvar atividade'),
                ),
                if (widget.initial != null) ...[
                  const SizedBox(height: 8),
                  OutlinedButton(
                    onPressed: _busy ? null : _delete,
                    child: const Text('Excluir atividade'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
