import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miau_viagens/itinerary.dart';
import 'package:miau_viagens/preferences.dart';
import 'package:miau_viagens/trips.dart';

ItineraryActivity activity(
  int tripId, {
  int? id,
  String day = '2027-07-10',
  int? minute = 600,
  int? duration = 60,
  String zone = 'Lisboa',
}) => ItineraryActivity(
  id: id,
  tripId: tripId,
  day: day,
  title: 'Atividade',
  kind: ActivityKind.attraction,
  minute: minute,
  duration: duration,
  zone: zone,
);

Future<Trip> createTrip(LocalDatabase db) => db.saveTrip(
  const Trip(
    title: 'Viagem',
    destination: 'Lisboa',
    country: 'Portugal',
    kind: TripKind.international,
    status: TripStatus.planning,
  ),
);

void main() {
  test('valida horário e conflitos inclusive entre dias', () {
    expect(parseClock('23:59'), 1439);
    expect(parseClock('24:00'), isNull);
    expect(activity(1, duration: 0).validate(), isNotNull);
    final a = activity(1, id: 1, minute: 1410, duration: 90);
    final b = activity(1, id: 2, day: '2027-07-11', minute: 15);
    final c = activity(1, id: 3, day: '2027-07-11', minute: 15, zone: 'Paris');
    expect(conflicts([a, b, c]), {1, 2});
    expect(conflicts([a, activity(1, id: 4, minute: null)]), isEmpty);
  });

  test('CRUD e ordem por dia isolados; excluir viagem limpa roteiro', () async {
    final db = LocalDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final trip = await createTrip(db);
    final other = await createTrip(db);
    final a = await db.saveActivity(activity(trip.id!));
    final b = await db.saveActivity(activity(trip.id!, minute: 800));
    final c = await db.saveActivity(activity(other.id!));
    await db.reorderActivities(trip.id!, a.day, [b.id!, a.id!]);
    expect((await db.listActivities(trip.id!)).map((x) => x.id), [b.id, a.id]);
    await expectLater(
      db.reorderActivities(trip.id!, a.day, [c.id!, a.id!]),
      throwsStateError,
    );
    expect((await db.listActivities(trip.id!)).map((x) => x.id), [b.id, a.id]);
    final moved = await db.saveActivity(
      activity(trip.id!, id: a.id, day: '2027-07-11'),
    );
    expect(moved.day, '2027-07-11');
    await expectLater(db.deleteActivity(other.id!, a.id!), throwsStateError);
    await db.deleteActivity(trip.id!, b.id!);
    expect((await db.listActivities(trip.id!)).single.id, a.id);
    await db.deleteTrip(trip.id!);
    expect(await db.listActivities(trip.id!), isEmpty);
    expect((await db.listActivities(other.id!)).single.id, c.id);
  });
}
