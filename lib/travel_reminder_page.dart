import 'package:material_ui/material_ui.dart';

import 'itinerary.dart';
import 'linked_reminders.dart';
import 'travel_bridge.dart';
import 'travel_mode.dart';
import 'trips.dart';

class TravelReminderEditor extends StatefulWidget {
  const TravelReminderEditor({
    super.key,
    required this.tripId,
    required this.bridge,
    required this.defaultZone,
    this.activity,
    this.presetDay,
    this.presetCategory,
    this.defaultLead = 60,
    this.linkedStore,
    this.source,
  });
  final int tripId;
  final TravelBridge bridge;
  final String? defaultZone;
  final ActivityMoment? activity;
  final String? presetDay;
  final ReminderCategory? presetCategory;
  final int defaultLead;
  final LinkedReminderStore? linkedStore;
  final LinkedReminderSource? source;

  @override
  State<TravelReminderEditor> createState() => _TravelReminderEditorState();
}

class _TravelReminderEditorState extends State<TravelReminderEditor> {
  bool get _linked => widget.source != null && widget.linkedStore != null;
  bool get _sourceHasClock =>
      _linked && widget.source!.category == ReminderCategory.itinerary;
  late ReminderCategory _category =
      widget.source?.category ??
      widget.presetCategory ??
      (widget.activity == null
          ? ReminderCategory.general
          : ReminderCategory.itinerary);
  late final _day = TextEditingController(
    text: _displayDay(
      widget.source?.day ?? widget.activity?.activity.day ?? widget.presetDay,
    ),
  );
  String _displayDay(String? day) => day == null ? '' : formatDate(day);
  late final _time = TextEditingController(
    text: _sourceHasClock
        ? formatClock(widget.source!.minute)
        : widget.activity == null
        ? '09:00'
        : formatClock(widget.activity!.activity.minute),
  );
  late final _zone = TextEditingController(
    text:
        widget.source?.zone ??
        (widget.activity?.activity.zone.trim().isNotEmpty == true
            ? widget.activity!.activity.zone
            : widget.defaultZone ?? ''),
  );
  late int _lead = widget.defaultLead;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _day.dispose();
    _time.dispose();
    _zone.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final day = _linked ? widget.source!.day : fromBrazilianDate(_day.text);
    final minute = _sourceHasClock
        ? widget.source!.minute
        : parseClock(_time.text);
    final zone = _sourceHasClock ? widget.source!.zone : _zone.text.trim();
    if (day == null || minute == null || zone == null || zone.isEmpty) {
      setState(() => _error = 'Confira data, horário e fuso.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final instant = await widget.bridge.resolve(day, minute, zone);
      if (instant == null) throw StateError('Horário inválido');
      final at = instant.subtract(Duration(minutes: _lead));
      if (!at.isAfter(DateTime.now().toUtc())) {
        throw StateError('Horário já passou');
      }
      if (!await widget.bridge.permission(request: true)) {
        if (mounted) {
          setState(
            () => _error = 'Permissão não concedida. Ative notificações nos Ajustes do Android para agendar.',
          );
        }
        return;
      }
      if (!mounted) return;
      if (_linked) {
        final scheduled =
            await LinkedReminderCoordinator(
              widget.linkedStore!,
              widget.bridge,
            ).create(
              widget.source!,
              leadMinutes: _lead,
              localMinute: _sourceHasClock ? null : minute,
              zone: _sourceHasClock ? null : zone,
            );
        if (mounted && !scheduled) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Vínculo salvo. A atualização das notificações está pendente. Confira permissões e o limite de 200 lembretes.',
              ),
            ),
          );
        }
      } else {
        await widget.bridge.schedule(
          TripReminder(
            manualReminderKey(widget.tripId, _category, at),
            widget.tripId,
            _category,
            at,
          ),
        );
      }
      if (mounted) {
        setState(() => _busy = false);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) Navigator.of(context).pop(true);
        });
      }
    } on LinkedReminderLimit {
      if (mounted) {
        setState(
          () => _error = 'Limite de 200 lembretes vinculados atingido. Cancele um vínculo para adicionar outro.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _linked
              ? 'Não foi possível criar o vínculo. Confira o horário e o fuso ou reabra o compromisso.'
              : 'Não foi possível agendar. Confira fuso, data futura e categoria habilitada.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope<bool>(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(title: const Text('Agendar lembrete')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              _linked
                  ? 'O lembrete acompanha as alterações deste compromisso. Se for excluído ou cancelado, será cancelado. Notificações não contêm nomes nem códigos.'
                  : 'Este lembrete é independente do roteiro e das reservas. Notificações não contêm nomes nem códigos.',
            ),
            if (_linked) ...[
              const SizedBox(height: 12),
              Text('Categoria: ${_category.label}'),
              Text('Data do compromisso: ${formatDate(widget.source!.day)}'),
            ] else ...[
              DropdownButton<ReminderCategory>(
                isExpanded: true,
                itemHeight: null,
                value: _category,
                items: [
                  for (final c in ReminderCategory.values)
                    DropdownMenuItem(value: c, child: Text(c.label)),
                ],
                onChanged: _busy
                    ? null
                    : (v) {
                        if (v != null) setState(() => _category = v);
                      },
              ),
              TextField(
                controller: _day,
                enabled: !_busy,
                decoration: const InputDecoration(
                  labelText: 'Data do compromisso',
                  hintText: 'dd/mm/aaaa',
                ),
              ),
            ],
            const SizedBox(height: 12),
            if (_sourceHasClock) ...[
              Text('Horário local: ${formatClock(widget.source!.minute)}'),
              Text('Fuso: ${widget.source!.zone ?? 'não definido'}'),
            ] else ...[
              if (_linked)
                const Text(
                  'O documento tem uma data, não um horário. Escolha o horário local e o fuso para o lembrete; serão mantidos se a data mudar.',
                ),
              TextField(
                controller: _time,
                enabled: !_busy,
                decoration: const InputDecoration(
                  labelText: 'Horário local',
                  hintText: 'hh:mm',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _zone,
                enabled: !_busy,
                decoration: const InputDecoration(
                  labelText: 'Fuso IANA ou UTC±hh:mm',
                ),
              ),
              TextButton(
                onPressed: _busy
                    ? null
                    : () async {
                        try {
                          final zone = await widget.bridge.deviceZone();
                          if (mounted) _zone.text = zone;
                        } catch (_) {}
                      },
                child: const Text('Usar fuso do aparelho'),
              ),
            ],
            const SizedBox(height: 12),
            const Text('Antecedência'),
            DropdownButton<int>(
              isExpanded: true,
              itemHeight: null,
              value: _lead,
              items: const [
                DropdownMenuItem(value: 0, child: Text('No horário')),
                DropdownMenuItem(value: 30, child: Text('30 minutos antes')),
                DropdownMenuItem(value: 60, child: Text('1 hora antes')),
                DropdownMenuItem(value: 180, child: Text('3 horas antes')),
                DropdownMenuItem(value: 1440, child: Text('1 dia antes')),
                DropdownMenuItem(value: 10080, child: Text('7 dias antes')),
                DropdownMenuItem(value: 43200, child: Text('30 dias antes')),
              ],
              onChanged: _busy
                  ? null
                  : (v) {
                      if (v != null) setState(() => _lead = v);
                    },
            ),
            if (_error != null) Text(_error!),
            if (_busy) const LinearProgressIndicator(),
            FilledButton(
              onPressed: _busy ? null : _save,
              child: const Text('Agendar e permitir notificações'),
            ),
          ],
        ),
      ),
    ),
  );
}
