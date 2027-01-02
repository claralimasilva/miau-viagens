import 'dart:async';

import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_sdk/miau_sdk.dart';

import 'app_update.dart';
import 'automation.dart';
import 'automation_page.dart';
import 'miau_glyph.dart';
import 'backup.dart';
import 'backup_page.dart';
import 'calendar_sync.dart';
import 'cover_cloud_ui.dart';
import 'collaboration.dart';
import 'collaboration_page.dart';
import 'diary.dart';
import 'diary_page.dart';
import 'finance.dart';
import 'finance_page.dart';
import 'itinerary.dart';
import 'itinerary_page.dart';
import 'passport.dart';
import 'passport_page.dart';
import 'packing.dart';
import 'packing_page.dart';
import 'places.dart';
import 'places_page.dart';
import 'preferences.dart';
import 'reservations.dart';
import 'reservations_page.dart';
import 'trip_pages.dart';
import 'trips.dart';
import 'travel_bridge.dart';
import 'linked_reminders.dart';
import 'travel_mode.dart';
import 'travel_page.dart';
import 'travel_precision.dart';

const _labels = ['Início', 'Viagens', 'Explorar', 'Diário', 'Ajustes'];
// Phosphor Regular 2.1.0 glyphs (MIT, see assets/fonts/PHOSPHOR-LICENSE.txt).
// Use native IconData: Flutter 3.50 makes IconData final and the older
// phosphor_flutter wrapper can no longer subclass it.
const _icons = [
  IconData(0xe2c2, fontFamily: 'PhosphorRegularViagens'),
  IconData(0xe002, fontFamily: 'PhosphorRegularViagens'),
  IconData(0xe316, fontFamily: 'PhosphorRegularViagens'),
  IconData(0xe0e6, fontFamily: 'PhosphorRegularViagens'),
  IconData(0xe270, fontFamily: 'PhosphorRegularViagens'),
];

class ViagensApp extends StatefulWidget {
  const ViagensApp({
    super.key,
    required this.store,
    required this.initial,
    required this.trips,
  });

  final PreferenceStore store;
  final Preferences initial;
  final TripStore trips;

  @override
  State<ViagensApp> createState() => _ViagensAppState();
}

class _ViagensAppState extends State<ViagensApp> {
  late Preferences _preferences = widget.initial;
  bool _saving = false;
  String? _error;

  Future<void> _save(Preferences next) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.store.save(next);
      if (!mounted) return;
      setState(() => _preferences = next);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Não foi possível salvar. A escolha anterior foi mantida.';
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = MiauPalette.values.firstWhere(
      (value) => value.name == _preferences.palette,
      orElse: () => MiauPalette.original,
    );
    final mode = switch (_preferences.appearance) {
      Appearance.automatic => ThemeMode.system,
      Appearance.day => ThemeMode.light,
      Appearance.night => ThemeMode.dark,
    };
    return MaterialApp(
      title: 'Miau Viagens',
      debugShowCheckedModeBanner: false,
      theme: miauTheme(Brightness.light, palette: palette),
      darkTheme: miauTheme(Brightness.dark, palette: palette),
      themeMode: mode,
      home: !_preferences.welcomed
          ? _welcome()
          : UpdateNotice(
              child: _Shell(
                trips: widget.trips,
                preferences: _preferences,
                palette: palette,
                saving: _saving,
                error: _error,
                onChange: _save,
              ),
            ),
    );
  }

  Widget _welcome() {
    return MiauWelcome(
      title: 'Miau Viagens',
      description:
          'Planeje suas aventuras e guarde memórias. Comece sem conta.'
          '${_error == null ? '' : '\n\n$_error'}',
      brand: const _Nana(size: 144),
      busy: _saving,
      primaryAction: MiauWelcomeAction(
        label: 'Começar como visitante',
        onPressed: () => _save(_preferences.copyWith(welcomed: true)),
      ),
    );
  }
}

class _Nana extends StatelessWidget {
  const _Nana({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SvgPicture.asset(
      'assets/nana_viajante.svg',
      width: size,
      height: size,
      excludeFromSemantics: true,
    );
  }
}

class _Shell extends StatefulWidget {
  const _Shell({
    required this.trips,
    required this.preferences,
    required this.palette,
    required this.saving,
    required this.error,
    required this.onChange,
  });

  final TripStore trips;
  final Preferences preferences;
  final MiauPalette palette;
  final bool saving;
  final String? error;
  final ValueChanged<Preferences> onChange;

  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> with WidgetsBindingObserver {
  List<Trip>? _trips;
  bool _loadError = false;
  bool _loading = false;
  bool _editorOpen = false;
  bool _hubOpen = false;
  bool _readingTravelTap = false;
  bool _travelTapAgain = false;
  Map<String, dynamic>? _pendingTravelTap;
  final _travelBridge = const TravelBridge();
  final _passportWidget = const PassportWidgetBridge();
  bool _pendingPassportTap = false;
  bool _publishingPassport = false;
  bool _passportRefreshPending = false;
  int _placesRevision = 0;
  int? _packingSummaryId;
  PackingProgress? _packingSummary;
  int _packingRequest = 0;
  DateTime _today = DateTime.now();
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _startClock();
    unawaited(_syncCalendar());
    if (widget.trips is TravelModeStore) {
      _travelBridge.onTap(() => unawaited(_consumeTravelTap()));
      if (widget.trips is PassportStore) {
        _passportWidget.onTap(() => unawaited(_consumeTravelTap()));
      }
    }
  }

  void _startClock() {
    _clock?.cancel();
    _clock = Timer.periodic(const Duration(minutes: 1), (_) {
      _checkDate();
      unawaited(_syncCalendar());
    });
  }

  void _checkDate() {
    final now = DateTime.now();
    if (now.year != _today.year ||
        now.month != _today.month ||
        now.day != _today.day) {
      setState(() => _today = now);
      unawaited(_refreshPackingSummary());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkDate();
      _startClock();
      unawaited(_retainTravelReminders());
      unawaited(_consumeTravelTap());
      unawaited(_syncCalendar());
      unawaited(_refreshPassportWidget());
    } else {
      _clock?.cancel();
    }
  }

  @override
  void dispose() {
    _clock?.cancel();
    if (widget.trips is TravelModeStore) _travelBridge.onTap(null);
    if (widget.trips is PassportStore) _passportWidget.onTap(null);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _syncCalendar() async {
    final store = widget.trips;
    if (_editorOpen ||
        store is! ItineraryStore ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    await CalendarSync.instance.synchronize(store, store as ItineraryStore);
    if (mounted) unawaited(_retainTravelReminders());
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _loadError = false;
    });
    try {
      final trips = await widget.trips.listTrips();
      if (mounted) {
        setState(() => _trips = trips);
        unawaited(_refreshPassportWidget());
        unawaited(_refreshPackingSummary());
        unawaited(_retainTravelReminders());
        unawaited(_consumeTravelTap());
      }
    } catch (_) {
      if (mounted) setState(() => _loadError = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _edit([Trip? trip]) async {
    if (_editorOpen || _trips == null) return;
    _editorOpen = true;
    try {
      final result = await Navigator.of(context).push<TripChange>(
        MaterialPageRoute(
          builder: (_) => TripEditor(store: widget.trips, trip: trip),
        ),
      );
      if (!mounted || result == null) return;
      setState(() {
        final updated = result.trip;
        _trips =
            [
              for (final existing in _trips!)
                if (existing.id != (updated?.id ?? result.deletedId)) existing,
              if (updated != null) updated,
            ]..sort((a, b) {
              final date = (a.start ?? '9999').compareTo(b.start ?? '9999');
              return date == 0 ? a.id!.compareTo(b.id!) : date;
            });
      });
      _checkDate();
      unawaited(_refreshPackingSummary());
      unawaited(_retainTravelReminders());
    } finally {
      _editorOpen = false;
      unawaited(_refreshPassportWidget());
      unawaited(_consumeTravelTap());
    }
  }

  Future<void> _openItinerary(Trip trip) async {
    final Object store = widget.trips;
    if (store is! ItineraryStore || _editorOpen || trip.id == null) return;
    if (CalendarSync.instance.busy) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Sincronizando agenda. Tente abrir o roteiro novamente.',
          ),
        ),
      );
      return;
    }
    _editorOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => ItineraryPage(trip: trip, store: store),
        ),
      );
    } finally {
      _editorOpen = false;
      unawaited(_consumeTravelTap());
    }
  }

  Future<void> _openFinance(Trip trip) async {
    final Object store = widget.trips;
    if (store is! FinanceStore || _editorOpen || trip.id == null) return;
    _editorOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => FinancePage(trip: trip, store: store),
        ),
      );
    } finally {
      _editorOpen = false;
      unawaited(_consumeTravelTap());
    }
  }

  Future<void> _openReservations(Trip trip) async {
    final Object store = widget.trips;
    if (store is! ReservationStore || _editorOpen || trip.id == null) return;
    _editorOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => ReservationsPage(trip: trip, store: store),
        ),
      );
    } finally {
      _editorOpen = false;
      unawaited(_consumeTravelTap());
    }
  }

  Future<void> _refreshPackingSummary() async {
    final token = ++_packingRequest;
    final Object store = widget.trips;
    final next = _trips == null ? null : nextAdventure(_trips!, _today);
    final id = next?.id;
    if (store is! PackingStore || id == null) {
      if (mounted) {
        setState(() {
          _packingSummaryId = null;
          _packingSummary = null;
        });
      }
      return;
    }
    try {
      final items = await store.listPacking(id);
      if (mounted && token == _packingRequest) {
        setState(() {
          _packingSummaryId = id;
          _packingSummary = PackingProgress(items);
        });
      }
    } catch (_) {
      if (mounted && token == _packingRequest) {
        setState(() {
          _packingSummaryId = null;
          _packingSummary = null;
        });
      }
    }
  }

  Future<void> _openPacking(Trip trip) async {
    final Object store = widget.trips;
    if (store is! PackingStore || _editorOpen || trip.id == null) return;
    _editorOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => PackingPage(trip: trip, store: store),
        ),
      );
      if (mounted) await _refreshPackingSummary();
    } finally {
      _editorOpen = false;
      unawaited(_consumeTravelTap());
    }
  }

  Future<void> _openPlaces(Trip trip) async {
    final Object store = widget.trips;
    if (store is! PlaceStore || _editorOpen || trip.id == null) return;
    _editorOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => PlacesPage(
            store: store,
            trip: trip,
            itinerary: widget.trips is ItineraryStore
                ? widget.trips as ItineraryStore
                : null,
          ),
        ),
      );
      if (mounted) setState(() => _placesRevision++);
    } finally {
      _editorOpen = false;
      unawaited(_consumeTravelTap());
    }
  }

  bool _retainingTravelReminders = false;
  bool _retainTravelAgain = false;
  Future<void> _retainTravelReminders() async {
    if (widget.trips is! TravelModeStore || _trips == null) return;
    if (_retainingTravelReminders) {
      _retainTravelAgain = true;
      return;
    }
    _retainingTravelReminders = true;
    try {
      do {
        _retainTravelAgain = false;
        final ids = [
          for (final trip in _trips!)
            if (trip.id != null && trip.status != TripStatus.cancelled)
              trip.id!,
        ];
        try {
          await _travelBridge.retainTrips(ids);
          // The first native resume may occur before the Drift migration;
          // reconcile once after local data has opened.
          try {
            await const TravelPrecisionBridge().reconcile();
          } catch (_) {
            // Keep desired state; a later foreground reconciliation can retry.
          }
          final coordinator = linkedReminderCoordinator(
            widget.trips,
            _travelBridge,
          );
          if (coordinator != null) {
            for (final id in ids) {
              if (!mounted) break;
              await coordinator.reconcile(id);
            }
          }
        } catch (_) {
          /* Platform may be unavailable; desired state stays local. */
        }
      } while (mounted && _retainTravelAgain);
    } finally {
      _retainingTravelReminders = false;
    }
  }

  Future<void> _consumeTravelTap() async {
    if (!mounted || _trips == null || widget.trips is! TravelModeStore) {
      return;
    }
    // A notification can arrive while a route opened by a previous tap is
    // active. The route's finally also calls here while its original read is
    // still running. Drain once after that read releases its guard.
    if (_readingTravelTap) {
      _travelTapAgain = true;
      return;
    }
    if ((_editorOpen || _hubOpen)) return;
    _travelTapAgain = false;
    _readingTravelTap = true;
    try {
      if (widget.trips is PassportStore) {
        try {
          _pendingPassportTap =
              _pendingPassportTap || await _passportWidget.takeTap();
        } catch (_) {
          /* Android bridge may not be available. */
        }
        if (!mounted || (_editorOpen || _hubOpen)) return;
        if (_pendingPassportTap) {
          _pendingPassportTap = false;
          await _openPassport();
          return;
        }
      }
      final tap = _pendingTravelTap ?? await _travelBridge.takeTap();
      if (!mounted || tap == null) return;
      if ((_editorOpen || _hubOpen)) {
        _pendingTravelTap = tap;
        return;
      }
      _pendingTravelTap = null;
      final trip = _trips!.where((t) => t.id == tap['tripId']).firstOrNull;
      if (trip == null || trip.status == TripStatus.cancelled) return;
      final category = ReminderCategory.values.byName(
        tap['category'] as String,
      );
      await _openTravel(trip, category: category);
    } catch (_) {
      // A malformed or obsolete deep link never opens arbitrary content.
    } finally {
      _readingTravelTap = false;
      if (mounted && !(_editorOpen || _hubOpen) && _travelTapAgain) {
        _travelTapAgain = false;
        unawaited(_consumeTravelTap());
      }
    }
  }

  Future<void> _openTravel(Trip trip, {ReminderCategory? category}) async {
    final Object store = widget.trips;
    if (store is! TravelModeStore || _editorOpen || trip.id == null) return;
    _editorOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) =>
              TravelPage(trip: trip, store: store, initialCategory: category),
        ),
      );
      if (mounted) await _refreshPackingSummary();
    } finally {
      _editorOpen = false;
      unawaited(_consumeTravelTap());
    }
  }

  Future<void> _openDiary(Trip trip) async {
    final Object store = widget.trips;
    if (store is! DiaryStore || _editorOpen || trip.id == null) return;
    _editorOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => DiaryPage(trip: trip, store: store),
        ),
      );
    } finally {
      _editorOpen = false;
      unawaited(_consumeTravelTap());
    }
  }

  Future<void> _openCollaboration([Trip? trip]) async {
    final Object store = widget.trips;
    if (store is! CollaborationStore || _editorOpen) return;
    _editorOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => CollaborationPage(
            store: store,
            trip: trip,
            itinerary: widget.trips is ItineraryStore
                ? widget.trips as ItineraryStore
                : null,
          ),
        ),
      );
    } finally {
      _editorOpen = false;
      unawaited(_refreshPackingSummary());
      unawaited(_retainTravelReminders());
      unawaited(_consumeTravelTap());
    }
  }

  Future<void> _openStorage() async {
    final Object store = widget.trips;
    final storage = store is StorageInspectionStore ? store : null;
    final places = store is PlaceStore ? store : null;
    if (_editorOpen || storage == null || places == null) return;
    _editorOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => StoragePage(store: storage, places: places)),
      );
    } finally {
      _editorOpen = false;
      if (mounted) unawaited(_consumeTravelTap());
    }
  }

  Future<void> _openBackup() async {
    final Object store = widget.trips;
    if (store is! BackupStore || _editorOpen || _trips == null) return;
    _editorOpen = true;
    try {
      final changed = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => BackupPage(store: store, trips: _trips!),
        ),
      );
      if (mounted && changed == true) await _load();
    } finally {
      _editorOpen = false;
      unawaited(_consumeTravelTap());
    }
  }

  Future<void> _openIntegrations() async {
    final Object store = widget.trips;
    if (store is! ItineraryStore || _editorOpen || _trips == null) return;
    _editorOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => CalendarHandoffPage(store: store, trips: _trips!),
        ),
      );
    } finally {
      _editorOpen = false;
      unawaited(_consumeTravelTap());
    }
  }

  Future<void> _refreshPassportWidget() async {
    final Object store = widget.trips;
    if (!mounted || store is! PassportStore) return;
    if (_publishingPassport) {
      _passportRefreshPending = true;
      return;
    }
    _publishingPassport = true;
    _passportRefreshPending = false;
    try {
      if (await _passportWidget.enabled()) {
        final visits = await store.listPassportVisits();
        await _passportWidget.publish(visits.length);
      }
    } catch (_) {
      // Widgets are optional and must not block the travel app.
    } finally {
      _publishingPassport = false;
      if (mounted && _passportRefreshPending) {
        unawaited(_refreshPassportWidget());
      }
    }
  }

  Future<void> _openPassport() async {
    final Object store = widget.trips;
    if (store is! PassportStore || _editorOpen || _trips == null) return;
    _editorOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => PassportPage(store: store, trips: _trips!),
        ),
      );
    } finally {
      _editorOpen = false;
      unawaited(_refreshPassportWidget());
      unawaited(_consumeTravelTap());
    }
  }

  Future<void> _openHub(Trip trip) async {
    if (_editorOpen || _hubOpen || trip.id == null) return;
    _hubOpen = true;
    final store = widget.trips;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => TripHubPage(
            trip: trip,
            latest: () => _trips?.where((t) => t.id == trip.id).firstOrNull,
            edit: _edit,
            actions: [
              if (store is ItineraryStore)
                TripHubAction('Roteiro', 'calendar-blank', _openItinerary),
              if (store is FinanceStore)
                TripHubAction('Orçamento', 'wallet', _openFinance),
              if (store is ReservationStore)
                TripHubAction('Reservas', 'ticket', _openReservations),
              if (store is PackingStore)
                TripHubAction('Bagagem', 'suitcase-rolling', _openPacking),
              if (store is PlaceStore)
                TripHubAction('Lugares', 'map-pin', _openPlaces),
              if (store is DiaryStore)
                TripHubAction('Memórias', 'book-open', _openDiary),
            ],
            travel: store is TravelModeStore ? _openTravel : null,
            share: store is CollaborationStore ? _openCollaboration : null,
          ),
        ),
      );
    } finally {
      _hubOpen = false;
      if (mounted) unawaited(_consumeTravelTap());
    }
  }

  Widget _loadState() {
    if (_loadError) {
      return _Page(
        children: [
          const Text(
            'Não foi possível abrir as viagens. Os dados foram mantidos.',
          ),
          OutlinedButton(
            onPressed: _load,
            child: const Text('Tentar novamente'),
          ),
        ],
      );
    }
    return const Center(
      child: CircularProgressIndicator(semanticsLabel: 'Abrindo viagens'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final preferences = widget.preferences;
    final trips = _trips;
    final next = trips == null ? null : nextAdventure(trips, _today);
    return Scaffold(
      appBar: AppBar(title: Text(_labels[preferences.tab])),
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            if (widget.saving)
              const LinearProgressIndicator(semanticsLabel: 'Salvando'),
            if (widget.error != null)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  widget.error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            Expanded(
              child: IndexedStack(
                index: preferences.tab,
                children: [
                  if (trips == null)
                    _loadState()
                  else
                    _Page(
                      key: const PageStorageKey('home'),
                      children: [
                        Text(
                          'Próxima aventura',
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                        if (next != null)
                          TripSummary(
                            trip: next,
                            today: _today,
                            onOpen: () => _openHub(next),
                            packingProgress: _packingSummaryId == next.id
                                ? _packingSummary
                                : null,
                            highlight: true,
                          )
                        else ...[
                          Center(child: ClipRRect(borderRadius: BorderRadius.circular(24), child: Image.asset('assets/branding/miau-viagens-512.png', width: 104, height: 104, cacheWidth: 208, excludeFromSemantics: true))),
                          Text(
                            trips.isEmpty
                                ? 'Nenhuma viagem cadastrada.'
                                : 'Nenhuma próxima viagem com datas definidas.',
                          ),
                          FilledButton(
                            onPressed: () => _edit(),
                            child: const Text('Nova viagem'),
                          ),
                        ],
                        OutlinedButton(
                          onPressed: widget.saving
                              ? null
                              : () => widget.onChange(
                                  preferences.copyWith(tab: 1),
                                ),
                          child: const Text('Minhas viagens'),
                        ),
                        if (widget.trips is PassportStore)
                          OutlinedButton(
                            onPressed: _openPassport,
                            child: const Text('Meu passaporte'),
                          ),
                      ],
                    ),
                  if (trips == null)
                    _loadState()
                  else
                    TripsPage(
                      key: const PageStorageKey('trips'),
                      trips: trips,
                      today: _today,
                      onAdd: () => _edit(),
                      onOpen: _openHub,
                      onCollaboration: widget.trips is CollaborationStore
                          ? () => _openCollaboration()
                          : null,
                    ),
                  if (widget.trips is PlaceStore)
                    PlacesPage(
                      key: const PageStorageKey('explore'),
                      store: widget.trips as PlaceStore,
                      embedded: true,
                      revision: _placesRevision,
                    )
                  else
                    const _Page(
                      key: PageStorageKey('explore'),
                      children: [
                        _Empty(
                          title: 'Nenhum lugar salvo',
                          description: 'Mapas e favoritos indisponíveis neste armazenamento.',
                        ),
                      ],
                    ),
                  if (trips == null)
                    _loadState()
                  else if (widget.trips is DiaryStore)
                    DiaryIndex(
                      key: const PageStorageKey('diary'),
                      trips: trips,
                      open: _openDiary,
                    )
                  else
                    const _Page(
                      key: PageStorageKey('diary'),
                      children: [
                        _Empty(
                          title: 'Diário indisponível',
                          description:
                              'Este armazenamento não oferece o diário.',
                        ),
                      ],
                    ),
                  _Settings(
                    preferences: preferences,
                    palette: widget.palette,
                    saving: widget.saving,
                    onChange: widget.onChange,
                    onStorage: widget.trips is StorageInspectionStore && widget.trips is PlaceStore ? _openStorage : null,
                    onBackup: widget.trips is BackupStore && trips != null
                        ? _openBackup
                        : null,
                    onIntegrations:
                        widget.trips is ItineraryStore && trips != null
                        ? _openIntegrations
                        : null,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: _Footer(
        selected: preferences.tab,
        enabled: !widget.saving,
        onSelect: (tab) => widget.onChange(preferences.copyWith(tab: tab)),
      ),
    );
  }
}

class _Page extends StatelessWidget {
  const _Page({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return ListView(
      primary: false,
      padding: const EdgeInsets.all(20),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final child in children) ...[
                  child,
                  const SizedBox(height: 12),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.title, required this.description});

  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        Text(description),
      ],
    );
  }
}

class _Settings extends StatelessWidget {
  const _Settings({
    this.onBackup,
    this.onStorage,
    this.onIntegrations,
    required this.preferences,
    required this.palette,
    required this.saving,
    required this.onChange,
  });

  final Preferences preferences;
  final MiauPalette palette;
  final bool saving;
  final ValueChanged<Preferences> onChange;
  final VoidCallback? onBackup;
  final VoidCallback? onStorage;
  final VoidCallback? onIntegrations;

  @override
  Widget build(BuildContext context) {
    return _Page(
      key: const PageStorageKey('settings'),
      children: [
        const Text('Personalize o aplicativo e gerencie seus dados.'),
        ExpansionTile(
          key: const PageStorageKey('settings-appearance'),
          leading: const MiauGlyph('palette'),
          title: const Text('Aparência'),
          subtitle: Text(palette.label),
          childrenPadding: const EdgeInsets.all(12),
          children: [
            for (final mode in Appearance.values)
              Padding(
                padding: const EdgeInsets.only(bottom: MiauSpacing.buttonGap),
                child: _Choice(
                  label: switch (mode) {
                    Appearance.automatic => 'Automático',
                    Appearance.day => 'Diurno',
                    Appearance.night => 'Noturno',
                  },
                  selected: preferences.appearance == mode,
                  onPressed: saving
                      ? null
                      : () => onChange(preferences.copyWith(appearance: mode)),
                ),
              ),
            const Text('Paleta'),
            for (final value in MiauPalette.values)
              Padding(
                padding: const EdgeInsets.only(top: MiauSpacing.buttonGap),
                child: _Choice(
                  label: value.label,
                  selected: palette == value,
                  onPressed: saving
                      ? null
                      : () =>
                            onChange(preferences.copyWith(palette: value.name)),
                ),
              ),
          ],
        ),
        ExpansionTile(
          key: const PageStorageKey('settings-account'),
          maintainState: true,
          leading: const MiauGlyph('user-circle'),
          title: const Text('Conta e dados na nuvem'),
          childrenPadding: const EdgeInsets.all(12),
          children: const [CoverCloudSettings()],
        ),
        ExpansionTile(
          key: const PageStorageKey('settings-notifications'),
          leading: const MiauGlyph('bell'),
          title: const Text('Notificações'),
          subtitle: const Text('Categorias e precisão'),
          childrenPadding: const EdgeInsets.all(12),
          children: [
            const Text(
              'Os lembretes são definidos em cada viagem. Escolha as categorias permitidas no Android.',
            ),
            OutlinedButton(
              onPressed: () async {
                try {
                  await const TravelBridge().settings();
                } catch (_) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Ajustes do Android indisponíveis.'),
                      ),
                    );
                  }
                }
              },
              child: const Text('Ajustes de notificações do Android'),
            ),
            const TravelPrecisionCard(),
          ],
        ),
        const ExpansionTile(
          key: PageStorageKey('settings-privacy'),
          leading: MiauGlyph('shield-check'),
          title: Text('Privacidade e segurança'),
          subtitle: Text('Cofre, dados locais e compartilhamento'),
          childrenPadding: EdgeInsets.all(12),
          children: [
            ListTile(
              title: Text('Cofre protegido'),
              subtitle: Text(
                'Abra Reservas dentro da viagem para autenticar e consultar documentos.',
              ),
            ),
            ListTile(
              title: Text('Dados pessoais'),
              subtitle: Text(
                'As viagens pessoais ficam no aparelho. A conta e o compartilhamento são opcionais.',
              ),
            ),
            ListTile(
              title: Text('Backup cifrado'),
              subtitle: Text(
                'O arquivo portátil exige senha própria e não inclui cofre nem diário.',
              ),
            ),
            ListTile(
              title: Text('Termos e aviso de privacidade'),
              subtitle: Text(
                'Documentos oficiais ainda não publicados nesta versão.',
              ),
            ),
          ],
        ),
        if (onStorage != null)
          ListTile(leading: const MiauGlyph('database'), title: const Text('Armazenamento'), subtitle: const Text('Uso do banco, fotos, mapas e cache'), trailing: const MiauGlyph('caret-right'), onTap: onStorage),
        if (onBackup != null)
          ListTile(
            leading: const MiauGlyph('database'),
            title: const Text('Backup e restauração'),
            trailing: const MiauGlyph('caret-right'),
            onTap: onBackup,
          ),
        if (onIntegrations != null)
          ListTile(
            leading: const MiauGlyph('plugs'),
            title: const Text('Integrações'),
            trailing: const MiauGlyph('caret-right'),
            onTap: onIntegrations,
          ),
        ExpansionTile(
          key: const PageStorageKey('settings-updates'),
          leading: const MiauGlyph('download-simple'),
          title: const Text('Atualizações'),
          childrenPadding: const EdgeInsets.all(12),
          children: const [UpdateSettings()],
        ),
        const ExpansionTile(
          key: PageStorageKey('settings-about'),
          leading: MiauGlyph('info'),
          title: Text('Sobre'),
          childrenPadding: EdgeInsets.all(12),
          children: [
            Text('Dados pessoais neste aparelho · Conta opcional'),
            Text('Desenvolvido por: Clara Cavalcante'),
          ],
        ),
      ],
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.selected,
    required this.onPressed,
  });

  final String label;
  final bool selected;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      child: OutlinedButton(
        onPressed: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(selected ? '$label — selecionado' : label),
        ),
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer({
    required this.selected,
    required this.enabled,
    required this.onSelect,
  });

  final int selected;
  final bool enabled;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHigh,
      child: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final scaled = MediaQuery.textScalerOf(context).scale(12);
            final columns = scaled > 16 ? 3 : 5;
            final width = constraints.maxWidth / columns;
            return Wrap(
              alignment: WrapAlignment.center,
              children: [
                for (var index = 0; index < _labels.length; index++)
                  SizedBox(
                    width: width,
                    child: Semantics(
                      selected: selected == index,
                      child: TextButton(
                        key: ValueKey('tab-$index'),
                        onPressed: enabled ? () => onSelect(index) : null,
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 48),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 8,
                          ),
                          foregroundColor: selected == index
                              ? scheme.onPrimaryContainer
                              : scheme.onSurface,
                          backgroundColor: selected == index
                              ? scheme.primaryContainer
                              : null,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(_icons[index], size: 24),
                            const SizedBox(height: 4),
                            Text(
                              _labels[index],
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
