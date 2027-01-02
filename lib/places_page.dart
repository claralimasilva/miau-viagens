import 'package:material_ui/material_ui.dart';

import 'miau_glyph.dart';
import 'automation_page.dart';

import 'itinerary.dart';
import 'offline_cities.dart';
import 'place_bridge.dart';
import 'places.dart';
import 'trips.dart';

enum _PlaceFilter {
  all('Todos'),
  favorites('Favoritos'),
  wishlist('Quero conhecer'),
  visited('Visitados');

  const _PlaceFilter(this.label);
  final String label;
}

class PlacesPage extends StatefulWidget {
  const PlacesPage({
    super.key,
    required this.store,
    this.trip,
    this.itinerary,
    this.bridge = const AndroidPlaceBridge(),
    this.embedded = false,
    this.revision = 0,
  });

  final PlaceStore store;
  final Trip? trip;
  final ItineraryStore? itinerary;
  final PlaceBridge bridge;
  final bool embedded;
  final int revision;

  @override
  State<PlacesPage> createState() => _PlacesPageState();
}

class _PlacesPageState extends State<PlacesPage> {
  List<SavedPlace>? _places;
  List<String> _linked = [];
  List<ActivityPin> _pins = [];
  List<ItineraryActivity> _activities = [];
  bool _busy = false;
  bool _routeOpen = false;
  bool _onlyLinked = true;
  String _query = '';
  _PlaceFilter _filter = _PlaceFilter.all;
  Coordinates? _origin;
  String _originLabel = '';
  String? _error;

  int? get _tripId => widget.trip?.id;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant PlacesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.revision != oldWidget.revision) _load();
  }

  Future<void> _load() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final places = await widget.store.listPlaces();
      final id = _tripId;
      final linked = id == null
          ? <String>[]
          : await widget.store.listTripPlaces(id);
      final pins = id == null
          ? <ActivityPin>[]
          : await widget.store.listActivityPins(id);
      final activities = id == null || widget.itinerary == null
          ? <ItineraryActivity>[]
          : await widget.itinerary!.listActivities(id);
      if (mounted) {
        setState(() {
          _places = places;
          _linked = linked;
          _pins = pins;
          _activities = activities;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Não foi possível carregar os lugares.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<SavedPlace> get _visible {
    final list = filterPlaces(_places ?? [], _query).where((place) {
      if (_tripId != null &&
          _onlyLinked &&
          !_linked.contains(place.id) &&
          !_pins.any((pin) => pin.placeId == place.id)) {
        return false;
      }
      return switch (_filter) {
        _PlaceFilter.all => true,
        _PlaceFilter.favorites => place.favorite,
        _PlaceFilter.wishlist => place.wished,
        _PlaceFilter.visited => place.visited,
      };
    }).toList();
    list.sort((a, b) {
      if (_origin != null) {
        if (a.point != null && b.point == null) return -1;
        if (a.point == null && b.point != null) return 1;
        if (a.point != null && b.point != null) {
          final order = distanceKm(
            _origin!,
            a.point!,
          ).compareTo(distanceKm(_origin!, b.point!));
          if (order != 0) return order;
        }
      }
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return list;
  }

  Future<void> _edit([SavedPlace? initial, PlaceMatch? match]) async {
    if (_busy || _routeOpen || _places == null) return;
    _routeOpen = true;
    try {
      final saved = await Navigator.of(context).push<SavedPlace>(
        MaterialPageRoute(
          builder: (_) =>
              _PlaceEditor(initial: initial, match: match, store: widget.store),
        ),
      );
      if (!mounted || saved == null) return;
      if (_tripId != null && initial == null) {
        try {
          await widget.store.linkTripPlace(_tripId!, saved.id, true);
        } catch (_) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Lugar salvo. Não foi possível vinculá-lo à viagem; tente novamente.',
                ),
              ),
            );
          }
        }
      }
      if (mounted) await _load();
    } finally {
      _routeOpen = false;
    }
  }

  Future<void> _search() async {
    if (_busy || _routeOpen || _places == null) return;
    _routeOpen = true;
    PlaceMatch? match;
    try {
      match = await Navigator.of(context).push<PlaceMatch>(
        MaterialPageRoute(
          builder: (_) => _SearchPage(
            repository: PlaceSearchRepository(widget.store, widget.bridge),
            bridge: widget.bridge,
            initialQuery: widget.trip == null
                ? ''
                : '${widget.trip!.destination}, ${widget.trip!.country}',
          ),
        ),
      );
    } finally {
      _routeOpen = false;
    }
    if (mounted && match != null) await _edit(null, match);
  }

  Future<void> _delete(SavedPlace place) async {
    if (_busy || _routeOpen) return;
    _routeOpen = true;
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('Excluir lugar salvo?'),
          content: const Text(
            'O lugar será removido dos favoritos e dos mapas das viagens. As atividades do roteiro serão mantidas.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Excluir'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      await _write(() => widget.store.deletePlace(place.id));
    } finally {
      _routeOpen = false;
    }
  }

  Future<void> _write(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Não foi possível salvar a alteração.');
      }
      return;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (mounted) await _load();
  }

  Future<void> _openMap(List<MapPin> pins) async {
    if (_busy || _routeOpen) return;
    final valid = pins.where((pin) => pin.point.mapSupported).toList();
    if (valid.length > 300) {
      setState(
        () =>
            _error = 'Filtre a lista para exibir até 300 marcadores por mapa.',
      );
      return;
    }
    _routeOpen = true;
    try {
      await widget.bridge.openMap(
        valid,
        dark: Theme.of(context).brightness == Brightness.dark,
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Mapa indisponível. Os lugares permanecem salvos.',
        );
      }
    } finally {
      _routeOpen = false;
    }
  }

  Future<void> _external(SavedPlace place) async {
    if (_routeOpen || _busy) return;
    _routeOpen = true;
    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('Abrir navegação externa?'),
          content: const Text(
            'O destino será enviado ao Google Maps. O aplicativo externo pode usar sua localização e conexão conforme suas próprias configurações.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Abrir'),
            ),
          ],
        ),
      );
      if (ok == true && mounted) {
        await widget.bridge.openExternal(directionsUri(place));
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Não foi possível abrir a navegação externa.');
      }
    } finally {
      _routeOpen = false;
    }
  }

  Future<void> _selectOrigin() async {
    if (_routeOpen || _busy) return;
    _routeOpen = true;
    try {
      final result = await Navigator.of(context)
          .push<({Coordinates point, String label})>(
            MaterialPageRoute(
              builder: (_) => _OriginPage(places: _places ?? []),
            ),
          );
      if (mounted && result != null) {
        setState(() {
          _origin = result.point;
          _originLabel = result.label;
        });
      }
    } finally {
      _routeOpen = false;
    }
  }

  Future<void> _openItineraryPins() async {
    if (_busy || _routeOpen || _tripId == null) return;
    _routeOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => ItineraryPinsPage(
            tripId: _tripId!,
            store: widget.store,
            activities: _activities,
            bridge: widget.bridge,
          ),
        ),
      );
      if (mounted) await _load();
    } finally {
      _routeOpen = false;
    }
  }

  Widget _placeCard(SavedPlace place) {
    final linked = _linked.contains(place.id);
    return Card(
      key: ValueKey(place.id),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(place.name, style: Theme.of(context).textTheme.titleMedium),
            Text(place.kind.label),
            if (place.address.isNotEmpty) Text(place.address),
            if (place.favorite || place.wished || place.visited)
              Text(
                [
                  if (place.favorite) 'Favorito',
                  if (place.wished) 'Quero conhecer',
                  if (place.visited) 'Visitado',
                ].join(' · '),
              ),
            if (_origin != null && place.point != null)
              Text(
                '${distanceKm(_origin!, place.point!).toStringAsFixed(1)} km em linha reta',
              ),
            if (place.notes.isNotEmpty) Text(place.notes),
            if (_tripId != null)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Vinculado à viagem'),
                value: linked,
                onChanged: _busy
                    ? null
                    : (value) => _write(
                        () => widget.store.linkTripPlace(
                          _tripId!,
                          place.id,
                          value == true,
                        ),
                      ),
              ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (place.point?.mapSupported == true)
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => _openMap([MapPin(place.name, place.point!)]),
                    child: const Text('Mapa'),
                  ),
                TextButton(
                  onPressed: _busy ? null : () => _external(place),
                  child: const Text('Como chegar'),
                ),
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => _write(
                          () => widget.store.savePlace(
                            place.withFavorite(!place.favorite),
                            editing: true,
                          ),
                        ),
                  child: Text(place.favorite ? 'Desfavoritar' : 'Favoritar'),
                ),
                TextButton(
                  onPressed: _busy ? null : () => _edit(place),
                  child: const Text('Editar'),
                ),
                TextButton(
                  onPressed: _busy ? null : () => _delete(place),
                  child: const Text('Excluir'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    final pins = [
      for (final place in visible)
        if (place.point != null) MapPin(place.name, place.point!),
    ];
    final body = ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          widget.trip == null ? 'Lugares e destinos' : widget.trip!.title,
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 8),
        FilledButton(
          onPressed: _busy || _places == null ? null : _search,
          child: const Text('Buscar endereço ou lugar'),
        ),
        OutlinedButton(
          onPressed: _busy || _places == null ? null : () => _edit(),
          child: const Text('Adicionar manualmente'),
        ),
        OutlinedButton(
          onPressed: _busy || _places == null ? null : () => _openMap(pins),
          child: const Text('Ver no mapa'),
        ),
        if (_tripId != null && widget.itinerary != null)
          OutlinedButton(
            onPressed: _busy || _places == null ? null : _openItineraryPins,
            child: const Text('Mapa do roteiro'),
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
        if (_places != null) ...[
          const SizedBox(height: 8),
          TextField(
            decoration: const InputDecoration(
              labelText: 'Filtrar lugares salvos',
              prefixIcon: MiauGlyph('magnifying-glass'),
            ),
            onChanged: (value) => setState(() => _query = value),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final filter in _PlaceFilter.values)
                ChoiceChip(
                  label: Text(filter.label),
                  selected: _filter == filter,
                  onSelected: (_) => setState(() => _filter = filter),
                ),
            ],
          ),
          if (_tripId != null)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Só lugares desta viagem'),
              value: _onlyLinked,
              onChanged: (value) => setState(() => _onlyLinked = value),
            ),
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                onPressed: _busy ? null : _selectOrigin,
                child: const Text('Definir origem'),
              ),
              if (_origin != null)
                TextButton(
                  onPressed: () => setState(() {
                    _origin = null;
                    _originLabel = '';
                  }),
                  child: const Text('Limpar origem'),
                ),
            ],
          ),
          if (_origin != null)
            Text(
              'Distância em linha reta a partir de $_originLabel. Não é distância por estrada.',
            ),
          Text(
            '${visible.length} lugar(es) · ${pins.where((p) => p.point.mapSupported).length} com marcador',
          ),
          ExpansionTile(
            title: const Text('Opções de busca e mapa'),
            children: [
              const Text(
                'Lugares salvos ficam offline. O mapa-base depende da conexão e do cache.',
              ),
              TextButton(
                onPressed: _busy
                    ? null
                    : () => _write(widget.store.clearPlaceSearch),
                child: const Text('Limpar histórico de buscas em cache'),
              ),
            ],
          ),
          if (visible.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Text(
                'Nenhum lugar neste filtro. Salve um endereço ou destino para começar.',
              ),
            ),
          for (final place in visible) _placeCard(place),
        ],
      ],
    );
    return widget.embedded
        ? body
        : Scaffold(
            appBar: AppBar(title: const Text('Lugares da viagem')),
            body: SafeArea(child: body),
          );
  }
}

class _SearchPage extends StatefulWidget {
  const _SearchPage({
    required this.repository,
    required this.bridge,
    required this.initialQuery,
  });
  final PlaceSearchRepository repository;
  final PlaceBridge bridge;
  final String initialQuery;

  @override
  State<_SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<_SearchPage> {
  late final _query = TextEditingController(text: widget.initialQuery);
  PlaceSearchResult? _result;
  List<PlaceMatch>? _cityMatches;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _search({bool refresh = false}) async {
    if (_busy) return;
    if (_query.text.trim().length < 3 || _query.text.trim().length > 200) {
      setState(() => _error = 'Digite de 3 a 200 caracteres.');
      return;
    }
    setState(() {
      _busy = true;
      _result = null;
      _cityMatches = null;
      _error = null;
    });
    try {
      final result = await widget.repository.search(
        _query.text,
        refresh: refresh,
      );
      if (mounted) setState(() => _result = result);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'O serviço de endereços do Android não respondeu. Busque cidades offline ou adicione manualmente.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _searchCities() async {
    if (_busy) return;
    if (_query.text.split(',').first.trim().length < 2) {
      setState(() => _error = 'Digite o nome da cidade; o país é opcional.');
      return;
    }
    setState(() {
      _busy = true;
      _result = null;
      _cityMatches = null;
      _error = null;
    });
    try {
      final matches = await const OfflineCityIndex().search(_query.text);
      if (mounted) setState(() => _cityMatches = matches);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Não foi possível ler o catálogo de cidades. Os lugares salvos estão preservados.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _externalSearch() async {
    if (_busy || _query.text.trim().isEmpty) return;
    try {
      await widget.bridge.openExternal(externalSearchUri(_query.text.trim()));
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Não foi possível abrir a busca externa.');
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Buscar lugares')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Buscar usa o serviço de endereços do Android. A busca de cidades offline não envia a consulta a ninguém. Confira as correspondências antes de salvar.',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _query,
            enabled: !_busy,
            maxLength: 200,
            decoration: const InputDecoration(
              labelText: 'Nome, cidade ou endereço',
            ),
            onChanged: (_) => setState(() {
              _result = null;
              _cityMatches = null;
              _error = null;
            }),
            onSubmitted: (_) => _search(),
          ),
          CitySuggestions(controller: _query, enabled: !_busy, onSelected: (match) => Navigator.of(context).pop(match)),
          FilledButton(
            onPressed: _busy ? null : () => _search(),
            child: const Text('Buscar'),
          ),
          OutlinedButton(
            onPressed: _busy ? null : _searchCities,
            child: const Text('Buscar cidades offline'),
          ),
          if (_busy) const LinearProgressIndicator(),
          if (_error != null) Text(_error!),
          if (_result != null) ...[
            Text(
              _result!.cached
                  ? (_result!.stale
                        ? 'Resultados antigos do cache. Confirme o endereço.'
                        : 'Resultados do cache local.')
                  : 'Correspondências do serviço de endereços do Android.',
            ),
            if (_result!.matches.isEmpty)
              const Text('Nenhuma correspondência retornada.'),
            for (final match in _result!.matches)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        match.name,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      if (match.address.isNotEmpty) Text(match.address),
                      Text(match.point.display),
                      OutlinedButton(
                        onPressed: () => Navigator.of(context).pop(match),
                        child: const Text('Revisar e salvar'),
                      ),
                    ],
                  ),
                ),
              ),
            TextButton(
              onPressed: _busy ? null : () => _search(refresh: true),
              child: const Text('Atualizar resultados'),
            ),
          ],
          if (_cityMatches != null) ...[
            const Text(
              'Cidades do catálogo offline. Coordenadas aproximadas, não endereços de rua.',
            ),
            const Text(
              '70 mil cidades e sedes administrativas · $offlineCityCredit',
            ),
            const ExpansionTile(
              title: Text('Fonte do catálogo'),
              children: [
                Padding(
                  padding: EdgeInsets.all(12),
                  child: SelectableText(
                    'Dados derivados de GeoNames: https://www.geonames.org/\nLicença: $offlineCityLicense',
                  ),
                ),
              ],
            ),
            if (_cityMatches!.isEmpty)
              const Text(
                'Nenhuma cidade encontrada. Confira a grafia ou use nome, país (ex.: Tallinn, Estônia).',
              ),
            for (final match in _cityMatches!)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        match.name,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(match.address),
                      Text(match.point.display),
                      OutlinedButton(
                        onPressed: () => Navigator.of(context).pop(match),
                        child: const Text('Revisar e salvar'),
                      ),
                    ],
                  ),
                ),
              ),
          ],
          TextButton(
            onPressed: _busy ? null : _externalSearch,
            child: const Text('Buscar externamente no Google Maps'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Voltar e adicionar manualmente'),
          ),
        ],
      ),
    ),
  );
}

class _PlaceEditor extends StatefulWidget {
  const _PlaceEditor({
    required this.initial,
    required this.match,
    required this.store,
  });
  final SavedPlace? initial;
  final PlaceMatch? match;
  final PlaceStore store;

  @override
  State<_PlaceEditor> createState() => _PlaceEditorState();
}

class _PlaceEditorState extends State<_PlaceEditor> {
  late final _id = widget.initial?.id ?? placeId();
  late final _name = TextEditingController(
    text: widget.initial?.name ?? widget.match?.name,
  );
  late final _address = TextEditingController(
    text: widget.initial?.address ?? widget.match?.address,
  );
  late final _lat = TextEditingController(
    text: (widget.initial?.point ?? widget.match?.point)?.latitude.toString(),
  );
  late final _lon = TextEditingController(
    text: (widget.initial?.point ?? widget.match?.point)?.longitude.toString(),
  );
  late final _notes = TextEditingController(text: widget.initial?.notes);
  late PlaceKind _kind = widget.initial?.kind ?? PlaceKind.destination;
  late bool _favorite = widget.initial?.favorite ?? false;
  late bool _wished = widget.initial?.wished ?? false;
  late bool _visited = widget.initial?.visited ?? false;
  bool _busy = false;
  bool _dirty = false;
  bool _allowPop = false;
  bool _confirming = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_name, _address, _lat, _lon, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  void _finish(SavedPlace? place) {
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop(place);
    });
  }

  Future<void> _save() async {
    if (_busy || _confirming) return;
    final point = Coordinates.parse(_lat.text, _lon.text);
    if (point == null &&
        (_lat.text.trim().isNotEmpty || _lon.text.trim().isNotEmpty)) {
      setState(
        () => _error =
            'Informe latitude e longitude válidas ou deixe ambas vazias.',
      );
      return;
    }
    final prior = widget.initial?.point ?? widget.match?.point;
    final same =
        prior != null &&
        point != null &&
        prior.latitude == point.latitude &&
        prior.longitude == point.longitude;
    final place = SavedPlace(
      id: _id,
      name: _name.text.trim(),
      kind: _kind,
      address: _address.text.trim(),
      point: point,
      notes: _notes.text.trim(),
      favorite: _favorite,
      wished: _wished,
      visited: _visited,
      source: same
          ? (widget.initial?.source ?? widget.match?.source ?? 'manual')
          : 'manual',
      externalId: same
          ? (widget.initial?.externalId ?? widget.match?.externalId)
          : null,
    );
    final error = place.validate();
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.store.savePlace(place, editing: widget.initial != null);
      if (mounted) _finish(place);
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Não foi possível salvar. Os campos foram mantidos.';
        });
      }
    }
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    int? max,
    bool numeric = false,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: controller,
      enabled: !_busy,
      maxLength: max,
      keyboardType: numeric
          ? const TextInputType.numberWithOptions(decimal: true, signed: true)
          : TextInputType.text,
      textInputAction: TextInputAction.next,
      decoration: InputDecoration(labelText: label),
      onChanged: (_) => setState(() => _dirty = true),
    ),
  );

  @override
  Widget build(BuildContext context) => PopScope<SavedPlace>(
    canPop: _allowPop || (!_busy && !_dirty),
    onPopInvokedWithResult: (didPop, _) async {
      if (didPop || _busy || _confirming) return;
      _confirming = true;
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('Descartar alterações?'),
          content: const Text('O lugar ainda não foi salvo.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Descartar'),
            ),
          ],
        ),
      );
      _confirming = false;
      if (mounted && ok == true) _finish(null);
    },
    child: Scaffold(
      appBar: AppBar(
        title: Text(widget.initial == null ? 'Novo lugar' : 'Editar lugar'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            _field(_name, 'Nome', max: 120),
            InputDecorator(
              decoration: const InputDecoration(labelText: 'Categoria'),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<PlaceKind>(
                  isExpanded: true,
                  itemHeight: null,
                  value: _kind,
                  items: [
                    for (final kind in PlaceKind.values)
                      DropdownMenuItem(value: kind, child: Text(kind.label)),
                  ],
                  onChanged: _busy
                      ? null
                      : (value) {
                          if (value != null) {
                            setState(() {
                              _kind = value;
                              _dirty = true;
                            });
                          }
                        },
                ),
              ),
            ),
            const SizedBox(height: 12),
            _field(_address, 'Endereço ou cidade', max: 400),
            if (widget.match?.source == 'geonames' ||
                widget.initial?.source == 'geonames')
              const Text(
                'Referência aproximada do catálogo GeoNames (CC BY 4.0). Edite as coordenadas se necessário.',
              ),
            const Text(
              'Coordenadas opcionais em graus decimais. Sem coordenadas o lugar ainda pode ser salvo e aberto externamente.',
            ),
            _field(_lat, 'Latitude', numeric: true),
            _field(_lon, 'Longitude', numeric: true),
            _field(_notes, 'Observações (sem dados sensíveis)', max: 1000),
            CheckboxListTile(
              title: const Text('Favorito'),
              value: _favorite,
              onChanged: _busy
                  ? null
                  : (v) => setState(() {
                      _favorite = v == true;
                      _dirty = true;
                    }),
            ),
            CheckboxListTile(
              title: const Text('Quero conhecer'),
              value: _wished,
              onChanged: _busy
                  ? null
                  : (v) => setState(() {
                      _wished = v == true;
                      _dirty = true;
                    }),
            ),
            CheckboxListTile(
              title: const Text('Visitado'),
              value: _visited,
              onChanged: _busy
                  ? null
                  : (v) => setState(() {
                      _visited = v == true;
                      _dirty = true;
                    }),
            ),
            if (_error != null) Text(_error!),
            if (_busy) const LinearProgressIndicator(),
            FilledButton(
              onPressed: _busy ? null : _save,
              child: const Text('Salvar lugar'),
            ),
          ],
        ),
      ),
    ),
  );
}

class _OriginPage extends StatefulWidget {
  const _OriginPage({required this.places});
  final List<SavedPlace> places;
  @override
  State<_OriginPage> createState() => _OriginPageState();
}

class _OriginPageState extends State<_OriginPage> {
  bool _locating = false;
  final _lat = TextEditingController();
  final _lon = TextEditingController();
  String? _error;
  @override
  void dispose() {
    _lat.dispose();
    _lon.dispose();
    super.dispose();
  }

  Future<void> _locate() async {
    if (_locating) return;
    setState(() { _locating = true; _error = null; });
    try {
      final suggestion = await chooseLocationSuggestion(context);
      if (!mounted || suggestion == null) return;
      Navigator.of(context).pop((point: suggestion.point, label: 'localização aproximada'));
    } catch (_) {
      if (mounted) setState(() => _error = 'Localização indisponível. Escolha um lugar salvo ou digite coordenadas.');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  void _save() {
    if (_locating) return;
    final point = Coordinates.parse(_lat.text, _lon.text);
    if (point == null) {
      setState(() => _error = 'Coordenadas inválidas.');
      return;
    }
    Navigator.of(context).pop((point: point, label: point.display));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Origem da distância')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Escolha um lugar salvo, informe coordenadas ou use a localização aproximada uma única vez.',
          ),
          OutlinedButton.icon(onPressed: _locating ? null : _locate, icon: const MiauGlyph('map-pin'), label: const Text('Usar minha localização')),
          if (_locating) const LinearProgressIndicator(),
          for (final place in widget.places.where((p) => p.point != null))
            ListTile(
              title: Text(place.name),
              subtitle: Text(place.point!.display),
              onTap: _locating ? null : () =>
                  Navigator.of(context)
                      .pop((point: place.point!, label: place.name)),
            ),
          TextField(
            controller: _lat,
            enabled: !_locating,
            decoration: const InputDecoration(labelText: 'Latitude'),
            keyboardType: const TextInputType.numberWithOptions(
              decimal: true,
              signed: true,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _lon,
            enabled: !_locating,
            decoration: const InputDecoration(labelText: 'Longitude'),
            keyboardType: const TextInputType.numberWithOptions(
              decimal: true,
              signed: true,
            ),
          ),
          if (_error != null) Text(_error!),
          const SizedBox(height: 12),
          FilledButton(onPressed: _locating ? null : _save, child: const Text('Usar coordenadas')),
        ],
      ),
    ),
  );
}

class ItineraryPinsPage extends StatefulWidget {
  const ItineraryPinsPage({
    super.key,
    required this.tripId,
    required this.store,
    required this.activities,
    this.bridge = const AndroidPlaceBridge(),
  });
  final int tripId;
  final PlaceStore store;
  final List<ItineraryActivity> activities;
  final PlaceBridge bridge;

  @override
  State<ItineraryPinsPage> createState() => _ItineraryPinsPageState();
}

class _ItineraryPinsPageState extends State<ItineraryPinsPage> {
  List<SavedPlace>? _places;
  Map<int, String> _links = {};
  String? _day;
  bool _busy = false;
  String? _error;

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
      final places = await widget.store.listPlaces();
      final pins = await widget.store.listActivityPins(widget.tripId);
      if (mounted) {
        setState(() {
          _places = places;
          _links = {for (final pin in pins) pin.activityId: pin.placeId};
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Não foi possível carregar os marcadores.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<ItineraryActivity> get _visible =>
      widget.activities.where((a) => _day == null || a.day == _day).toList();

  Future<void> _link(ItineraryActivity activity, String? placeId) async {
    if (_busy || activity.id == null) return;
    setState(() => _busy = true);
    try {
      await widget.store.linkActivityPin(widget.tripId, activity.id!, placeId);
      if (mounted) {
        setState(() {
          if (placeId == null) {
            _links.remove(activity.id);
          } else {
            _links[activity.id!] = placeId;
          }
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Não foi possível vincular o lugar.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _map() async {
    final places = {for (final p in _places ?? <SavedPlace>[]) p.id: p};
    final pins = <MapPin>[];
    for (final activity in _visible) {
      final place = places[_links[activity.id]];
      if (place?.point?.mapSupported == true) {
        pins.add(MapPin(activity.title, place!.point!));
      }
    }
    if (pins.isEmpty || pins.length > 300) {
      setState(
        () => _error = pins.isEmpty
            ? 'Vincule lugares com coordenadas às atividades.'
            : 'Escolha um dia com até 300 marcadores.',
      );
      return;
    }
    try {
      await widget.bridge.openMap(
        pins,
        dark: Theme.of(context).brightness == Brightness.dark,
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Mapa indisponível. Seus vínculos foram mantidos.',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final days = widget.activities.map((a) => a.day).toSet().toList()..sort();
    final places = (_places ?? <SavedPlace>[])
        .where((p) => p.point?.mapSupported == true)
        .toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Mapa do roteiro')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'Vincule cada atividade a um lugar salvo com coordenadas. No mapa, você poderá escolher dois pontos para consultar uma rota rodoviária online.',
            ),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: _busy || _places == null ? null : _map,
              child: const Text('Abrir mapa do roteiro'),
            ),
            if (_busy) const LinearProgressIndicator(),
            if (_error != null) ...[
              Text(_error!),
              TextButton(
                onPressed: _busy ? null : _load,
                child: const Text('Tentar novamente'),
              ),
            ],
            DropdownButton<String>(
              isExpanded: true,
              itemHeight: null,
              value: _day ?? '',
              items: [
                const DropdownMenuItem(value: '', child: Text('Todos os dias')),
                for (final day in days)
                  DropdownMenuItem(value: day, child: Text(formatDate(day))),
              ],
              onChanged: (v) =>
                  setState(() => _day = v == null || v.isEmpty ? null : v),
            ),
            if (_places != null && places.isEmpty)
              const Text('Cadastre lugares com coordenadas na aba Explorar.'),
            if (_visible.isEmpty) const Text('Nenhuma atividade neste dia.'),
            for (final activity in _visible)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        activity.title,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        '${formatDate(activity.day)} · ${formatClock(activity.minute)}',
                      ),
                      if (activity.place.isNotEmpty) Text(activity.place),
                      DropdownButton<String>(
                        isExpanded: true,
                        itemHeight: null,
                        value: places.any((p) => p.id == _links[activity.id])
                            ? _links[activity.id]
                            : '',
                        items: [
                          const DropdownMenuItem(
                            value: '',
                            child: Text('Sem marcador'),
                          ),
                          for (final place in places)
                            DropdownMenuItem(
                              value: place.id,
                              child: Text(place.name),
                            ),
                        ],
                        onChanged: _busy
                            ? null
                            : (v) => _link(
                                activity,
                                v == null || v.isEmpty ? null : v,
                              ),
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
