import 'package:material_ui/material_ui.dart';

import 'packing.dart';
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
  String? _error;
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
      if (mounted) setState(() => _error = 'Não foi possível marcar o item. Tente novamente.');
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
            people: _people,
            existing: _items!,
            defaultTraveler: _traveler ?? packingSelf,
            defaultBag: _bag ?? BagKind.undecided,
            save: (item) => widget.store.savePacking(_id, item, editing: initial != null),
            remove: initial == null ? null : () => widget.store.deletePacking(_id, initial.id),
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
      final changed = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => _AllowancePage(
            people: _people,
            allowances: _allowances,
            save: (allowance) => widget.store.saveAllowance(_id, allowance),
            initialTraveler: _traveler ?? packingSelf,
            initialBag: _bag == null || _bag == BagKind.undecided ? BagKind.carryOn : _bag!,
          ),
        ),
      );
      if (mounted && changed == true) await _load();
    } finally {
      _editing = false;
    }
  }

  Widget _weightSummary() {
    final items = _items!;
    final pairs = <(String, BagKind)>{
      for (final item in items)
        if (item.bag != BagKind.undecided) (item.traveler, item.bag),
      for (final limit in _allowances) (limit.traveler, limit.bag),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Peso por viajante e bagagem', style: Theme.of(context).textTheme.titleMedium),
        const Text('Inclui o peso da mala vazia informado. Itens sem peso não entram na soma.'),
        if (pairs.isEmpty) const Text('Defina uma bagagem para calcular o peso.'),
        for (final pair in pairs)
          if ((_traveler == null || pair.$1 == _traveler) &&
              (_bag == null || pair.$2 == _bag))
            _weightCard(pair.$1, pair.$2),
        if (items.any((i) => i.bag == BagKind.undecided))
          const Text('Há itens ainda sem bagagem definida.'),
      ],
    );
  }

  Widget _weightCard(String traveler, BagKind bag) {
    final allowance = _allowances.where((a) => a.traveler == traveler && a.bag == bag).firstOrNull;
    final weight = BagWeight(
      _items!.where((i) => i.traveler == traveler && i.bag == bag),
      allowance: allowance,
    );
    final limit = allowance?.limitGrams;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(travelerLabel(traveler), style: Theme.of(context).textTheme.titleSmall),
            Text(bag.label),
            Text('Previsto: ${_kg(weight.planned)} kg • Guardado: ${_kg(weight.packed)} kg'),
            if (weight.unknown > 0)
              Text('${weight.unknown} unidade(s) sem peso; total parcial.'),
            if (limit != null) ...[
              Text('Limite informado: ${_kg(limit)} kg'),
              LinearProgressIndicator(value: (weight.planned / limit).clamp(0.0, 1.0).toDouble()),
              if (weight.exceeds)
                Text('Peso conhecido acima do limite', style: TextStyle(color: Theme.of(context).colorScheme.error))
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
              subtitle: Text('${travelerLabel(item.traveler)} · ${item.bag.label}\n${item.packed}/${item.quantity} guardado(s)'),
              value: done ? true : item.packed == 0 ? false : null,
              tristate: true,
              onChanged: _busy ? null : (_) => _change(item, done ? 0 : item.quantity),
            ),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                IconButton(
                  tooltip: 'Retirar uma unidade',
                  onPressed: _busy || item.packed == 0 ? null : () => _change(item,item.packed - 1),
                  icon: const Icon(Icons.remove_circle_outline),
                ),
                Text('${item.packed}/${item.quantity}'),
                IconButton(
                  tooltip: 'Guardar uma unidade',
                  onPressed: _busy || done ? null : () => _change(item,item.packed + 1),
                  icon: const Icon(Icons.add_circle_outline),
                ),
                TextButton(onPressed: _busy ? null : () => _edit(item), child: const Text('Editar')),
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
    final visible = all.where((item) =>
        (_traveler == null || item.traveler == _traveler) &&
        (_bag == null || item.bag == _bag) &&
        (!_pendingOnly || item.packed < item.quantity)).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Bagagem e checklist')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(widget.trip.title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            FilledButton(onPressed: _busy || _items == null ? null : () => _edit(), child: const Text('Adicionar item')),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                TextButton(onPressed: _busy || _items == null ? null : _suggest, child: const Text('Sugestões inteligentes')),
                TextButton(onPressed: _busy || _items == null ? null : _templates, child: const Text('Modelos')),
                TextButton(onPressed: _busy || _items == null ? null : _limits, child: const Text('Limites de peso')),
              ],
            ),
            if (_busy) const LinearProgressIndicator(),
            if (_error != null) ...[
              Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              TextButton(onPressed: _busy ? null : _load, child: const Text('Tentar novamente')),
            ],
            if (_items != null) ...[
              const SizedBox(height: 8),
              Text(progress.total == 0 ? 'Nenhum item cadastrado' : '${progress.packed} de ${progress.total} unidades guardadas'),
              if (progress.fraction != null)
                LinearProgressIndicator(value: progress.fraction),
              const SizedBox(height: 12),
              _packingSelect<String>(
                'Viajante', _traveler ?? '', ['',..._people],
                (value) => value.isEmpty ? 'Todos' : travelerLabel(value),
                (value) => setState(() => _traveler = value.isEmpty ? null : value),
              ),
              _packingSelect<String>(
                'Bagagem', _bag?.name ?? '', ['',...BagKind.values.map((b) => b.name)],
                (value) => value.isEmpty ? 'Todas' : BagKind.values.byName(value).label,
                (value) => setState(() => _bag = value.isEmpty ? null : BagKind.values.byName(value)),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Só itens pendentes'),
                value: _pendingOnly,
                onChanged: (value) => setState(() => _pendingOnly = value),
              ),
              if (visible.isEmpty) const Text('Nenhum item neste filtro.'),
              for (final category in PackingCategory.values)
                if (visible.any((item) => item.category == category)) ...[
                  const SizedBox(height: 12),
                  Text(category.label, style: Theme.of(context).textTheme.titleMedium),
                  for (final item in visible.where((item) => item.category == category)) _itemCard(item),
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
        onChanged: change == null ? null : (value) {
          if (value != null) change(value);
        },
      ),
    ),
  ),
);

Future<bool> _packingConfirm(BuildContext context, String title, String detail) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Text(detail),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Confirmar')),
        ],
      ),
    ) ?? false;

class _PackingEditor extends StatefulWidget {
  const _PackingEditor({
    required this.initial,
    required this.people,
    required this.existing,
    required this.defaultTraveler,
    required this.defaultBag,
    required this.save,
    this.remove,
  });

  final PackingItem? initial;
  final List<String> people;
  final List<PackingItem> existing;
  final String defaultTraveler;
  final BagKind defaultBag;
  final Future<void> Function(PackingItem) save;
  final Future<void> Function()? remove;

  @override
  State<_PackingEditor> createState() => _PackingEditorState();
}

class _PackingEditorState extends State<_PackingEditor> {
  late final _id = widget.initial?.id ?? packingId();
  late final _name = TextEditingController(text: widget.initial?.name);
  late final _quantity = TextEditingController(text: (widget.initial?.quantity ?? 1).toString());
  late final _packed = TextEditingController(text: (widget.initial?.packed ?? 0).toString());
  late final _grams = TextEditingController(text: widget.initial?.grams?.toString());
  late final _notes = TextEditingController(text: widget.initial?.notes);
  late String _traveler = widget.initial?.traveler ?? widget.defaultTraveler;
  late PackingCategory _category = widget.initial?.category ?? PackingCategory.other;
  late BagKind _bag = widget.initial?.bag ?? widget.defaultBag;
  bool _busy = false;
  bool _dirty = false;
  bool _allowPop = false;
  bool _confirming = false;
  String? _error;

  @override
  void dispose() {
    for (final controller in [_name,_quantity,_packed,_grams,_notes]) {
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
    if (quantity == null || packed == null || (_grams.text.trim().isNotEmpty && grams == null)) {
      setState(() => _error = 'Use números inteiros nas quantidades e no peso em gramas.');
      return;
    }
    final item = PackingItem(
      id: _id,name: _name.text.trim(),traveler:_traveler,category:_category,bag:_bag,
      quantity:quantity,packed:packed,grams:grams,notes:_notes.text.trim(),
    );
    final error = item.validate();
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    if (widget.existing.any((old) => old.id != item.id && old.dedupKey == item.dedupKey)) {
      setState(() => _error = 'Já existe um item com esse nome para este viajante. Edite o existente.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.save(item);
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
    final confirmed = await _packingConfirm(context,'Excluir item?','O item será removido desta lista.');
    _confirming = false;
    if (!confirmed || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.remove!();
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

  Widget _field(TextEditingController controller,String label,{int? limit,bool number=false}) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller:controller,
      enabled:!_busy,
      maxLength:limit,
      keyboardType:number ? TextInputType.number : TextInputType.text,
      decoration:InputDecoration(labelText:label),
      onChanged: (_) => setState(() => _dirty = true),
    ),
  );

  @override
  Widget build(BuildContext context) => PopScope<bool>(
    canPop:_allowPop || (!_dirty && !_busy),
    onPopInvokedWithResult:(didPop,_) async {
      if (didPop || _busy || _confirming) return;
      _confirming = true;
      final confirmed = await _packingConfirm(context,'Descartar alterações?','O item ainda não foi salvo.');
      _confirming = false;
      if (confirmed && mounted) _finish(false);
    },
    child:Scaffold(
      appBar:AppBar(title:Text(widget.initial == null ? 'Novo item' : 'Editar item')),
      body:SafeArea(
        child:SingleChildScrollView(
          padding:const EdgeInsets.all(20),
          child:Column(
            crossAxisAlignment:CrossAxisAlignment.stretch,
            children:[
              _field(_name,'Nome do item',limit:120),
              _packingSelect<String>('Viajante',_traveler,widget.people,travelerLabel,_busy ? null : (v) => setState(() {_traveler=v;_dirty=true;})),
              _packingSelect<PackingCategory>('Categoria',_category,PackingCategory.values,(v)=>v.label,_busy ? null : (v)=>setState(() {_category=v;_dirty=true;})),
              _packingSelect<BagKind>('Bagagem',_bag,BagKind.values,(v)=>v.label,_busy ? null : (v)=>setState(() {_bag=v;_dirty=true;})),
              _field(_quantity,'Quantidade',number:true),
              _field(_packed,'Quantidade guardada',number:true),
              _field(_grams,'Peso unitário em gramas (opcional)',number:true),
              _field(_notes,'Observações (sem dados sensíveis)',limit:500),
              if (_error != null) Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
              if (_busy) const LinearProgressIndicator(),
              FilledButton(onPressed:_busy ? null : _save,child:const Text('Salvar item')),
              if (widget.remove != null)
                TextButton(onPressed:_busy ? null : _delete,child:const Text('Excluir item')),
            ],
          ),
        ),
      ),
    ),
  );
}

class _AllowancePage extends StatefulWidget {
  const _AllowancePage({required this.people,required this.allowances,required this.save,required this.initialTraveler,required this.initialBag});
  final List<String> people;
  final List<BagAllowance> allowances;
  final Future<void> Function(BagAllowance) save;
  final String initialTraveler;
  final BagKind initialBag;

  @override
  State<_AllowancePage> createState()=>_AllowancePageState();
}

class _AllowancePageState extends State<_AllowancePage> {
  late String _traveler=widget.initialTraveler;
  late BagKind _bag=widget.initialBag;
  final _limit=TextEditingController();
  final _empty=TextEditingController();
  bool _busy=false;
  String? _error;

  @override
  void initState(){super.initState();_read();}
  void _read(){
    final current=widget.allowances.where((a)=>a.traveler==_traveler && a.bag==_bag).firstOrNull;
    _limit.text=current?.limitGrams==null ? '' : _kg(current!.limitGrams!);
    _empty.text=_kg(current?.emptyGrams??0);
  }
  @override
  void dispose(){_limit.dispose();_empty.dispose();super.dispose();}

  int? _parse(String input){
    final value=input.trim().replaceAll(',','.');
    if (!RegExp(r'^\d{1,3}(\.\d{1,3})?$').hasMatch(value)) return null;
    final parts=value.split('.');
    return int.parse(parts.first)*1000 + (parts.length==1 ? 0 : int.parse(parts[1].padRight(3,'0')));
  }

  Future<void> _save() async {
    if (_busy) return;
    final limit=_parse(_limit.text);
    final empty=_parse(_empty.text);
    if ((_limit.text.trim().isNotEmpty && limit==null) || empty==null){
      setState(()=>_error='Informe pesos em kg, com até três casas decimais.');
      return;
    }
    final allowance=BagAllowance(traveler:_traveler,bag:_bag,limitGrams:limit,emptyGrams:empty);
    if (!allowance.valid){setState(()=>_error='Confira os limites e o peso da mala.');return;}
    setState(()=>_busy=true);
    try {
      await widget.save(allowance);
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) setState((){_busy=false;_error='Não foi possível salvar o limite.';});
    }
  }
  @override
  Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('Limites de peso')),
    body:SafeArea(child:ListView(padding:const EdgeInsets.all(20),children:[
      const Text('Informe a franquia confirmada com a companhia. Não há limite padrão presumido.'),
      const SizedBox(height:12),
      _packingSelect<String>('Viajante',_traveler,widget.people,travelerLabel,_busy?null:(v)=>setState((){_traveler=v;_read();})),
      _packingSelect<BagKind>('Bagagem',_bag,BagKind.values.where((b)=>b!=BagKind.undecided).toList(),(v)=>v.label,_busy?null:(v)=>setState((){_bag=v;_read();})),
      TextField(controller:_limit,enabled:!_busy,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Limite em kg (opcional)')),
      const SizedBox(height:12),
      TextField(controller:_empty,enabled:!_busy,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Peso da mala vazia em kg')),
      if (_error!=null) Text(_error!),
      const SizedBox(height:12),
      FilledButton(onPressed:_busy?null:_save,child:const Text('Salvar limite')),
    ])),
  );
}
