import 'trips.dart';

class FinancePayment {
  const FinancePayment(this.installment, this.amount, this.date);

  final int installment;
  final int amount;
  final String? date;

  Map<String, Object?> toJson() => {
    'installment': installment,
    'amount': amount,
    'date': date,
  };

  factory FinancePayment.fromJson(Map<String, dynamic> json) => FinancePayment(
    json['installment'] as int,
    json['amount'] as int,
    json['date'] as String?,
  );
}

class FxQuote {
  const FxQuote({required this.from, required this.to, required this.rate,
    required this.date, required this.source});

  final String from;
  final String to;
  final String rate;
  final String date;
  final String source;

  bool get valid => currencyDigits.containsKey(from) &&
      currencyDigits.containsKey(to) && from != to &&
      rateParts(rate) != null && parseCivilDate(date) != null &&
      (source == 'manual' || source == 'ECB');

  int convert(int amount) {
    final parts = rateParts(rate)!;
    final numerator = BigInt.from(amount) * parts.$1 * BigInt.from(currencyScale(to));
    final denominator = parts.$2 * BigInt.from(currencyScale(from));
    final result = (numerator + denominator ~/ BigInt.two) ~/ denominator;
    if (result > BigInt.from(maxMoney)) throw RangeError('Conversão acima do limite');
    return result.toInt();
  }

  Map<String, String> toJson() => {
    'from': from, 'to': to, 'rate': rate, 'date': date, 'source': source,
  };

  factory FxQuote.fromJson(Map<String, dynamic> json) => FxQuote(
    from: json['from'] as String, to: json['to'] as String,
    rate: json['rate'] as String, date: json['date'] as String,
    source: json['source'] as String,
  );
}

(BigInt, BigInt)? rateParts(String value) {
  final match = RegExp(r'^(\d{1,7})(?:[,.](\d{1,12}))?

enum FinanceKind {
  expense('Despesas'),
  budget('Orçamento'),
  savings('Metas'),
  transfer('Reembolsos');

  const FinanceKind(this.label);
  final String label;
}

enum ExpenseCategory {
  transport('Transporte'),
  lodging('Hospedagem'),
  food('Alimentação'),
  activities('Passeios e lazer'),
  shopping('Compras'),
  health('Saúde e seguros'),
  documents('Documentos e taxas'),
  other('Outros');

  const ExpenseCategory(this.label);
  final String label;
}

// ISO 4217 subset; no inferred exchange rate or mixed-currency total.
const currencyDigits = <String, int>{
  'BRL': 2,
  'USD': 2,
  'EUR': 2,
  'GBP': 2,
  'CAD': 2,
  'AUD': 2,
  'NZD': 2,
  'CHF': 2,
  'ARS': 2,
  'CLP': 0,
  'COP': 2,
  'MXN': 2,
  'UYU': 2,
  'PEN': 2,
  'JPY': 0,
  'KRW': 0,
  'CNY': 2,
  'HKD': 2,
  'SGD': 2,
  'THB': 2,
  'INR': 2,
  'AED': 2,
  'KWD': 3,
  'BHD': 3,
  'OMR': 3,
  'QAR': 2,
  'SAR': 2,
  'ZAR': 2,
  'TRY': 2,
  'SEK': 2,
  'NOK': 2,
  'DKK': 2,
  'PLN': 2,
  'CZK': 2,
  'HUF': 2,
  'ISK': 0,
  'RON': 2,
};
const maxMoney = 1000000000000;
const selfParticipant = 'self';

String participantKey(String name) => 'person:${name.trim()}';

String participantLabel(String key) =>
    key == selfParticipant ? 'Você' : key.substring(7);

bool validParticipant(String key) =>
    key == selfParticipant ||
    (key.startsWith('person:') && key.length > 7 && key.length <= 107);

int currencyScale(String currency) {
  final digits = currencyDigits[currency]!;
  return digits == 0 ? 1 : (digits == 2 ? 100 : 1000);
}

int? parseMoney(String input, String currency) {
  final digits = currencyDigits[currency];
  if (digits == null) return null;
  final match = RegExp(r'^(\d+)(?:[,.](\d+))?$').firstMatch(input.trim());
  if (match == null) return null;
  final fraction = match[2] ?? '';
  if (fraction.length > digits) return null;
  final whole = int.tryParse(match[1]!);
  final scale = currencyScale(currency);
  if (whole == null || whole > maxMoney ~/ scale) return null;
  final amount =
      whole * scale + (int.tryParse(fraction.padRight(digits, '0')) ?? 0);
  return amount <= maxMoney ? amount : null;
}

String moneyInput(int amount, String currency) {
  final digits = currencyDigits[currency]!;
  final scale = currencyScale(currency);
  final absolute = amount.abs();
  final whole = (absolute ~/ scale).toString();
  final fraction = (absolute % scale).toString().padLeft(digits, '0');
  return '${amount < 0 ? '-' : ''}$whole${digits == 0 ? '' : ',$fraction'}';
}

String money(int amount, String currency) =>
    '$currency ${moneyInput(amount, currency)}';

class FinanceEntry {
  const FinanceEntry({
    this.id,
    required this.tripId,
    required this.kind,
    required this.currency,
    required this.title,
    required this.amount,
    this.category,
    this.actual,
    this.date,
    this.installments = 1,
    this.paid = 0,
    this.payer = selfParticipant,
    this.weights = const {},
    this.recipient,
    this.saved = 0,
    this.payments,
    this.quote,
    this.importKey,
  });

  final int? id;
  final int tripId;
  final FinanceKind kind;
  final String currency;
  final String title;
  // Expense estimate; otherwise budget limit, savings target or transfer amount.
  final int amount;
  final ExpenseCategory? category;
  // Final agreed amount, including unpaid installments (null = estimate only).
  final int? actual;
  // Civil date of first installment, savings deadline or transfer.
  final String? date;
  final int installments;
  final int paid;
  final String payer;
  final Map<String, int> weights;
  final String? recipient;
  final int saved;
  // Null preserves the previous consecutive-installment representation.
  final List<FinancePayment>? payments;
  final FxQuote? quote;
  final String? importKey;

  int get committed => actual ?? amount;
  int installmentAmount(int index) => committed ~/ installments +
      (index < committed % installments ? 1 : 0);

  List<FinancePayment> get paymentHistory => payments ?? [
    if (kind == FinanceKind.expense && actual != null)
      for (var i = 0; i < paid; i++) FinancePayment(i, installmentAmount(i), null),
  ];

  int paidFor(int index) => paymentHistory.where((p) => p.installment == index)
      .fold<int>(0, (sum, p) => sum + p.amount);

  int get paidAmount => kind != FinanceKind.expense || actual == null
      ? 0
      : paymentHistory.fold<int>(0, (sum, p) => sum + p.amount);

  FinanceEntry withId(int value) => FinanceEntry(
    id: value,
    tripId: tripId,
    kind: kind,
    currency: currency,
    title: title,
    amount: amount,
    category: category,
    actual: actual,
    date: date,
    installments: installments,
    paid: paid,
    payer: payer,
    weights: weights,
    recipient: recipient,
    saved: saved,
    payments: payments,
    quote: quote,
    importKey: importKey,
  );

  String? validate() {
    if (tripId <= 0 || !currencyDigits.containsKey(currency)) {
      return 'Viagem ou moeda inválida.';
    }
    if (title.trim().isEmpty || title.length > 120) {
      return 'Informe um nome de até 120 caracteres.';
    }
    if (amount < 0 ||
        amount > maxMoney ||
        (actual != null && (actual! < 1 || actual! > maxMoney))) {
      return 'Informe valores válidos.';
    }
    if (kind != FinanceKind.expense && amount == 0) {
      return 'O valor deve ser positivo.';
    }
    if (kind == FinanceKind.expense) {
      if (amount == 0 && actual == null) return 'Informe o valor da despesa.';
      if (category == null ||
          date == null ||
          parseCivilDate(date!) == null ||
          installments < 1 ||
          installments > 120 ||
          paid < 0 ||
          paid > installments ||
          (actual == null && paid != 0) ||
          committed < installments ||
          !validParticipant(payer) ||
          weights.isEmpty ||
          weights.length > 51 ||
          weights.entries.any(
            (e) => !validParticipant(e.key) || e.value < 1 || e.value > 100,
          )) {
        return 'Revise categoria, data, parcelas, pagador e cotas.';
      }
      if (installmentDate(date!, installments - 1).compareTo('2200-12-31') >
          0) {
        return 'Parcelas fora do intervalo de datas permitido.';
      }
    }
    if (quote != null) {
      if (!quote!.valid || quote!.from != currency) return 'Cotação inválida ou incompatível com a moeda.';
      try { quote!.convert(amount); quote!.convert(actual ?? 0); }
      on RangeError { return 'Valor convertido acima do limite.'; }
    }
    if (importKey != null && (kind != FinanceKind.expense || !RegExp(r'^[a-f0-9]{64}
        (date == null ||
            parseCivilDate(date!) == null ||
            saved < 0 ||
            saved > maxMoney)) {
      return 'Revise a data da meta e o valor guardado.';
    }
    if (kind == FinanceKind.transfer &&
        (date == null ||
            parseCivilDate(date!) == null ||
            !validParticipant(payer) ||
            recipient == null ||
            !validParticipant(recipient!) ||
            payer == recipient)) {
      return 'Escolha duas pessoas diferentes e uma data válida.';
    }
    return null;
  }

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'currency': currency,
    'title': title,
    'amount': amount,
    'category': category?.name,
    'actual': actual,
    'date': date,
    'installments': installments,
    'paid': paid,
    'payer': payer,
    'weights': weights,
    'recipient': recipient,
    'saved': saved,
    'payments': payments?.map((p) => p.toJson()).toList(),
    'quote': quote?.toJson(),
    'importKey': importKey,
  };

  factory FinanceEntry.fromJson(int id, int tripId, Map<String, dynamic> json) {
    return FinanceEntry(
      id: id,
      tripId: tripId,
      kind: FinanceKind.values.byName(json['kind'] as String),
      currency: json['currency'] as String,
      title: json['title'] as String,
      amount: json['amount'] as int,
      category: json['category'] == null
          ? null
          : ExpenseCategory.values.byName(json['category'] as String),
      actual: json['actual'] as int?,
      date: json['date'] as String?,
      installments: json['installments'] as int,
      paid: json['paid'] as int,
      payer: json['payer'] as String,
      weights: Map<String, int>.from(json['weights'] as Map),
      recipient: json['recipient'] as String?,
      saved: json['saved'] as int,
      payments: (json['payments'] as List?)?.map((p) => FinancePayment.fromJson(Map<String, dynamic>.from(p as Map))).toList(),
      quote: json['quote'] == null ? null : FxQuote.fromJson(Map<String, dynamic>.from(json['quote'] as Map)),
      importKey: json['importKey'] as String?,
    );
  }
}

abstract interface class FinanceStore {
  Future<List<FinanceEntry>> listFinance(int tripId);
  Future<FinanceEntry> saveFinance(FinanceEntry entry);
  Future<void> deleteFinance(int tripId, int id);
}

abstract interface class FinanceAuxStore {
  Future<Map<String, dynamic>?> loadFinanceAux(int tripId, String key);
  Future<void> saveFinanceAux(int tripId, String key, Map<String, Object?> data);
  Future<void> clearFinanceAux(int tripId, String key);
}

String financeDraftKey(FinanceKind kind, int? id) => 'draft:${kind.name}:${id ?? 'new'}';

String installmentDate(String first, int offset) {
  final date = parseCivilDate(first)!;
  final month = DateTime.utc(date.year, date.month + offset);
  final last = DateTime.utc(month.year, month.month + 1, 0).day;
  final day = date.day < last ? date.day : last;
  return '${month.year.toString().padLeft(4, '0')}-'
      '${month.month.toString().padLeft(2, '0')}-'
      '${day.toString().padLeft(2, '0')}';
}

class Installment {
  const Installment(this.entry, this.index);
  final FinanceEntry entry;
  final int index;
  String get date => installmentDate(entry.date!, index);
  int get amount =>
      entry.committed ~/ entry.installments +
      (index < entry.committed % entry.installments ? 1 : 0);
  int get paidAmount => entry.paidFor(index);
  bool get paid => paidAmount == amount;
}

List<Installment> schedule(List<FinanceEntry> entries) {
  return [
    for (final entry in entries)
      if (entry.kind == FinanceKind.expense)
        for (var i = 0; i < entry.installments; i++) Installment(entry, i),
  ]..sort((a, b) {
    final byDate = a.date.compareTo(b.date);
    if (byDate != 0) return byDate;
    return (a.entry.id ?? 0).compareTo(b.entry.id ?? 0);
  });
}

/// Integer weighted split, largest remainder, stable key tie-break.
/// Sum of shares equals the amount exactly.
Map<String, int> splitAmount(int amount, Map<String, int> weights) {
  final keys = weights.keys.toList()..sort();
  final total = weights.values.fold<int>(0, (sum, weight) => sum + weight);
  if (total <= 0) throw ArgumentError('Cotas vazias');
  final shares = {
    for (final key in keys) key: amount * weights[key]! ~/ total,
  };
  final left = amount - shares.values.fold<int>(0, (a, b) => a + b);
  keys.sort((a, b) {
    final remainder = (amount * weights[b]! % total).compareTo(
      amount * weights[a]! % total,
    );
    return remainder == 0 ? a.compareTo(b) : remainder;
  });
  for (var i = 0; i < left; i++) {
    shares[keys[i]] = shares[keys[i]]! + 1;
  }
  return shares;
}

void _requireSameScope(Iterable<FinanceEntry> entries) {
  if (entries.map((e) => e.currency).toSet().length > 1 ||
      entries.map((e) => e.tripId).toSet().length > 1) {
    throw ArgumentError('Calcule valores por viagem e moeda.');
  }
}

class FinanceTotals {
  FinanceTotals(Iterable<FinanceEntry> entries) {
    _requireSameScope(entries);
    for (final entry in entries) {
      if (entry.kind != FinanceKind.expense) continue;
      planned += entry.amount;
      actual += entry.actual ?? 0;
      committed += entry.committed;
      paid += entry.paidAmount;
    }
  }
  int planned = 0;
  int actual = 0;
  int committed = 0;
  int paid = 0;
}

/// Positive = should receive, negative = owes. Reimbursements settle balances
/// and never enter the expense totals. Only actually paid installments count.
Map<String, int> balances(Iterable<FinanceEntry> entries) {
  _requireSameScope(entries);
  final result = <String, int>{};
  void add(String key, int value) {
    result.update(key, (old) => old + value, ifAbsent: () => value);
  }

  for (final e in entries) {
    if (e.kind == FinanceKind.expense && e.paidAmount > 0) {
      add(e.payer, e.paidAmount);
      for (final share in splitAmount(e.paidAmount, e.weights).entries) {
        add(share.key, -share.value);
      }
    } else if (e.kind == FinanceKind.transfer) {
      add(e.payer, e.amount);
      add(e.recipient!, -e.amount);
    }
  }
  return result;
}

int monthlySaving(FinanceEntry goal, DateTime today) {
  final date = parseCivilDate(goal.date!)!;
  final remaining = goal.amount - goal.saved;
  if (remaining <= 0) return 0;
  final months = (date.year - today.year) * 12 + date.month - today.month + 1;
  if (months <= 0) return remaining;
  return (remaining + months - 1) ~/ months;
}
).firstMatch(value.trim());
  if (match == null) return null;
  final fraction = match[2] ?? '';
  final denominator = BigInt.from(10).pow(fraction.length);
  final numerator = BigInt.parse(match[1]!) * denominator + BigInt.parse(fraction.isEmpty ? '0' : fraction);
  if (numerator <= BigInt.zero || numerator > denominator * BigInt.from(1000000)) return null;
  return (numerator, denominator);
}


enum FinanceKind {
  expense('Despesas'),
  budget('Orçamento'),
  savings('Metas'),
  transfer('Reembolsos');

  const FinanceKind(this.label);
  final String label;
}

enum ExpenseCategory {
  transport('Transporte'),
  lodging('Hospedagem'),
  food('Alimentação'),
  activities('Passeios e lazer'),
  shopping('Compras'),
  health('Saúde e seguros'),
  documents('Documentos e taxas'),
  other('Outros');

  const ExpenseCategory(this.label);
  final String label;
}

// ISO 4217 subset; no inferred exchange rate or mixed-currency total.
const currencyDigits = <String, int>{
  'BRL': 2,
  'USD': 2,
  'EUR': 2,
  'GBP': 2,
  'CAD': 2,
  'AUD': 2,
  'NZD': 2,
  'CHF': 2,
  'ARS': 2,
  'CLP': 0,
  'COP': 2,
  'MXN': 2,
  'UYU': 2,
  'PEN': 2,
  'JPY': 0,
  'KRW': 0,
  'CNY': 2,
  'HKD': 2,
  'SGD': 2,
  'THB': 2,
  'INR': 2,
  'AED': 2,
  'KWD': 3,
  'BHD': 3,
  'OMR': 3,
  'QAR': 2,
  'SAR': 2,
  'ZAR': 2,
  'TRY': 2,
  'SEK': 2,
  'NOK': 2,
  'DKK': 2,
  'PLN': 2,
  'CZK': 2,
  'HUF': 2,
  'ISK': 0,
  'RON': 2,
};
const maxMoney = 1000000000000;
const selfParticipant = 'self';

String participantKey(String name) => 'person:${name.trim()}';

String participantLabel(String key) =>
    key == selfParticipant ? 'Você' : key.substring(7);

bool validParticipant(String key) =>
    key == selfParticipant ||
    (key.startsWith('person:') && key.length > 7 && key.length <= 107);

int currencyScale(String currency) {
  final digits = currencyDigits[currency]!;
  return digits == 0 ? 1 : (digits == 2 ? 100 : 1000);
}

int? parseMoney(String input, String currency) {
  final digits = currencyDigits[currency];
  if (digits == null) return null;
  final match = RegExp(r'^(\d+)(?:[,.](\d+))?$').firstMatch(input.trim());
  if (match == null) return null;
  final fraction = match[2] ?? '';
  if (fraction.length > digits) return null;
  final whole = int.tryParse(match[1]!);
  final scale = currencyScale(currency);
  if (whole == null || whole > maxMoney ~/ scale) return null;
  final amount =
      whole * scale + (int.tryParse(fraction.padRight(digits, '0')) ?? 0);
  return amount <= maxMoney ? amount : null;
}

String moneyInput(int amount, String currency) {
  final digits = currencyDigits[currency]!;
  final scale = currencyScale(currency);
  final absolute = amount.abs();
  final whole = (absolute ~/ scale).toString();
  final fraction = (absolute % scale).toString().padLeft(digits, '0');
  return '${amount < 0 ? '-' : ''}$whole${digits == 0 ? '' : ',$fraction'}';
}

String money(int amount, String currency) =>
    '$currency ${moneyInput(amount, currency)}';

class FinanceEntry {
  const FinanceEntry({
    this.id,
    required this.tripId,
    required this.kind,
    required this.currency,
    required this.title,
    required this.amount,
    this.category,
    this.actual,
    this.date,
    this.installments = 1,
    this.paid = 0,
    this.payer = selfParticipant,
    this.weights = const {},
    this.recipient,
    this.saved = 0,
  });

  final int? id;
  final int tripId;
  final FinanceKind kind;
  final String currency;
  final String title;
  // Expense estimate; otherwise budget limit, savings target or transfer amount.
  final int amount;
  final ExpenseCategory? category;
  // Final agreed amount, including unpaid installments (null = estimate only).
  final int? actual;
  // Civil date of first installment, savings deadline or transfer.
  final String? date;
  final int installments;
  final int paid;
  final String payer;
  final Map<String, int> weights;
  final String? recipient;
  final int saved;

  int get committed => actual ?? amount;
  int get paidAmount {
    if (kind != FinanceKind.expense || actual == null) return 0;
    return actual! ~/ installments * paid +
        (paid < actual! % installments ? paid : actual! % installments);
  }

  FinanceEntry withId(int value) => FinanceEntry(
    id: value,
    tripId: tripId,
    kind: kind,
    currency: currency,
    title: title,
    amount: amount,
    category: category,
    actual: actual,
    date: date,
    installments: installments,
    paid: paid,
    payer: payer,
    weights: weights,
    recipient: recipient,
    saved: saved,
  );

  String? validate() {
    if (tripId <= 0 || !currencyDigits.containsKey(currency)) {
      return 'Viagem ou moeda inválida.';
    }
    if (title.trim().isEmpty || title.length > 120) {
      return 'Informe um nome de até 120 caracteres.';
    }
    if (amount < 0 ||
        amount > maxMoney ||
        (actual != null && (actual! < 1 || actual! > maxMoney))) {
      return 'Informe valores válidos.';
    }
    if (kind != FinanceKind.expense && amount == 0) {
      return 'O valor deve ser positivo.';
    }
    if (kind == FinanceKind.expense) {
      if (amount == 0 && actual == null) return 'Informe o valor da despesa.';
      if (category == null ||
          date == null ||
          parseCivilDate(date!) == null ||
          installments < 1 ||
          installments > 120 ||
          paid < 0 ||
          paid > installments ||
          (actual == null && paid != 0) ||
          committed < installments ||
          !validParticipant(payer) ||
          weights.isEmpty ||
          weights.length > 51 ||
          weights.entries.any(
            (e) => !validParticipant(e.key) || e.value < 1 || e.value > 100,
          )) {
        return 'Revise categoria, data, parcelas, pagador e cotas.';
      }
      if (installmentDate(date!, installments - 1).compareTo('2200-12-31') >
          0) {
        return 'Parcelas fora do intervalo de datas permitido.';
      }
    }
    if (kind == FinanceKind.savings &&
        (date == null ||
            parseCivilDate(date!) == null ||
            saved < 0 ||
            saved > maxMoney)) {
      return 'Revise a data da meta e o valor guardado.';
    }
    if (kind == FinanceKind.transfer &&
        (date == null ||
            parseCivilDate(date!) == null ||
            !validParticipant(payer) ||
            recipient == null ||
            !validParticipant(recipient!) ||
            payer == recipient)) {
      return 'Escolha duas pessoas diferentes e uma data válida.';
    }
    return null;
  }

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'currency': currency,
    'title': title,
    'amount': amount,
    'category': category?.name,
    'actual': actual,
    'date': date,
    'installments': installments,
    'paid': paid,
    'payer': payer,
    'weights': weights,
    'recipient': recipient,
    'saved': saved,
  };

  factory FinanceEntry.fromJson(int id, int tripId, Map<String, dynamic> json) {
    return FinanceEntry(
      id: id,
      tripId: tripId,
      kind: FinanceKind.values.byName(json['kind'] as String),
      currency: json['currency'] as String,
      title: json['title'] as String,
      amount: json['amount'] as int,
      category: json['category'] == null
          ? null
          : ExpenseCategory.values.byName(json['category'] as String),
      actual: json['actual'] as int?,
      date: json['date'] as String?,
      installments: json['installments'] as int,
      paid: json['paid'] as int,
      payer: json['payer'] as String,
      weights: Map<String, int>.from(json['weights'] as Map),
      recipient: json['recipient'] as String?,
      saved: json['saved'] as int,
    );
  }
}

abstract interface class FinanceStore {
  Future<List<FinanceEntry>> listFinance(int tripId);
  Future<FinanceEntry> saveFinance(FinanceEntry entry);
  Future<void> deleteFinance(int tripId, int id);
}

String installmentDate(String first, int offset) {
  final date = parseCivilDate(first)!;
  final month = DateTime.utc(date.year, date.month + offset);
  final last = DateTime.utc(month.year, month.month + 1, 0).day;
  final day = date.day < last ? date.day : last;
  return '${month.year.toString().padLeft(4, '0')}-'
      '${month.month.toString().padLeft(2, '0')}-'
      '${day.toString().padLeft(2, '0')}';
}

class Installment {
  const Installment(this.entry, this.index);
  final FinanceEntry entry;
  final int index;
  String get date => installmentDate(entry.date!, index);
  int get amount =>
      entry.committed ~/ entry.installments +
      (index < entry.committed % entry.installments ? 1 : 0);
  bool get paid => index < entry.paid;
}

List<Installment> schedule(List<FinanceEntry> entries) {
  return [
    for (final entry in entries)
      if (entry.kind == FinanceKind.expense)
        for (var i = 0; i < entry.installments; i++) Installment(entry, i),
  ]..sort((a, b) {
    final byDate = a.date.compareTo(b.date);
    if (byDate != 0) return byDate;
    return (a.entry.id ?? 0).compareTo(b.entry.id ?? 0);
  });
}

/// Integer weighted split, largest remainder, stable key tie-break.
/// Sum of shares equals the amount exactly.
Map<String, int> splitAmount(int amount, Map<String, int> weights) {
  final keys = weights.keys.toList()..sort();
  final total = weights.values.fold<int>(0, (sum, weight) => sum + weight);
  if (total <= 0) throw ArgumentError('Cotas vazias');
  final shares = {
    for (final key in keys) key: amount * weights[key]! ~/ total,
  };
  final left = amount - shares.values.fold<int>(0, (a, b) => a + b);
  keys.sort((a, b) {
    final remainder = (amount * weights[b]! % total).compareTo(
      amount * weights[a]! % total,
    );
    return remainder == 0 ? a.compareTo(b) : remainder;
  });
  for (var i = 0; i < left; i++) {
    shares[keys[i]] = shares[keys[i]]! + 1;
  }
  return shares;
}

void _requireSameScope(Iterable<FinanceEntry> entries) {
  if (entries.map((e) => e.currency).toSet().length > 1 ||
      entries.map((e) => e.tripId).toSet().length > 1) {
    throw ArgumentError('Calcule valores por viagem e moeda.');
  }
}

class FinanceTotals {
  FinanceTotals(Iterable<FinanceEntry> entries) {
    _requireSameScope(entries);
    for (final entry in entries) {
      if (entry.kind != FinanceKind.expense) continue;
      planned += entry.amount;
      actual += entry.actual ?? 0;
      committed += entry.committed;
      paid += entry.paidAmount;
    }
  }
  int planned = 0;
  int actual = 0;
  int committed = 0;
  int paid = 0;
}

/// Positive = should receive, negative = owes. Reimbursements settle balances
/// and never enter the expense totals. Only actually paid installments count.
Map<String, int> balances(Iterable<FinanceEntry> entries) {
  _requireSameScope(entries);
  final result = <String, int>{};
  void add(String key, int value) {
    result.update(key, (old) => old + value, ifAbsent: () => value);
  }

  for (final e in entries) {
    if (e.kind == FinanceKind.expense && e.paidAmount > 0) {
      add(e.payer, e.paidAmount);
      for (final share in splitAmount(e.paidAmount, e.weights).entries) {
        add(share.key, -share.value);
      }
    } else if (e.kind == FinanceKind.transfer) {
      add(e.payer, e.amount);
      add(e.recipient!, -e.amount);
    }
  }
  return result;
}

int monthlySaving(FinanceEntry goal, DateTime today) {
  final date = parseCivilDate(goal.date!)!;
  final remaining = goal.amount - goal.saved;
  if (remaining <= 0) return 0;
  final months = (date.year - today.year) * 12 + date.month - today.month + 1;
  if (months <= 0) return remaining;
  return (remaining + months - 1) ~/ months;
}
).hasMatch(importKey!))) {
      return 'Identificador de importação inválido.';
    }
    if (payments != null) {
      if (kind != FinanceKind.expense || (actual == null && payments!.isNotEmpty) || paid != 0 || payments!.length > 1000) {
        return 'Revise o histórico de pagamentos.';
      }
      final totals = <int, int>{};
      for (final payment in payments!) {
        if (payment.installment < 0 || payment.installment >= installments || payment.amount <= 0 || payment.amount > maxMoney || (payment.date != null && parseCivilDate(payment.date!) == null)) {
          return 'Pagamento inválido.';
        }
        totals.update(payment.installment, (sum) => sum + payment.amount, ifAbsent: () => payment.amount);
      }
      if (totals.entries.any((e) => e.value > installmentAmount(e.key))) {
        return 'Um pagamento excede o valor da parcela. Revise o histórico.';
      }
    }
    if (kind == FinanceKind.savings &&
        (date == null ||
            parseCivilDate(date!) == null ||
            saved < 0 ||
            saved > maxMoney)) {
      return 'Revise a data da meta e o valor guardado.';
    }
    if (kind == FinanceKind.transfer &&
        (date == null ||
            parseCivilDate(date!) == null ||
            !validParticipant(payer) ||
            recipient == null ||
            !validParticipant(recipient!) ||
            payer == recipient)) {
      return 'Escolha duas pessoas diferentes e uma data válida.';
    }
    return null;
  }

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'currency': currency,
    'title': title,
    'amount': amount,
    'category': category?.name,
    'actual': actual,
    'date': date,
    'installments': installments,
    'paid': paid,
    'payer': payer,
    'weights': weights,
    'recipient': recipient,
    'saved': saved,
  };

  factory FinanceEntry.fromJson(int id, int tripId, Map<String, dynamic> json) {
    return FinanceEntry(
      id: id,
      tripId: tripId,
      kind: FinanceKind.values.byName(json['kind'] as String),
      currency: json['currency'] as String,
      title: json['title'] as String,
      amount: json['amount'] as int,
      category: json['category'] == null
          ? null
          : ExpenseCategory.values.byName(json['category'] as String),
      actual: json['actual'] as int?,
      date: json['date'] as String?,
      installments: json['installments'] as int,
      paid: json['paid'] as int,
      payer: json['payer'] as String,
      weights: Map<String, int>.from(json['weights'] as Map),
      recipient: json['recipient'] as String?,
      saved: json['saved'] as int,
    );
  }
}

abstract interface class FinanceStore {
  Future<List<FinanceEntry>> listFinance(int tripId);
  Future<FinanceEntry> saveFinance(FinanceEntry entry);
  Future<void> deleteFinance(int tripId, int id);
}

String installmentDate(String first, int offset) {
  final date = parseCivilDate(first)!;
  final month = DateTime.utc(date.year, date.month + offset);
  final last = DateTime.utc(month.year, month.month + 1, 0).day;
  final day = date.day < last ? date.day : last;
  return '${month.year.toString().padLeft(4, '0')}-'
      '${month.month.toString().padLeft(2, '0')}-'
      '${day.toString().padLeft(2, '0')}';
}

class Installment {
  const Installment(this.entry, this.index);
  final FinanceEntry entry;
  final int index;
  String get date => installmentDate(entry.date!, index);
  int get amount =>
      entry.committed ~/ entry.installments +
      (index < entry.committed % entry.installments ? 1 : 0);
  bool get paid => index < entry.paid;
}

List<Installment> schedule(List<FinanceEntry> entries) {
  return [
    for (final entry in entries)
      if (entry.kind == FinanceKind.expense)
        for (var i = 0; i < entry.installments; i++) Installment(entry, i),
  ]..sort((a, b) {
    final byDate = a.date.compareTo(b.date);
    if (byDate != 0) return byDate;
    return (a.entry.id ?? 0).compareTo(b.entry.id ?? 0);
  });
}

/// Integer weighted split, largest remainder, stable key tie-break.
/// Sum of shares equals the amount exactly.
Map<String, int> splitAmount(int amount, Map<String, int> weights) {
  final keys = weights.keys.toList()..sort();
  final total = weights.values.fold<int>(0, (sum, weight) => sum + weight);
  if (total <= 0) throw ArgumentError('Cotas vazias');
  final shares = {
    for (final key in keys) key: amount * weights[key]! ~/ total,
  };
  final left = amount - shares.values.fold<int>(0, (a, b) => a + b);
  keys.sort((a, b) {
    final remainder = (amount * weights[b]! % total).compareTo(
      amount * weights[a]! % total,
    );
    return remainder == 0 ? a.compareTo(b) : remainder;
  });
  for (var i = 0; i < left; i++) {
    shares[keys[i]] = shares[keys[i]]! + 1;
  }
  return shares;
}

void _requireSameScope(Iterable<FinanceEntry> entries) {
  if (entries.map((e) => e.currency).toSet().length > 1 ||
      entries.map((e) => e.tripId).toSet().length > 1) {
    throw ArgumentError('Calcule valores por viagem e moeda.');
  }
}

class FinanceTotals {
  FinanceTotals(Iterable<FinanceEntry> entries) {
    _requireSameScope(entries);
    for (final entry in entries) {
      if (entry.kind != FinanceKind.expense) continue;
      planned += entry.amount;
      actual += entry.actual ?? 0;
      committed += entry.committed;
      paid += entry.paidAmount;
    }
  }
  int planned = 0;
  int actual = 0;
  int committed = 0;
  int paid = 0;
}

/// Positive = should receive, negative = owes. Reimbursements settle balances
/// and never enter the expense totals. Only actually paid installments count.
Map<String, int> balances(Iterable<FinanceEntry> entries) {
  _requireSameScope(entries);
  final result = <String, int>{};
  void add(String key, int value) {
    result.update(key, (old) => old + value, ifAbsent: () => value);
  }

  for (final e in entries) {
    if (e.kind == FinanceKind.expense && e.paidAmount > 0) {
      add(e.payer, e.paidAmount);
      for (final share in splitAmount(e.paidAmount, e.weights).entries) {
        add(share.key, -share.value);
      }
    } else if (e.kind == FinanceKind.transfer) {
      add(e.payer, e.amount);
      add(e.recipient!, -e.amount);
    }
  }
  return result;
}

int monthlySaving(FinanceEntry goal, DateTime today) {
  final date = parseCivilDate(goal.date!)!;
  final remaining = goal.amount - goal.saved;
  if (remaining <= 0) return 0;
  final months = (date.year - today.year) * 12 + date.month - today.month + 1;
  if (months <= 0) return remaining;
  return (remaining + months - 1) ~/ months;
}
).firstMatch(value.trim());
  if (match == null) return null;
  final fraction = match[2] ?? '';
  final denominator = BigInt.from(10).pow(fraction.length);
  final numerator = BigInt.parse(match[1]!) * denominator + BigInt.parse(fraction.isEmpty ? '0' : fraction);
  if (numerator <= BigInt.zero || numerator > denominator * BigInt.from(1000000)) return null;
  return (numerator, denominator);
}


enum FinanceKind {
  expense('Despesas'),
  budget('Orçamento'),
  savings('Metas'),
  transfer('Reembolsos');

  const FinanceKind(this.label);
  final String label;
}

enum ExpenseCategory {
  transport('Transporte'),
  lodging('Hospedagem'),
  food('Alimentação'),
  activities('Passeios e lazer'),
  shopping('Compras'),
  health('Saúde e seguros'),
  documents('Documentos e taxas'),
  other('Outros');

  const ExpenseCategory(this.label);
  final String label;
}

// ISO 4217 subset; no inferred exchange rate or mixed-currency total.
const currencyDigits = <String, int>{
  'BRL': 2,
  'USD': 2,
  'EUR': 2,
  'GBP': 2,
  'CAD': 2,
  'AUD': 2,
  'NZD': 2,
  'CHF': 2,
  'ARS': 2,
  'CLP': 0,
  'COP': 2,
  'MXN': 2,
  'UYU': 2,
  'PEN': 2,
  'JPY': 0,
  'KRW': 0,
  'CNY': 2,
  'HKD': 2,
  'SGD': 2,
  'THB': 2,
  'INR': 2,
  'AED': 2,
  'KWD': 3,
  'BHD': 3,
  'OMR': 3,
  'QAR': 2,
  'SAR': 2,
  'ZAR': 2,
  'TRY': 2,
  'SEK': 2,
  'NOK': 2,
  'DKK': 2,
  'PLN': 2,
  'CZK': 2,
  'HUF': 2,
  'ISK': 0,
  'RON': 2,
};
const maxMoney = 1000000000000;
const selfParticipant = 'self';

String participantKey(String name) => 'person:${name.trim()}';

String participantLabel(String key) =>
    key == selfParticipant ? 'Você' : key.substring(7);

bool validParticipant(String key) =>
    key == selfParticipant ||
    (key.startsWith('person:') && key.length > 7 && key.length <= 107);

int currencyScale(String currency) {
  final digits = currencyDigits[currency]!;
  return digits == 0 ? 1 : (digits == 2 ? 100 : 1000);
}

int? parseMoney(String input, String currency) {
  final digits = currencyDigits[currency];
  if (digits == null) return null;
  final match = RegExp(r'^(\d+)(?:[,.](\d+))?$').firstMatch(input.trim());
  if (match == null) return null;
  final fraction = match[2] ?? '';
  if (fraction.length > digits) return null;
  final whole = int.tryParse(match[1]!);
  final scale = currencyScale(currency);
  if (whole == null || whole > maxMoney ~/ scale) return null;
  final amount =
      whole * scale + (int.tryParse(fraction.padRight(digits, '0')) ?? 0);
  return amount <= maxMoney ? amount : null;
}

String moneyInput(int amount, String currency) {
  final digits = currencyDigits[currency]!;
  final scale = currencyScale(currency);
  final absolute = amount.abs();
  final whole = (absolute ~/ scale).toString();
  final fraction = (absolute % scale).toString().padLeft(digits, '0');
  return '${amount < 0 ? '-' : ''}$whole${digits == 0 ? '' : ',$fraction'}';
}

String money(int amount, String currency) =>
    '$currency ${moneyInput(amount, currency)}';

class FinanceEntry {
  const FinanceEntry({
    this.id,
    required this.tripId,
    required this.kind,
    required this.currency,
    required this.title,
    required this.amount,
    this.category,
    this.actual,
    this.date,
    this.installments = 1,
    this.paid = 0,
    this.payer = selfParticipant,
    this.weights = const {},
    this.recipient,
    this.saved = 0,
  });

  final int? id;
  final int tripId;
  final FinanceKind kind;
  final String currency;
  final String title;
  // Expense estimate; otherwise budget limit, savings target or transfer amount.
  final int amount;
  final ExpenseCategory? category;
  // Final agreed amount, including unpaid installments (null = estimate only).
  final int? actual;
  // Civil date of first installment, savings deadline or transfer.
  final String? date;
  final int installments;
  final int paid;
  final String payer;
  final Map<String, int> weights;
  final String? recipient;
  final int saved;

  int get committed => actual ?? amount;
  int get paidAmount {
    if (kind != FinanceKind.expense || actual == null) return 0;
    return actual! ~/ installments * paid +
        (paid < actual! % installments ? paid : actual! % installments);
  }

  FinanceEntry withId(int value) => FinanceEntry(
    id: value,
    tripId: tripId,
    kind: kind,
    currency: currency,
    title: title,
    amount: amount,
    category: category,
    actual: actual,
    date: date,
    installments: installments,
    paid: paid,
    payer: payer,
    weights: weights,
    recipient: recipient,
    saved: saved,
  );

  String? validate() {
    if (tripId <= 0 || !currencyDigits.containsKey(currency)) {
      return 'Viagem ou moeda inválida.';
    }
    if (title.trim().isEmpty || title.length > 120) {
      return 'Informe um nome de até 120 caracteres.';
    }
    if (amount < 0 ||
        amount > maxMoney ||
        (actual != null && (actual! < 1 || actual! > maxMoney))) {
      return 'Informe valores válidos.';
    }
    if (kind != FinanceKind.expense && amount == 0) {
      return 'O valor deve ser positivo.';
    }
    if (kind == FinanceKind.expense) {
      if (amount == 0 && actual == null) return 'Informe o valor da despesa.';
      if (category == null ||
          date == null ||
          parseCivilDate(date!) == null ||
          installments < 1 ||
          installments > 120 ||
          paid < 0 ||
          paid > installments ||
          (actual == null && paid != 0) ||
          committed < installments ||
          !validParticipant(payer) ||
          weights.isEmpty ||
          weights.length > 51 ||
          weights.entries.any(
            (e) => !validParticipant(e.key) || e.value < 1 || e.value > 100,
          )) {
        return 'Revise categoria, data, parcelas, pagador e cotas.';
      }
      if (installmentDate(date!, installments - 1).compareTo('2200-12-31') >
          0) {
        return 'Parcelas fora do intervalo de datas permitido.';
      }
    }
    if (kind == FinanceKind.savings &&
        (date == null ||
            parseCivilDate(date!) == null ||
            saved < 0 ||
            saved > maxMoney)) {
      return 'Revise a data da meta e o valor guardado.';
    }
    if (kind == FinanceKind.transfer &&
        (date == null ||
            parseCivilDate(date!) == null ||
            !validParticipant(payer) ||
            recipient == null ||
            !validParticipant(recipient!) ||
            payer == recipient)) {
      return 'Escolha duas pessoas diferentes e uma data válida.';
    }
    return null;
  }

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'currency': currency,
    'title': title,
    'amount': amount,
    'category': category?.name,
    'actual': actual,
    'date': date,
    'installments': installments,
    'paid': paid,
    'payer': payer,
    'weights': weights,
    'recipient': recipient,
    'saved': saved,
  };

  factory FinanceEntry.fromJson(int id, int tripId, Map<String, dynamic> json) {
    return FinanceEntry(
      id: id,
      tripId: tripId,
      kind: FinanceKind.values.byName(json['kind'] as String),
      currency: json['currency'] as String,
      title: json['title'] as String,
      amount: json['amount'] as int,
      category: json['category'] == null
          ? null
          : ExpenseCategory.values.byName(json['category'] as String),
      actual: json['actual'] as int?,
      date: json['date'] as String?,
      installments: json['installments'] as int,
      paid: json['paid'] as int,
      payer: json['payer'] as String,
      weights: Map<String, int>.from(json['weights'] as Map),
      recipient: json['recipient'] as String?,
      saved: json['saved'] as int,
    );
  }
}

abstract interface class FinanceStore {
  Future<List<FinanceEntry>> listFinance(int tripId);
  Future<FinanceEntry> saveFinance(FinanceEntry entry);
  Future<void> deleteFinance(int tripId, int id);
}

String installmentDate(String first, int offset) {
  final date = parseCivilDate(first)!;
  final month = DateTime.utc(date.year, date.month + offset);
  final last = DateTime.utc(month.year, month.month + 1, 0).day;
  final day = date.day < last ? date.day : last;
  return '${month.year.toString().padLeft(4, '0')}-'
      '${month.month.toString().padLeft(2, '0')}-'
      '${day.toString().padLeft(2, '0')}';
}

class Installment {
  const Installment(this.entry, this.index);
  final FinanceEntry entry;
  final int index;
  String get date => installmentDate(entry.date!, index);
  int get amount =>
      entry.committed ~/ entry.installments +
      (index < entry.committed % entry.installments ? 1 : 0);
  bool get paid => index < entry.paid;
}

List<Installment> schedule(List<FinanceEntry> entries) {
  return [
    for (final entry in entries)
      if (entry.kind == FinanceKind.expense)
        for (var i = 0; i < entry.installments; i++) Installment(entry, i),
  ]..sort((a, b) {
    final byDate = a.date.compareTo(b.date);
    if (byDate != 0) return byDate;
    return (a.entry.id ?? 0).compareTo(b.entry.id ?? 0);
  });
}

/// Integer weighted split, largest remainder, stable key tie-break.
/// Sum of shares equals the amount exactly.
Map<String, int> splitAmount(int amount, Map<String, int> weights) {
  final keys = weights.keys.toList()..sort();
  final total = weights.values.fold<int>(0, (sum, weight) => sum + weight);
  if (total <= 0) throw ArgumentError('Cotas vazias');
  final shares = {
    for (final key in keys) key: amount * weights[key]! ~/ total,
  };
  final left = amount - shares.values.fold<int>(0, (a, b) => a + b);
  keys.sort((a, b) {
    final remainder = (amount * weights[b]! % total).compareTo(
      amount * weights[a]! % total,
    );
    return remainder == 0 ? a.compareTo(b) : remainder;
  });
  for (var i = 0; i < left; i++) {
    shares[keys[i]] = shares[keys[i]]! + 1;
  }
  return shares;
}

void _requireSameScope(Iterable<FinanceEntry> entries) {
  if (entries.map((e) => e.currency).toSet().length > 1 ||
      entries.map((e) => e.tripId).toSet().length > 1) {
    throw ArgumentError('Calcule valores por viagem e moeda.');
  }
}

class FinanceTotals {
  FinanceTotals(Iterable<FinanceEntry> entries) {
    _requireSameScope(entries);
    for (final entry in entries) {
      if (entry.kind != FinanceKind.expense) continue;
      planned += entry.amount;
      actual += entry.actual ?? 0;
      committed += entry.committed;
      paid += entry.paidAmount;
    }
  }
  int planned = 0;
  int actual = 0;
  int committed = 0;
  int paid = 0;
}

/// Positive = should receive, negative = owes. Reimbursements settle balances
/// and never enter the expense totals. Only actually paid installments count.
Map<String, int> balances(Iterable<FinanceEntry> entries) {
  _requireSameScope(entries);
  final result = <String, int>{};
  void add(String key, int value) {
    result.update(key, (old) => old + value, ifAbsent: () => value);
  }

  for (final e in entries) {
    if (e.kind == FinanceKind.expense && e.paidAmount > 0) {
      add(e.payer, e.paidAmount);
      for (final share in splitAmount(e.paidAmount, e.weights).entries) {
        add(share.key, -share.value);
      }
    } else if (e.kind == FinanceKind.transfer) {
      add(e.payer, e.amount);
      add(e.recipient!, -e.amount);
    }
  }
  return result;
}

int monthlySaving(FinanceEntry goal, DateTime today) {
  final date = parseCivilDate(goal.date!)!;
  final remaining = goal.amount - goal.saved;
  if (remaining <= 0) return 0;
  final months = (date.year - today.year) * 12 + date.month - today.month + 1;
  if (months <= 0) return remaining;
  return (remaining + months - 1) ~/ months;
}

class ConsolidatedFinance {
  ConsolidatedFinance(Iterable<FinanceEntry> entries, String currency) {
    for (final entry in entries) {
      if (entry.kind != FinanceKind.expense) continue;
      final quote = entry.quote;
      if (entry.currency != currency &&
          (quote == null || !quote.valid || quote.to != currency || quote.from != entry.currency)) {
        missing++;
        continue;
      }
      int convert(int value) => entry.currency == currency ? value : quote!.convert(value);
      included++;
      planned += convert(entry.amount);
      actual += convert(entry.actual ?? 0);
      committed += convert(entry.committed);
      paid += convert(entry.paidAmount);
    }
  }
  int included = 0;
  int missing = 0;
  int planned = 0;
  int actual = 0;
  int committed = 0;
  int paid = 0;
}
