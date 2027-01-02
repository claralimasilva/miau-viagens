import 'package:material_ui/material_ui.dart';

import 'miau_glyph.dart';

import 'finance.dart';
import 'finance_fx.dart';
import 'finance_import_page.dart';
import 'itinerary.dart' show civilIso;
import 'trips.dart';

enum _FinanceView {
  summary('Resumo'),
  expense('Despesas'),
  budget('Orçamento'),
  savings('Metas'),
  transfer('Reembolsos'),
  installments('Parcelas');

  const _FinanceView(this.label);
  final String label;
}

class FinancePage extends StatefulWidget {
  const FinancePage({super.key, required this.trip, required this.store});

  final Trip trip;
  final FinanceStore store;

  @override
  State<FinancePage> createState() => _FinancePageState();
}

class _FinancePageState extends State<FinancePage> {
  List<FinanceEntry>? _entries;
  bool _loading = false;
  bool _editing = false;
  String? _error;
  String _currency = 'BRL';
  String _base = 'BRL';
  FxTable? _fx;
  bool _fxLoading = false;
  FinanceAuxStore? get _aux {
    final Object store = widget.store;
    return store is FinanceAuxStore ? store : null;
  }

  _FinanceView _view = _FinanceView.summary;
  late String _month = civilIso(DateTime.now()).substring(0, 7);

  @override
  void initState() {
    super.initState();
    _load();
    _loadFx();
  }

  Future<void> _loadFx() async {
    final aux = _aux;
    if (aux == null || _fxLoading) return;
    setState(() => _fxLoading = true);
    try {
      final prefs = await aux.loadFinanceAux(widget.trip.id!, 'settings');
      final base = prefs?['base'];
      if (mounted && base is String && currencyDigits.containsKey(base)) {
        setState(() => _base = base);
      }
      final table = await FxRepository(aux).latest(widget.trip.id!);
      if (mounted) setState(() => _fx = table);
    } catch (_) {
      // Local finance remains usable if the quote service is unavailable.
    } finally {
      if (mounted) setState(() => _fxLoading = false);
    }
  }

  Future<void> _setBase(String value) async {
    try {
      await _aux?.saveFinanceAux(widget.trip.id!, 'settings', {'base': value});
      if (mounted) setState(() => _base = value);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Não foi possível guardar a moeda principal.');
      }
    }
  }

  Future<void> _import() async {
    if (_editing || _loading || _entries == null) return;
    _editing = true;
    try {
      final imported = await Navigator.of(context).push<List<FinanceEntry>>(
        MaterialPageRoute(
          builder: (_) => StatementImportPage(
            tripId: widget.trip.id!,
            store: widget.store,
            currency: _currency,
            existing: _entries!,
          ),
        ),
      );
      if (mounted && imported != null && imported.isNotEmpty) await _load();
    } finally {
      _editing = false;
    }
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final values = await widget.store.listFinance(widget.trip.id!);
      if (mounted) setState(() => _entries = values);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Não foi possível abrir as finanças.');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<String> get _participants {
    final result = <String>{
      selfParticipant,
      for (final name in widget.trip.companions) participantKey(name),
    };
    for (final e in _entries ?? <FinanceEntry>[]) {
      if (e.kind == FinanceKind.expense || e.kind == FinanceKind.transfer) {
        result.add(e.payer);
        result.addAll(e.weights.keys);
        if (e.recipient != null) result.add(e.recipient!);
      }
    }
    return result.toList();
  }

  Future<void> _edit(FinanceKind kind, [FinanceEntry? initial]) async {
    if (_editing || _loading || _entries == null) return;
    _editing = true;
    try {
      final result = await Navigator.of(context).push<FinanceChange>(
        MaterialPageRoute(
          builder: (_) => FinanceEditor(
            tripId: widget.trip.id!,
            store: widget.store,
            kind: kind,
            currency: _currency,
            participants: _participants,
            initial: initial,
            existing: _entries!,
            baseCurrency: _base,
            fx: _fx,
          ),
        ),
      );
      if (!mounted || result == null) return;
      setState(() {
        final updated = result.entry;
        _entries = [
          for (final entry in _entries!)
            if (entry.id != (updated?.id ?? result.deletedId)) entry,
          if (updated != null) updated,
        ]..sort((a, b) => a.id!.compareTo(b.id!));
        if (updated != null) _currency = updated.currency;
      });
    } finally {
      _editing = false;
    }
  }

  FinanceKind? get _kind => switch (_view) {
    _FinanceView.expense => FinanceKind.expense,
    _FinanceView.budget => FinanceKind.budget,
    _FinanceView.savings => FinanceKind.savings,
    _FinanceView.transfer => FinanceKind.transfer,
    _ => null,
  };

  Widget _consolidated() {
    final entries = _entries!;
    final totals = ConsolidatedFinance(entries, _base);
    final limit = entries
        .where(
          (e) =>
              e.kind == FinanceKind.budget &&
              e.currency == _base &&
              e.category == null,
        )
        .firstOrNull;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Consolidado da viagem',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            _select<String>(
              'Moeda principal',
              _base,
              currencyDigits.keys.toList(),
              (v) => v,
              _fxLoading ? null : _setBase,
            ),
            Text(
              _fxLoading
                  ? 'Consultando cotação de referência…'
                  : _fx == null
                  ? 'Cotação automática indisponível. Use valor manual.'
                  : 'BCE • referência de ${formatDate(_fx!.date)}',
            ),
            OutlinedButton(
              onPressed: _fxLoading ? null : _loadFx,
              child: const Text('Atualizar cotações'),
            ),
            if (totals.missing > 0)
              Text(
                'Total parcial: ${totals.missing} despesa(s) sem cotação salva para $_base.',
              ),
            Text('Previsto consolidado: ${money(totals.planned, _base)}'),
            Text('Realizado consolidado: ${money(totals.actual, _base)}'),
            Text('Comprometido consolidado: ${money(totals.committed, _base)}'),
            Text('Pago consolidado: ${money(totals.paid, _base)}'),
            if (limit != null && totals.missing == 0)
              Text(
                'Saldo consolidado: ${money(limit.amount - totals.committed, _base)}',
              ),
            const Text(
              'As cotações salvas em cada despesa não mudam ao atualizar a referência. Valores estimados não incluem tarifas.',
            ),
          ],
        ),
      ),
    );
  }

  Widget _summary(List<FinanceEntry> entries) {
    final totals = FinanceTotals(entries);
    final budgets = entries.where((e) => e.kind == FinanceKind.budget);
    final overall = budgets.where((e) => e.category == null).firstOrNull;
    final categoryLimits = budgets.where((e) => e.category != null).toList();
    final limit =
        overall?.amount ??
        (categoryLimits.isEmpty
            ? null
            : categoryLimits.fold<int>(0, (sum, e) => sum + e.amount));
    final accounts = balances(entries);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Planejamento em $_currency',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                Text('Previsto: ${money(totals.planned, _currency)}'),
                Text(
                  'Realizado (contratado): ${money(totals.actual, _currency)}',
                ),
                Text('Comprometido: ${money(totals.committed, _currency)}'),
                Text('Já pago: ${money(totals.paid, _currency)}'),
                Text(
                  'A pagar de despesas contratadas: '
                  '${money(totals.actual - totals.paid, _currency)}',
                ),
                if (limit != null) ...[
                  const SizedBox(height: 8),
                  Text('Limite: ${money(limit, _currency)}'),
                  Text(
                    'Saldo do orçamento: '
                    '${money(limit - totals.committed, _currency)}',
                  ),
                  LinearProgressIndicator(
                    value: (totals.committed / limit)
                        .clamp(0.0, 1.0)
                        .toDouble(),
                    semanticsLabel: 'Orçamento comprometido',
                  ),
                  if (totals.committed > limit)
                    const Text('Orçamento ultrapassado'),
                ] else
                  const Text('Defina um orçamento para calcular o saldo.'),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text('Por categoria', style: Theme.of(context).textTheme.titleMedium),
        for (final category in ExpenseCategory.values)
          if (entries.any(
            (e) =>
                e.category == category &&
                (e.kind == FinanceKind.expense || e.kind == FinanceKind.budget),
          ))
            _categorySummary(entries, category),
        const SizedBox(height: 12),
        Text(
          'Acertos entre pessoas',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const Text(
          'Considera apenas despesas já pagas e reembolsos registrados.',
        ),
        if (accounts.isEmpty) const Text('Nenhum saldo registrado.'),
        for (final account in accounts.entries)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              '${participantLabel(account.key)}: '
              '${account.value == 0
                  ? 'quitado'
                  : account.value > 0
                  ? 'a receber'
                  : 'a pagar'} '
              '${money(account.value.abs(), _currency)}',
            ),
          ),
      ],
    );
  }

  Widget _categorySummary(
    List<FinanceEntry> entries,
    ExpenseCategory category,
  ) {
    final matching = entries.where((e) => e.category == category);
    final total = FinanceTotals(matching);
    final limit = matching
        .where((e) => e.kind == FinanceKind.budget)
        .firstOrNull;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        '${category.label}: ${money(total.committed, _currency)} comprometidos'
        '${limit == null ? '' : ' · saldo ${money(limit.amount - total.committed, _currency)}'}',
      ),
    );
  }

  Widget _installments(List<FinanceEntry> entries) {
    final installments = schedule(entries);
    final months = <String>{
      civilIso(DateTime.now()).substring(0, 7),
      _month,
      for (final installment in installments) installment.date.substring(0, 7),
    }.toList()..sort();
    final selected = installments
        .where((i) => i.date.startsWith(_month))
        .toList();
    final total = selected.fold<int>(0, (sum, i) => sum + i.amount);
    final paid = selected.fold<int>(0, (sum, i) => sum + i.paidAmount);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _select<String>(
          'Mês de vencimento',
          _month,
          months,
          (m) => '${m.substring(5)}/${m.substring(0, 4)}',
          (m) => setState(() => _month = m),
        ),
        Text('Previsto/contratado: ${money(total, _currency)}'),
        Text('Pago: ${money(paid, _currency)}'),
        Text('Pendente: ${money(total - paid, _currency)}'),
        const SizedBox(height: 8),
        if (selected.isEmpty) const Text('Nenhuma parcela neste mês.'),
        for (final i in selected)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    i.entry.title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    '${formatDate(i.date)} · ${i.index + 1}/${i.entry.installments} '
                    '· ${money(i.amount, _currency)}',
                  ),
                  Text(
                    i.paid
                        ? 'Paga'
                        : i.entry.actual == null
                        ? 'Estimativa'
                        : i.paidAmount > 0
                        ? 'Parcial: ${money(i.paidAmount, _currency)}'
                        : 'Pendente',
                  ),
                  TextButton(
                    onPressed: () => _edit(FinanceKind.expense, i.entry),
                    child: const Text('Editar pagamento'),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _entryCard(FinanceEntry entry) {
    final currency = entry.currency;
    final details = switch (entry.kind) {
      FinanceKind.expense => [
        entry.category!.label,
        'Previsto: ${money(entry.amount, currency)}',
        if (entry.actual != null)
          'Realizado: ${money(entry.actual!, currency)}',
        'Pago: ${money(entry.paidAmount, currency)} '
            '(${entry.paymentHistory.length} pagamentos)',
        if (entry.quote != null)
          'Cotação: 1 ${entry.currency} = ${entry.quote!.rate} ${entry.quote!.to} · ${formatDate(entry.quote!.date)} · ${entry.quote!.source}',
        'Primeiro vencimento: ${formatDate(entry.date)}',
        'Pagador: ${participantLabel(entry.payer)}',
        for (final share in splitAmount(entry.committed, entry.weights).entries)
          'Cota de ${participantLabel(share.key)}: ${money(share.value, currency)}',
      ],
      FinanceKind.budget => [
        entry.category?.label ?? 'Orçamento geral',
        'Limite: ${money(entry.amount, currency)}',
      ],
      FinanceKind.savings => [
        'Meta: ${money(entry.amount, currency)}',
        'Guardado: ${money(entry.saved, currency)}',
        'Prazo: ${formatDate(entry.date)}',
        'Falta guardar por mês: ${money(monthlySaving(entry, DateTime.now()), currency)}',
        if (daysUntil(entry.date!, DateTime.now()) < 0 &&
            entry.saved < entry.amount)
          'Meta atrasada',
      ],
      FinanceKind.transfer => [
        '${participantLabel(entry.payer)} → ${participantLabel(entry.recipient!)}',
        money(entry.amount, currency),
        formatDate(entry.date),
      ],
    };
    return Card(
      key: ValueKey('finance-${entry.id}'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(entry.title, style: Theme.of(context).textTheme.titleMedium),
            for (final detail in details.take(3)) Text(detail),
            if (details.length > 3)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('Detalhes do registro'),
                children: [
                  for (final detail in details.skip(3))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(detail),
                    ),
                ],
              ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: _loading ? null : () => _edit(entry.kind, entry),
              child: const Text('Editar'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final entries = (_entries ?? <FinanceEntry>[])
        .where((e) => e.currency == _currency)
        .toList();
    final kind = _kind;
    return Scaffold(
      appBar: AppBar(title: const Text('Orçamento e despesas')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              widget.trip.title,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            if (_entries != null && _view == _FinanceView.summary) ...[
              FilledButton(
                onPressed: _loading ? null : () => _edit(FinanceKind.expense),
                child: const Text('Nova despesa'),
              ),
              const SizedBox(height: 12),
            ],
            _select<String>(
              'Moeda',
              _currency,
              currencyDigits.keys.toList(),
              (value) => value,
              (value) => setState(() => _currency = value),
            ),
            const SizedBox(height: 4),
            const Text('Totais por moeda; conversão pelas cotações salvas.'),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final view in _FinanceView.values)
                  ChoiceChip(
                    label: Text(view.label),
                    selected: _view == view,
                    onSelected: (_) => setState(() => _view = view),
                  ),
              ],
            ),
            if (_loading) const LinearProgressIndicator(),
            if (_error != null) ...[
              Text(_error!),
              OutlinedButton(
                onPressed: _load,
                child: const Text('Tentar novamente'),
              ),
            ],
            if (_entries != null) ...[
              const SizedBox(height: 12),
              if (_view == _FinanceView.expense)
                OutlinedButton(
                  onPressed: _loading ? null : _import,
                  child: const Text('Importar extrato OFX / CSV'),
                ),
              if (_view == _FinanceView.expense) const SizedBox(height: 8),
              if (kind != null)
                FilledButton(
                  onPressed: _loading ? null : () => _edit(kind),
                  child: const Text('Adicionar registro'),
                ),
              if (_view == _FinanceView.summary) ...[
                _summary(entries),
                if (_aux != null) _consolidated(),
              ] else if (_view == _FinanceView.installments)
                _installments(entries)
              else ...[
                if (!entries.any((e) => e.kind == kind))
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: Text('Nenhum registro nesta moeda.'),
                  ),
                for (final entry in entries)
                  if (entry.kind == kind) _entryCard(entry),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

Widget _select<T>(
  String label,
  T value,
  List<T> items,
  String Function(T) labelFor,
  ValueChanged<T>? onChanged,
) {
  return Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: InputDecorator(
      decoration: InputDecoration(labelText: label),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          isExpanded: true,
          value: value,
          itemHeight: null,
          items: [
            for (final item in items)
              DropdownMenuItem(value: item, child: Text(labelFor(item))),
          ],
          onChanged: onChanged == null
              ? null
              : (value) {
                  if (value != null) onChanged(value);
                },
        ),
      ),
    ),
  );
}

class FinanceChange {
  const FinanceChange.saved(this.entry) : deletedId = null;
  const FinanceChange.deleted(this.deletedId) : entry = null;

  final FinanceEntry? entry;
  final int? deletedId;
}

class FinanceEditor extends StatefulWidget {
  const FinanceEditor({
    super.key,
    required this.tripId,
    required this.store,
    required this.kind,
    required this.currency,
    required this.participants,
    required this.existing,
    this.initial,
    this.baseCurrency = 'BRL',
    this.fx,
  });

  final int tripId;
  final FinanceStore store;
  final FinanceKind kind;
  final String currency;
  final List<String> participants;
  final List<FinanceEntry> existing;
  final FinanceEntry? initial;
  final String baseCurrency;
  final FxTable? fx;

  @override
  State<FinanceEditor> createState() => _FinanceEditorState();
}

class _FinanceEditorState extends State<FinanceEditor> {
  late String _currency = widget.initial?.currency ?? widget.currency;
  late String _category =
      widget.initial?.category?.name ??
      (widget.kind == FinanceKind.budget ? 'all' : ExpenseCategory.other.name);
  late String _payer = widget.initial?.payer ?? selfParticipant;
  late String _recipient =
      widget.initial?.recipient ??
      widget.participants.firstWhere(
        (p) => p != selfParticipant,
        orElse: () => selfParticipant,
      );
  late final Map<String, int> _weights = Map.of(
    widget.initial?.weights ?? {selfParticipant: 1},
  );
  late final _title = TextEditingController(text: widget.initial?.title);
  late final _amount = TextEditingController(
    text: widget.initial == null
        ? ''
        : moneyInput(widget.initial!.amount, _currency),
  );
  late final _actual = TextEditingController(
    text: widget.initial?.actual == null
        ? ''
        : moneyInput(widget.initial!.actual!, _currency),
  );
  late final _date = TextEditingController(
    text: formatDate(widget.initial?.date ?? civilIso(DateTime.now())),
  );
  late final _count = TextEditingController(
    text: (widget.initial?.installments ?? 1).toString(),
  );
  late List<FinancePayment> _payments = List.of(
    widget.initial?.paymentHistory ?? const [],
  );
  late final FxQuote? _quote = widget.initial == null
      ? widget.fx?.quote(_currency, widget.baseCurrency)
      : widget.initial!.quote;
  late String _quoteTarget = _quote?.to ?? widget.baseCurrency;
  late final _rate = TextEditingController(text: _quote?.rate ?? '');
  late final _rateDate = TextEditingController(
    text: formatDate(_quote?.date ?? civilIso(DateTime.now())),
  );
  String _rateSource = 'manual';
  late final _saved = TextEditingController(
    text: moneyInput(widget.initial?.saved ?? 0, _currency),
  );
  bool _busy = false;
  bool _dirty = false;
  bool _allowPop = false;
  bool _confirming = false;
  String? _error;

  bool _restoring = false;
  bool _draftFailed = false;
  Future<void> _draftWrites = Future.value();
  FinanceAuxStore? get _aux {
    final Object store = widget.store;
    return store is FinanceAuxStore ? store : null;
  }

  String get _draftKey => financeDraftKey(widget.kind, widget.initial?.id);
  List<TextEditingController> get _fields => [
    _title,
    _amount,
    _actual,
    _date,
    _count,
    _saved,
    _rate,
    _rateDate,
  ];

  @override
  void initState() {
    super.initState();
    _rateSource = _quote?.source ?? 'manual';
    for (final field in _fields) {
      field.addListener(_changed);
    }
    if (_aux != null) {
      _restoring = true;
      _restore();
    }
  }

  Future<void> _restore() async {
    try {
      final draft = await _aux!.loadFinanceAux(widget.tripId, _draftKey);
      if (!mounted || draft == null) return;
      final currency = draft['currency'] as String;
      final values = List<String>.from(draft['fields'] as List);
      final payer = draft['payer'] as String;
      final recipient = draft['recipient'] as String;
      final weights = Map<String, int>.from(draft['weights'] as Map);
      final category = draft['category'] as String;
      final target = draft['quoteTarget'] as String;
      final payments = (draft['payments'] as List)
          .map(
            (p) => FinancePayment.fromJson(Map<String, dynamic>.from(p as Map)),
          )
          .toList();
      if (!currencyDigits.containsKey(currency) ||
          !currencyDigits.containsKey(target) ||
          values.length != _fields.length ||
          !validParticipant(payer) ||
          !validParticipant(recipient) ||
          !weights.keys.every(validParticipant) ||
          (category != 'all' &&
              !ExpenseCategory.values.any((c) => c.name == category))) {
        throw const FormatException('Rascunho inválido');
      }
      setState(() {
        _currency = currency;
        _category = category;
        _payer = payer;
        _recipient = recipient;
        _weights
          ..clear()
          ..addAll(weights);
        _payments = payments;
        _quoteTarget = target;
        _rateSource = draft['source'] == 'ECB' ? 'ECB' : 'manual';
        for (var i = 0; i < values.length; i++) {
          _fields[i].text = values[i];
        }
        _dirty = true;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _draftFailed = true;
          _error = 'Não foi possível recuperar o rascunho. Ele foi preservado.';
        });
      }
    } finally {
      if (mounted) setState(() => _restoring = false);
    }
  }

  void _changed() {
    if (_restoring || _draftFailed || _busy) return;
    if (!_dirty) setState(() => _dirty = true);
    _queueDraft();
  }

  void _queueDraft() {
    final aux = _aux;
    if (aux == null || _restoring || _draftFailed || !_dirty) return;
    final data = _draftData();
    _draftWrites = _draftWrites
        .then((_) => aux.saveFinanceAux(widget.tripId, _draftKey, data))
        .catchError((Object _) {
          if (mounted) {
            setState(
              () => _error = 'Não foi possível salvar o rascunho. Salve o registro antes de sair.',
            );
          }
        });
  }

  Map<String, Object?> _draftData() => {
    'currency': _currency,
    'category': _category,
    'payer': _payer,
    'recipient': _recipient,
    'weights': Map.of(_weights),
    'payments': _payments.map((p) => p.toJson()).toList(),
    'quoteTarget': _quoteTarget,
    'source': _rateSource,
    'fields': _fields.map((f) => f.text).toList(),
  };

  List<String> get _people => <String>{
    ...widget.participants,
    _payer,
    _recipient,
    ..._weights.keys,
  }.toList();

  @override
  void dispose() {
    for (final field in _fields) {
      field.dispose();
    }
    super.dispose();
  }

  void _finish(FinanceChange? change) {
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop(change);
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
    if (_busy || _confirming || _restoring || _draftFailed) return;
    final expense = widget.kind == FinanceKind.expense;
    final savings = widget.kind == FinanceKind.savings;
    final transfer = widget.kind == FinanceKind.transfer;
    final amount = expense && _amount.text.trim().isEmpty
        ? 0
        : parseMoney(_amount.text, _currency);
    final actual = parseMoney(_actual.text, _currency);
    final date = fromBrazilianDate(_date.text);
    final count = int.tryParse(_count.text.trim());
    final saved = parseMoney(_saved.text, _currency);
    if (amount == null ||
        (expense && _actual.text.trim().isNotEmpty && actual == null) ||
        (expense && (count == null || date == null)) ||
        (savings && (saved == null || date == null)) ||
        (transfer && date == null)) {
      setState(
        () => _error = 'Revise os valores, parcelas e datas informados.',
      );
      return;
    }
    final rateDate = fromBrazilianDate(_rateDate.text);
    final quote =
        expense && _currency != _quoteTarget && _rate.text.trim().isNotEmpty
        ? FxQuote(
            from: _currency,
            to: _quoteTarget,
            rate: _rate.text.trim(),
            date: rateDate ?? '',
            source: _rateSource,
          )
        : null;
    final entry = FinanceEntry(
      id: widget.initial?.id,
      tripId: widget.tripId,
      kind: widget.kind,
      currency: _currency,
      title: _title.text.trim(),
      amount: amount,
      category:
          (expense || widget.kind == FinanceKind.budget) && _category != 'all'
          ? ExpenseCategory.values.byName(_category)
          : null,
      actual: expense ? actual : null,
      date: expense || savings || transfer ? date : null,
      installments: expense ? count! : 1,
      payments: expense ? List.of(_payments) : null,
      quote: quote,
      importKey: widget.initial?.importKey,
      payer: expense || transfer ? _payer : selfParticipant,
      weights: expense ? Map.of(_weights) : const {},
      recipient: transfer ? _recipient : null,
      saved: savings ? saved! : 0,
    );
    final error = entry.validate();
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    if (widget.kind == FinanceKind.budget &&
        widget.existing.any(
          (e) =>
              e.kind == FinanceKind.budget &&
              e.id != entry.id &&
              e.currency == entry.currency &&
              e.category == entry.category,
        )) {
      setState(
        () => _error = 'Já existe um limite para esta moeda e categoria.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _draftWrites;
      final savedEntry = await widget.store.saveFinance(entry);
      if (mounted) _finish(FinanceChange.saved(savedEntry));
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
      'Excluir registro?',
      'Os totais e saldos serão recalculados.',
      'Excluir',
    );
    if (!accepted || !mounted) return;
    setState(() => _busy = true);
    try {
      await _draftWrites;
      await widget.store.deleteFinance(widget.tripId, widget.initial!.id!);
      if (mounted) _finish(FinanceChange.deleted(widget.initial!.id));
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Não foi possível excluir. O registro foi mantido.';
        });
      }
    }
  }

  Future<void> _addPayment() async {
    final count = int.tryParse(_count.text.trim());
    final actual = parseMoney(_actual.text, _currency);
    if (count == null ||
        count < 1 ||
        count > 120 ||
        actual == null ||
        actual < count) {
      setState(
        () => _error = 'Informe o valor realizado e a quantidade de parcelas antes de registrar pagamentos.',
      );
      return;
    }
    final payment = await showDialog<FinancePayment>(
      context: context,
      builder: (_) => _PaymentDialog(
        currency: _currency,
        count: count,
        actual: actual,
        existing: _payments,
      ),
    );
    if (payment == null || !mounted) return;
    setState(() {
      _payments.add(payment);
      _dirty = true;
      _error = null;
      _queueDraft();
    });
  }

  Widget _paymentsEditor() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        'Histórico de pagamentos',
        style: Theme.of(context).textTheme.titleMedium,
      ),
      const Text(
        'Registre pagamentos parciais ou antecipados em qualquer parcela.',
      ),
      for (var i = 0; i < _payments.length; i++)
        Card(
          child: ListTile(
            title: Text(
              'Parcela ${_payments[i].installment + 1} • ${money(_payments[i].amount, _currency)}',
            ),
            subtitle: Text(
              _payments[i].date == null
                  ? 'Pagamento anterior • data não registrada'
                  : formatDate(_payments[i].date),
            ),
            trailing: IconButton(
              tooltip: 'Remover pagamento',
              onPressed: _busy
                  ? null
                  : () async {
                      final ok = await _confirm(
                        'Remover pagamento?',
                        'O saldo da parcela será recalculado.',
                        'Remover',
                      );
                      if (ok && mounted) {
                        setState(() {
                          _payments.removeAt(i);
                          _dirty = true;
                          _queueDraft();
                        });
                      }
                    },
              icon: const MiauGlyph('trash'),
            ),
          ),
        ),
      OutlinedButton(
        onPressed: _busy ? null : _addPayment,
        child: const Text('Registrar pagamento'),
      ),
      const SizedBox(height: 12),
    ],
  );

  Widget _quoteEditor() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        'Cotação histórica (opcional)',
        style: Theme.of(context).textTheme.titleMedium,
      ),
      _select<String>(
        'Converter para',
        _quoteTarget,
        currencyDigits.keys.toList(),
        (v) => v,
        _busy
            ? null
            : (v) => setState(() {
                _quoteTarget = v;
                _rateSource = 'manual';
                _rate.clear();
                _changed();
              }),
      ),
      if (_currency != _quoteTarget) ...[
        OutlinedButton(
          onPressed: _busy || widget.fx?.quote(_currency, _quoteTarget) == null
              ? null
              : () {
                  final quote = widget.fx!.quote(_currency, _quoteTarget)!;
                  setState(() {
                    _rate.text = quote.rate;
                    _rateDate.text = formatDate(quote.date);
                    _rateSource = 'ECB';
                    _changed();
                  });
                },
          child: const Text('Usar referência do BCE'),
        ),
        Text(
          '1 $_currency em $_quoteTarget. Fonte: ${_rateSource == 'ECB' ? 'BCE' : 'manual'}',
        ),
        TextField(
          controller: _rate,
          enabled: !_busy,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Taxa de câmbio'),
          onChanged: (_) {
            setState(() => _rateSource = 'manual');
            _changed();
          },
        ),
        TextField(
          controller: _rateDate,
          enabled: !_busy,
          decoration: const InputDecoration(
            labelText: 'Data da cotação (dd/mm/aaaa)',
          ),
          onChanged: (_) {
            setState(() => _rateSource = 'manual');
            _changed();
          },
        ),
        TextButton(
          onPressed: _busy
              ? null
              : () => setState(() {
                  _rate.clear();
                  _rateSource = 'manual';
                  _changed();
                }),
          child: const Text('Remover cotação'),
        ),
      ] else
        const Text('Mesma moeda: nenhuma conversão necessária.'),
      const SizedBox(height: 12),
    ],
  );

  Widget _field(
    TextEditingController controller,
    String label, {
    bool numeric = false,
    String? hint,
    int? limit,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: controller,
        enabled: !_busy,
        onChanged: (_) => setState(() => _dirty = true),
        maxLength: limit,
        keyboardType: numeric
            ? const TextInputType.numberWithOptions(decimal: true)
            : TextInputType.text,
        textInputAction: TextInputAction.next,
        decoration: InputDecoration(labelText: label, hintText: hint),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final kind = widget.kind;
    final expense = kind == FinanceKind.expense;
    final transfer = kind == FinanceKind.transfer;
    final savings = kind == FinanceKind.savings;
    final budget = kind == FinanceKind.budget;
    return PopScope<FinanceChange>(
      canPop: _allowPop || (!_dirty && !_busy && !_restoring),
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _busy || _confirming || _restoring) return;
        final accepted = await _confirm(
          'Descartar alterações?',
          'O registro ainda não foi salvo.',
          'Descartar',
        );
        if (accepted && mounted) {
          try {
            await _draftWrites;
            if (!_draftFailed) {
              await _aux?.clearFinanceAux(widget.tripId, _draftKey);
            }
            if (mounted) _finish(null);
          } catch (_) {
            if (mounted) {
              setState(() => _error = 'Não foi possível descartar o rascunho.');
            }
          }
        }
      },
      child: Scaffold(
        appBar: AppBar(title: Text(kind.label)),
        body: SafeArea(
          child: _restoring
              ? const Center(child: CircularProgressIndicator())
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _field(_title, 'Nome do registro', limit: 120),
                      _select<String>(
                        'Moeda',
                        _currency,
                        currencyDigits.keys.toList(),
                        (value) => value,
                        _busy || _payments.isNotEmpty
                            ? null
                            : (value) => setState(() {
                                _currency = value;
                                final reference = widget.fx?.quote(
                                  value,
                                  _quoteTarget,
                                );
                                _rateSource = reference?.source ?? 'manual';
                                _rate.text = reference?.rate ?? '';
                                if (reference != null) {
                                  _rateDate.text = formatDate(reference.date);
                                }
                                _dirty = true;
                                _queueDraft();
                              }),
                      ),
                      if (expense || budget)
                        _select<String>(
                          'Categoria',
                          _category,
                          [
                            if (budget) 'all',
                            for (final category in ExpenseCategory.values)
                              category.name,
                          ],
                          (value) => value == 'all'
                              ? 'Orçamento geral'
                              : ExpenseCategory.values.byName(value).label,
                          _busy
                              ? null
                              : (value) => setState(() {
                                  _category = value;
                                  _dirty = true;
                                  _queueDraft();
                                }),
                        ),
                      const Text(
                        'Digite valores sem separador de milhares. Ex.: 125,50. '
                        'Trocar a moeda não converte valores.',
                      ),
                      const SizedBox(height: 8),
                      _field(
                        _amount,
                        expense
                            ? 'Valor previsto (opcional)'
                            : savings
                            ? 'Valor da meta'
                            : budget
                            ? 'Limite'
                            : 'Valor reembolsado',
                        numeric: true,
                      ),
                      if (expense) ...[
                        _field(
                          _actual,
                          'Valor realizado/contratado (opcional)',
                          numeric: true,
                        ),
                        _field(_count, 'Número de parcelas', numeric: true),
                        _paymentsEditor(),
                        _quoteEditor(),
                      ],
                      if (expense || savings || transfer)
                        _field(
                          _date,
                          expense
                              ? 'Primeiro vencimento'
                              : savings
                              ? 'Prazo da meta'
                              : 'Data do reembolso',
                          hint: 'dd/mm/aaaa',
                        ),
                      if (savings)
                        _field(_saved, 'Valor já guardado', numeric: true),
                      if (expense || transfer)
                        _select<String>(
                          transfer ? 'Quem enviou' : 'Quem pagou',
                          _payer,
                          _people,
                          participantLabel,
                          _busy
                              ? null
                              : (value) => setState(() {
                                  _payer = value;
                                  _dirty = true;
                                  _queueDraft();
                                }),
                        ),
                      if (transfer)
                        _select<String>(
                          'Quem recebeu',
                          _recipient,
                          _people,
                          participantLabel,
                          _busy
                              ? null
                              : (value) => setState(() {
                                  _recipient = value;
                                  _dirty = true;
                                  _queueDraft();
                                }),
                        ),
                      if (expense) ...[
                        Text(
                          'Divisão da despesa',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const Text(
                          'Marque quem participa. Pesos iguais dividem igualmente; '
                          'peso 2 representa o dobro da cota de peso 1.',
                        ),
                        for (final person in _people) ...[
                          CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(participantLabel(person)),
                            value: _weights.containsKey(person),
                            onChanged: _busy
                                ? null
                                : (checked) => setState(() {
                                    if (checked == true) {
                                      _weights[person] = 1;
                                    } else {
                                      _weights.remove(person);
                                    }
                                    _dirty = true;
                                    _queueDraft();
                                  }),
                          ),
                          if (_weights.containsKey(person))
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: TextFormField(
                                key: ValueKey('weight-$person'),
                                initialValue: _weights[person].toString(),
                                enabled: !_busy,
                                keyboardType: TextInputType.number,
                                decoration: InputDecoration(
                                  labelText:
                                      'Peso de ${participantLabel(person)} (1–100)',
                                ),
                                onChanged: (value) => setState(() {
                                  _weights[person] = int.tryParse(value) ?? 0;
                                  _dirty = true;
                                  _queueDraft();
                                  _queueDraft();
                                }),
                              ),
                            ),
                        ],
                      ],
                      if (_dirty && _aux != null && !_draftFailed)
                        OutlinedButton(
                          onPressed: _busy
                              ? null
                              : () async {
                                  setState(() => _busy = true);
                                  try {
                                    await _draftWrites;
                                    await _aux!.saveFinanceAux(
                                      widget.tripId,
                                      _draftKey,
                                      _draftData(),
                                    );
                                    if (mounted) _finish(null);
                                  } catch (_) {
                                    if (mounted) {
                                      setState(() {
                                        _busy = false;
                                        _error = 'Não foi possível guardar o rascunho.';
                                      });
                                    }
                                  }
                                },
                          child: const Text('Guardar rascunho e sair'),
                        ),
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
                        onPressed: _busy || _draftFailed ? null : _save,
                        child: const Text('Salvar registro'),
                      ),
                      if (widget.initial != null) ...[
                        const SizedBox(height: 8),
                        OutlinedButton(
                          onPressed: _busy ? null : _delete,
                          child: const Text('Excluir registro'),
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

class _PaymentDialog extends StatefulWidget {
  const _PaymentDialog({
    required this.currency,
    required this.count,
    required this.actual,
    required this.existing,
  });
  final String currency;
  final int count;
  final int actual;
  final List<FinancePayment> existing;

  @override
  State<_PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends State<_PaymentDialog> {
  int _index = 0;
  final _amount = TextEditingController();
  final _date = TextEditingController(
    text: formatDate(civilIso(DateTime.now())),
  );
  String? _error;

  int get _remaining =>
      widget.actual ~/ widget.count +
      (_index < widget.actual % widget.count ? 1 : 0) -
      widget.existing
          .where((p) => p.installment == _index)
          .fold<int>(0, (sum, p) => sum + p.amount);

  @override
  void dispose() {
    _amount.dispose();
    _date.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Registrar pagamento'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _select<int>(
          'Parcela',
          _index,
          List.generate(widget.count, (i) => i),
          (i) => '${i + 1}',
          (i) => setState(() => _index = i),
        ),
        Text('Falta pagar: ${money(_remaining, widget.currency)}'),
        TextField(
          controller: _amount,
          decoration: const InputDecoration(labelText: 'Valor pago'),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
        ),
        TextField(
          controller: _date,
          decoration: const InputDecoration(labelText: 'Data (dd/mm/aaaa)'),
        ),
        if (_error != null) Text(_error!),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: () {
          final amount = parseMoney(_amount.text, widget.currency);
          final date = fromBrazilianDate(_date.text);
          if (amount == null ||
              amount <= 0 ||
              amount > _remaining ||
              date == null) {
            setState(
              () => _error =
                  'Informe data e valor positivo até o saldo da parcela.',
            );
            return;
          }
          Navigator.of(context).pop(FinancePayment(_index, amount, date));
        },
        child: const Text('Adicionar'),
      ),
    ],
  );
}
