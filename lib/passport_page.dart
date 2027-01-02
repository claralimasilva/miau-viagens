import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart';

import 'itinerary.dart' show civilIso;
import 'automation_page.dart';
import 'passport.dart';
import 'passport_territory_page.dart';
import 'place_bridge.dart';
import 'places.dart';
import 'trips.dart';

class PassportWidgetBridge {
  const PassportWidgetBridge();
  static const _channel = MethodChannel('br.com.miau.viagens/passport-widget');
  Future<bool> enabled() async =>
      await _channel.invokeMethod<bool>('enabled') ?? false;
  Future<void> publish(int count) =>
      _channel.invokeMethod<void>('publish', count);
  Future<void> configure(bool enabled, int count) => _channel
      .invokeMethod<void>('configure', {'enabled': enabled, 'count': count});
  Future<bool> takeTap() async =>
      await _channel.invokeMethod<bool>('tap') ?? false;
  void onTap(void Function()? callback) {
    _channel.setMethodCallHandler(
      callback == null
          ? null
          : (call) async {
              if (call.method == 'tapReady') callback();
            },
    );
  }
}

class PassportPage extends StatefulWidget {
  const PassportPage({
    super.key,
    required this.store,
    required this.trips,
    this.mapBridge = const AndroidPlaceBridge(),
    this.widgetBridge = const PassportWidgetBridge(),
  });
  final PassportStore store;
  final List<Trip> trips;
  final PlaceBridge mapBridge;
  final PassportWidgetBridge widgetBridge;

  @override
  State<PassportPage> createState() => _PassportPageState();
}

class _PassportPageState extends State<PassportPage> {
  List<PassportVisit>? _visits;
  bool _busy = false,
      _routeOpen = false,
      _widgetEnabled = false,
      _widgetAvailable = false;
  String? _error;
  int? _year;
  int _limit = 30;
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
      final visits = await widget.store.listPassportVisits();
      if (mounted) setState(() => _visits = visits);
      try {
        final enabled = await widget.widgetBridge.enabled();
        await widget.widgetBridge.publish(visits.length);
        if (mounted) {
          setState(() {
            _widgetAvailable = true;
            _widgetEnabled = enabled;
          });
        }
      } catch (_) {
        if (mounted) setState(() => _widgetAvailable = false);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Não foi possível carregar os carimbos.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit([PassportVisit? initial]) async {
    if (_busy || _routeOpen) return;
    _routeOpen = true;
    try {
      final changed = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => _VisitEditor(
            store: widget.store,
            trips: widget.trips,
            initial: initial,
          ),
        ),
      );
      if (mounted && changed == true) await _load();
    } finally {
      _routeOpen = false;
    }
  }

  Future<void> _delete(PassportVisit visit) async {
    if (_busy || _routeOpen) return;
    _routeOpen = true;
    try {
      final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true,
          title: const Text('Remover carimbo?'),
          content: const Text(
            'A visita será retirada das estatísticas e conquistas. A viagem e os demais registros serão mantidos.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Remover'),
            ),
          ],
        ),
      );
      if (yes != true || !mounted) return;
      setState(() => _busy = true);
      try {
        await widget.store.deletePassportVisit(visit.id);
      } catch (_) {
        if (mounted) {
          setState(() => _error = 'Não foi possível remover o carimbo.');
        }
        return;
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      if (mounted) await _load();
    } finally {
      _routeOpen = false;
    }
  }

  Future<void> _territoryMap(PassportStats stats) async {
    if (_busy || _routeOpen) return;
    _routeOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => PassportTerritoryPage(stats: stats)),
      );
    } finally {
      _routeOpen = false;
    }
  }

  Future<void> _map(PassportStats stats) async {
    if (_busy || _routeOpen) return;
    if (stats.pins.length > 300) {
      setState(() => _error = 'Selecione um ano com até 300 cidades mapeadas.');
      return;
    }
    _routeOpen = true;
    try {
      await widget.mapBridge.openMap(
        stats.pins,
        dark: Theme.of(context).brightness == Brightness.dark,
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Mapa indisponível. Os carimbos continuam salvos.',
        );
      }
    } finally {
      _routeOpen = false;
    }
  }

  Future<void> _configureWidget(bool value) async {
    if (_busy || _routeOpen) return;
    setState(() => _busy = true);
    try {
      await widget.widgetBridge.configure(value, _visits?.length ?? 0);
      if (mounted) setState(() => _widgetEnabled = value);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Não foi possível configurar o widget.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _metric(String title, int value) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$value', style: Theme.of(context).textTheme.headlineSmall),
          Text(title),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final visits = _visits;
    final stats = PassportStats(visits ?? [], year: _year);
    final all = PassportStats(visits ?? []);
    final currentYear = DateTime.now().year;
    final years = <int>{currentYear};
    for (final trip in widget.trips) {
      if (trip.status == TripStatus.completed && trip.end != null) {
        years.add(parseCivilDate(trip.end!)!.year);
      }
    }
    for (final visit in visits ?? <PassportVisit>[]) {
      years.add(parseCivilDate(visit.day)!.year);
    }
    final sortedYears = years.toList()..sort((a, b) => b.compareTo(a));
    final completed = widget.trips
        .where(
          (t) =>
              t.status == TripStatus.completed &&
              t.end != null &&
              daysUntil(t.end!, DateTime.now()) <= 0 &&
              (_year == null || parseCivilDate(t.end!)?.year == _year),
        )
        .length;
    return Scaffold(
      appBar: AppBar(title: const Text('Meu passaporte')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              'Carimbos de aventura',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const Text(
              'Registre cidades em que você realmente esteve. Nenhum carimbo é criado automaticamente. Revise as sugestões e confirme cada visita.',
            ),
            FilledButton(
              onPressed: _busy || widget.trips.isEmpty || visits == null
                  ? null
                  : () => _edit(),
              child: const Text('Registrar visita'),
            ),
            if (widget.trips.isEmpty)
              const Text('Cadastre uma viagem para começar seu passaporte.'),
            if (_busy) const LinearProgressIndicator(),
            if (_error != null) ...[
              Text(_error!),
              TextButton(
                onPressed: _busy ? null : _load,
                child: const Text('Atualizar'),
              ),
            ],
            if (visits != null) ...[
              const SizedBox(height: 12),
              Text(
                'Histórico de visitas',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              DropdownButton<int?>(
                isExpanded: true,
                itemHeight: null,
                value: _year,
                hint: const Text('Todos os anos'),
                items: [
                  const DropdownMenuItem<int?>(
                    value: null,
                    child: Text('Todos os anos'),
                  ),
                  for (final year in sortedYears)
                    DropdownMenuItem<int?>(value: year, child: Text('$year')),
                ],
                onChanged: _busy
                    ? null
                    : (year) => setState(() {
                        _year = year;
                        _limit = 30;
                      }),
              ),
              FilledButton.tonal(
                onPressed: _busy || stats.visits.isEmpty
                    ? null
                    : () => _territoryMap(stats),
                child: const Text('Mapa offline dos territórios'),
              ),
              OutlinedButton(
                onPressed: _busy || stats.pins.isEmpty
                    ? null
                    : () => _map(stats),
                child: const Text('Mapa detalhado das cidades'),
              ),
              Text(
                '${stats.pins.length} de ${stats.cities} cidades com coordenadas válidas para o mapa.',
              ),
              const SizedBox(height: 16),
              const SizedBox(height: 16),
              Text(
                'Meus carimbos',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              if (stats.visits.isEmpty)
                const Text('Nenhuma visita confirmada neste período.'),
              for (final visit in stats.visits.take(_limit))
                Card(
                  key: ValueKey(visit.id),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          visit.country.toUpperCase(),
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                        Text(
                          visit.city,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        if (visit.region.isNotEmpty) Text(visit.region),
                        Text(formatDate(visit.day)),
                        Wrap(
                          spacing: 8,
                          children: [
                            TextButton(
                              onPressed: _busy ? null : () => _edit(visit),
                              child: const Text('Editar'),
                            ),
                            TextButton(
                              onPressed: _busy ? null : () => _delete(visit),
                              child: const Text('Remover'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              if (stats.visits.length > _limit)
                OutlinedButton(
                  onPressed: () => setState(() => _limit += 30),
                  child: const Text('Mostrar mais'),
                ),
              ExpansionTile(
                key: const PageStorageKey('passport-retrospective'),
                title: const Text('Estatísticas do período'),
                children: [
                  LayoutBuilder(
                    builder: (context, box) {
                      final width =
                          box.maxWidth < 260 ||
                              MediaQuery.textScalerOf(context).scale(14) > 20
                          ? box.maxWidth
                          : (box.maxWidth - 8) / 2;
                      return Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final metric in [
                            ('Países visitados', stats.countries),
                            ('Estados/regiões informados', stats.regions),
                            ('Cidades visitadas', stats.cities),
                            ('Carimbos', stats.visits.length),
                            ('Dias com visitas registradas', stats.days),
                            ('Viagens com carimbos', stats.trips),
                            ('Viagens concluídas', completed),
                          ])
                            SizedBox(
                              width: width,
                              child: _metric(metric.$1, metric.$2),
                            ),
                        ],
                      );
                    },
                  ),
                  const Text(
                    'Viagens concluídas são contadas pelo ano de término; as visitas, pela data de cada carimbo. Nomes e regiões são informados por você.',
                  ),
                ],
              ),
              ExpansionTile(
                key: const PageStorageKey('passport-awards'),
                title: const Text('Conquistas de todas as viagens'),
                children: [
                  for (final award in passportAwards(all))
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              award.earned
                                  ? 'Conquistado · ${award.title}'
                                  : award.title,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            Text(award.description),
                            const SizedBox(height: 6),
                            LinearProgressIndicator(
                              value: (award.progress / award.target)
                                  .clamp(0.0, 1.0)
                                  .toDouble(),
                            ),
                            Text('${award.progress} / ${award.target}'),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              if (_widgetAvailable) ...[
                const Divider(),
                Text(
                  'Widget Android',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Mostrar total de carimbos no widget'),
                  subtitle: const Text(
                    'Somente o total, sem nomes de cidades, viagens ou datas. Adicione o widget na tela inicial do Android.',
                  ),
                  value: _widgetEnabled,
                  onChanged: _busy ? null : _configureWidget,
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _VisitEditor extends StatefulWidget {
  const _VisitEditor({required this.store, required this.trips, this.initial});
  final PassportStore store;
  final List<Trip> trips;
  final PassportVisit? initial;
  @override
  State<_VisitEditor> createState() => _VisitEditorState();
}

class _VisitEditorState extends State<_VisitEditor> {
  late int? _tripId = widget.initial?.tripId;
  late final _country = TextEditingController(text: widget.initial?.country);
  late final _region = TextEditingController(text: widget.initial?.region);
  late final _city = TextEditingController(text: widget.initial?.city);
  late final _date = TextEditingController(
    text: formatDate(widget.initial?.day ?? civilIso(DateTime.now())),
  );
  late final _lat = TextEditingController(
    text: widget.initial?.point?.latitude.toString(),
  );
  late final _lon = TextEditingController(
    text: widget.initial?.point?.longitude.toString(),
  );
  bool _confirmed = false,
      _busy = false,
      _allowPop = false,
      _dirty = false,
      _confirming = false;
  String? _error;
  @override
  void dispose() {
    for (final c in [_country, _region, _city, _date, _lat, _lon]) {
      c.dispose();
    }
    super.dispose();
  }

  void _finish(bool result) {
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.pop(context, result);
    });
  }

  Future<void> _suggestLocation() async {
    if (_busy) return;
    setState(() { _busy = true; _error = null; });
    try {
      final suggestion = await chooseLocationSuggestion(context);
      if (!mounted || suggestion == null) return;
      setState(() {
        if (suggestion.city.isNotEmpty) _city.text = suggestion.city;
        if (suggestion.country.isNotEmpty) _country.text = suggestion.country;
        if (suggestion.region.isNotEmpty) _region.text = suggestion.region;
        _lat.text = suggestion.point.latitude.toString();
        _lon.text = suggestion.point.longitude.toString();
        _date.text = formatDate(civilIso(DateTime.now()));
        _confirmed = false;
        _dirty = true;
        _error = 'Posição aproximada (cerca de ${(suggestion.accuracy / 1000).toStringAsFixed(1)} km). Confira cidade, país, data e viagem antes de confirmar.';
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Não foi possível obter uma posição. Preencha os campos manualmente.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    if (_busy || !_confirmed) return;
    final day = fromBrazilianDate(_date.text);
    final hasPoint = _lat.text.trim().isNotEmpty || _lon.text.trim().isNotEmpty;
    final point = hasPoint ? Coordinates.parse(_lat.text, _lon.text) : null;
    if (_tripId == null || day == null || (hasPoint && point == null)) {
      setState(() => _error = 'Confira viagem, data e coordenadas opcionais.');
      return;
    }
    final visit = PassportVisit(
      id: widget.initial?.id ?? placeId(),
      tripId: _tripId!,
      day: day,
      country: _country.text.trim(),
      region: _region.text.trim(),
      city: _city.text.trim(),
      point: point,
    );
    final error = visit.validate(DateTime.now());
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.store.savePassportVisit(
        visit,
        editing: widget.initial != null,
      );
      if (mounted) _finish(true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Não foi possível salvar. Confira se já existe um carimbo desta cidade na mesma viagem e data.';
        });
      }
    }
  }

  Widget _field(TextEditingController controller, String label, {int? max}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: controller,
          enabled: !_busy,
          maxLength: max,
          decoration: InputDecoration(labelText: label),
          onChanged: (_) => setState(() => _dirty = true),
        ),
      );

  @override
  Widget build(BuildContext context) => PopScope<bool>(
    canPop: _allowPop || (!_dirty && !_busy),
    onPopInvokedWithResult: (didPop, _) async {
      if (didPop || _busy || _confirming) return;
      _confirming = true;
      final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Descartar visita não salva?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Continuar editando'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Descartar'),
            ),
          ],
        ),
      );
      _confirming = false;
      if (yes == true && mounted) _finish(false);
    },
    child: Scaffold(
      appBar: AppBar(title: const Text('Confirmar visita')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            DropdownButton<int>(
              isExpanded: true,
              itemHeight: null,
              value: _tripId,
              hint: const Text('Escolha uma viagem'),
              items: [
                for (final t in widget.trips.where((t) => t.id != null))
                  DropdownMenuItem(value: t.id, child: Text(t.title)),
              ],
              onChanged: _busy
                  ? null
                  : (value) => setState(() {
                      _tripId = value;
                      _dirty = true;
                      if (value == null) return;
                      final trip = widget.trips.firstWhere(
                        (t) => t.id == value,
                      );
                      if (_country.text.isEmpty) _country.text = trip.country;
                    }),
            ),
            const SizedBox(height: 12),
            if (widget.initial == null) ...[
              OutlinedButton(onPressed: _busy ? null : _suggestLocation, child: const Text('Sugerir visita pela localização')),
              const SizedBox(height: 8),
            ],
            _field(_country, 'País visitado', max: 100),
            _field(_region, 'Estado ou região (opcional)', max: 100),
            _field(_city, 'Cidade visitada', max: 160),
            _field(_date, 'Data da visita (dd/mm/aaaa)'),
            const Text(
              'O mapa offline reconhece país e estado/região pelo nome. Coordenadas opcionais posicionam a cidade. A sugestão pela localização precisa de sua confirmação.',
            ),
            _field(_lat, 'Latitude'),
            _field(_lon, 'Longitude'),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Confirmo que estive neste lugar nesta data.'),
              value: _confirmed,
              onChanged: _busy
                  ? null
                  : (v) => setState(() => _confirmed = v == true),
            ),
            if (_error != null) Text(_error!),
            if (_busy) const LinearProgressIndicator(),
            FilledButton(
              onPressed: _busy || !_confirmed ? null : _save,
              child: const Text('Salvar carimbo'),
            ),
          ],
        ),
      ),
    ),
  );
}
