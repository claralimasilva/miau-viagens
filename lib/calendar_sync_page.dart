import 'package:material_ui/material_ui.dart';

import 'calendar_sync.dart';
import 'itinerary.dart';
import 'trips.dart';

class CalendarSyncPage extends StatefulWidget {
  const CalendarSyncPage({
    super.key,
    required this.trips,
    required this.store,
    required this.tripStore,
    this.sync,
  });
  final List<Trip> trips;
  final ItineraryStore store;
  final TripStore tripStore;
  final CalendarSync? sync;
  @override
  State<CalendarSyncPage> createState() => _CalendarSyncPageState();
}

class _CalendarSyncPageState extends State<CalendarSyncPage> {
  late final sync = widget.sync ?? CalendarSync.instance;
  List<CalendarChoice> _calendars = const [];
  List<ItineraryActivity> _activities = const [];
  Trip? _trip;
  String? _calendar, _message;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    sync.addListener(_changed);
    sync.load();
  }

  @override
  void dispose() {
    sync.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _action(Future<void> Function() action) async {
    if (_busy || sync.busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } catch (_) {
      if (mounted) {
        setState(
          () => _message = 'Não foi possível concluir. Confira a permissão e os dados da agenda.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _connect() => _action(() async {
    if (!await sync.provider.allowed(request: true)) {
      if (mounted) {
        setState(
          () => _message = 'Permissão não concedida. Você pode continuar usando o editor manual.',
        );
      }
      return;
    }
    final choices = await sync.provider.calendars();
    if (mounted) {
      setState(() {
        _calendars = choices;
        _calendar = choices.any((c) => c.key == _calendar) ? _calendar : null;
        if (choices.isEmpty) _message = 'Nenhuma agenda Google gravável e sincronizada. Confira as contas do Android.';
      });
    }
  });

  Future<void> _chooseTrip(int? id) => _action(() async {
    final trip = widget.trips.where((t) => t.id == id).firstOrNull;
    if (trip == null || trip.id == null) return;
    final list = await widget.store.listActivities(trip.id!);
    if (mounted) {
      setState(() {
        _trip = trip;
        _activities = list;
      });
    }
  });
  Future<void> _refresh() => _action(() async {
    await sync.synchronize(widget.tripStore, widget.store);
    final trip = _trip;
    if (trip?.id != null) {
      final list = await widget.store.listActivities(trip!.id!);
      if (mounted) setState(() => _activities = list);
    }
  });
  Future<bool> _confirm(String title, String text, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(title),
          content: Text(text),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _export(ItineraryActivity activity) => _action(() async {
    final calendar = _calendar;
    if (calendar == null) return;
    final choice = _calendars.firstWhere((c) => c.key == calendar);
    if (!await _confirm(
          'Vincular atividade?',
          'Será criado um novo evento em ${choice.label} com título, local e horário da atividade. Confira se ainda não existe nessa agenda. Alterações nesses campos irão nos dois sentidos; observações e lembretes não serão enviados.',
          'Criar e vincular',
        ) ||
        !mounted) {
      return;
    }
    await sync.export(activity, calendar);
  });

  Future<void> _import() => _action(() async {
    final trip = _trip, calendar = _calendar;
    if (trip?.id == null || calendar == null) return;
    final start = parseCivilDate(trip!.start ?? '');
    final end = parseCivilDate(trip.end ?? '');
    if (start == null || end == null || end.difference(start).inDays > 364) {
      if (mounted) {
        setState(
          () => _message = 'Defina datas de viagem com até 365 dias para selecionar eventos.',
        );
      }
      return;
    }
    final options = await sync.provider.events(
      calendar,
      start.subtract(const Duration(days: 1)).millisecondsSinceEpoch,
      end.add(const Duration(days: 2)).millisecondsSinceEpoch,
    );
    if (!mounted) return;
    final eligible = options
        .where(
          (e) =>
              e.value != null &&
              isWithinTrip(trip, e.value!.day) &&
              !sync.links.any((l) => l.calendar == calendar && l.event == e.id),
        )
        .toList();
    final selected = await showDialog<CalendarRemote>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Escolher evento existente'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Até 100 eventos simples no período. Só o evento escolhido será importado.',
            ),
            if (eligible.isEmpty)
              const Text('Nenhum evento compatível encontrado.'),
            for (final event in eligible)
              ListTile(
                title: Text(event.value!.title),
                subtitle: Text(
                  '${formatDate(event.value!.day)} · ${formatClock(event.value!.allDay ? null : event.value!.minute)}',
                ),
                onTap: () => Navigator.pop(context, event),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
        ],
      ),
    );
    if (selected == null || !mounted) return;
    if (!await _confirm(
          'Importar e vincular?',
          'Uma atividade será criada no roteiro com o título, local e horário escolhidos. Confira se ainda não existe no roteiro. As alterações futuras serão sincronizadas.',
          'Importar',
        ) ||
        !mounted) {
      return;
    }
    await sync.importEvent(trip, calendar, selected, widget.store);
    final list = await widget.store.listActivities(trip.id!);
    if (mounted) setState(() => _activities = list);
  });

  String _status(CalendarLink link) => switch (link.status) {
    'linked' => 'Vinculado',
    'missing' => 'Evento removido ou não encontrado; atividade preservada.',
    'localMissing' => 'Atividade removida; evento preservado.',
    'conflict' => 'As duas cópias mudaram. Escolha qual manter.',
    'unsupported' => 'Evento incompatível (recorrência, data ou duração).',
    'outOfTrip' => 'Evento fora da viagem; atividade preservada.',
    _ => 'Operação interrompida. Confira as duas agendas antes de desvincular.',
  };

  Future<void> _disconnect(CalendarLink link) => _action(() async {
    if (await _confirm(
          'Desvincular?',
          'A sincronização será desligada apenas para este vínculo. Nenhuma atividade ou evento será apagado. Se vincular novamente criando uma cópia, confira a existente.',
          'Desvincular',
        ) &&
        mounted) {
      await sync.disconnect(link);
    }
  });

  Future<void> _resolve(CalendarLink link, bool calendar) => _action(() async {
    if (!await _confirm(
          'Resolver conflito?',
          calendar
              ? 'Os campos sincronizados da atividade serão substituídos pela versão atual da agenda.'
              : 'Os campos sincronizados do evento serão substituídos pela versão atual do roteiro.',
          calendar ? 'Usar agenda' : 'Usar roteiro',
        ) ||
        !mounted) {
      return;
    }
    await sync.synchronize(
      widget.tripStore,
      widget.store,
      selected: link,
      preferCalendar: calendar,
    );
    final trip = _trip;
    if (trip?.id != null) {
      final list = await widget.store.listActivities(trip!.id!);
      if (mounted) setState(() => _activities = list);
    }
  });

  @override
  Widget build(BuildContext context) {
    final disabled = _busy || sync.busy;
    return Scaffold(
      appBar: AppBar(title: const Text('Google Agenda')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'Vincule atividades específicas à agenda Google do Android. As alterações vão nos dois sentidos enquanto o Miau está aberto ou ao retornar ao app.',
            ),
            if (disabled) const LinearProgressIndicator(),
            if (_message != null || sync.error != null)
              Semantics(liveRegion: true, child: Text(_message ?? sync.error!)),
            FilledButton.tonal(
              onPressed: disabled ? null : _connect,
              child: Text(
                _calendars.isEmpty
                    ? 'Permitir e escolher agenda'
                    : 'Atualizar agendas disponíveis',
              ),
            ),
            if (_calendars.isNotEmpty)
              DropdownButton<String>(
                isExpanded: true,
                itemHeight: null,
                value: _calendar,
                hint: const Text('Escolher agenda Google'),
                items: [
                  for (final c in _calendars)
                    DropdownMenuItem(value: c.key, child: Text(c.label)),
                ],
                onChanged: disabled
                    ? null
                    : (value) => setState(() => _calendar = value),
              ),
            DropdownButton<int>(
              isExpanded: true,
              itemHeight: null,
              value: _trip?.id,
              hint: const Text('Escolher viagem'),
              items: [
                for (final t in widget.trips.where((t) => t.id != null))
                  DropdownMenuItem(value: t.id, child: Text(t.title)),
              ],
              onChanged: disabled ? null : _chooseTrip,
            ),
            if (_calendar != null && _trip != null)
              OutlinedButton(
                onPressed: disabled ? null : _import,
                child: const Text('Selecionar evento da agenda'),
              ),
            if (_trip != null) ...[
              Text(
                'Atividades do roteiro',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              if (_activities.isEmpty)
                const Text('Nenhuma atividade cadastrada.'),
              for (final a in _activities)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(a.title),
                        Text('${formatDate(a.day)} · ${formatClock(a.minute)}'),
                        if (sync.links.any(
                          (l) => l.trip == a.tripId && l.activity == a.id,
                        ))
                          const Text('Já possui vínculo; confira abaixo.')
                        else
                          OutlinedButton(
                            onPressed: disabled || _calendar == null
                                ? null
                                : () => _export(a),
                            child: const Text('Criar evento vinculado'),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
            const Divider(),
            const Text(
              'A atualização com o Google depende do Android. Observações, lembretes, recorrências e eventos de vários dias não são sincronizados. Exclusões preservam a outra cópia.',
            ),
            const SizedBox(height: 8),
            Text(
              'Vínculos neste aparelho',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            OutlinedButton(
              onPressed: disabled || sync.links.isEmpty ? null : _refresh,
              child: const Text('Sincronizar agora'),
            ),
            if (sync.links.isEmpty) const Text('Nenhuma atividade vinculada.'),
            for (final link in sync.links)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        widget.trips
                                .where((t) => t.id == link.trip)
                                .firstOrNull
                                ?.title ??
                            'Viagem removida',
                      ),
                      Text(
                        _activities
                                .where(
                                  (a) =>
                                      a.tripId == link.trip &&
                                      a.id == link.activity,
                                )
                                .firstOrNull
                                ?.title ??
                            'Atividade ${link.activity ?? "não confirmada"}',
                      ),
                      Text(_status(link)),
                      if (link.status == 'conflict')
                        Wrap(
                          spacing: 8,
                          children: [
                            TextButton(
                              onPressed: disabled
                                  ? null
                                  : () => _resolve(link, true),
                              child: const Text('Usar agenda'),
                            ),
                            TextButton(
                              onPressed: disabled
                                  ? null
                                  : () => _resolve(link, false),
                              child: const Text('Usar roteiro'),
                            ),
                          ],
                        ),
                      TextButton(
                        onPressed: disabled ? null : () => _disconnect(link),
                        child: const Text('Desvincular'),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
