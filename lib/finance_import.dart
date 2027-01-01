import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'finance.dart';
import 'trips.dart';

class StatementItem {
  const StatementItem(
    this.day,
    this.title,
    this.amount,
    this.currency,
    this.key,
  );
  final String day;
  final String title;
  final int amount;
  final String currency;
  final String key;

  ExpenseCategory get suggestedCategory {
    final label = normalizedSearch(title);
    if (RegExp(r'hotel|pousada|airbnb|hosped').hasMatch(label)) {
      return ExpenseCategory.lodging;
    }
    if (RegExp(r'uber|taxi|voo|aereo|metro|onibus|combustivel')
        .hasMatch(label)) {
      return ExpenseCategory.transport;
    }
    if (RegExp(r'restaurante|cafe|padaria|lanche|food|mercado')
        .hasMatch(label)) {
      return ExpenseCategory.food;
    }
    if (RegExp(r'museu|cinema|passeio|ingresso').hasMatch(label)) {
      return ExpenseCategory.activities;
    }
    return ExpenseCategory.other;
  }

  FinanceEntry expense(int tripId, ExpenseCategory category) => FinanceEntry(
    tripId: tripId,
    kind: FinanceKind.expense,
    currency: currency,
    title: title,
    amount: amount,
    actual: amount,
    category: category,
    date: day,
    payments: [FinancePayment(0, amount, day)],
    weights: const {selfParticipant: 1},
    importKey: key,
  );
}

class StatementPreview {
  const StatementPreview(this.items, this.ignored);
  final List<StatementItem> items;
  final int ignored;
}

String _fingerprint(
  String day,
  String title,
  int amount,
  String currency,
  String identity,
) => sha256
    .convert(
      utf8.encode(
        jsonEncode([day, normalizedSearch(title), amount, currency, identity]),
      ),
    )
    .toString();

String? _date(String raw) {
  final input = raw.trim();
  return parseCivilDate(input) != null ? input : fromBrazilianDate(input);
}

int? _debit(String raw, String currency, bool positiveExpenses) {
  final input = raw.trim();
  final negative = input.startsWith('-');
  if (!negative && !positiveExpenses) return null;
  if (negative && positiveExpenses) return null;
  final amount = parseMoney(input.replaceFirst(RegExp(r'^[-+]'), ''), currency);
  return amount == null || amount == 0 ? null : amount;
}

List<List<String>> _csv(String input, String delimiter) {
  final rows = <List<String>>[];
  var row = <String>[];
  var field = StringBuffer();
  var quoted = false;
  for (var i = 0; i < input.length; i++) {
    final char = input[i];
    if (char == '"') {
      if (quoted && i + 1 < input.length && input[i + 1] == '"') {
        field.write('"');
        i++;
      } else {
        quoted = !quoted;
      }
    } else if (!quoted && (char == delimiter || char == '\n' || char == '\r')) {
      row.add(field.toString());
      field = StringBuffer();
      if (char != delimiter) {
        if (row.any((v) => v.trim().isNotEmpty)) rows.add(row);
        row = [];
        if (char == '\r' && i + 1 < input.length && input[i + 1] == '\n') i++;
      }
    } else {
      field.write(char);
    }
  }
  if (quoted) throw const FormatException('Aspas CSV não fechadas');
  row.add(field.toString());
  if (row.any((v) => v.trim().isNotEmpty)) rows.add(row);
  return rows;
}

StatementPreview parseStatement(
  String input,
  String currency, {
  bool positiveExpenses = false,
}) {
  if (input.length > 2 * 1024 * 1024 || !currencyDigits.containsKey(currency)) {
    throw const FormatException('Arquivo ou moeda inválidos');
  }
  final items = <StatementItem>[];
  var ignored = 0;
  void add(
    String? day,
    String title,
    int? amount,
    String cur,
    String identity,
  ) {
    final name = title.trim();
    if (day == null || amount == null || name.isEmpty || name.length > 120) {
      ignored++;
      return;
    }
    if (items.length >= 2000) {
      throw const FormatException('Limite de 2000 despesas por arquivo');
    }
    items.add(
      StatementItem(
        day,
        name,
        amount,
        cur,
        _fingerprint(day, name, amount, cur, identity),
      ),
    );
  }

  if (RegExp(r'<OFX\b', caseSensitive: false).hasMatch(input)) {
    // OFX 1.x SGML and 2.x XML bank/credit-card transactions; reject mixed accounts.
    String? tag(String text, String name) => RegExp(
      '<$name>([^<\\r\\n]+)',
      caseSensitive: false,
    ).firstMatch(text)?[1]?.trim();
    final accountIds = RegExp(
      r'<ACCTID>([^<\r\n]+)',
      caseSensitive: false,
    ).allMatches(input).map((m) => m[1]!.trim()).toSet();
    final currencies = RegExp(
      r'<CURDEF>([A-Z]{3})',
      caseSensitive: false,
    ).allMatches(input).map((m) => m[1]!.toUpperCase()).toSet();
    if (accountIds.length > 1 || currencies.length > 1) {
      throw const FormatException('Exporte uma conta e moeda por arquivo');
    }
    final cur = currencies.firstOrNull ?? currency;
    if (!currencyDigits.containsKey(cur)) {
      throw const FormatException('Moeda OFX não suportada');
    }
    final records = RegExp(
      r'<STMTTRN>([\s\S]*?)(?:</STMTTRN>|(?=<STMTTRN>|</BANKTRANLIST>))',
      caseSensitive: false,
    ).allMatches(input);
    for (final record in records) {
      final text = record[1]!;
      final rawDate = tag(text, 'DTPOSTED') ?? '';
      final day = rawDate.length < 8
          ? null
          : _date(
              '${rawDate.substring(0, 4)}-${rawDate.substring(4, 6)}-${rawDate.substring(6, 8)}',
            );
      final fitid = tag(text, 'FITID') ?? '';
      final identity = fitid.isEmpty
          ? ''
          : '${accountIds.firstOrNull ?? ''}:$fitid';
      add(
        day,
        tag(text, 'NAME') ?? tag(text, 'MEMO') ?? '',
        _debit(tag(text, 'TRNAMT') ?? '', cur, false),
        cur,
        identity,
      );
    }
    if (items.isEmpty && ignored == 0) {
      throw const FormatException('Nenhuma transação OFX reconhecida');
    }
  } else {
    final text = input.replaceFirst('\uFEFF', '');
    final header = text.split(RegExp(r'[\r\n]')).first;
    final rows = _csv(text, header.contains(';') ? ';' : ',');
    if (rows.isEmpty) throw const FormatException('CSV vazio');
    final labels = rows.first.map(normalizedSearch).toList();
    int column(List<String> options) => labels.indexWhere(options.contains);
    final dateIndex = column([
      'data',
      'date',
      'data da transacao',
      'data de lancamento',
    ]);
    final titleIndex = column([
      'descricao',
      'description',
      'historico',
      'titulo',
      'name',
    ]);
    final amountIndex = column([
      'valor',
      'amount',
      'value',
      'valor da transacao',
    ]);
    final currencyIndex = column(['moeda', 'currency']);
    if ([dateIndex, titleIndex, amountIndex].any((i) => i < 0)) {
      throw const FormatException('CSV precisa de Data, Descrição e Valor');
    }
    for (final row in rows.skip(1)) {
      if (row.length != labels.length) {
        ignored++;
        continue;
      }
      final cur = currencyIndex < 0
          ? currency
          : row[currencyIndex].trim().toUpperCase();
      if (!currencyDigits.containsKey(cur)) {
        ignored++;
        continue;
      }
      add(
        _date(row[dateIndex]),
        row[titleIndex],
        _debit(row[amountIndex], cur, positiveExpenses),
        cur,
        '',
      );
    }
  }
  return StatementPreview(items, ignored);
}
