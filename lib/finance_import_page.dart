import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart';

import 'finance.dart';
import 'finance_import.dart';
import 'trips.dart';

class StatementImportPage extends StatefulWidget {
  const StatementImportPage({
    super.key,
    required this.tripId,
    required this.store,
    required this.currency,
    required this.existing,
  });
  final int tripId;
  final FinanceStore store;
  final String currency;
  final List<FinanceEntry> existing;

  @override
  State<StatementImportPage> createState() => _StatementImportPageState();
}

class _StatementImportPageState extends State<StatementImportPage> {
  final _text = TextEditingController();
  final _items = <StatementItem>[];
  final _selected = <int>{};
  final _categories = <int, ExpenseCategory>{};
  final _duplicates = <int>{};
  final _saved = <FinanceEntry>[];
  bool _positive = false;
  bool _busy = false;
  bool _allowPop = false;
  String? _message;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _preview(String text) {
    try {
      final preview = parseStatement(
        text,
        widget.currency,
        positiveExpenses: _positive,
      );
      final seen = <String>{
        for (final e in [...widget.existing, ..._saved])
          if (e.importKey != null) e.importKey!,
      };
      setState(() {
        _items
          ..clear()
          ..addAll(preview.items);
        _selected.clear();
        _categories.clear();
        _duplicates.clear();
        for (var i = 0; i < _items.length; i++) {
          final item = _items[i];
          _categories[i] = item.suggestedCategory;
          if (!seen.add(item.key)) _duplicates.add(i);
        }
        _message =
            '${_items.length} despesas encontradas; ${preview.ignored} linhas/entradas ignoradas; ${_duplicates.length} possíveis duplicatas. Nenhuma importada automaticamente.';
      });
    } on FormatException catch (error) {
      setState(() {
        _items.clear();
        _selected.clear();
        _message = error.message.toString();
      });
    }
  }

  Future<void> _pick() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      const channel = MethodChannel('br.com.miau.viagens/statements');
      final bytes = await channel.invokeMethod<Uint8List>('pickStatement');
      if (!mounted || bytes == null) return;
      String text;
      try {
        text = utf8.decode(bytes);
      } on FormatException {
        text = latin1.decode(bytes);
      }
      _preview(text);
    } catch (_) {
      if (mounted) {
        setState(
          () => _message = 'Não foi possível ler o arquivo selecionado.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() async {
    if (_busy || _selected.isEmpty) return;
    setState(() => _busy = true);
    var count = 0;
    for (final i in _selected.toList()..sort()) {
      try {
        final entry = await widget.store.saveFinance(
          _items[i].expense(widget.tripId, _categories[i]!),
        );
        _saved.add(entry);
        _selected.remove(i);
        _duplicates.add(i);
        count++;
      } catch (_) {
        if (mounted) {
          setState(
            () => _message =
                '$count registros salvos. A importação parou em uma falha ou duplicata; revise os demais.',
          );
        }
        break;
      }
    }
    if (mounted) {
      setState(() {
        _busy = false;
        if (_selected.isEmpty) {
          _message = '$count despesas importadas. Nenhum extrato foi enviado.';
        }
      });
    }
  }

  void _finish() {
    if (_busy) return;
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop(List.of(_saved));
    });
  }

  @override
  Widget build(BuildContext context) => PopScope<List<FinanceEntry>>(
    canPop: _allowPop,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _finish();
    },
    child: Scaffold(
      appBar: AppBar(title: const Text('Importar extrato')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'Somente despesas selecionadas serão gravadas. Sem conexão bancária, sem envio do extrato. OFX de uma conta ou CSV com Data, Descrição, Valor e Moeda opcional.',
            ),
            Text('Moeda padrão: ${widget.currency}'),
            CheckboxListTile(
              title: const Text('No CSV, despesas têm valores positivos'),
              value: _positive,
              onChanged: _busy
                  ? null
                  : (v) => setState(() => _positive = v ?? false),
            ),
            FilledButton(
              onPressed: _busy ? null : _pick,
              child: const Text('Escolher arquivo OFX / CSV'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _text,
              enabled: !_busy,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: 'Ou cole o conteúdo do extrato',
              ),
            ),
            OutlinedButton(
              onPressed: _busy ? null : () => _preview(_text.text),
              child: const Text('Analisar texto'),
            ),
            if (_busy) const LinearProgressIndicator(),
            if (_message != null) Text(_message!),
            for (var i = 0; i < _items.length; i++)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      CheckboxListTile(
                        title: Text(_items[i].title),
                        subtitle: Text(
                          '${formatDate(_items[i].day)} · ${money(_items[i].amount, _items[i].currency)}${_duplicates.contains(i) ? ' · possível duplicata / já importado' : ''}',
                        ),
                        value: _selected.contains(i),
                        onChanged: _busy || _duplicates.contains(i)
                            ? null
                            : (v) => setState(() {
                                if (v == true) {
                                  _selected.add(i);
                                } else {
                                  _selected.remove(i);
                                }
                              }),
                      ),
                      if (!_duplicates.contains(i))
                        DropdownButton<ExpenseCategory>(
                          isExpanded: true,
                          itemHeight: null,
                          value: _categories[i],
                          items: [
                            for (final c in ExpenseCategory.values)
                              DropdownMenuItem(value: c, child: Text(c.label)),
                          ],
                          onChanged: _busy
                              ? null
                              : (v) {
                                  if (v != null) {
                                    setState(() => _categories[i] = v);
                                  }
                                },
                        ),
                    ],
                  ),
                ),
              ),
            FilledButton(
              onPressed: _busy || _selected.isEmpty ? null : _import,
              child: Text('Importar ${_selected.length} selecionada(s)'),
            ),
            OutlinedButton(
              onPressed: _busy ? null : _finish,
              child: const Text('Concluir'),
            ),
          ],
        ),
      ),
    ),
  );
}
