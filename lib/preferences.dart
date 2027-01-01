import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;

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
    implements PreferenceStore, TripStore, TripDraftStore {
  LocalDatabase(super.executor, {this.coverDirectory});
  final Directory? coverDirectory;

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
      await _createDrafts();
    },
    onUpgrade: (_, from, to) async {
      if (from == 1 && to == 2) {
        await transaction(() async {
          await _createTrips();
          await _createDrafts();
        });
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
      cover_digest TEXT CHECK (cover_digest IS NULL OR length(cover_digest) = 64),
      CHECK ((start_date IS NULL AND end_date IS NULL) OR
        (start_date IS NOT NULL AND end_date IS NOT NULL AND start_date <= end_date))
    )
  ''');

  Future<void> _createDrafts() => customStatement('''
    CREATE TABLE trip_drafts (
      draft_key TEXT PRIMARY KEY,
      fields TEXT NOT NULL,
      cover_digest TEXT CHECK (cover_digest IS NULL OR length(cover_digest)=64)
    )
  ''');

  static final _digestPattern = RegExp(r'^[a-f0-9]{64}$');
  File _coverFile(String digest) {
    if (!_digestPattern.hasMatch(digest)) {
      throw StateError('Invalid cover reference');
    }
    final directory = coverDirectory;
    if (directory == null) throw StateError('Cover directory unavailable');
    return File(path.join(directory.path, '$digest.jpg'));
  }

  Future<String?> _saveCover(Uint8List? bytes) async {
    if (bytes == null) return null;
    if (bytes.isEmpty || bytes.length > maxCoverBytes) {
      throw StateError('Invalid cover');
    }
    final digest = sha256.convert(bytes).toString();
    final target = _coverFile(digest);
    await target.parent.create(recursive: true);
    if (await target.exists()) {
      final old = await _readCover(digest);
      if (old != null) return digest;
    }
    final staging = await target.parent.createTemp('stage-');
    try {
      final file = File(path.join(staging.path, 'cover'));
      await file.writeAsBytes(bytes, flush: true);
      await file.rename(target.path);
    } finally {
      await staging.delete(recursive: true);
    }
    return digest;
  }

  Future<Uint8List?> _readCover(String? digest) async {
    if (digest == null) return null;
    final file = _coverFile(digest);
    if (!await file.exists()) throw StateError('Cover missing');
    final size = await file.length();
    if (size < 1 || size > maxCoverBytes) {
      throw StateError('Invalid cover length');
    }
    final bytes = await file.readAsBytes();
    if (sha256.convert(bytes).toString() != digest) {
      throw StateError('Cover damaged');
    }
    return bytes;
  }

  Future<void> _cleanCover(String? digest) async {
    if (digest == null) return;
    // Only after a successful transaction; no deleting files still referenced by
    // another trip or draft. Failure to clean never invalidates saved data.
    try {
      await transaction(() async {
        final row = await customSelect(
          'SELECT (SELECT count(*) FROM trips WHERE cover_digest=?) + '
          '(SELECT count(*) FROM trip_drafts WHERE cover_digest=?) AS refs',
          variables: [Variable<String>(digest), Variable<String>(digest)],
        ).getSingle();
        if (row.read<int>('refs') == 0) {
          final file = _coverFile(digest);
          if (await file.exists()) await file.delete();
        }
      });
    } catch (_) {
      /* orphan remains private and can be reconciled later */
    }
  }

  String _draftKey(int? tripId) => tripId?.toString() ?? 'new';
  @override
  Future<TripDraft?> loadDraft(int? tripId) async {
    final row = await customSelect(
      'SELECT fields,cover_digest FROM trip_drafts WHERE draft_key=?',
      variables: [Variable<String>(_draftKey(tripId))],
    ).getSingleOrNull();
    if (row == null) return null;
    return TripDraft(
      fields: Map<String, String>.from(
        jsonDecode(row.read<String>('fields')) as Map,
      ),
      cover: await _readCover(row.readNullable<String>('cover_digest')),
    );
  }

  @override
  Future<void> saveDraft(int? tripId, TripDraft draft) async {
    final key = _draftKey(tripId);
    final json = jsonEncode(draft.fields);
    if (json.length > 20000) throw StateError('Draft too large');
    final old = await transaction(() async {
      final previous = await customSelect(
        'SELECT cover_digest FROM trip_drafts WHERE draft_key=?',
        variables: [Variable<String>(key)],
      ).getSingleOrNull();
      final digest = await _saveCover(draft.cover);
      await customStatement(
        'INSERT INTO trip_drafts(draft_key,fields,cover_digest) VALUES (?,?,?) '
        'ON CONFLICT(draft_key) DO UPDATE SET fields=excluded.fields,cover_digest=excluded.cover_digest',
        [key, json, digest],
      );
      return previous?.readNullable<String>('cover_digest');
    });
    await _cleanCover(old);
  }

  @override
  Future<void> clearDraft(int? tripId) async {
    final key = _draftKey(tripId);
    final old = await transaction(() async {
      final previous = await customSelect(
        'SELECT cover_digest FROM trip_drafts WHERE draft_key=?',
        variables: [Variable<String>(key)],
      ).getSingleOrNull();
      await customStatement('DELETE FROM trip_drafts WHERE draft_key=?', [key]);
      return previous?.readNullable<String>('cover_digest');
    });
    await _cleanCover(old);
  }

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
          coverStyle: CoverStyle.values.byName(row.read<String>('cover_style')),
          cover: await _readCover(row.readNullable<String>('cover_digest')),
        ),
    ];
  }

  @override
  Future<Trip> saveTrip(Trip trip) async {
    final error = trip.validate();
    if (error != null) throw ArgumentError(error);
    String? oldCover, oldDraft;
    final result = await transaction(() async {
      final digest = await _saveCover(trip.cover);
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
        digest,
      ];
      Trip saved = trip;
      if (trip.id == null) {
        await customStatement(
          'INSERT INTO trips(title,destination,country,kind,status,start_date,end_date,companions,cover_style,cover_digest) VALUES (?,?,?,?,?,?,?,?,?,?)',
          values,
        );
        final row = await customSelect('SELECT last_insert_rowid() AS id')
            .getSingle();
        saved = trip.withId(row.read<int>('id'));
      } else {
        final previous = await customSelect(
          'SELECT cover_digest FROM trips WHERE id=?',
          variables: [Variable<int>(trip.id)],
        ).getSingleOrNull();
        if (previous == null) throw StateError('Viagem não encontrada');
        oldCover = previous.readNullable<String>('cover_digest');
        await customStatement(
          'UPDATE trips SET title=?,destination=?,country=?,kind=?,status=?,start_date=?,end_date=?,companions=?,cover_style=?,cover_digest=? WHERE id=?',
          [...values, trip.id],
        );
      }
      final draft = await customSelect(
        'SELECT cover_digest FROM trip_drafts WHERE draft_key=?',
        variables: [Variable<String>(_draftKey(trip.id))],
      ).getSingleOrNull();
      oldDraft = draft?.readNullable<String>('cover_digest');
      await customStatement('DELETE FROM trip_drafts WHERE draft_key=?', [
        _draftKey(trip.id),
      ]);
      return saved;
    });
    await _cleanCover(oldCover);
    await _cleanCover(oldDraft);
    return result;
  }

  @override
  Future<void> deleteTrip(int id) async {
    String? oldCover, oldDraft;
    await transaction(() async {
      final previous = await customSelect(
        'SELECT cover_digest FROM trips WHERE id=?',
        variables: [Variable<int>(id)],
      ).getSingleOrNull();
      if (previous == null) throw StateError('Viagem não encontrada');
      oldCover = previous.readNullable<String>('cover_digest');
      final draft = await customSelect(
        'SELECT cover_digest FROM trip_drafts WHERE draft_key=?',
        variables: [Variable<String>(_draftKey(id))],
      ).getSingleOrNull();
      oldDraft = draft?.readNullable<String>('cover_digest');
      await customStatement('DELETE FROM trip_drafts WHERE draft_key=?', [
        _draftKey(id),
      ]);
      await customStatement('DELETE FROM trips WHERE id=?', [id]);
    });
    await _cleanCover(oldCover);
    await _cleanCover(oldDraft);
  }
}
