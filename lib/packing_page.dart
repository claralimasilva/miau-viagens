import 'package:material_ui/material_ui.dart';

import 'miau_glyph.dart';

import 'packing.dart';
import 'packing_drafts.dart';
import 'trips.dart';

class PackingPage extends StatefulWidget {
  const PackingPage({super.key, required this.trip, required this.store});

  final Trip trip;
  final PackingStore store;

  @override
  State<PackingPage> createState() => _PackingPageState();
}

class _PackingPageState extends State<PackingPage> {
  List<PackingItem>? _items;
  List<BagAllowance> _allowances = [];
  bool _busy = false;
  bool _editing = false;
  bool _pendingOnly = false;
  String? _traveler;
  BagKind? _bag;
  String? _volumeFilter;
  String? _error;
  List<BagAllowance> get _filteredVolumes => _allowances
      .where(
        (a) =>
            a.id != null &&
            (_traveler == null || a.traveler == _traveler) &&
            (_bag == null || a.bag == _bag),
      )
      .toList();
  int get _id => widget.trip.id!;

  List<String> get _people => {
    ...packingTravelers(widget.trip),
    for (final item in _items ?? <PackingItem>[]) item.traveler,
    for (final allowance in _allowances) allowance.traveler,
  }.toList();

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
      final items = await widget.store.listPacking(_id);
      final allowances = await widget.store.listAllowances(_id);
      if (mounted) {
        setState(() {
          _items = items;
          _allowances = allowances;
          if (_volumeFilter != null &&
              _volumeFilter!.isNotEmpty &&
              !_filteredVolumes.any((a) => a.id == _volumeFilter)) {
            _volumeFilter = null;
          }
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Não foi possível abrir a bagagem.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _change(PackingItem item, int count) async {
    if (_busy || _editing || count < 0 || count > item.quantity) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final updated = item.copyWith(packed: count);
      await widget.store.savePacking(_id, updated, editing: true);
      if (mounted) {
        setState(() {
          _items = [
            for (final old in _items!)
              if (old.id == updated.id) updated else old,
          ];
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Não foi possível marcar o item. Tente novamente.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit([PackingItem? initial]) async {
    if (_busy || _editing || _items == null) return;
    _editing = true;
    try {
      final result = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => _PackingEditor(
            initial: initial,
            drafts: packingDraftStore(widget.store),
            draftScope: packingTripDraftKey(
              _id,
              'item/${initial?.id ?? 'new'}',
            ),
            people: _people,
            existing: _items!,
            defaultTraveler:
                _filteredVolumes
                    .where((a) => a.id == _volumeFilter)
                    .firstOrNull
                    ?.traveler ??
                _traveler ??
                packingSelf,
            defaultBag:
                _filteredVolumes
                    .where((a) => a.id == _volumeFilter)
                    .firstOrNull
                    ?.bag ??
                _bag ??
                BagKind.undecided,
            defaultBagId: _filteredVolumes
                .where((a) => a.id == _volumeFilter)
                .firstOrNull
                ?.id,
            allowances: _allowances,
            save: (item) =>
                widget.store.savePacking(_id, item, editing: initial != null),
            remove: initial == null
                ? null
                : () => widget.store.deletePacking(_id, initial.id),
          ),
        ),
      );
      if (mounted && result == true) await _load();
    } finally {
      _editing = false;
    }
  }

  Future<void> _suggest() async {
    if (_busy || _editing || _items == null) return;
    _editing = true;
    try {
      final changed = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => _SuggestionsPage(
            trip: widget.trip,
            store: widget.store,
            existing: _items!,
            initialTraveler: _traveler ?? packingSelf,
          ),
        ),
      );
      if (mounted && changed == true) await _load();
    } finally {
      _editing = false;
    }
  }

  Future<void> _templates() async {
    if (_busy || _editing || _items == null) return;
    _editing = true;
    try {
      final changed = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => _TemplatesPage(
            trip: widget.trip,
            store: widget.store,
            items: _items!,
            initialTraveler: _traveler ?? packingSelf,
          ),
        ),
      );
      if (mounted && changed == true) await _load();
    } finally {
      _editing = false;
    }
  }

  Future<void> _limits() async {
    if (_busy || _editing || _items == null) return;
    _editing = true;
    try {
      await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => _AllowancePage(
            tripId: _id,
            store: widget.store,
            people: _people,
            items: _items!,
            initialTraveler: _traveler ?? packingSelf,
            initialBag: _bag == null || _bag == BagKind.undecided
                ? BagKind.carryOn
                : _bag!,
          ),
        ),
      );
      if (mounted) await _load();
    } finally {
      _editing = false;
    }
  }

  Widget _weightSummary() {
    final items = _items!;
    final pairs = <(String, BagKind, String?)>{
      for (final item in items)
        if (item.bag != BagKind.undecided)
          (item.traveler, item.bag, item.bagId),
      for (final limit in _allowances) (limit.traveler, limit.bag, limit.id),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Peso por mala', style: Theme.of(context).textTheme.titleMedium),
        const Text(
          'Inclui o peso da mala vazia informado. Itens sem peso não entram na soma.',
        ),
        if (pairs.isEmpty)
          const Text('Defina uma bagagem para calcular o peso.'),
        for (final pair in pairs)
          if ((_traveler == null || pair.$1 == _traveler) &&
              (_bag == null || pair.$2 == _bag) &&
              (_volumeFilter == null || (pair.$3 ?? '') == _volumeFilter))
            _weightCard(pair.$1, pair.$2, pair.$3),
        if (items.any((i) => i.bag == BagKind.undecided))
          const Text('Há itens ainda sem bagagem definida.'),
      ],
    );
  }

  Widget _weightCard(String traveler, BagKind bag, String? bagId) {
    final allowance = _allowances
        .where((a) => a.traveler == traveler && a.bag == bag && a.id == bagId)
        .firstOrNull;
    final weight = BagWeight(
      _items!.where(
        (i) => i.traveler == traveler && i.bag == bag && i.bagId == bagId,
      ),
      allowance: allowance,
    );
    final limit = allowance?.limitGrams;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              travelerLabel(traveler),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            Text("${bag.label} · ${allowance?.label ?? 'Sem mala individual'}"),
            Text(
              'Previsto: ${_kg(weight.planned)} kg • Guardado: ${_kg(weight.packed)} kg',
            ),
            if (weight.unknown > 0)
              Text('${weight.unknown} unidade(s) sem peso; total parcial.'),
            if (limit != null) ...[
              Text('Limite informado: ${_kg(limit)} kg'),
              LinearProgressIndicator(
                value: (weight.planned / limit).clamp(0.0, 1.0).toDouble(),
              ),
              if (weight.exceeds)
                Text(
                  'Peso conhecido acima do limite',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                )
              else if (!weight.complete)
                const Text('Não é possível confirmar se está dentro do limite.')
              else
                Text('Margem: ${_kg(limit - weight.planned)} kg'),
            ] else
              const Text('Limite não informado.'),
          ],
        ),
      ),
    );
  }

  Widget _itemCard(PackingItem item) {
    final done = item.packed == item.quantity;
    return Card(
      key: ValueKey(item.id),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(item.name),
              subtitle: Text(
                '${travelerLabel(item.traveler)} · ${item.bag.label}${item.bagId == null ? '' : ' · ${_allowances.where((a) => a.id == item.bagId).firstOrNull?.name ?? 'Mala indisponível'}'}',
              ),
              value: done
                  ? true
                  : item.packed == 0
                  ? false
                  : null,
              tristate: true,
              onChanged: _busy
                  ? null
                  : (_) => _change(item, done ? 0 : item.quantity),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                IconButton(
                  tooltip: 'Retirar uma unidade',
                  onPressed: _busy || item.packed == 0
                      ? null
                      : () => _change(item, item.packed - 1),
                  icon: const MiauGlyph('minus-circle'),
                ),
                Text('${item.packed}/${item.quantity}'),
                IconButton(
                  tooltip: 'Guardar uma unidade',
                  onPressed: _busy || done
                      ? null
                      : () => _change(item, item.packed + 1),
                  icon: const MiauGlyph('plus-circle'),
                ),
                TextButton(
                  onPressed: _busy ? null : () => _edit(item),
                  child: const Text('Editar'),
                ),
              ],
            ),
            if (item.grams != null) Text('${item.grams} g por unidade'),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = _items ?? <PackingItem>[];
    final progress = PackingProgress(all);
    final visible = all
        .where(
          (item) =>
              (_traveler == null || item.traveler == _traveler) &&
              (_bag == null || item.bag == _bag) &&
              (_volumeFilter == null || (item.bagId ?? '') == _volumeFilter) &&
              (!_pendingOnly || item.packed < item.quantity),
        )
        .toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Bagagem e checklist')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              widget.trip.title,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: _busy || _items == null ? null : () => _edit(),
              child: const Text('Adicionar item'),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                TextButton(
                  onPressed: _busy || _items == null ? null : _suggest,
                  child: const Text('Sugestões inteligentes'),
                ),
                TextButton(
                  onPressed: _busy || _items == null ? null : _templates,
                  child: const Text('Modelos'),
                ),
                TextButton(
                  onPressed: _busy || _items == null ? null : _limits,
                  child: const Text('Malas e limites'),
                ),
              ],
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
            if (_items != null) ...[
              const SizedBox(height: 8),
              Text(
                progress.total == 0
                    ? 'Nenhum item cadastrado'
                    : '${progress.packed} de ${progress.total} unidades guardadas',
              ),
              if (progress.fraction != null)
                LinearProgressIndicator(value: progress.fraction),
              const SizedBox(height: 12),
              ExpansionTile(
                key: const PageStorageKey('packing-filters'),
                title: const Text('Filtros da bagagem'),
                subtitle: Text(
                  '${visible.length} item(ns) · ${_pendingOnly ? 'Pendentes' : 'Todos'}',
                ),
                children: [
                  _packingSelect<String>(
                    'Viajante',
                    _traveler ?? '',
                    ['', ..._people],
                    (value) => value.isEmpty ? 'Todos' : travelerLabel(value),
                    (value) => setState(() {
                      _traveler = value.isEmpty ? null : value;
                      _volumeFilter = null;
                    }),
                  ),
                  _packingSelect<String>(
                    'Bagagem',
                    _bag?.name ?? '',
                    ['', ...BagKind.values.map((b) => b.name)],
                    (value) => value.isEmpty
                        ? 'Todas'
                        : BagKind.values.byName(value).label,
                    (value) => setState(() {
                      _bag = value.isEmpty
                          ? null
                          : BagKind.values.byName(value);
                      _volumeFilter = null;
                    }),
                  ),
                  if (_filteredVolumes.isNotEmpty)
                    _packingSelect<String>(
                      'Mala individual',
                      _volumeFilter ?? 'all',
                      ['all', '', ..._filteredVolumes.map((a) => a.id!)],
                      (v) => v == 'all'
                          ? 'Todas'
                          : v.isEmpty
                          ? 'Sem mala individual'
                          : _filteredVolumes.singleWhere((a) => a.id == v).name,
                      (v) =>
                          setState(() => _volumeFilter = v == 'all' ? null : v),
                    ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Só itens pendentes'),
                    value: _pendingOnly,
                    onChanged: (value) => setState(() => _pendingOnly = value),
                  ),
                ],
              ),
              if (visible.isEmpty) const Text('Nenhum item neste filtro.'),
              for (final category in PackingCategory.values)
                if (visible.any((item) => item.category == category)) ...[
                  const SizedBox(height: 12),
                  Text(
                    category.label,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  for (final item in visible.where(
                    (item) => item.category == category,
                  ))
                    _itemCard(item),
                ],
              const SizedBox(height: 20),
              _weightSummary(),
            ],
          ],
        ),
      ),
    );
  }
}

String _kg(int grams) => (grams / 1000).toStringAsFixed(3).replaceAll('.', ',');

Widget _packingSelect<T>(
  String label,
  T value,
  List<T> values,
  String Function(T) title,
  ValueChanged<T>? change,
) => Padding(
  padding: const EdgeInsets.only(bottom: 12),
  child: InputDecorator(
    decoration: InputDecoration(labelText: label),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<T>(
        isExpanded: true,
        itemHeight: null,
        value: value,
        items: [
          for (final option in values)
            DropdownMenuItem<T>(value: option, child: Text(title(option))),
        ],
        onChanged: change == null
            ? null
            : (value) {
                if (value != null) change(value);
              },
      ),
    ),
  ),
);

Future<bool> _packingConfirm(
  BuildContext context,
  String title,
  String detail,
) async =>
    await showDialog<bool>(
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
            child: const Text('Confirmar'),
          ),
        ],
      ),
    ) ??
    false;

class _PackingEditor extends StatefulWidget {
  const _PackingEditor({
    required this.initial,
    required this.people,
    required this.existing,
    required this.defaultTraveler,
    required this.defaultBag,
    required this.save,
    this.remove,
    this.allowances = const [],
    this.defaultBagId,
    this.drafts,
    this.draftScope = '',
  });

  final PackingItem? initial;
  final PackingDraftStore? drafts;
  final String draftScope;
  final List<String> people;
  final List<PackingItem> existing;
  final String defaultTraveler;
  final BagKind defaultBag;
  final String? defaultBagId;
  final List<BagAllowance> allowances;
  final Future<void> Function(PackingItem) save;
  final Future<void> Function()? remove;

  @override
  State<_PackingEditor> createState() => _PackingEditorState();
}

class _PackingEditorState extends State<_PackingEditor>
    with PackingDraftForm<_PackingEditor> {
  late String _id = widget.initial?.id ?? packingId();
  late final _name = TextEditingController(text: widget.initial?.name);
  late final _quantity = TextEditingController(
    text: (widget.initial?.quantity ?? 1).toString(),
  );
  late final _packed = TextEditingController(
    text: (widget.initial?.packed ?? 0).toString(),
  );
  late final _grams = TextEditingController(
    text: widget.initial?.grams?.toString(),
  );
  late final _notes = TextEditingController(text: widget.initial?.notes);
  late String _traveler = widget.initial?.traveler ?? widget.defaultTraveler;
  late PackingCategory _category =
      widget.initial?.category ?? PackingCategory.other;
  late BagKind _bag = widget.initial?.bag ?? widget.defaultBag;
  late String? _bagId = widget.initial == null
      ? widget.defaultBagId
      : widget.initial!.bagId;
  List<BagAllowance> get _volumes => widget.allowances
      .where((a) => a.id != null && a.bag == _bag && a.traveler == _traveler)
      .toList();
  bool _busy = false;
  bool _allowPop = false;
  bool _confirming = false;
  String? _error;

  @override
  PackingDraftStore? get draftStore => widget.drafts;
  @override
  String get draftKey => widget.draftScope;

  @override
  Map<String, dynamic> snapshotDraft() => {
    'id': _id,
    'name': _name.text,
    'quantity': _quantity.text,
    'packed': _packed.text,
    'grams': _grams.text,
    'notes': _notes.text,
    'traveler': _traveler,
    'category': _category.name,
    'bag': _bag.name,
    'bagId': _bagId,
  };

  @override
  void restoreDraft(Map<String, dynamic> fields) {
    final id = fields['id'] as String;
    final traveler = fields['traveler'] as String;
    final category = PackingCategory.values.byName(
      fields['category'] as String,
    );
    final bag = BagKind.values.byName(fields['bag'] as String);
    final bagId = fields['bagId'] as String?;
    if (bagId != null &&
        !widget.allowances.any(
          (a) => a.id == bagId && a.traveler == traveler && a.bag == bag,
        )) {
      throw StateError('Mala do rascunho indisponível');
    }
    if (!validPackingId(id) ||
        (widget.initial != null && id != widget.initial!.id) ||
        !validTraveler(traveler) ||
        !widget.people.contains(traveler)) {
      throw StateError('Identidade inválida');
    }
    final name = fields['name'] as String;
    final quantity = fields['quantity'] as String;
    final packed = fields['packed'] as String;
    final grams = fields['grams'] as String;
    final notes = fields['notes'] as String;
    _id = id;
    _name.text = name;
    _quantity.text = quantity;
    _packed.text = packed;
    _grams.text = grams;
    _notes.text = notes;
    _traveler = traveler;
    _category = category;
    _bag = bag;
    _bagId = bagId;
  }

  Future<void> _discard() async {
    setState(() => _busy = true);
    try {
      await discardDraft();
      if (mounted) _finish(false);
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Não foi possível descartar o rascunho.';
        });
      }
    }
  }

  @override
  void dispose() {
    for (final controller in [_name, _quantity, _packed, _grams, _notes]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _finish(bool changed) {
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop(changed);
    });
  }

  Future<void> _save() async {
    if (_busy || _confirming) return;
    final quantity = int.tryParse(_quantity.text.trim());
    final packed = int.tryParse(_packed.text.trim());
    final grams = int.tryParse(_grams.text.trim());
    if (quantity == null ||
        packed == null ||
        (_grams.text.trim().isNotEmpty && grams == null)) {
      setState(
        () => _error =
            'Use números inteiros nas quantidades e no peso em gramas.',
      );
      return;
    }
    final item = PackingItem(
      id: _id,
      name: _name.text.trim(),
      traveler: _traveler,
      category: _category,
      bag: _bag,
      bagId: _bagId,
      quantity: quantity,
      packed: packed,
      grams: grams,
      notes: _notes.text.trim(),
    );
    final error = item.validate();
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    if (widget.existing.any(
      (old) => old.id != item.id && old.dedupKey == item.dedupKey,
    )) {
      setState(
        () => _error = 'Já existe um item com esse nome para este viajante. Edite o existente.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await commitDraft(() => widget.save(item));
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
    if (_busy || _confirming || widget.remove == null) return;
    _confirming = true;
    final confirmed = await _packingConfirm(
      context,
      'Excluir item?',
      'O item será removido desta lista.',
    );
    _confirming = false;
    if (!confirmed || !mounted) return;
    setState(() => _busy = true);
    try {
      await commitDraft(widget.remove!);
      if (mounted) _finish(true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Não foi possível excluir o item.';
        });
      }
    }
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    int? limit,
    bool number = false,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: controller,
      enabled: !_busy,
      maxLength: limit,
      keyboardType: number ? TextInputType.number : TextInputType.text,
      textInputAction: TextInputAction.next,
      decoration: InputDecoration(labelText: label),
      onChanged: (_) => setState(draftChanged),
    ),
  );

  @override
  Widget build(BuildContext context) => draftGuard(
    PopScope<bool>(
      canPop: _allowPop || (!draftDirty && !_busy),
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _busy || _confirming) return;
        _confirming = true;
        final confirmed = await _packingConfirm(
          context,
          'Descartar alterações?',
          'O item ainda não foi salvo.',
        );
        _confirming = false;
        if (confirmed && mounted) await _discard();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.initial == null ? 'Novo item' : 'Editar item'),
        ),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                draftNotice(),
                _field(_name, 'Nome do item', limit: 120),
                _packingSelect<String>(
                  'Viajante',
                  _traveler,
                  widget.people,
                  travelerLabel,
                  _busy
                      ? null
                      : (v) => setState(() {
                          _traveler = v;
                          _bagId = null;
                          draftChanged();
                        }),
                ),
                _packingSelect<PackingCategory>(
                  'Categoria',
                  _category,
                  PackingCategory.values,
                  (v) => v.label,
                  _busy
                      ? null
                      : (v) => setState(() {
                          _category = v;
                          draftChanged();
                        }),
                ),
                _packingSelect<BagKind>(
                  'Bagagem',
                  _bag,
                  BagKind.values,
                  (v) => v.label,
                  _busy
                      ? null
                      : (v) => setState(() {
                          _bag = v;
                          _bagId = null;
                          draftChanged();
                        }),
                ),
                if (_volumes.isNotEmpty)
                  _packingSelect<String>(
                    'Mala individual',
                    _volumes.any((a) => a.id == _bagId) ? _bagId! : '',
                    ['', ..._volumes.map((a) => a.id!)],
                    (v) => v.isEmpty
                        ? 'Sem mala individual'
                        : _volumes.singleWhere((a) => a.id == v).name,
                    _busy
                        ? null
                        : (v) => setState(() {
                            _bagId = v.isEmpty ? null : v;
                            draftChanged();
                          }),
                  ),
                _field(_quantity, 'Quantidade', number: true),
                _field(_packed, 'Quantidade guardada', number: true),
                _field(
                  _grams,
                  'Peso unitário em gramas (opcional)',
                  number: true,
                ),
                _field(_notes, 'Observações (sem dados sensíveis)', limit: 500),
                if (_error != null)
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                if (_busy) const LinearProgressIndicator(),
                FilledButton(
                  onPressed: _busy ? null : _save,
                  child: const Text('Salvar item'),
                ),
                if (widget.remove != null)
                  TextButton(
                    onPressed: _busy ? null : _delete,
                    child: const Text('Excluir item'),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _AllowancePage extends StatefulWidget {
  const _AllowancePage({
    required this.tripId,
    required this.store,
    required this.people,
    required this.items,
    required this.initialTraveler,
    required this.initialBag,
  });
  final int tripId;
  final PackingStore store;
  final List<String> people;
  final List<PackingItem> items;
  final String initialTraveler;
  final BagKind initialBag;

  @override
  State<_AllowancePage> createState() => _AllowancePageState();
}

class _AllowancePageState extends State<_AllowancePage> {
  List<BagAllowance>? _allowances;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final values = await widget.store.listAllowances(widget.tripId);
      if (mounted) setState(() => _allowances = values);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Não foi possível carregar as malas.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit([BagAllowance? initial]) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => _VolumeEditor(
            tripId: widget.tripId,
            store: widget.store,
            initial: initial,
            existing: _allowances ?? [],
            people: widget.people,
            initialTraveler: widget.initialTraveler,
            initialBag: widget.initialBag,
          ),
        ),
      );
      if (mounted) await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(BagAllowance allowance) async {
    if (_busy || allowance.id == null || widget.items.any(allowance.matches)) {
      return;
    }
    final store = widget.store;
    if (store is! PackingVolumeStore) return;
    setState(() => _busy = true);
    try {
      if (await _packingConfirm(
            context,
            'Excluir mala?',
            'A mala está vazia. O checklist não será alterado.',
          ) &&
          mounted) {
        await (store as PackingVolumeStore).deleteVolume(
          widget.tripId,
          allowance.id!,
        );
        if (mounted) await _load();
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Não foi possível excluir a mala.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Malas e limites')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Cadastre cada mala separadamente. Depois, atribua os itens do checklist à mala desejada. Informe o limite confirmado com a companhia.',
          ),
          FilledButton(
            onPressed: _busy || _allowances == null ? null : () => _edit(),
            child: const Text('Adicionar mala'),
          ),
          if (_busy) const LinearProgressIndicator(),
          if (_error != null) ...[
            Text(_error!),
            TextButton(
              onPressed: _busy ? null : _load,
              child: const Text('Tentar novamente'),
            ),
          ],
          if (_allowances?.isEmpty == true)
            const Text('Nenhuma mala cadastrada.'),
          for (final a in _allowances ?? <BagAllowance>[])
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      a.label,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text('${travelerLabel(a.traveler)} · ${a.bag.label}'),
                    Text('Tara: ${_kg(a.emptyGrams)} kg'),
                    Text(
                      'Peso previsto: ${_kg(BagWeight(widget.items.where(a.matches), allowance: a).planned)} kg',
                    ),
                    if (!BagWeight(
                      widget.items.where(a.matches),
                      allowance: a,
                    ).complete)
                      const Text('Total parcial: há itens sem peso.'),
                    if (BagWeight(
                      widget.items.where(a.matches),
                      allowance: a,
                    ).exceeds)
                      Text(
                        'Peso conhecido acima do limite',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    Text(
                      a.limitGrams == null
                          ? 'Sem limite informado'
                          : 'Limite: ${_kg(a.limitGrams!)} kg',
                    ),
                    if (a.id == null)
                      const Text(
                        'Limite agregado anterior; vale apenas para itens sem mala individual.',
                      ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        TextButton(
                          onPressed: _busy ? null : () => _edit(a),
                          child: const Text('Editar'),
                        ),
                        if (a.id != null && widget.store is PackingVolumeStore)
                          TextButton(
                            onPressed: _busy || widget.items.any(a.matches)
                                ? null
                                : () => _delete(a),
                            child: const Text('Excluir mala'),
                          ),
                      ],
                    ),
                    if (a.id != null && widget.items.any(a.matches))
                      const Text('Retire os itens antes de excluir.'),
                  ],
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

class _VolumeEditor extends StatefulWidget {
  const _VolumeEditor({
    required this.tripId,
    required this.store,
    required this.initial,
    required this.existing,
    required this.people,
    required this.initialTraveler,
    required this.initialBag,
  });
  final int tripId;
  final PackingStore store;
  final BagAllowance? initial;
  final List<BagAllowance> existing;
  final List<String> people;
  final String initialTraveler;
  final BagKind initialBag;
  @override
  State<_VolumeEditor> createState() => _VolumeEditorState();
}

class _VolumeEditorState extends State<_VolumeEditor>
    with PackingDraftForm<_VolumeEditor> {
  late String? _volumeId = widget.initial == null
      ? packingId()
      : widget.initial!.id;
  late String _traveler = widget.initial?.traveler ?? widget.initialTraveler;
  late BagKind _bag = widget.initial?.bag ?? widget.initialBag;
  late final _name = TextEditingController(text: widget.initial?.name ?? '');
  late final _limit = TextEditingController(
    text: widget.initial?.limitGrams == null
        ? ''
        : _kg(widget.initial!.limitGrams!),
  );
  late final _empty = TextEditingController(
    text: _kg(widget.initial?.emptyGrams ?? 0),
  );
  bool _busy = false;
  String? _error;

  bool _allowPop = false;
  bool _confirming = false;
  @override
  PackingDraftStore? get draftStore => packingDraftStore(widget.store);
  @override
  String get draftKey => packingTripDraftKey(
    widget.tripId,
    widget.initial == null
        ? 'volume/new'
        : 'volume/${widget.initial!.id ?? 'legacy/${Uri.encodeComponent(widget.initial!.traveler)}/${widget.initial!.bag.name}'}',
  );
  @override
  Map<String, dynamic> snapshotDraft() => {
    'id': _volumeId,
    'name': _name.text,
    'traveler': _traveler,
    'bag': _bag.name,
    'limit': _limit.text,
    'empty': _empty.text,
  };
  @override
  void restoreDraft(Map<String, dynamic> fields) {
    final id = fields['id'] as String?;
    final traveler = fields['traveler'] as String;
    final bag = BagKind.values.byName(fields['bag'] as String);
    final name = fields['name'] as String;
    final limit = fields['limit'] as String;
    final empty = fields['empty'] as String;
    if ((widget.initial == null && (id == null || !validPackingId(id))) ||
        (widget.initial != null &&
            (widget.initial!.id != id ||
                widget.initial!.bag != bag ||
                widget.initial!.traveler != traveler)) ||
        !widget.people.contains(traveler) ||
        bag == BagKind.undecided) {
      throw StateError('Identidade da mala inválida');
    }
    _volumeId = id;
    _traveler = traveler;
    _bag = bag;
    _name.text = name;
    _limit.text = limit;
    _empty.text = empty;
  }

  void _finish(bool changed) {
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop(changed);
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _limit.dispose();
    _empty.dispose();
    super.dispose();
  }

  int? _parse(String input) {
    final value = input.trim().replaceAll(',', '.');
    if (!RegExp(r'^\d{1,3}(\.\d{1,3})?$').hasMatch(value)) return null;
    final parts = value.split('.');
    return int.parse(parts.first) * 1000 +
        (parts.length == 1 ? 0 : int.parse(parts[1].padRight(3, '0')));
  }

  Future<void> _save() async {
    if (_busy || _confirming) return;
    final limit = _parse(_limit.text);
    final empty = _parse(_empty.text);
    if ((_limit.text.trim().isNotEmpty && limit == null) || empty == null) {
      setState(
        () => _error = 'Informe pesos em kg, com até três casas decimais.',
      );
      return;
    }
    final allowance = BagAllowance(
      id: _volumeId,
      name: _volumeId == null ? '' : _name.text.trim(),
      traveler: _traveler,
      bag: _bag,
      limitGrams: limit,
      emptyGrams: empty,
    );
    if (!allowance.valid) {
      setState(() => _error = 'Confira o nome, limite e peso da mala.');
      return;
    }
    if (allowance.id != null &&
        widget.existing.any(
          (a) =>
              a.id != null &&
              a.id != allowance.id &&
              a.traveler == allowance.traveler &&
              a.bag == allowance.bag &&
              itemNameKey(a.name) == itemNameKey(allowance.name),
        )) {
      setState(
        () =>
            _error = 'Já existe uma mala com esse nome neste tipo e viajante.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await commitDraft(
        () => widget.store.saveAllowance(widget.tripId, allowance),
      );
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

  @override
  Widget build(BuildContext context) => draftGuard(
    PopScope<bool>(
      canPop: _allowPop || (!draftDirty && !_busy),
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _busy || _confirming) return;
        _confirming = true;
        final ok = await _packingConfirm(
          context,
          'Descartar alterações?',
          'A mala ainda não foi salva.',
        );
        _confirming = false;
        if (!ok || !mounted) return;
        setState(() => _busy = true);
        try {
          await discardDraft();
          if (mounted) _finish(false);
        } catch (_) {
          if (mounted) {
            setState(() {
              _busy = false;
              _error = 'Não foi possível descartar o rascunho.';
            });
          }
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.initial == null ? 'Nova mala' : 'Editar mala'),
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              draftNotice(),
              if (_volumeId != null)
                TextField(
                  controller: _name,
                  onChanged: (_) => setState(draftChanged),
                  enabled: !_busy,
                  maxLength: 80,
                  decoration: const InputDecoration(
                    labelText: 'Nome da mala',
                    hintText: 'Ex.: Mala azul',
                  ),
                ),
              _packingSelect<String>(
                'Viajante',
                _traveler,
                widget.people,
                travelerLabel,
                _busy || widget.initial != null
                    ? null
                    : (v) => setState(() {
                        _traveler = v;
                        draftChanged();
                      }),
              ),
              _packingSelect<BagKind>(
                'Bagagem',
                _bag,
                BagKind.values.where((b) => b != BagKind.undecided).toList(),
                (v) => v.label,
                _busy || widget.initial != null
                    ? null
                    : (v) => setState(() {
                        _bag = v;
                        draftChanged();
                      }),
              ),
              TextField(
                controller: _limit,
                onChanged: (_) => setState(draftChanged),
                enabled: !_busy,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Limite em kg (opcional)',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _empty,
                onChanged: (_) => setState(draftChanged),
                enabled: !_busy,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Peso da mala vazia em kg',
                ),
              ),
              if (_error != null) Text(_error!),
              if (_busy) const LinearProgressIndicator(),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _busy ? null : _save,
                child: const Text('Salvar mala'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _SuggestionsPage extends StatefulWidget {
  const _SuggestionsPage({
    required this.trip,
    required this.store,
    required this.existing,
    required this.initialTraveler,
  });
  final Trip trip;
  final PackingStore store;
  final List<PackingItem> existing;
  final String initialTraveler;

  @override
  State<_SuggestionsPage> createState() => _SuggestionsPageState();
}

class _SuggestionsPageState extends State<_SuggestionsPage>
    with PackingDraftForm<_SuggestionsPage> {
  late String _traveler = widget.initialTraveler;
  TripStyle _style = TripStyle.general;
  PackingClimate _climate = PackingClimate.unknown;
  late final _days = TextEditingController(
    text: tripDays(widget.trip)?.toString() ?? '',
  );
  List<PackingItem>? _candidates;
  final _selected = <String>{};
  bool _busy = false;
  bool _allowPop = false;
  bool _leaving = false;
  String? _error;

  @override
  PackingDraftStore? get draftStore => packingDraftStore(widget.store);
  @override
  String get draftKey => packingTripDraftKey(widget.trip.id!, 'suggestions');

  Map<String, dynamic> _snapshotWith(List<PackingItem>? candidates) => {
    'traveler': _traveler,
    'style': _style.name,
    'climate': _climate.name,
    'days': _days.text,
    'candidates': candidates?.map((item) => item.toJson()).toList(),
    'selected': _selected.toList(),
  };

  @override
  Map<String, dynamic> snapshotDraft() => _snapshotWith(_candidates);

  @override
  void restoreDraft(Map<String, dynamic> fields) {
    final traveler = fields['traveler'] as String;
    final style = TripStyle.values.byName(fields['style'] as String);
    final climate = PackingClimate.values.byName(fields['climate'] as String);
    final days = fields['days'] as String;
    final candidates = (fields['candidates'] as List?)
        ?.map(
          (value) =>
              PackingItem.fromJson(Map<String, dynamic>.from(value as Map)),
        )
        .toList();
    final selected = Set<String>.from(fields['selected'] as List);
    if (!validTraveler(traveler) ||
        (candidates?.length ?? 0) > 500 ||
        (candidates?.any(
              (item) =>
                  item.validate() != null ||
                  item.traveler != traveler ||
                  item.packed != 0 ||
                  item.bagId != null,
            ) ??
            false) ||
        !selected.every(
          (id) => candidates?.any((item) => item.id == id) ?? false,
        )) {
      throw StateError('Sugestões inválidas');
    }
    _traveler = traveler;
    _style = style;
    _climate = climate;
    _days.text = days;
    _candidates = candidates;
    _selected
      ..clear()
      ..addAll(selected);
  }

  Future<void> _discard() async {
    if (_busy || _leaving) return;
    _leaving = true;
    try {
      if (!await _packingConfirm(
        context,
        'Descartar sugestões?',
        'A seleção ainda não foi adicionada.',
      )) {
        return;
      }
      if (!mounted) return;
      setState(() => _busy = true);
      await discardDraft();
      if (!mounted) return;
      setState(() => _allowPop = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).pop(false);
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Não foi possível descartar o rascunho.';
        });
      }
    } finally {
      _leaving = false;
    }
  }

  @override
  void dispose() {
    _days.dispose();
    super.dispose();
  }

  void _invalidate() {
    _candidates = null;
    _selected.clear();
    _error = null;
    draftChanged();
  }

  void _generate() {
    final days = int.tryParse(_days.text.trim());
    if (_days.text.trim().isNotEmpty &&
        (days == null || days < 1 || days > 36600)) {
      setState(() => _error = 'Informe uma duração válida em dias.');
      return;
    }
    final candidates = newPackingItems(
      widget.existing,
      packingSuggestions(
        widget.trip,
        _traveler,
        _style,
        _climate,
        daysOverride: days,
      ),
    );
    setState(() {
      _candidates = candidates;
      _selected
        ..clear()
        ..addAll(candidates.map((item) => item.id));
      _error = null;
      draftChanged();
    });
  }

  Future<void> _editCandidate(PackingItem initial) async {
    if (_busy) return;
    setState(() => _busy = true);
    List<PackingItem>? saved;
    try {
      await flushDraft();
      if (!mounted) return;
      final changed = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => _PackingEditor(
            initial: initial,
            drafts: draftStore,
            draftScope: '$draftKey/item/${initial.id}',
            people: [_traveler],
            existing: [...widget.existing, ..._candidates!],
            defaultTraveler: _traveler,
            defaultBag: initial.bag,
            save: (item) async {
              final next = [
                for (final old in _candidates!)
                  if (old.id == item.id) item.copyWith(packed: 0) else old,
              ];
              await persistDraftSnapshot(_snapshotWith(next));
              saved = next;
            },
          ),
        ),
      );
      if (mounted && changed == true && saved != null) {
        setState(() {
          _candidates = saved;
          draftDirty = true;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Não foi possível guardar a seleção.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add() async {
    if (_busy || _selected.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final added = await commitDraft(
        () => widget.store.importPacking(
          widget.trip.id!,
          _candidates!.where((item) => _selected.contains(item.id)).toList(),
        ),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '$added item(ns) adicionado(s). Itens existentes foram mantidos.',
          ),
        ),
      );
      setState(() {
        _busy = false;
        _allowPop = true;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).pop(added > 0);
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Não foi possível adicionar a seleção. Nenhum item foi substituído.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => draftGuard(
    PopScope<bool>(
      canPop: _allowPop || (!_busy && !draftDirty),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _discard();
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Sugestões inteligentes')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              draftNotice(),
              const Text(
                'Escolha o contexto e revise as sugestões antes de adicionar. Nenhuma previsão meteorológica ou franquia é presumida.',
              ),
              const SizedBox(height: 12),
              _packingSelect<String>(
                'Viajante',
                _traveler,
                {...packingTravelers(widget.trip), _traveler}.toList(),
                travelerLabel,
                _busy
                    ? null
                    : (v) => setState(() {
                        _traveler = v;
                        _invalidate();
                      }),
              ),
              _packingSelect<TripStyle>(
                'Tipo de viagem',
                _style,
                TripStyle.values,
                (v) => v.label,
                _busy
                    ? null
                    : (v) => setState(() {
                        _style = v;
                        _invalidate();
                      }),
              ),
              _packingSelect<PackingClimate>(
                'Clima conhecido',
                _climate,
                PackingClimate.values,
                (v) => v.label,
                _busy
                    ? null
                    : (v) => setState(() {
                        _climate = v;
                        _invalidate();
                      }),
              ),
              TextField(
                controller: _days,
                enabled: !_busy,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Duração em dias (opcional)',
                ),
                onChanged: (_) => setState(_invalidate),
              ),
              const SizedBox(height: 8),
              const Text(
                'Roupas sugeridas para até sete dias entre lavagens. Sem duração informada, o modelo considera um dia. Ajuste conforme sua necessidade.',
              ),
              FilledButton(
                onPressed: _busy ? null : _generate,
                child: const Text('Gerar sugestões'),
              ),
              if (_candidates != null) ...[
                const SizedBox(height: 8),
                Text(
                  '${_selected.length} de ${_candidates!.length} itens selecionados.',
                ),
                if (_candidates!.isEmpty)
                  const Text(
                    'Todos os itens sugeridos já existem para este viajante.',
                  ),
                for (final item in _candidates!)
                  Card(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        CheckboxListTile(
                          title: Text(item.name),
                          subtitle: Text(
                            'Quantidade: ${item.quantity} • ${item.category.label}',
                          ),
                          value: _selected.contains(item.id),
                          onChanged: _busy
                              ? null
                              : (v) => setState(() {
                                  if (v == true) {
                                    _selected.add(item.id);
                                  } else {
                                    _selected.remove(item.id);
                                  }
                                  draftChanged();
                                }),
                        ),
                        if (item.notes.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Text(item.notes),
                          ),
                        TextButton(
                          onPressed: _busy ? null : () => _editCandidate(item),
                          child: const Text('Ajustar sugestão'),
                        ),
                      ],
                    ),
                  ),
                FilledButton(
                  onPressed: _busy || _selected.isEmpty ? null : _add,
                  child: Text('Adicionar ${_selected.length} selecionado(s)'),
                ),
              ],
              if (_busy) const LinearProgressIndicator(),
              if (_error != null) Text(_error!),
            ],
          ),
        ),
      ),
    ),
  );
}

PackingItem _templateCopy(
  PackingItem item, {
  String traveler = packingSelf,
  bool newId = false,
}) => PackingItem(
  id: newId ? packingId() : item.id,
  name: item.name,
  traveler: traveler,
  category: item.category,
  bag: item.bag,
  quantity: item.quantity,
  grams: item.grams,
  notes: item.notes,
);

class _TemplatesPage extends StatefulWidget {
  const _TemplatesPage({
    required this.trip,
    required this.store,
    required this.items,
    required this.initialTraveler,
  });
  final Trip trip;
  final PackingStore store;
  final List<PackingItem> items;
  final String initialTraveler;

  @override
  State<_TemplatesPage> createState() => _TemplatesPageState();
}

class _TemplatesPageState extends State<_TemplatesPage> {
  List<PackingTemplate>? _models;
  late String _traveler = widget.initialTraveler;
  bool _busy = false;
  bool _changed = false;
  bool _allowPop = false;
  bool _editor = false;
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
      final models = await widget.store.listPackingTemplates();
      if (mounted) setState(() => _models = models);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Não foi possível abrir os modelos.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit([PackingTemplate? model]) async {
    if (_busy || _editor) return;
    _editor = true;
    try {
      final changed = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => _TemplateEditor(
            initial: model,
            drafts: packingDraftStore(widget.store),
            source: widget.items
                .where((item) => item.traveler == _traveler)
                .toList(),
            existing: _models ?? [],
            save: (template) => widget.store.savePackingTemplate(
              template,
              editing: model != null,
            ),
          ),
        ),
      );
      if (mounted && changed == true) await _load();
    } finally {
      _editor = false;
    }
  }

  Future<void> _remove(PackingTemplate model) async {
    if (_busy || _editor) return;
    _editor = true;
    try {
      final ok = await _packingConfirm(
        context,
        'Excluir modelo?',
        'As listas de viagens existentes não serão alteradas.',
      );
      if (!ok || !mounted) return;
      setState(() => _busy = true);
      try {
        await widget.store.deletePackingTemplate(model.id);
        if (mounted) {
          setState(() => _models!.removeWhere((item) => item.id == model.id));
        }
      } catch (_) {
        if (mounted) {
          setState(() => _error = 'Não foi possível excluir o modelo.');
        }
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    } finally {
      _editor = false;
    }
  }

  Future<void> _apply(PackingTemplate model) async {
    if (_busy || _editor) return;
    _editor = true;
    try {
      final added = await Navigator.of(context).push<int>(
        MaterialPageRoute(
          builder: (_) => _TemplateApplyPage(
            tripId: widget.trip.id!,
            store: widget.store,
            template: model,
            traveler: _traveler,
          ),
        ),
      );
      if (mounted && added != null && added > 0) {
        setState(() => _changed = true);
      }
    } finally {
      _editor = false;
    }
  }

  void _finish() {
    if (_busy || _editor || _allowPop) return;
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop(_changed);
    });
  }

  @override
  Widget build(BuildContext context) => PopScope<bool>(
    canPop: _allowPop,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _finish();
    },
    child: Scaffold(
      appBar: AppBar(title: const Text('Modelos de bagagem')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'Salve um modelo reutilizável. Ao aplicar, as quantidades guardadas começam em zero e os itens existentes são preservados.',
            ),
            const SizedBox(height: 12),
            _packingSelect<String>(
              'Viajante de origem ou destino',
              _traveler,
              {...packingTravelers(widget.trip), _traveler}.toList(),
              travelerLabel,
              _busy ? null : (v) => setState(() => _traveler = v),
            ),
            FilledButton(
              onPressed: _busy || _models == null ? null : () => _edit(),
              child: const Text('Criar modelo'),
            ),
            if (_busy) const LinearProgressIndicator(),
            if (_error != null) ...[
              Text(_error!),
              TextButton(
                onPressed: _busy ? null : _load,
                child: const Text('Tentar novamente'),
              ),
            ],
            if (_models?.isEmpty == true) const Text('Nenhum modelo salvo.'),
            for (final model in _models ?? <PackingTemplate>[])
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        model.name,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text('${model.items.length} tipos de itens'),
                      FilledButton(
                        onPressed: _busy ? null : () => _apply(model),
                        child: const Text('Aplicar modelo'),
                      ),
                      Wrap(
                        spacing: 8,
                        children: [
                          TextButton(
                            onPressed: _busy ? null : () => _edit(model),
                            child: const Text('Editar'),
                          ),
                          TextButton(
                            onPressed: _busy ? null : () => _remove(model),
                            child: const Text('Excluir'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            OutlinedButton(
              onPressed: _busy ? null : _finish,
              child: const Text('Voltar à bagagem'),
            ),
          ],
        ),
      ),
    ),
  );
}

class _TemplateEditor extends StatefulWidget {
  const _TemplateEditor({
    required this.initial,
    required this.drafts,
    required this.source,
    required this.existing,
    required this.save,
  });
  final PackingTemplate? initial;
  final PackingDraftStore? drafts;
  final List<PackingItem> source;
  final List<PackingTemplate> existing;
  final Future<void> Function(PackingTemplate) save;

  @override
  State<_TemplateEditor> createState() => _TemplateEditorState();
}

class _TemplateEditorState extends State<_TemplateEditor>
    with PackingDraftForm<_TemplateEditor> {
  late final _name = TextEditingController(text: widget.initial?.name);
  late String _id = widget.initial?.id ?? packingId();
  late List<PackingItem> _items = [
    for (final item in widget.initial?.items ?? <PackingItem>[])
      _templateCopy(item),
  ];
  bool _busy = false;
  bool _allowPop = false;
  bool _confirming = false;
  String? _error;

  @override
  PackingDraftStore? get draftStore => widget.drafts;
  @override
  String get draftKey => packingTemplateDraftKey(widget.initial?.id ?? 'new');

  Map<String, dynamic> _snapshotWith(List<PackingItem> items) => {
    'id': _id,
    'name': _name.text,
    'items': items.map((item) => item.toJson()).toList(),
  };

  @override
  Map<String, dynamic> snapshotDraft() => _snapshotWith(_items);

  @override
  void restoreDraft(Map<String, dynamic> fields) {
    final id = fields['id'] as String;
    final name = fields['name'] as String;
    final items = (fields['items'] as List)
        .map(
          (value) =>
              PackingItem.fromJson(Map<String, dynamic>.from(value as Map)),
        )
        .toList();
    if (!validPackingId(id) ||
        (widget.initial != null && id != widget.initial!.id) ||
        items.length > 500 ||
        items.any(
          (item) =>
              item.validate() != null ||
              item.traveler != packingSelf ||
              item.packed != 0 ||
              item.bagId != null,
        )) {
      throw StateError('Modelo de rascunho inválido');
    }
    _id = id;
    _name.text = name;
    _items = items;
  }

  Future<void> _discard() async {
    setState(() => _busy = true);
    try {
      await discardDraft();
      if (mounted) _finish(false);
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Não foi possível descartar o rascunho.';
        });
      }
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _finish(bool changed) {
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop(changed);
    });
  }

  Future<void> _editItem([PackingItem? initial]) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      draftChanged();
    });
    List<PackingItem>? saved;
    try {
      await flushDraft();
      if (!mounted) return;
      final changed = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => _PackingEditor(
            initial: initial,
            drafts: draftStore,
            draftScope: '$draftKey/item/${initial?.id ?? 'new'}',
            people: const [packingSelf],
            existing: _items,
            defaultTraveler: packingSelf,
            defaultBag: BagKind.undecided,
            save: (item) async {
              final next = [
                for (final old in _items)
                  if (old.id != item.id) old,
                _templateCopy(item),
              ];
              await persistDraftSnapshot(_snapshotWith(next));
              saved = next;
            },
          ),
        ),
      );
      if (mounted && changed == true && saved != null) {
        setState(() {
          _items = saved!;
          draftDirty = true;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Não foi possível guardar o modelo.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _copySource() {
    final additions = newPackingItems(
      _items,
      widget.source.map((item) => _templateCopy(item, newId: true)),
    );
    setState(() {
      _items = [..._items, ...additions];
      draftChanged();
    });
  }

  Future<void> _save() async {
    if (_busy || _confirming) return;
    final model = PackingTemplate(_id, _name.text.trim(), _items);
    final error = model.validate();
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    if (widget.existing.any(
      (old) =>
          old.id != _id && itemNameKey(old.name) == itemNameKey(model.name),
    )) {
      setState(() => _error = 'Já existe um modelo com esse nome.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await commitDraft(() => widget.save(model));
      if (mounted) _finish(true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error =
              'Não foi possível salvar o modelo. As alterações foram mantidas.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => draftGuard(
    PopScope<bool>(
      canPop: _allowPop || (!draftDirty && !_busy),
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _busy || _confirming) return;
        _confirming = true;
        final ok = await _packingConfirm(
          context,
          'Descartar alterações?',
          'O modelo ainda não foi salvo.',
        );
        _confirming = false;
        if (ok && mounted) await _discard();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.initial == null ? 'Novo modelo' : 'Editar modelo'),
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              draftNotice(),
              TextField(
                controller: _name,
                maxLength: 80,
                enabled: !_busy,
                decoration: const InputDecoration(labelText: 'Nome do modelo'),
                onChanged: (_) => setState(draftChanged),
              ),
              FilledButton(
                onPressed: _busy ? null : () => _editItem(),
                child: const Text('Adicionar item ao modelo'),
              ),
              OutlinedButton(
                onPressed: _busy || widget.source.isEmpty ? null : _copySource,
                child: const Text('Copiar itens do viajante atual'),
              ),
              const Text(
                'O modelo não salva o estado de itens guardados nem o nome do viajante.',
              ),
              for (final item in _items)
                Card(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text('${item.name} • ${item.quantity} un.'),
                      ),
                      Wrap(
                        spacing: 8,
                        children: [
                          TextButton(
                            onPressed: _busy ? null : () => _editItem(item),
                            child: const Text('Ajustar'),
                          ),
                          TextButton(
                            onPressed: _busy
                                ? null
                                : () => setState(() {
                                    _items.removeWhere(
                                      (old) => old.id == item.id,
                                    );
                                    draftChanged();
                                  }),
                            child: const Text('Remover'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              if (_error != null) Text(_error!),
              if (_busy) const LinearProgressIndicator(),
              FilledButton(
                onPressed: _busy ? null : _save,
                child: const Text('Salvar modelo'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _TemplateApplyPage extends StatefulWidget {
  const _TemplateApplyPage({
    required this.tripId,
    required this.store,
    required this.template,
    required this.traveler,
  });
  final int tripId;
  final PackingStore store;
  final PackingTemplate template;
  final String traveler;

  @override
  State<_TemplateApplyPage> createState() => _TemplateApplyPageState();
}

class _TemplateApplyPageState extends State<_TemplateApplyPage>
    with PackingDraftForm<_TemplateApplyPage> {
  late List<PackingItem> _candidates = widget.template.items
      .map(
        (item) => _templateCopy(item, traveler: widget.traveler, newId: true),
      )
      .toList();
  late Set<String> _selected = _candidates.map((item) => item.id).toSet();
  bool _busy = false;
  bool _allowPop = false;
  bool _leaving = false;
  String? _error;

  @override
  PackingDraftStore? get draftStore => packingDraftStore(widget.store);
  @override
  String get draftKey => packingTripDraftKey(
    widget.tripId,
    'apply/${widget.template.id}/${Uri.encodeComponent(widget.traveler)}',
  );

  @override
  Map<String, dynamic> snapshotDraft() => {
    'candidates': _candidates.map((item) => item.toJson()).toList(),
    'selected': _selected.toList(),
  };

  @override
  void restoreDraft(Map<String, dynamic> fields) {
    final candidates = (fields['candidates'] as List)
        .map(
          (value) =>
              PackingItem.fromJson(Map<String, dynamic>.from(value as Map)),
        )
        .toList();
    final selected = Set<String>.from(fields['selected'] as List);
    if (candidates.length > 500 ||
        candidates.any(
          (item) =>
              item.validate() != null ||
              item.traveler != widget.traveler ||
              item.packed != 0 ||
              item.bagId != null,
        ) ||
        !selected.every((id) => candidates.any((item) => item.id == id))) {
      throw StateError('Seleção inválida');
    }
    _candidates = candidates;
    _selected = selected;
  }

  Future<void> _discard() async {
    if (_busy || _leaving) return;
    _leaving = true;
    try {
      if (!await _packingConfirm(
        context,
        'Descartar seleção?',
        'O modelo ainda não foi aplicado.',
      )) {
        return;
      }
      if (!mounted) return;
      setState(() => _busy = true);
      await discardDraft();
      if (!mounted) return;
      setState(() => _allowPop = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).pop();
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Não foi possível descartar o rascunho.';
        });
      }
    } finally {
      _leaving = false;
    }
  }

  Future<void> _apply() async {
    if (_busy || _selected.isEmpty) return;
    setState(() => _busy = true);
    try {
      final count = await commitDraft(
        () => widget.store.importPacking(
          widget.tripId,
          _candidates.where((item) => _selected.contains(item.id)).toList(),
        ),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '$count item(ns) adicionado(s). Duplicatas foram ignoradas.',
          ),
        ),
      );
      setState(() {
        _busy = false;
        _allowPop = true;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).pop(count);
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Não foi possível aplicar o modelo. A lista anterior foi preservada.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => draftGuard(
    PopScope<int>(
      canPop: _allowPop || (!_busy && !draftDirty),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _discard();
      },
      child: Scaffold(
        appBar: AppBar(title: Text(widget.template.name)),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              draftNotice(),
              Text(
                'Aplicar para ${travelerLabel(widget.traveler)}. Escolha os itens desejados.',
              ),
              for (final item in _candidates)
                CheckboxListTile(
                  title: Text(item.name),
                  subtitle: Text('${item.quantity} unidade(s)'),
                  value: _selected.contains(item.id),
                  onChanged: _busy
                      ? null
                      : (v) => setState(() {
                          if (v == true) {
                            _selected.add(item.id);
                          } else {
                            _selected.remove(item.id);
                          }
                          draftChanged();
                        }),
                ),
              if (_busy) const LinearProgressIndicator(),
              if (_error != null) Text(_error!),
              FilledButton(
                onPressed: _busy || _selected.isEmpty ? null : _apply,
                child: Text('Importar ${_selected.length} item(ns)'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
