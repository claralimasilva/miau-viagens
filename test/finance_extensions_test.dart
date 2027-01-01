import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miau_viagens/finance.dart';
import 'package:miau_viagens/finance_fx.dart';
import 'package:miau_viagens/finance_import.dart';
import 'package:miau_viagens/preferences.dart';
import 'package:miau_viagens/trips.dart';

FinanceEntry expense(
  int tripId, {
  List<FinancePayment>? payments,
  FxQuote? quote,
}) => FinanceEntry(
  tripId: tripId,
  kind: FinanceKind.expense,
  currency: 'EUR',
  title: 'Hotel',
  amount: 10001,
  actual: 10001,
  date: '2027-01-31',
  installments: 3,
  weights: const {selfParticipant: 1, 'person:Ana': 1},
  category: ExpenseCategory.lodging,
  payments: payments,
  quote: quote,
);

const xml = """
<gesmes:Envelope><Cube><Cube time='2026-12-31'>
<Cube currency='BRL' rate='6.0522'/><Cube currency='USD' rate='1.0585'/>
</Cube></Cube></gesmes:Envelope>
""";

void main() {
  test('pagamentos parciais em qualquer ordem, sem exceder parcela', () {
    final e = expense(
      1,
      payments: const [
        FinancePayment(2, 1000, '2027-01-10'),
        FinancePayment(0, 500, '2027-01-11'),
        FinancePayment(2, 2333, '2027-01-12'),
      ],
    );
    expect(e.validate(), isNull);
    expect(e.paidAmount, 3833);
    expect(schedule([e]).map((i) => i.paidAmount), [500, 0, 3333]);
    expect(schedule([e]).map((i) => i.paid), [false, false, true]);
    expect(balances([e]).values.reduce((a, b) => a + b), 0);
    expect(
      expense(1, payments: const [FinancePayment(1, 3335, null)]).validate(),
      isNotNull,
    );
    final restored = FinanceEntry.fromJson(
      1,
      1,
      Map<String, dynamic>.from(e.toJson()),
    );
    expect(restored.paymentHistory.length, 3);
    expect(restored.paidAmount, 3833);
  });

  test('cotação BCE, conversão inteira e consolidado parcial', () {
    final table = FxTable.parse(xml);
    final quote = table.quote('EUR', 'BRL')!;
    expect(quote.date, '2026-12-31');
    expect(quote.convert(10000), 60522);
    expect(table.quote('KWD', 'BRL'), isNull);
    final totals = ConsolidatedFinance([
      expense(1, quote: quote),
      expense(1),
    ], 'BRL');
    expect(totals.included, 1);
    expect(totals.missing, 1);
    expect(totals.committed, 60528);
  });

  test('cache diário, rascunho e deduplicação de extratos no SQLite', () async {
    final db = LocalDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final trip = await db.saveTrip(
      const Trip(
        title: 'Viagem',
        destination: 'Lisboa',
        country: 'Portugal',
        kind: TripKind.international,
        status: TripStatus.planning,
      ),
    );
    final id = trip.id!;
    var requests = 0;
    final repo = FxRepository(
      db,
      download: () async {
        requests++;
        return xml;
      },
    );
    final now = DateTime.utc(2027, 1, 1);
    expect((await repo.latest(id, now: now))?.date, '2026-12-31');
    expect((await repo.latest(id, now: now))?.date, '2026-12-31');
    expect(requests, 1);
    final offline = FxRepository(
      db,
      download: () async => throw StateError('offline'),
    );
    expect(
      (await offline.latest(id, now: DateTime.utc(2027, 1, 2)))?.date,
      '2026-12-31',
    );
    final key = financeDraftKey(FinanceKind.expense, null);
    await db.saveFinanceAux(id, key, {
      'fields': ['Hotel', '12,'],
    });
    final csv = parseStatement(
      'Data;Descrição;Valor;Moeda\n01/01/2027;Hotel;-50,00;EUR\n02/01/2027;Salário;100,00;EUR',
      'BRL',
    );
    expect(csv.items.single.amount, 5000);
    expect(csv.ignored, 1);
    final imported = csv.items.single.expense(id, ExpenseCategory.lodging);
    await db.saveFinance(imported);
    expect(await db.loadFinanceAux(id, key), isNotNull);
    await expectLater(db.saveFinance(imported), throwsA(anything));
    expect((await db.listFinance(id)).length, 1);
    await db.saveFinance(expense(id));
    expect(await db.loadFinanceAux(id, key), isNull);
    await db.deleteTrip(id);
    expect(await db.listFinance(id), isEmpty);
    expect(await db.loadFinanceAux(id, 'fx-cache'), isNull);
  });

  test('OFX débito e crédito, identificador estável', () {
    const content =
        '<OFX><CURDEF>BRL<ACCTID>test<BANKTRANLIST>'
        '<STMTTRN><DTPOSTED>20270101000000<TRNAMT>-12.50<FITID>1<NAME>Uber</STMTTRN>'
        '<STMTTRN><DTPOSTED>20270102<TRNAMT>20.00<FITID>2<NAME>Crédito</STMTTRN>'
        '</BANKTRANLIST></OFX>';
    final first = parseStatement(content, 'USD');
    expect(first.items.single.currency, 'BRL');
    expect(first.items.single.amount, 1250);
    expect(first.items.single.suggestedCategory, ExpenseCategory.transport);
    expect(first.ignored, 1);
    expect(
      parseStatement(content, 'USD').items.single.key,
      first.items.single.key,
    );
  });
}
