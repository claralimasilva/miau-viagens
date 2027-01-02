import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miau_viagens/finance.dart';
import 'package:miau_viagens/itinerary.dart';
import 'package:miau_viagens/places.dart';
import 'package:miau_viagens/preferences.dart';
import 'package:miau_viagens/travel_mode.dart';
import 'package:miau_viagens/trips.dart';

const trip = Trip(
  title: 'Viagem',
  destination: 'Lisboa',
  country: 'Portugal',
  kind: TripKind.international,
  status: TripStatus.planning,
);

const forecastJson = <String, dynamic>{
  'timezone': 'Europe/Lisbon',
  'daily': {
    'time': ['2027-01-01', '2027-01-02'],
    'temperature_2m_min': [5, 6],
    'temperature_2m_max': [14, 15],
    'precipitation_probability_max': [20, null],
    'weather_code': [2, 61],
  },
};

void main() {
  test('agenda usa dias locais e horários absolutos sem adivinhar fuso', () {
    final now = DateTime.utc(2027, 1, 1, 12);
    const a = ItineraryActivity(
      tripId: 1,
      day: '2027-01-01',
      title: 'Museu',
      kind: ActivityKind.attraction,
      minute: 900,
    );
    const b = ItineraryActivity(
      tripId: 1,
      day: '2027-01-02',
      title: 'Passeio',
      kind: ActivityKind.attraction,
      minute: 30,
    );
    const c = ItineraryActivity(
      tripId: 1,
      day: '2027-01-01',
      title: 'Sem fuso',
      kind: ActivityKind.other,
      minute: 600,
    );
    final agenda = TravelAgenda([
      ActivityMoment(a, '2027-01-01', DateTime.utc(2027, 1, 1, 18)),
      ActivityMoment(b, '2027-01-02', DateTime.utc(2027, 1, 1, 15, 30)),
      const ActivityMoment(c, null, null),
    ], now);
    expect(agenda.today.length, 2);
    expect(agenda.upcoming?.activity.title, 'Passeio');
    expect(agenda.unresolved, 1);
    final key = manualReminderKey(1, ReminderCategory.documents, now);
    expect(
      TripReminder.fromJson(
        Map<String, dynamic>.from(
          TripReminder(key, 1, ReminderCategory.documents, now).toJson(),
        ),
      ).at,
      now,
    );
  });

  test(
    'previsão: cache de uma hora, offline, sem trocar destino silenciosamente',
    () async {
      final db = LocalDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final id = (await db.saveTrip(trip)).id!;
      var requests = 0;
      var offline = false;
      final repo = WeatherRepository(
        db,
        download: (uri) async {
          requests++;
          expect(uri.host, 'api.open-meteo.com');
          expect(uri.queryParameters['latitude'], '38.700');
          if (offline) throw StateError('offline');
          return forecastJson;
        },
      );
      final now = DateTime.utc(2027, 1, 1);
      const point = Coordinates(38.7, -9.1);
      final forecast = await repo.get(id, point, now: now);
      expect(forecast.days.first.min, 5);
      expect(forecast.days.last.rain, isNull);
      expect(
        (await repo.get(
          id,
          point,
          now: now.add(const Duration(minutes: 30)),
        )).checked,
        now,
      );
      expect(requests, 1);
      offline = true;
      final stale = await repo.get(
        id,
        point,
        now: now.add(const Duration(hours: 2)),
      );
      expect(stale.checked, now);
      expect(requests, 2);
      await expectLater(
        repo.get(
          id,
          const Coordinates(0, 0),
          now: now.add(const Duration(hours: 2, minutes: 1)),
        ),
        throwsStateError,
      );
      expect(requests, 2);
      await db.deleteTrip(id);
      expect(await db.loadTravelData(id, 'weather'), isNull);
    },
  );

  test('despesas recentes não misturam moeda nem previsão com contratado', () {
    final entries = recentExpenses([
      const FinanceEntry(
        tripId: 1,
        kind: FinanceKind.expense,
        currency: 'BRL',
        title: 'Estimativa',
        amount: 100,
      ),
      const FinanceEntry(
        tripId: 1,
        kind: FinanceKind.expense,
        currency: 'EUR',
        title: 'Hotel',
        amount: 100,
        actual: 120,
        date: '2027-01-02',
      ),
      const FinanceEntry(
        tripId: 1,
        kind: FinanceKind.expense,
        currency: 'BRL',
        title: 'Táxi',
        amount: 100,
        actual: 100,
        date: '2027-01-01',
      ),
    ]);
    expect(entries.map((e) => e.title), ['Hotel', 'Táxi']);
    expect(entries.map((e) => e.currency), ['EUR', 'BRL']);
  });

  test('migração v8 preserva viagem e lugar salvo', () async {
    final dir = await Directory.systemTemp.createTemp('travel-v8');
    final file = File('${dir.path}/db.sqlite');
    final covers = Directory('${dir.path}/covers');
    var db = LocalDatabase(NativeDatabase(file), coverDirectory: covers);
    try {
      final id = (await db.saveTrip(trip)).id!;
      final p = SavedPlace(
        id: placeId(),
        name: 'Museu',
        kind: PlaceKind.attraction,
        point: const Coordinates(38.7, -9.1),
      );
      await db.savePlace(p, editing: false);
      await db.linkTripPlace(id, p.id, true);
      // Remove the v9/v10 tables to reconstruct v8 without losing real v8 data.
      await db.customStatement('DROP TABLE collaboration_cache');
      await db.customStatement('DROP TABLE collaboration_drafts');
      await db.customStatement('DROP TABLE diary_drafts');
      await db.customStatement('DROP TABLE diary_photos');
      await db.customStatement('DROP TABLE diary_entries');
      await db.customStatement('DROP TABLE linked_reminders');
      await db.customStatement('DROP TABLE travel_data');
      await db.customStatement('PRAGMA user_version=8');
      await db.close();
      db = LocalDatabase(NativeDatabase(file), coverDirectory: covers);
      expect((await db.listTrips()).single.id, id);
      expect(await db.listTripPlaces(id), [p.id]);
      await db.saveTravelData(id, 'zone', {'zone': 'Europe/Lisbon'});
      expect((await db.loadTravelData(id, 'zone'))?['zone'], 'Europe/Lisbon');
    } finally {
      await db.close();
      await dir.delete(recursive: true);
    }
  });
}
