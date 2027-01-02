import 'package:material_ui/material_ui.dart';

import 'collaboration.dart';
import 'collaboration_link.dart';
import 'finance.dart';
import 'itinerary.dart';
import 'packing.dart';
import 'cover_cloud.dart';
import 'trips.dart';

/// Explicit selection and reconciliation. An existing linked projection can be
/// updated in either direction; unselected and future personal records never
/// transfer. Opening this page makes no local or remote mutations.
class SharedLinkPage extends StatefulWidget {
  const SharedLinkPage({
    super.key,
    required this.store,
    required this.account,
    required this.trip,
    required this.workspace,
    required this.current,
    required this.refresh,
  });
  final SharedLinkStore store;
  final String account;
  final Trip trip;
  final SharedWorkspace workspace;
  final bool Function() current;
  final Future<SharedWorkspace> Function() refresh;

  @override
  State<SharedLinkPage> createState() => _SharedLinkPageState();
}

class _SharedLinkPageState extends State<SharedLinkPage> {
  SharedLinkReview? _review;
  bool _busy = false;
  bool _stale = false;
  String? _error;
  final _exports = <String>{};
  final _imports = <String>{};
  final _unlink = <String>{};
  final _choices = <String, bool>{};
  late final _service = SharedLinkService(widget.store);

  bool get _current => mounted && widget.current();

  @override
  void initState() {
    super.initState();
    CoverCloud.instance.addListener(_accountChanged);
    _load(widget.workspace);
  }

  void _accountChanged() {
    if (mounted && !widget.current()) setState(() {});
  }

  @override
  void dispose() {
    CoverCloud.instance.removeListener(_accountChanged);
    super.dispose();
  }

  Future<void> _load(SharedWorkspace? initial) async {
    if (_busy || !_current) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final fresh = initial ?? await widget.refresh();
      if (!_current || fresh.group.id != widget.workspace.group.id) {
        throw StateError('O acesso mudou.');
      }
      if (await widget.store.loadSharedDraft(widget.account, fresh.group.id) !=
          null) {
        throw StateError('Sincronize a fila do grupo antes de vincular itens.');
      }
      final review = await _service.review(
        widget.account,
        widget.trip.id!,
        fresh,
      );
      if (!_current) return;
      setState(() {
        _review = review;
        _stale = false;
        _exports.clear();
        _imports.clear();
        _unlink.clear();
        _choices.clear();
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _stale = true;
          _error = 'Não foi possível revisar os vínculos. Confira a viagem, a conexão e a fila de sincronização.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool get _changes =>
      _exports.isNotEmpty ||
      _imports.isNotEmpty ||
      _unlink.isNotEmpty ||
      (_review?.changes.any((c) => c.action != LinkAction.unchanged) ?? false);
  bool get _resolved =>
      _review?.changes.every(
        (c) =>
            c.action != LinkAction.conflict ||
            _unlink.contains(c.binding.sharedId) ||
            _choices.containsKey(c.binding.sharedId),
      ) ??
      false;

  Future<void> _apply() async {
    final review = _review;
    if (_busy ||
        _stale ||
        !_current ||
        review == null ||
        !_resolved ||
        !_changes) {
      return;
    }
    setState(() => _busy = true);
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: const Text('Sincronizar itens vinculados?'),
        content: const Text(
          'Os itens pessoais selecionados serão enviados ao grupo; após vincular, estes campos poderão ser sincronizados automaticamente ao atualizar o grupo. As alterações revisadas serão aplicadas à sua viagem. Valores previstos, datas e quantidades podem mudar. Notas, locais, pagamentos, documentos, fotos e outros registros não serão compartilhados. Desvincular preserva as duas cópias.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Aplicar vínculos'),
          ),
        ],
      ),
    );
    if (!_current || accepted != true) {
      if (mounted) setState(() => _busy = false);
      return;
    }
    try {
      final live = await widget.refresh();
      final result = await _service.apply(
        account: widget.account,
        trip: widget.trip,
        reviewed: review,
        fresh: live,
        exports: Set.of(_exports),
        imports: Set.of(_imports),
        preferLocal: Map.of(_choices),
        unlink: Set.of(_unlink),
        current: () => _current,
      );
      if (!mounted || !widget.current()) return;
      // The local transaction succeeded; remote changes are only staged.
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.outgoing
                ? 'Vínculos guardados. Alterações do grupo estão na fila de sincronização.'
                : 'Vínculos atualizados nesta viagem.',
          ),
        ),
      );
      Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _stale = true;
          _error = e is StateError ? 'Revise os vínculos: ${e.message}' : 'Não foi possível aplicar os vínculos. Nenhum registro foi alterado.';
        });
      }
    }
  }

  Widget _change(SharedLinkChange c) {
    final id = c.binding.sharedId;
    final local = c.local?.item, remote = c.remote?.item;
    final title = local?.title ?? remote?.title ?? 'Item indisponível';
    final label = switch (c.action) {
      LinkAction.unchanged => 'Sem alterações',
      LinkAction.local => 'Alteração pessoal para o grupo',
      LinkAction.remote => 'Alteração do grupo para sua viagem',
      LinkAction.conflict => 'As duas versões mudaram',
      LinkAction.detach => 'Item excluído ou incompatível. O vínculo será removido, sem apagar outra cópia.',
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            Text(label),
            if (c.action == LinkAction.conflict && !_unlink.contains(id)) ...[
              Text(
                'Sua versão: ${local!.title}\n${SharedProjection.summary(local)}',
              ),
              OutlinedButton(
                onPressed: _busy
                    ? null
                    : () => setState(() => _choices[id] = true),
                child: Text(
                  _choices[id] == true
                      ? 'Sua versão escolhida'
                      : 'Manter sua versão',
                ),
              ),
              Text(
                'Versão do grupo: ${remote!.title}\n${SharedProjection.summary(remote)}',
              ),
              OutlinedButton(
                onPressed: _busy
                    ? null
                    : () => setState(() => _choices[id] = false),
                child: Text(
                  _choices[id] == false
                      ? 'Versão do grupo escolhida'
                      : 'Manter versão do grupo',
                ),
              ),
            ] else if (c.action == LinkAction.remote && remote != null)
              Text(SharedProjection.summary(remote) ?? ''),
            if (c.action != LinkAction.detach)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _unlink.contains(id),
                onChanged: _busy
                    ? null
                    : (v) => setState(() => _toggle(_unlink, id, v)),
                title: const Text('Desvincular sem apagar dados'),
              ),
          ],
        ),
      ),
    );
  }

  void _toggle(Set<String> target, String key, bool? selected) {
    if (selected == true) {
      target.add(key);
    } else {
      target.remove(key);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.current()) {
      return Scaffold(
        appBar: AppBar(title: const Text('Vínculos indisponíveis')),
        body: const Center(
          child: Text('A conta foi alterada. Volte para continuar.'),
        ),
      );
    }
    final review = _review;
    return Scaffold(
      appBar: AppBar(title: const Text('Vincular itens pessoais')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              widget.trip.title,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Text('Grupo: ${widget.workspace.group.title}'),
            const Text(
              'Escolha o que vincular. Novos itens não são enviados automaticamente. Os vínculos existentes sincronizam os campos autorizados ao atualizar o grupo; conflitos e exclusões precisam de revisão.',
            ),
            const SizedBox(height: 8),
            const Text(
              'Roteiro: título, data, horário, duração e categoria. Orçamento: valores previstos, moeda e categoria. Bagagem: item, quantidade, progresso, categoria e peso. Não envie informações sensíveis no título.',
            ),
            if (_busy) const LinearProgressIndicator(),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (_stale)
              OutlinedButton(
                onPressed: _busy ? null : () => _load(null),
                child: const Text('Revisar novamente'),
              ),
            if (review != null && !_stale) ...[
              const SizedBox(height: 16),
              Text(
                'Itens vinculados',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              if (review.changes.isEmpty)
                const Text('Nenhum vínculo cadastrado.'),
              for (final c in review.changes) _change(c),
              const SizedBox(height: 16),
              Text(
                'Compartilhar itens da viagem',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              if (review.exports.isEmpty)
                const Text('Nenhum outro item compatível disponível.'),
              for (final kind in SharedKind.values) ...[
                if (review.exports.any((r) => r.kind == kind))
                  Text(
                    kind == SharedKind.expense
                        ? 'Orçamento e despesas previstas'
                        : kind.label,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                for (final r in review.exports.where((r) => r.kind == kind))
                  CheckboxListTile(
                    title: Text(review.preview(r).title),
                    subtitle: Text(
                      SharedProjection.summary(review.preview(r)) ?? '',
                    ),
                    value: _exports.contains(r.key),
                    onChanged: _busy
                        ? null
                        : (v) => setState(() => _toggle(_exports, r.key, v)),
                  ),
              ],
              const SizedBox(height: 16),
              Text(
                'Importar do grupo',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const Text(
                'Cria uma cópia pessoal vinculada. Não adiciona pagamentos, dados bancários, malas ou pessoas.',
              ),
              if (review.imports.isEmpty)
                const Text('Nenhum novo item compatível disponível.'),
              for (final item in review.imports)
                CheckboxListTile(
                  title: Text(item.title),
                  subtitle: Text(SharedProjection.summary(item) ?? ''),
                  value: _imports.contains(item.id),
                  onChanged: _busy
                      ? null
                      : (v) => setState(() => _toggle(_imports, item.id, v)),
                ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _busy || !_changes || !_resolved ? null : _apply,
                child: const Text('Sincronizar itens vinculados'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Editor for collaboration-native typed items. Shared-only participants do not
/// need a personal copy in order to change the selected public fields.
class SharedProjectionEditor extends StatefulWidget {
  const SharedProjectionEditor({
    super.key,
    required this.initial,
    this.current,
  });
  final SharedItem initial;
  final bool Function()? current;
  @override
  State<SharedProjectionEditor> createState() => _SharedProjectionEditorState();
}

class _SharedProjectionEditorState extends State<SharedProjectionEditor> {
  late final _projection = SharedProjection.decode(widget.initial);
  late final _title = TextEditingController(text: widget.initial.title);
  late final _date = TextEditingController(
    text: widget.initial.day == null ? '' : formatDate(widget.initial.day),
  );
  late final _minute = TextEditingController(
    text: _projection!.fields['minute'] == null
        ? ''
        : formatClock(_projection.fields['minute'] as int),
  );
  late final _duration = TextEditingController(
    text: _projection!.fields['duration']?.toString() ?? '',
  );
  late final _quantity = TextEditingController(
    text: _projection!.fields['quantity']?.toString() ?? '1',
  );
  late final _packed = TextEditingController(
    text: _projection!.fields['packed']?.toString() ?? '0',
  );
  late final _grams = TextEditingController(
    text: _projection!.fields['grams']?.toString() ?? '',
  );
  late String _currency = _projection!.fields['currency'] as String? ?? 'BRL';
  late final _amount = TextEditingController(
    text: _projection!.fields['amount'] == null
        ? ''
        : moneyInput(_projection.fields['amount'] as int, _currency),
  );
  late ActivityKind _activity = ActivityKind.values.firstWhere(
    (x) => x.name == _projection!.fields['kind'],
    orElse: () => ActivityKind.other,
  );
  late ExpenseCategory? _category = _projection!.fields['category'] == null
      ? null
      : ExpenseCategory.values.firstWhere(
          (x) => x.name == _projection.fields['category'],
          orElse: () => ExpenseCategory.other,
        );
  late PackingCategory _packing = PackingCategory.values.firstWhere(
    (x) => x.name == _projection!.fields['category'],
    orElse: () => PackingCategory.other,
  );
  String? _error;
  final _controllers = <TextEditingController>[];
  bool get _current => widget.current?.call() ?? true;
  @override
  void initState() {
    super.initState();
    CoverCloud.instance.addListener(_sessionChanged);
  }

  void _sessionChanged() {
    if (mounted && !_current) setState(() {});
  }

  @override
  void dispose() {
    CoverCloud.instance.removeListener(_sessionChanged);
    for (final c in _controllers) {
      c.dispose();
    }
    super.dispose();
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    int? max,
    TextInputType? keyboard,
  }) {
    if (!_controllers.contains(controller)) _controllers.add(controller);
    return TextField(
      controller: controller,
      maxLength: max,
      keyboardType: keyboard,
      decoration: InputDecoration(labelText: label),
    );
  }

  void _save() {
    if (!_current || _projection == null) return;
    final p = _projection;
    try {
      final SharedItem result;
      final title = _title.text.trim();
      switch (widget.initial.kind) {
        case SharedKind.activity:
          final day = fromBrazilianDate(_date.text);
          final minute = _minute.text.trim().isEmpty
              ? null
              : parseClock(_minute.text);
          final duration = _duration.text.trim().isEmpty
              ? null
              : int.tryParse(_duration.text);
          if (day == null ||
              (_minute.text.trim().isNotEmpty && minute == null) ||
              (_duration.text.trim().isNotEmpty && duration == null)) {
            throw const FormatException();
          }
          result = SharedProjection.activity(
            widget.initial.id,
            ItineraryActivity(
              tripId: 1,
              day: day,
              title: title,
              kind: _activity,
              minute: minute,
              duration: duration,
            ),
          );
        case SharedKind.expense:
          final kind = FinanceKind.values.byName(p.fields['kind'] as String);
          final amount = parseMoney(_amount.text, _currency);
          final day = kind == FinanceKind.expense
              ? fromBrazilianDate(_date.text)
              : null;
          if (amount == null ||
              amount <= 0 ||
              (kind == FinanceKind.expense && day == null)) {
            throw const FormatException();
          }
          result = SharedProjection.finance(
            widget.initial.id,
            FinanceEntry(
              tripId: 1,
              kind: kind,
              currency: _currency,
              title: title,
              amount: amount,
              category: _category,
              date: day,
            ),
          );
        case SharedKind.task:
          final quantity = int.tryParse(_quantity.text),
              packed = int.tryParse(_packed.text);
          final grams = _grams.text.trim().isEmpty
              ? null
              : int.tryParse(_grams.text);
          if (quantity == null ||
              packed == null ||
              (_grams.text.trim().isNotEmpty && grams == null)) {
            throw const FormatException();
          }
          result = SharedProjection.packing(
            widget.initial.id,
            PackingItem(
              id: packingId(),
              name: title,
              traveler: packingSelf,
              category: _packing,
              quantity: quantity,
              packed: packed,
              grams: grams,
            ),
          );
      }
      if (SharedProjection.decode(result) == null) {
        throw const FormatException();
      }
      Navigator.pop(context, result);
    } catch (_) {
      setState(() => _error = 'Confira os valores e os campos obrigatórios.');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_current || _projection == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Item vinculado')),
        body: const Center(child: Text('Não foi possível abrir este item.')),
      );
    }
    final kind = widget.initial.kind;
    return Scaffold(
      appBar: AppBar(title: const Text('Editar item vinculado')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'Estas alterações são visíveis aos participantes. As cópias pessoais vinculadas poderão ser atualizadas quando cada pessoa abrir e sincronizar o grupo.',
            ),
            _field(_title, 'Título', max: 120),
            if (kind == SharedKind.activity) ...[
              _field(_date, 'Data (dd/mm/aaaa)', max: 10),
              _field(_minute, 'Horário (hh:mm)', max: 5),
              _field(
                _duration,
                'Duração em minutos',
                max: 4,
                keyboard: TextInputType.number,
              ),
              DropdownButton<ActivityKind>(
                isExpanded: true,
                itemHeight: null,
                value: _activity,
                items: [
                  for (final k in ActivityKind.values)
                    DropdownMenuItem(value: k, child: Text(k.label)),
                ],
                onChanged: (k) {
                  if (k != null) setState(() => _activity = k);
                },
              ),
            ],
            if (kind == SharedKind.expense) ...[
              Text(
                _projection.fields['kind'] == 'budget'
                    ? 'Limite de orçamento'
                    : 'Despesa prevista',
              ),
              DropdownButton<String>(
                isExpanded: true,
                itemHeight: null,
                value: _currency,
                items: [
                  for (final c in currencyDigits.keys)
                    DropdownMenuItem(value: c, child: Text(c)),
                ],
                onChanged: (c) {
                  if (c != null) {
                    setState(() {
                      _currency = c;
                      _amount.clear();
                    });
                  }
                },
              ),
              _field(
                _amount,
                'Valor previsto',
                max: 24,
                keyboard: const TextInputType.numberWithOptions(decimal: true),
              ),
              if (_projection.fields['kind'] == 'expense')
                _field(_date, 'Data (dd/mm/aaaa)', max: 10),
              DropdownButton<ExpenseCategory?>(
                isExpanded: true,
                itemHeight: null,
                value: _category,
                items: [
                  if (_projection.fields['kind'] == 'budget')
                    const DropdownMenuItem<ExpenseCategory?>(
                      value: null,
                      child: Text('Todas as categorias'),
                    ),
                  for (final k in ExpenseCategory.values)
                    DropdownMenuItem<ExpenseCategory?>(
                      value: k,
                      child: Text(k.label),
                    ),
                ],
                onChanged: (k) => setState(() => _category = k),
              ),
            ],
            if (kind == SharedKind.task) ...[
              _field(
                _quantity,
                'Quantidade',
                max: 3,
                keyboard: TextInputType.number,
              ),
              _field(
                _packed,
                'Quantidade guardada',
                max: 3,
                keyboard: TextInputType.number,
              ),
              _field(
                _grams,
                'Peso unitário em gramas (opcional)',
                max: 6,
                keyboard: TextInputType.number,
              ),
              DropdownButton<PackingCategory>(
                isExpanded: true,
                itemHeight: null,
                value: _packing,
                items: [
                  for (final k in PackingCategory.values)
                    DropdownMenuItem(value: k, child: Text(k.label)),
                ],
                onChanged: (k) {
                  if (k != null) setState(() => _packing = k);
                },
              ),
            ],
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            FilledButton(
              onPressed: _save,
              child: const Text('Guardar alteração local'),
            ),
          ],
        ),
      ),
    );
  }
}
