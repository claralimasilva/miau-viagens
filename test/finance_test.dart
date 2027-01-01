import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miau_viagens/finance.dart';
import 'package:miau_viagens/itinerary.dart';
import 'package:miau_viagens/preferences.dart';
import 'package:miau_viagens/trips.dart';

// Frozen Batch 3 schema, with no finance table.
class LegacyV3Database extends LocalDatabase {
  LegacyV3Database(super.executor, {super.coverDirectory});

  @override
  int get schemaVersion => 3;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {
      await customStatement('''
        CREATE TABLE preferences (
          id INTEGER PRIMARY KEY CHECK (id = 1),
          welcomed INTEGER NOT NULL CHECK (welcomed IN (0, 1)),
          appearance TEXT NOT NULL,
          palette TEXT NOT NULL,
          tab INTEGER NOT NULL CHECK (tab BETWEEN 0 AND 4)
        )
      ''');
      await customStatement('''
    CREATE TABLE trips (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      title TEXT NOT NULL,
      destination TEXT NOT NULL,
      country TEXT NOT NULL,
      kind TEXT NOT NULL CHECK (kind IN ('national', 'international')),
      status TEXT NOT NULL CHECK (status IN (
        'wished', 'planning', 'confirmed', 'underway', 'completed', 'cancelled'
      )),
      start_date TEXT,
      end_date TEXT,
      companions TEXT NOT NULL,
      cover_style TEXT NOT NULL,
      cover_digest TEXT CHECK (cover_digest IS NULL OR length(cover_digest) = 64),
      CHECK ((start_date IS NULL AND end_date IS NULL) OR
        (start_date IS NOT NULL AND end_date IS NOT NULL AND start_date <= end_date))
    )
  ''');
      await customStatement('''
    CREATE TABLE trip_drafts (
      draft_key TEXT PRIMARY KEY,
      fields TEXT NOT NULL,
      cover_digest TEXT CHECK (cover_digest IS NULL OR length(cover_digest)=64)
    )
  ''');
      await customStatement('''
      CREATE TABLE itinerary_activities (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        trip_id INTEGER NOT NULL,
        day TEXT NOT NULL,
        title TEXT NOT NULL,
        kind TEXT NOT NULL CHECK (kind IN (
          'attraction','restaurant','transport','freeTime','other'
        )),
        minute INTEGER CHECK (minute IS NULL OR minute BETWEEN 0 AND 1439),
        duration INTEGER CHECK (duration IS NULL OR duration BETWEEN 1 AND 1440),
        place TEXT NOT NULL,
        notes TEXT NOT NULL,
        zone TEXT NOT NULL,
        position INTEGER NOT NULL CHECK (position >= 0)
      )
    ''');
      await customStatement(
        'CREATE INDEX itinerary_trip_day ON itinerary_activities(trip_id,day,position,id)',
      );
    },
  );
}

FinanceEntry expense(
  int tripId, {
  int? id,
  String currency = 'BRL',
  int? actual = 10001,
  int amount = 12000,
  int paid = 2,
}) => FinanceEntry(
  id: id,
  tripId: tripId,
  kind: FinanceKind.expense,
  title: 'Hospedagem',
  currency: currency,
  amount: amount,
  actual: actual,
  category: ExpenseCategory.lodging,
  date: '2027-01-31',
  installments: 3,
  paid: paid,
  weights: const {selfParticipant: 1, 'person:Ana': 2},
);

FinanceEntry budget(int tripId, {String currency = 'BRL'}) => FinanceEntry(
  tripId: tripId,
  kind: FinanceKind.budget,
  currency: currency,
  title: 'Limite geral',
  amount: 15000,
);

Future<Trip> createTrip(LocalDatabase db) => db.saveTrip(
  const Trip(
    title: 'Viagem',
    destination: 'Lisboa',
    country: 'Portugal',
    kind: TripKind.international,
    status: TripStatus.planning,
    companions: ['Ana'],
  ),
);

void main() {
  test('moedas respeitam precisão e rejeitam entrada ambígua ou inválida', () {
    expect(parseMoney('12,34', 'BRL'), 1234);
    expect(parseMoney('12.34', 'EUR'), 1234);
    expect(parseMoney('1,234', 'KWD'), 1234);
    expect(parseMoney('12', 'JPY'), 12);
    expect(parseMoney('12,5', 'JPY'), isNull);
    expect(parseMoney('1.234,56', 'BRL'), isNull);
    expect(parseMoney('-10', 'BRL'), isNull);
    expect(parseMoney('100', 'ABC'), isNull);
    expect(moneyInput(1234, 'KWD'), '1,234');
    expect(moneyInput(-1001, 'BRL'), '-10,01');
  });

  test('parcelas preservam centavos e vencimento em mês curto', () {
    final entry = expense(1);
    expect(entry.validate(), isNull);
    final installments = schedule([entry]);
    expect(installments.map((i) => i.amount), [3334, 3334, 3333]);
    expect(installments.map((i) => i.date), [
      '2027-01-31',
      '2027-02-28',
      '2027-03-31',
    ]);
    expect(installments.map((i) => i.paid), [true, true, false]);
    expect(entry.paidAmount, 6668);
    expect(installmentDate('2028-01-31', 1), '2028-02-29');
    expect(expense(1, actual: null, paid: 1).validate(), isNotNull);
  });

  test('previsto e contratado não somam duas vezes; cotas fecham saldo', () {
    final entry = expense(1);
    final estimate = expense(1, actual: null, paid: 0, amount: 3000);
    final transfer = FinanceEntry(
      tripId: 1,
      kind: FinanceKind.transfer,
      currency: 'BRL',
      title: 'Acerto',
      amount: 2000,
      date: '2027-02-15',
      payer: 'person:Ana',
      recipient: selfParticipant,
    );
    final totals = FinanceTotals([entry, estimate, transfer]);
    expect(totals.planned, 15000);
    expect(totals.actual, 10001);
    expect(totals.committed, 13001);
    expect(totals.paid, 6668);
    final shares = splitAmount(10001, entry.weights);
    expect(shares.values.reduce((a, b) => a + b), 10001);
    expect(shares, {selfParticipant: 3334, 'person:Ana': 6667});
    final account = balances([entry, estimate, transfer]);
    expect(account[selfParticipant], 2445);
    expect(account['person:Ana'], -2445);
    expect(account.values.reduce((a, b) => a + b), 0);
    expect(splitAmount(1, {'a': 1, 'b': 1}), {'a': 1, 'b': 0});
  });

  test('meta mensal arredonda para cima sem valor negativo', () {
    const goal = FinanceEntry(
      tripId: 1,
      kind: FinanceKind.savings,
      currency: 'BRL',
      title: 'Economia',
      amount: 10001,
      saved: 1000,
      date: '2027-03-31',
    );
    expect(goal.validate(), isNull);
    expect(monthlySaving(goal, DateTime(2027, 1, 1)), 3001);
    expect(monthlySaving(goal, DateTime(2027, 4, 1)), 9001);
  });

  test('CRUD local, moedas e viagens isoladas; orçamento único', () async {
    final db = LocalDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final trip = await createTrip(db);
    final other = await createTrip(db);
    final first = await db.saveFinance(expense(trip.id!));
    final eur = await db.saveFinance(expense(trip.id!, currency: 'EUR'));
    await db.saveFinance(expense(other.id!));
    await db.saveFinance(budget(trip.id!));
    await expectLater(db.saveFinance(budget(trip.id!)), throwsStateError);
    await db.saveFinance(budget(trip.id!, currency: 'EUR'));
    final edited = await db.saveFinance(
      expense(trip.id!, id: first.id, paid: 3),
    );
    expect(edited.id, first.id);
    expect(edited.paidAmount, 10001);
    final entries = await db.listFinance(trip.id!);
    expect(entries.length, 4);
    expect(entries.where((e) => e.currency == 'EUR').length, 2);
    await expectLater(db.deleteFinance(other.id!, eur.id!), throwsStateError);
    await db.deleteFinance(trip.id!, eur.id!);
    expect((await db.listFinance(trip.id!)).length, 3);
    await db.deleteTrip(trip.id!);
    expect(await db.listFinance(trip.id!), isEmpty);
    expect((await db.listFinance(other.id!)).length, 1);
  });

  test(
    'migração v3 preserva viagem, roteiro, preferências e rascunho',
    () async {
      final dir = await Directory.systemTemp.createTemp('finance-v3');
      final file = File('${dir.path}/db.sqlite');
      final covers = Directory('${dir.path}/covers');
      final legacy = LegacyV3Database(
        NativeDatabase(file),
        coverDirectory: covers,
      );
      final trip = await legacy.saveTrip(
        Trip(
          title: 'Férias',
          destination: 'Lisboa',
          country: 'Portugal',
          kind: TripKind.international,
          status: TripStatus.planning,
          cover: Uint8List.fromList([1, 2, 3]),
        ),
      );
      await legacy.save(
        const Preferences(welcomed: true, appearance: Appearance.night),
      );
      await legacy.saveDraft(
        trip.id,
        TripDraft(fields: {'title': 'Rascunho'}, cover: trip.cover),
      );
      final activity = await legacy.saveActivity(
        ItineraryActivity(
          tripId: trip.id!,
          day: '2027-07-10',
          title: 'Museu',
          kind: ActivityKind.attraction,
        ),
      );
      await legacy.close();
      var db = LocalDatabase(NativeDatabase(file), coverDirectory: covers);
      try {
        expect((await db.load()).appearance, Appearance.night);
        expect((await db.listTrips()).single.cover, [1, 2, 3]);
        expect((await db.loadDraft(trip.id))?.fields['title'], 'Rascunho');
        expect((await db.listActivities(trip.id!)).single.id, activity.id);
        expect(await db.listFinance(trip.id!), isEmpty);
        final saved = await db.saveFinance(expense(trip.id!));
        await db.close();
        db = LocalDatabase(NativeDatabase(file), coverDirectory: covers);
        final restored = (await db.listFinance(trip.id!)).single;
        expect(restored.id, saved.id);
        expect(restored.paidAmount, 6668);
        expect((await db.listActivities(trip.id!)).single.title, 'Museu');
        expect((await db.loadDraft(trip.id))?.cover, [1, 2, 3]);
      } finally {
        await db.close();
        await dir.delete(recursive: true);
      }
    },
  );
}
