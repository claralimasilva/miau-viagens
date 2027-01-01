import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart';

import 'trips.dart';

enum Appearance { automatic, day, night }

class Preferences {
  const Preferences({
    this.welcomed = false,
    this.appearance = Appearance.automatic,
    this.palette = 'original',
    this.tab = 0,
  });

  final bool welcomed;
  final Appearance appearance;
  final String palette;
  final int tab;

  Preferences copyWith({
    bool? welcomed,
    Appearance? appearance,
    String? palette,
    int? tab,
  }) => Preferences(
    welcomed: welcomed ?? this.welcomed,
    appearance: appearance ?? this.appearance,
    palette: palette ?? this.palette,
    tab: tab ?? this.tab,
  );
}

abstract interface class PreferenceStore {
  Future<Preferences> load();
  Future<void> save(Preferences value);
}

/// Local schema v2 adds trips without changing existing preferences.
class LocalDatabase extends GeneratedDatabase
    implements PreferenceStore, TripStore {
  LocalDatabase(super.executor);

  @override
  int get schemaVersion => 2;

  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];

  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => const [];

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
      await _createTrips();
    },
    onUpgrade: (_, from, to) async {
      if (from == 1 && to == 2) {
        await transaction(_createTrips);
      } else {
        throw StateError('Migração não suportada: $from → $to');
      }
    },
  );

  Future<void> _createTrips() => customStatement('''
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
      cover BLOB CHECK (cover IS NULL OR length(cover) BETWEEN 1 AND 1048576),
      CHECK ((start_date IS NULL AND end_date IS NULL) OR
        (start_date IS NOT NULL AND end_date IS NOT NULL AND start_date <= end_date))
    )
  ''');

  @override
  Future<Preferences> load() async {
    final row = await customSelect(
      'SELECT welcomed, appearance, palette, tab FROM preferences WHERE id = 1',
    ).getSingleOrNull();
    if (row == null) return const Preferences();
    final appearance = row.read<String>('appearance');
    final tab = row.read<int>('tab');
    return Preferences(
      welcomed: row.read<int>('welcomed') == 1,
      appearance: Appearance.values.firstWhere(
        (value) => value.name == appearance,
        orElse: () => Appearance.automatic,
      ),
      palette: row.read<String>('palette'),
      tab: tab >= 0 && tab < 5 ? tab : 0,
    );
  }

  @override
  Future<void> save(Preferences value) async {
    await customStatement(
      '''
      INSERT INTO preferences (id, welcomed, appearance, palette, tab)
      VALUES (1, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        welcomed = excluded.welcomed,
        appearance = excluded.appearance,
        palette = excluded.palette,
        tab = excluded.tab
      ''',
      [value.welcomed ? 1 : 0, value.appearance.name, value.palette, value.tab],
    );
  }

  @override
  Future<List<Trip>> listTrips() async {
    final rows = await customSelect(
      'SELECT * FROM trips ORDER BY start_date IS NULL, start_date, id',
    ).get();
    return [
      for (final row in rows)
        Trip(
          id: row.read<int>('id'),
          title: row.read<String>('title'),
          destination: row.read<String>('destination'),
          country: row.read<String>('country'),
          kind: TripKind.values.byName(row.read<String>('kind')),
          status: TripStatus.values.byName(row.read<String>('status')),
          start: row.readNullable<String>('start_date'),
          end: row.readNullable<String>('end_date'),
          companions: List<String>.from(
            jsonDecode(row.read<String>('companions')) as List,
          ),
          coverStyle: CoverStyle.values.byName(
            row.read<String>('cover_style'),
          ),
          cover: row.readNullable<Uint8List>('cover'),
        ),
    ];
  }

  @override
  Future<Trip> saveTrip(Trip trip) async {
    final error = trip.validate();
    if (error != null) throw ArgumentError(error);
    final values = <Object?>[
      trip.title.trim(),
      trip.destination.trim(),
      trip.country.trim(),
      trip.kind.name,
      trip.status.name,
      trip.start,
      trip.end,
      jsonEncode(trip.companions),
      trip.coverStyle.name,
      trip.cover,
    ];
    return transaction(() async {
      if (trip.id == null) {
        await customStatement(
          '''
          INSERT INTO trips (
            title, destination, country, kind, status, start_date, end_date,
            companions, cover_style, cover
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
          ''',
          values,
        );
        final row = await customSelect('SELECT last_insert_rowid() AS id')
            .getSingle();
        return trip.withId(row.read<int>('id'));
      }
      final changed = await customUpdate(
        '''
        UPDATE trips SET title = ?, destination = ?, country = ?, kind = ?,
          status = ?, start_date = ?, end_date = ?, companions = ?,
          cover_style = ?, cover = ? WHERE id = ?
        ''',
        variables: [
          Variable<String>(trip.title.trim()),
          Variable<String>(trip.destination.trim()),
          Variable<String>(trip.country.trim()),
          Variable<String>(trip.kind.name),
          Variable<String>(trip.status.name),
          Variable<String>(trip.start),
          Variable<String>(trip.end),
          Variable<String>(jsonEncode(trip.companions)),
          Variable<String>(trip.coverStyle.name),
          Variable<Uint8List>(trip.cover),
          Variable<int>(trip.id),
        ],
        updates: const {},
      );
      if (changed != 1) throw StateError('Viagem não encontrada');
      return trip;
    });
  }

  @override
  Future<void> deleteTrip(int id) async {
    final changed = await customUpdate(
      'DELETE FROM trips WHERE id = ?',
      variables: [Variable<int>(id)],
      updates: const {},
    );
    if (changed != 1) throw StateError('Viagem não encontrada');
  }
}
