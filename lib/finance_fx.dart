import 'dart:convert';
import 'dart:io';

import 'finance.dart';
import 'trips.dart';

class FxTable {
  const FxTable(this.date, this.rates);

  final String date;
  final Map<String, String> rates;

  factory FxTable.parse(String xml) {
    final day = RegExp(r"""<Cube\s+time=['"](\d{4}-\d{2}-\d{2})['"]""")
        .firstMatch(xml);
    if (day == null || parseCivilDate(day[1]!) == null) {
      throw const FormatException('Data de cotação inválida');
    }
    final rates = <String, String>{'EUR': '1'};
    final pattern = RegExp(
      r"""<Cube\s+currency=['"]([A-Z]{3})['"]\s+rate=['"]([0-9.]+)['"]""",
    );
    for (final match in pattern.allMatches(xml)) {
      if (currencyDigits.containsKey(match[1]) &&
          rateParts(match[2]!) != null) {
        rates[match[1]!] = match[2]!;
      }
    }
    if (rates.length < 2) throw const FormatException('Cotação indisponível');
    return FxTable(day[1]!, rates);
  }

  factory FxTable.fromJson(Map<String, dynamic> json) {
    final date = json['date'] as String;
    final rates = Map<String, String>.from(json['rates'] as Map);
    if (parseCivilDate(date) == null ||
        rates['EUR'] != '1' ||
        rates.values.any((r) => rateParts(r) == null)) {
      throw const FormatException('Cache de cotação inválido');
    }
    return FxTable(date, rates);
  }

  Map<String, Object?> toJson() => {'date': date, 'rates': rates};

  FxQuote? quote(String from, String to) {
    if (from == to || !rates.containsKey(from) || !rates.containsKey(to)) {
      return null;
    }
    final a = rateParts(rates[from]!)!;
    final b = rateParts(rates[to]!)!;
    final scale = BigInt.from(10).pow(12);
    final divisor = b.$2 * a.$1;
    final scaled = (b.$1 * a.$2 * scale + divisor ~/ BigInt.two) ~/ divisor;
    final rate =
        '${scaled ~/ scale}.${(scaled % scale).toString().padLeft(12, '0')}';
    final quote = FxQuote(
      from: from,
      to: to,
      rate: rate,
      date: date,
      source: 'ECB',
    );
    return quote.valid ? quote : null;
  }
}

class FxRepository {
  FxRepository(this.store, {this.download = fetchEcb});
  final FinanceAuxStore store;
  final Future<String> Function() download;

  Future<FxTable?> latest(int tripId, {DateTime? now}) async {
    final today = (now ?? DateTime.now()).toUtc().toIso8601String().substring(
      0,
      10,
    );
    final cache = await store.loadFinanceAux(tripId, 'fx-cache');
    FxTable? old;
    if (cache != null) {
      try {
        old = FxTable.fromJson(
          Map<String, dynamic>.from(cache['table'] as Map),
        );
        if (cache['checked'] == today) return old;
      } catch (_) {
        old = null;
      }
    }
    try {
      final table = FxTable.parse(await download());
      if (table.date.compareTo(today) > 0 ||
          (old != null && table.date.compareTo(old.date) < 0)) {
        throw const FormatException('Data inesperada');
      }
      await store.saveFinanceAux(tripId, 'fx-cache', {
        'checked': today,
        'table': table.toJson(),
      });
      return table;
    } catch (_) {
      return old;
    }
  }
}

Future<String> fetchEcb() async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    final request = await client
        .getUrl(
          Uri.https(
            'www.ecb.europa.eu',
            '/stats/eurofxref/eurofxref-daily.xml',
          ),
        )
        .timeout(const Duration(seconds: 10));
    request.followRedirects = false;
    final response = await request.close().timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) {
      throw const HttpException('Cotação indisponível');
    }
    final bytes = <int>[];
    await for (final chunk in response.timeout(const Duration(seconds: 10))) {
      if (bytes.length + chunk.length > 65536) {
        throw const FormatException('Resposta excede limite');
      }
      bytes.addAll(chunk);
    }
    return utf8.decode(bytes);
  } finally {
    client.close(force: true);
  }
}
