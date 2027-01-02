import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;

import 'package:drift/drift.dart';

import 'backup.dart';
import 'automation.dart';
import 'calendar_sync.dart';
import 'collaboration.dart';
import 'collaboration_cache.dart';
import 'collaboration_link.dart';
import 'collaboration_storage.dart';
import 'diary.dart';
import 'diary_cipher.dart';
import 'diary_drafts.dart';
import 'finance.dart';
import 'itinerary.dart';
import 'passport.dart';
import 'packing.dart';
import 'packing_drafts.dart';
import 'places.dart';
import 'reservations.dart';
import 'trips.dart';
import 'travel_mode.dart';
import 'linked_reminders.dart';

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

/// Schema v16 adds explicitly confirmed passport visits.
class LocalDatabase extends GeneratedDatabase
    implements
        PreferenceStore,
        TripStore,
        TripDraftStore,
        ItineraryStore,
        CalendarItineraryStore,
        FinanceStore,
        FinanceAuxStore,
        ReservationStore,
        PackingStore,
        PackingVolumeStore,
        PackingDraftStore,
        PlaceStore,
        TravelModeStore,
        LinkedReminderStore,
        DiaryStore,
        DiaryDraftStore,
        CollaborationStore,
        CollaborationCacheStore,
        CollaborationCasStore,
        SharedLinkStore,
        BackupStore,
        PassportStore,
        StorageInspectionStore {
  LocalDatabase(
    super.executor, {
    this.coverDirectory,
    this.reminderResolver,
    this.reminderNow,
    this.diaryCipher = const AndroidDiaryCipher(),
    this.collaborationCipher = const AndroidCollaborationCipher(),
  });
  final Directory? coverDirectory;
  final ReminderResolver? reminderResolver;
  final DateTime Function()? reminderNow;
  final DiaryCipher diaryCipher;
  final CollaborationCipher collaborationCipher;

  @override
  int get schemaVersion => 16;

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
      await _createActivities();
      await _createFinance();
      await _createVault();
      await _createPacking();
      await _createPackingVolumes();
      await _createPlaces();
      await _createTravelMode();
      await _createLinkedReminders();
      await _createDiary();
      await _createCollaboration();
      await _createCollaborationLinks();
      await _createBackupReceipts();
      await _createPassport();
    },
    onUpgrade: (_, from, to) async {
      if (from < 1 || from >= to || to != 16) {
        throw StateError('Migração não suportada: $from → $to');
      }
      // Clear remnants of legacy plaintext pages during the transactional rewrite.
      if (from == 11 || from == 13) {
        await customStatement('PRAGMA secure_delete=ON');
      }
      await transaction(() async {
        if (from == 1) {
          await _createTrips();
          await _createDrafts();
        }
        if (from < 3) await _createActivities();
        if (from < 4) await _createFinance();
        if (from < 5) await _createVault();
        if (from < 6) await _createPacking();
        if (from < 7) await _createPackingVolumes();
        if (from < 8) await _createPlaces();
        if (from < 9) await _createTravelMode();
        if (from < 10) await _createLinkedReminders();
        if (from < 11) {
          await _createDiary();
        } else if (from == 11) {
          await _migrateDiaryV11();
        }
        if (from < 13) {
          await _createCollaboration();
        } else if (from == 13) {
          await _migrateCollaborationV13();
        }
        if (from < 14) await _createCollaborationLinks();
        await _createBackupReceipts();
        await _createPassport();
      });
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
      try {
        final old = await _readCover(digest);
        if (old != null) return digest;
      } on StateError {
        // A newly selected image with the same digest can repair corrupt bytes.
        // The replacement below is atomic; do not delete the prior file first.
      }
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

  int? _packingDraftTrip(String key) {
    if (key.length > 512 || !key.startsWith('packing:')) {
      throw ArgumentError('Rascunho de bagagem inválido');
    }
    final match = RegExp(r'^packing:trip:([1-9][0-9]*)/[^/]').firstMatch(key);
    if (match != null) return int.parse(match[1]!);
    if (!RegExp(r'^packing:template:(new|[a-f0-9]{32})(/|$)').hasMatch(key)) {
      throw ArgumentError('Escopo de rascunho inválido');
    }
    return null;
  }

  @override
  Future<Map<String, dynamic>?> loadPackingDraft(String key) async {
    final tripId = _packingDraftTrip(key);
    if (tripId != null) await _requirePackingTrip(tripId);
    final row = await customSelect(
      'SELECT fields FROM trip_drafts WHERE draft_key=?',
      variables: [Variable<String>(key)],
    ).getSingleOrNull();
    if (row == null) return null;
    final payload = row.read<String>('fields');
    if (payload.length > 2 * 1024 * 1024) {
      throw StateError('Rascunho muito grande');
    }
    return Map<String, dynamic>.from(jsonDecode(payload) as Map);
  }

  @override
  Future<void> savePackingDraft(String key, Map<String, dynamic> fields) async {
    final tripId = _packingDraftTrip(key);
    final payload = jsonEncode(fields);
    if (payload.length > 2 * 1024 * 1024) {
      throw StateError('Rascunho muito grande');
    }
    await transaction(() async {
      if (tripId != null) await _requirePackingTrip(tripId);
      await customStatement(
        'INSERT INTO trip_drafts(draft_key,fields,cover_digest) VALUES(?,?,NULL) '
        'ON CONFLICT(draft_key) DO UPDATE SET fields=excluded.fields',
        [key, payload],
      );
    });
  }

  Future<void> _removePackingDraftTree(String key) => customStatement(
    'DELETE FROM trip_drafts WHERE draft_key=? OR substr(draft_key,1,?)=?',
    [key, key.length + 1, '$key/'],
  );

  @override
  Future<R> finishPackingDraft<R>(String key, Future<R> Function() save) async {
    final tripId = _packingDraftTrip(key);
    return transaction(() async {
      if (tripId != null) await _requirePackingTrip(tripId);
      final result = await save();
      await _removePackingDraftTree(key);
      return result;
    });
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
    // Reuse bytes for identical covers within this read. A damaged attachment
    // never makes unrelated trips inaccessible.
    final covers = <String, Uint8List?>{};
    final trips = <Trip>[];
    for (final row in rows) {
      final digest = row.readNullable<String>('cover_digest');
      Uint8List? cover;
      if (digest != null) {
        if (!covers.containsKey(digest)) {
          try {
            covers[digest] = await _readCover(digest);
          } on StateError {
            covers[digest] = null;
          } on FileSystemException {
            covers[digest] = null;
          }
        }
        cover = covers[digest];
      }
      trips.add(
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
          cover: cover,
          coverUnavailable: digest != null && cover == null,
        ),
      );
    }
    return trips;
  }

  @override
  Future<Trip> saveTrip(Trip trip) async {
    final error = trip.validate();
    if (error != null) throw ArgumentError(error);
    String? oldCover, oldDraft;
    final result = await transaction(() async {
      String? digest;
      if (trip.coverUnavailable) {
        final prior = await customSelect(
          'SELECT cover_digest FROM trips WHERE id=?',
          variables: [Variable<int>(trip.id!)],
        ).getSingle();
        digest = prior.readNullable<String>('cover_digest');
        if (digest == null) throw StateError('Referência de capa indisponível');
      } else {
        digest = await _saveCover(trip.cover);
      }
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
        if (schemaVersion >= 10 && trip.status == TripStatus.cancelled) {
          await customStatement(
            'DELETE FROM linked_reminders WHERE trip_id=?',
            [trip.id],
          );
        }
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
      await _removePackingDraftTree('packing:trip:$id');
      await customStatement(
        'DELETE FROM itinerary_activities WHERE trip_id=?',
        [id],
      );
      await customStatement('DELETE FROM finance_entries WHERE trip_id=?', [
        id,
      ]);
      await customStatement('DELETE FROM finance_aux WHERE trip_id=?', [id]);
      await customStatement('DELETE FROM vault_attachments WHERE trip_id=?', [
        id,
      ]);
      await customStatement('DELETE FROM vault_records WHERE trip_id=?', [id]);
      await customStatement('DELETE FROM packing_items WHERE trip_id=?', [id]);
      await customStatement('DELETE FROM packing_volumes WHERE trip_id=?', [
        id,
      ]);
      await customStatement('DELETE FROM packing_allowances WHERE trip_id=?', [
        id,
      ]);
      await customStatement('DELETE FROM activity_pins WHERE trip_id=?', [id]);
      await customStatement('DELETE FROM trip_places WHERE trip_id=?', [id]);
      await customStatement('DELETE FROM travel_data WHERE trip_id=?', [id]);
      if (schemaVersion >= 10) {
        await customStatement('DELETE FROM linked_reminders WHERE trip_id=?', [
          id,
        ]);
      }
      if (schemaVersion >= 11) {
        await customStatement('DELETE FROM diary_photos WHERE trip_id=?', [id]);
        await customStatement('DELETE FROM diary_entries WHERE trip_id=?', [
          id,
        ]);
        await customStatement('DELETE FROM diary_drafts WHERE trip_id=?', [id]);
      }
      await customStatement('DELETE FROM collaboration_links WHERE trip_id=?', [
        id,
      ]);
      await customStatement('DELETE FROM passport_visits WHERE trip_id=?', [
        id,
      ]);
      await customStatement('DELETE FROM trips WHERE id=?', [id]);
    });
    await _cleanCover(oldCover);
    await _cleanCover(oldDraft);
  }

  Future<void> _createActivities() async {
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
  }

  @override
  Future<List<ItineraryActivity>> listActivities(int tripId) async {
    final rows = await customSelect(
      'SELECT * FROM itinerary_activities WHERE trip_id=? ORDER BY day,position,id',
      variables: [Variable<int>(tripId)],
    ).get();
    return [
      for (final row in rows)
        ItineraryActivity(
          id: row.read<int>('id'),
          tripId: row.read<int>('trip_id'),
          day: row.read<String>('day'),
          title: row.read<String>('title'),
          kind: ActivityKind.values.byName(row.read<String>('kind')),
          minute: row.readNullable<int>('minute'),
          duration: row.readNullable<int>('duration'),
          place: row.read<String>('place'),
          notes: row.read<String>('notes'),
          zone: row.read<String>('zone'),
          position: row.read<int>('position'),
        ),
    ];
  }

  @override
  Future<ItineraryActivity> saveActivity(ItineraryActivity activity) async {
    final error = activity.validate();
    if (error != null) throw ArgumentError(error);
    return transaction(() async {
      final parent = await customSelect(
        'SELECT id FROM trips WHERE id=?',
        variables: [Variable<int>(activity.tripId)],
      ).getSingleOrNull();
      if (parent == null) throw StateError('Viagem não encontrada');
      final old = activity.id == null
          ? null
          : await customSelect(
              'SELECT day,position,minute,zone FROM itinerary_activities WHERE id=? AND trip_id=?',
              variables: [
                Variable<int>(activity.id!),
                Variable<int>(activity.tripId),
              ],
            ).getSingleOrNull();
      if (activity.id != null && old == null) {
        throw StateError('Atividade não encontrada');
      }
      final position = old != null && old.read<String>('day') == activity.day
          ? old.read<int>('position')
          : (await customSelect(
              'SELECT COALESCE(MAX(position),-1)+1 AS next FROM itinerary_activities '
              'WHERE trip_id=? AND day=?',
              variables: [
                Variable<int>(activity.tripId),
                Variable<String>(activity.day),
              ],
            ).getSingle()).read<int>('next');
      final values = [
        activity.day,
        activity.title.trim(),
        activity.kind.name,
        activity.minute,
        activity.duration,
        activity.place.trim(),
        activity.notes.trim(),
        activity.zone.trim(),
        position,
      ];
      if (activity.id == null) {
        await customStatement(
          'INSERT INTO itinerary_activities(day,title,kind,minute,duration,place,notes,zone,position,trip_id) '
          'VALUES (?,?,?,?,?,?,?,?,?,?)',
          [...values, activity.tripId],
        );
        final row = await customSelect('SELECT last_insert_rowid() AS id')
            .getSingle();
        return activity.withIdentity(row.read<int>('id'), position);
      }
      await customStatement(
        'UPDATE itinerary_activities SET day=?,title=?,kind=?,minute=?,duration=?,place=?,notes=?,zone=?,position=? '
        'WHERE id=? AND trip_id=?',
        [...values, activity.id, activity.tripId],
      );
      if (schemaVersion >= 10 &&
          (old!.read<String>('day') != activity.day ||
              old.readNullable<int>('minute') != activity.minute ||
              old.read<String>('zone') != activity.zone.trim())) {
        await _updateActivityReminderTimes(activity);
      }
      return activity.withIdentity(activity.id!, position);
    });
  }

  @override
  Future<bool> saveCalendarActivityIfUnchanged(
    ItineraryActivity expected,
    ItineraryActivity next,
  ) => transaction(() async {
    if (expected.id == null ||
        expected.id != next.id ||
        expected.tripId != next.tripId) {
      return false;
    }
    final rows = await listActivities(expected.tripId);
    final current = rows.where((a) => a.id == expected.id).firstOrNull;
    if (current == null ||
        jsonEncode(itineraryIdentity(current)) !=
            jsonEncode(itineraryIdentity(expected))) {
      return false;
    }
    await saveActivity(next);
    return true;
  });

  @override
  Future<void> deleteActivity(int tripId, int id) async {
    await transaction(() async {
      final changed = await customUpdate(
        'DELETE FROM itinerary_activities WHERE id=? AND trip_id=?',
        variables: [Variable<int>(id), Variable<int>(tripId)],
        updates: const {},
      );
      if (changed != 1) throw StateError('Atividade não encontrada');
      await customStatement(
        'DELETE FROM activity_pins WHERE trip_id=? AND activity_id=?',
        [tripId, id],
      );
      if (schemaVersion >= 10) {
        await customStatement(
          "DELETE FROM linked_reminders WHERE trip_id=? AND category='itinerary' AND source_id=?",
          [tripId, id.toString()],
        );
      }
    });
  }

  @override
  Future<void> reorderActivities(int tripId, String day, List<int> ids) async {
    await transaction(() async {
      final rows = await customSelect(
        'SELECT id FROM itinerary_activities WHERE trip_id=? AND day=?',
        variables: [Variable<int>(tripId), Variable<String>(day)],
      ).get();
      final expected = rows.map((row) => row.read<int>('id')).toSet();
      if (ids.length != expected.length ||
          ids.toSet().length != ids.length ||
          !expected.containsAll(ids)) {
        throw StateError('Ordem desatualizada');
      }
      for (var i = 0; i < ids.length; i++) {
        await customStatement(
          'UPDATE itinerary_activities SET position=? WHERE id=? AND trip_id=? AND day=?',
          [i, ids[i], tripId, day],
        );
      }
    });
  }

  Future<void> _createFinance() async {
    await customStatement('''
      CREATE TABLE finance_entries (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        trip_id INTEGER NOT NULL,
        kind TEXT NOT NULL CHECK (kind IN ('expense','budget','savings','transfer')),
        currency TEXT NOT NULL CHECK (length(currency)=3),
        category TEXT NOT NULL,
        payload TEXT NOT NULL,
        import_key TEXT
      )
    ''');
    await customStatement(
      'CREATE INDEX finance_trip ON finance_entries(trip_id,currency,id)',
    );
    await customStatement(
      'CREATE UNIQUE INDEX finance_import ON finance_entries(trip_id,import_key) WHERE import_key IS NOT NULL',
    );
    await customStatement('''
      CREATE TABLE finance_aux (
        trip_id INTEGER NOT NULL,
        key TEXT NOT NULL,
        payload TEXT NOT NULL,
        PRIMARY KEY (trip_id,key)
      )
    ''');
    await customStatement(
      "CREATE UNIQUE INDEX finance_budget ON finance_entries(trip_id,currency,category) WHERE kind='budget'",
    );
  }

  @override
  Future<List<FinanceEntry>> listFinance(int tripId) async {
    final rows = await customSelect(
      'SELECT id,payload FROM finance_entries WHERE trip_id=? ORDER BY id',
      variables: [Variable<int>(tripId)],
    ).get();
    return [
      for (final row in rows)
        FinanceEntry.fromJson(
          row.read<int>('id'),
          tripId,
          Map<String, dynamic>.from(
            jsonDecode(row.read<String>('payload')) as Map,
          ),
        ),
    ];
  }

  @override
  Future<FinanceEntry> saveFinance(FinanceEntry entry) async {
    final error = entry.validate();
    if (error != null) throw ArgumentError(error);
    return transaction(() async {
      final trip = await customSelect(
        'SELECT id FROM trips WHERE id=?',
        variables: [Variable<int>(entry.tripId)],
      ).getSingleOrNull();
      if (trip == null) throw StateError('Viagem não encontrada');
      if (entry.kind == FinanceKind.budget) {
        final duplicate = await customSelect(
          "SELECT id FROM finance_entries WHERE trip_id=? AND currency=? AND category=? AND kind='budget' AND id<>?",
          variables: [
            Variable<int>(entry.tripId),
            Variable<String>(entry.currency),
            Variable<String>(entry.category?.name ?? ''),
            Variable<int>(entry.id ?? -1),
          ],
        ).getSingleOrNull();
        if (duplicate != null) throw StateError('Orçamento já cadastrado');
      }
      final values = [
        entry.kind.name,
        entry.currency,
        entry.category?.name ?? '',
        jsonEncode(entry.toJson()),
        entry.importKey,
      ];
      if (entry.id == null) {
        await customStatement(
          'INSERT INTO finance_entries(kind,currency,category,payload,import_key,trip_id) VALUES(?,?,?,?,?,?)',
          [...values, entry.tripId],
        );
        final row = await customSelect('SELECT last_insert_rowid() AS id')
            .getSingle();
        if (entry.importKey == null) {
          await customStatement(
            'DELETE FROM finance_aux WHERE trip_id=? AND key=?',
            [entry.tripId, financeDraftKey(entry.kind, null)],
          );
        }
        return entry.withId(row.read<int>('id'));
      }
      final changed = await customUpdate(
        'UPDATE finance_entries SET kind=?,currency=?,category=?,payload=?,import_key=? WHERE id=? AND trip_id=? AND kind=?',
        variables: [
          for (final value in values) Variable<String>(value),
          Variable<int>(entry.id!),
          Variable<int>(entry.tripId),
          Variable<String>(entry.kind.name),
        ],
        updates: const {},
      );
      if (changed != 1) throw StateError('Registro não encontrado');
      await customStatement(
        'DELETE FROM finance_aux WHERE trip_id=? AND key=?',
        [entry.tripId, financeDraftKey(entry.kind, entry.id)],
      );
      return entry;
    });
  }

  @override
  Future<void> deleteFinance(int tripId, int id) async {
    await transaction(() async {
      final changed = await customUpdate(
        'DELETE FROM finance_entries WHERE trip_id=? AND id=?',
        variables: [Variable<int>(tripId), Variable<int>(id)],
        updates: const {},
      );
      if (changed != 1) throw StateError('Registro não encontrado');
      for (final kind in FinanceKind.values) {
        await customStatement(
          'DELETE FROM finance_aux WHERE trip_id=? AND key=?',
          [tripId, financeDraftKey(kind, id)],
        );
      }
    });
  }

  @override
  Future<Map<String, dynamic>?> loadFinanceAux(int tripId, String key) async {
    final row = await customSelect(
      'SELECT payload FROM finance_aux WHERE trip_id=? AND key=?',
      variables: [Variable<int>(tripId), Variable<String>(key)],
    ).getSingleOrNull();
    return row == null
        ? null
        : Map<String, dynamic>.from(
            jsonDecode(row.read<String>('payload')) as Map,
          );
  }

  @override
  Future<void> saveFinanceAux(
    int tripId,
    String key,
    Map<String, Object?> data,
  ) async {
    final payload = jsonEncode(data);
    if (key.length > 100 || payload.length > 262144) {
      throw ArgumentError('Dados auxiliares muito grandes');
    }
    await transaction(() async {
      final parent = await customSelect(
        'SELECT id FROM trips WHERE id=?',
        variables: [Variable<int>(tripId)],
      ).getSingleOrNull();
      if (parent == null) throw StateError('Viagem não encontrada');
      await customStatement(
        'INSERT INTO finance_aux(trip_id,key,payload) VALUES(?,?,?) ON CONFLICT(trip_id,key) DO UPDATE SET payload=excluded.payload',
        [tripId, key, payload],
      );
    });
  }

  @override
  Future<void> clearFinanceAux(int tripId, String key) async {
    await customStatement('DELETE FROM finance_aux WHERE trip_id=? AND key=?', [
      tripId,
      key,
    ]);
  }

  Future<void> _createVault() async {
    await customStatement('''
      CREATE TABLE vault_records (
        trip_id INTEGER NOT NULL,
        id TEXT NOT NULL,
        envelope BLOB NOT NULL CHECK (length(envelope) BETWEEN 30 AND 32797),
        PRIMARY KEY (trip_id,id)
      )
    ''');
    await customStatement('''
      CREATE TABLE vault_attachments (
        trip_id INTEGER NOT NULL,
        record_id TEXT NOT NULL,
        id TEXT NOT NULL,
        envelope BLOB NOT NULL CHECK (length(envelope) BETWEEN 31 AND 8388637),
        PRIMARY KEY (trip_id,record_id,id)
      )
    ''');
  }

  void _checkEnvelope(VaultEnvelope record, int limit) {
    if (!validVaultId(record.id) ||
        record.bytes.length <= encryptionOverhead ||
        record.bytes.length > limit + encryptionOverhead ||
        record.bytes.first != 1) {
      throw ArgumentError('Envelope inválido');
    }
  }

  @override
  Future<List<VaultEnvelope>> listReservations(int tripId) async {
    final rows = await customSelect(
      'SELECT id,envelope FROM vault_records WHERE trip_id=? ORDER BY id',
      variables: [Variable<int>(tripId)],
    ).get();
    return [
      for (final row in rows)
        VaultEnvelope(row.read<String>('id'), row.read<Uint8List>('envelope')),
    ];
  }

  @override
  Future<void> saveReservation(
    int tripId,
    VaultEnvelope record, {
    required bool editing,
  }) => _saveReservation(tripId, record, editing: editing);

  @override
  Future<void> saveProtectedReservation(
    int tripId,
    VaultEnvelope envelope,
    ProtectedReminderTiming timing, {
    required bool editing,
  }) {
    if (timing.id != envelope.id ||
        (timing.start != null && parseCivilDate(timing.start!) == null) ||
        (timing.expiry != null && parseCivilDate(timing.expiry!) == null)) {
      throw ArgumentError('Registro protegido inválido');
    }
    return _saveReservation(tripId, envelope, editing: editing, timing: timing);
  }

  Future<void> _saveReservation(
    int tripId,
    VaultEnvelope record, {
    required bool editing,
    ProtectedReminderTiming? timing,
  }) async {
    _checkEnvelope(record, vaultRecordLimit);
    await transaction(() async {
      final trip = await customSelect(
        'SELECT id FROM trips WHERE id=?',
        variables: [Variable<int>(tripId)],
      ).getSingleOrNull();
      if (trip == null) throw StateError('Viagem não encontrada');
      if (editing) {
        final changed = await customUpdate(
          'UPDATE vault_records SET envelope=? WHERE trip_id=? AND id=?',
          variables: [
            Variable<Uint8List>(record.bytes),
            Variable<int>(tripId),
            Variable<String>(record.id),
          ],
          updates: const {},
        );
        if (changed != 1) throw StateError('Registro não encontrado');
      } else {
        final count = await customSelect(
          'SELECT count(*) AS n FROM vault_records WHERE trip_id=?',
          variables: [Variable<int>(tripId)],
        ).getSingle();
        if (count.read<int>('n') >= 500) {
          throw StateError('Limite de 500 registros por viagem');
        }
        await customStatement(
          'INSERT INTO vault_records(trip_id,id,envelope) VALUES(?,?,?)',
          [tripId, record.id, record.bytes],
        );
      }
      if (schemaVersion >= 10 && editing) {
        final links = (await listLinkedReminders(tripId))
            .where(
              (link) =>
                  link.category != ReminderCategory.itinerary &&
                  link.sourceId == record.id,
            )
            .toList();
        if (links.isNotEmpty) {
          if (timing == null) {
            throw StateError('Atualização do vínculo protegido ausente');
          }
          if (timing.cancelled) {
            await customStatement(
              "DELETE FROM linked_reminders WHERE trip_id=? AND category<>'itinerary' AND source_id=?",
              [tripId, record.id],
            );
          } else {
            for (final link in links) {
              final day = link.category == ReminderCategory.reservations
                  ? timing.start
                  : timing.expiry;
              await _updateLinkedTrigger(
                link,
                day,
                link.localMinute,
                link.zone,
              );
            }
          }
        }
      }
    });
  }

  @override
  Future<void> deleteReservation(int tripId, String id) async {
    await transaction(() async {
      final changed = await customUpdate(
        'DELETE FROM vault_records WHERE trip_id=? AND id=?',
        variables: [Variable<int>(tripId), Variable<String>(id)],
        updates: const {},
      );
      if (changed != 1) throw StateError('Registro não encontrado');
      await customStatement(
        'DELETE FROM vault_attachments WHERE trip_id=? AND record_id=?',
        [tripId, id],
      );
      if (schemaVersion >= 10) {
        await customStatement(
          "DELETE FROM linked_reminders WHERE trip_id=? AND category<>'itinerary' AND source_id=?",
          [tripId, id],
        );
      }
    });
  }

  @override
  Future<List<VaultAttachment>> listAttachments(
    int tripId,
    String recordId,
  ) async {
    final rows = await customSelect(
      'SELECT id,length(envelope) AS size FROM vault_attachments WHERE trip_id=? AND record_id=? ORDER BY id',
      variables: [Variable<int>(tripId), Variable<String>(recordId)],
    ).get();
    return [
      for (final row in rows)
        VaultAttachment(row.read<String>('id'), row.read<int>('size')),
    ];
  }

  @override
  Future<int> vaultUsage(int tripId) async {
    final row = await customSelect(
      'SELECT COALESCE(sum(length(envelope)),0) AS total FROM vault_attachments WHERE trip_id=?',
      variables: [Variable<int>(tripId)],
    ).getSingle();
    return row.read<int>('total');
  }

  @override
  Future<void> saveAttachment(
    int tripId,
    String recordId,
    VaultEnvelope attachment,
  ) async {
    _checkEnvelope(attachment, documentLimit);
    await transaction(() async {
      final parent = await customSelect(
        'SELECT id FROM vault_records WHERE trip_id=? AND id=?',
        variables: [Variable<int>(tripId), Variable<String>(recordId)],
      ).getSingleOrNull();
      if (parent == null) throw StateError('Registro não encontrado');
      if (await vaultUsage(tripId) + attachment.bytes.length > vaultLimit) {
        throw StateError('Limite total de anexos excedido');
      }
      final count = await customSelect(
        'SELECT count(*) AS n FROM vault_attachments WHERE trip_id=? AND record_id=?',
        variables: [Variable<int>(tripId), Variable<String>(recordId)],
      ).getSingle();
      if (count.read<int>('n') >= 50) {
        throw StateError('Limite de 50 anexos por registro');
      }
      await customStatement(
        'INSERT INTO vault_attachments(trip_id,record_id,id,envelope) VALUES(?,?,?,?)',
        [tripId, recordId, attachment.id, attachment.bytes],
      );
    });
  }

  @override
  Future<Uint8List> readAttachment(
    int tripId,
    String recordId,
    String attachmentId,
  ) async {
    final row = await customSelect(
      'SELECT envelope FROM vault_attachments WHERE trip_id=? AND record_id=? AND id=?',
      variables: [
        Variable<int>(tripId),
        Variable<String>(recordId),
        Variable<String>(attachmentId),
      ],
    ).getSingle();
    return row.read<Uint8List>('envelope');
  }

  @override
  Future<void> deleteAttachment(
    int tripId,
    String recordId,
    String attachmentId,
  ) async {
    final changed = await customUpdate(
      'DELETE FROM vault_attachments WHERE trip_id=? AND record_id=? AND id=?',
      variables: [
        Variable<int>(tripId),
        Variable<String>(recordId),
        Variable<String>(attachmentId),
      ],
      updates: const {},
    );
    if (changed != 1) throw StateError('Anexo não encontrado');
  }

  Future<void> _createPacking() async {
    await customStatement('''
      CREATE TABLE packing_items (
        trip_id INTEGER NOT NULL,
        id TEXT NOT NULL,
        name_key TEXT NOT NULL,
        payload TEXT NOT NULL,
        PRIMARY KEY (trip_id,id),
        UNIQUE (trip_id,name_key)
      )
    ''');
    await customStatement('''
      CREATE TABLE packing_allowances (
        trip_id INTEGER NOT NULL,
        traveler TEXT NOT NULL,
        bag TEXT NOT NULL,
        limit_grams INTEGER,
        empty_grams INTEGER NOT NULL,
        PRIMARY KEY (trip_id,traveler,bag)
      )
    ''');
    await customStatement('''
      CREATE TABLE packing_templates (
        id TEXT PRIMARY KEY,
        name_key TEXT NOT NULL UNIQUE,
        payload TEXT NOT NULL
      )
    ''');
  }

  Future<void> _createPackingVolumes() => customStatement("""
    CREATE TABLE packing_volumes (
      trip_id INTEGER NOT NULL,
      id TEXT NOT NULL,
      traveler TEXT NOT NULL,
      bag TEXT NOT NULL,
      name TEXT NOT NULL,
      limit_grams INTEGER,
      empty_grams INTEGER NOT NULL,
      PRIMARY KEY (trip_id,id)
    )
  """);

  Future<void> _requireVolume(int tripId, PackingItem item) async {
    if (item.bagId == null) return;
    final row = await customSelect(
      'SELECT id FROM packing_volumes WHERE trip_id=? AND id=? AND traveler=? AND bag=?',
      variables: [
        Variable<int>(tripId),
        Variable<String>(item.bagId!),
        Variable<String>(item.traveler),
        Variable<String>(item.bag.name),
      ],
    ).getSingleOrNull();
    if (row == null) throw StateError('Mala não encontrada neste viajante');
  }

  @override
  Future<void> deleteVolume(int tripId, String id) async {
    await transaction(() async {
      if ((await listPacking(tripId)).any((i) => i.bagId == id)) {
        throw StateError('Retire os itens desta mala antes de excluir');
      }
      final changed = await customUpdate(
        'DELETE FROM packing_volumes WHERE trip_id=? AND id=?',
        variables: [Variable<int>(tripId), Variable<String>(id)],
        updates: const {},
      );
      if (changed != 1) throw StateError('Mala não encontrada');
      await _removePackingDraftTree(packingTripDraftKey(tripId, 'volume/$id'));
    });
  }

  Future<void> _requirePackingTrip(int tripId) async {
    final row = await customSelect(
      'SELECT id FROM trips WHERE id=?',
      variables: [Variable<int>(tripId)],
    ).getSingleOrNull();
    if (row == null) throw StateError('Viagem não encontrada');
  }

  @override
  Future<List<PackingItem>> listPacking(int tripId) async {
    final rows = await customSelect(
      'SELECT payload FROM packing_items WHERE trip_id=? ORDER BY rowid',
      variables: [Variable<int>(tripId)],
    ).get();
    return [
      for (final row in rows)
        PackingItem.fromJson(
          Map<String, dynamic>.from(
            jsonDecode(row.read<String>('payload')) as Map,
          ),
        ),
    ];
  }

  @override
  Future<void> savePacking(
    int tripId,
    PackingItem item, {
    required bool editing,
  }) async {
    final error = item.validate();
    if (error != null) throw ArgumentError(error);
    await transaction(() async {
      await _requirePackingTrip(tripId);
      await _requireVolume(tripId, item);
      final payload = jsonEncode(item.toJson());
      if (editing) {
        final changed = await customUpdate(
          'UPDATE packing_items SET name_key=?,payload=? WHERE trip_id=? AND id=?',
          variables: [
            Variable<String>(item.dedupKey),
            Variable<String>(payload),
            Variable<int>(tripId),
            Variable<String>(item.id),
          ],
          updates: const {},
        );
        if (changed != 1) throw StateError('Item não encontrado');
      } else {
        final count = await customSelect(
          'SELECT count(*) AS n FROM packing_items WHERE trip_id=?',
          variables: [Variable<int>(tripId)],
        ).getSingle();
        if (count.read<int>('n') >= 2000) throw StateError('Limite de itens');
        await customStatement(
          'INSERT INTO packing_items(trip_id,id,name_key,payload) VALUES(?,?,?,?)',
          [tripId, item.id, item.dedupKey, payload],
        );
      }
    });
  }

  @override
  Future<int> importPacking(int tripId, List<PackingItem> items) async {
    if (items.length > 500 || items.any((item) => item.validate() != null)) {
      throw ArgumentError('Lista inválida');
    }
    return transaction(() async {
      await _requirePackingTrip(tripId);
      final current = await listPacking(tripId);
      final additions = newPackingItems(current, items);
      if (current.length + additions.length > 2000) {
        throw StateError('Limite de itens');
      }
      for (final item in additions) {
        await _requireVolume(tripId, item);
        await customStatement(
          'INSERT INTO packing_items(trip_id,id,name_key,payload) VALUES(?,?,?,?)',
          [tripId, item.id, item.dedupKey, jsonEncode(item.toJson())],
        );
      }
      return additions.length;
    });
  }

  @override
  Future<void> deletePacking(int tripId, String id) async {
    final changed = await customUpdate(
      'DELETE FROM packing_items WHERE trip_id=? AND id=?',
      variables: [Variable<int>(tripId), Variable<String>(id)],
      updates: const {},
    );
    if (changed != 1) throw StateError('Item não encontrado');
  }

  @override
  Future<List<BagAllowance>> listAllowances(int tripId) async {
    final rows = await customSelect(
      "SELECT NULL AS id, '' AS name, traveler, bag, limit_grams, empty_grams FROM packing_allowances WHERE trip_id=? "
      'UNION ALL SELECT id,name,traveler,bag,limit_grams,empty_grams FROM packing_volumes WHERE trip_id=? ORDER BY traveler,bag,name',
      variables: [Variable<int>(tripId), Variable<int>(tripId)],
    ).get();
    return [
      for (final row in rows)
        BagAllowance(
          id: row.readNullable<String>('id'),
          name: row.read<String>('name'),
          traveler: row.read<String>('traveler'),
          bag: BagKind.values.byName(row.read<String>('bag')),
          limitGrams: row.readNullable<int>('limit_grams'),
          emptyGrams: row.read<int>('empty_grams'),
        ),
    ];
  }

  @override
  Future<void> saveAllowance(int tripId, BagAllowance allowance) async {
    if (!allowance.valid) throw ArgumentError('Limite ou peso inválido');
    await transaction(() async {
      await _requirePackingTrip(tripId);
      if (allowance.id != null) {
        final old = await customSelect(
          'SELECT traveler,bag FROM packing_volumes WHERE trip_id=? AND id=?',
          variables: [Variable<int>(tripId), Variable<String>(allowance.id!)],
        ).getSingleOrNull();
        if (old != null &&
            (old.read<String>('traveler') != allowance.traveler ||
                old.read<String>('bag') != allowance.bag.name)) {
          throw StateError('Não é possível mudar o viajante ou tipo da mala');
        }
        final volumes = await listAllowances(tripId);
        if (volumes.any(
          (a) =>
              a.id != null &&
              a.id != allowance.id &&
              a.traveler == allowance.traveler &&
              a.bag == allowance.bag &&
              itemNameKey(a.name) == itemNameKey(allowance.name),
        )) {
          throw ArgumentError(
            'Já existe uma mala com esse nome neste tipo e viajante.',
          );
        }
        if (old == null && volumes.where((a) => a.id != null).length >= 100) {
          throw StateError('Limite de 100 malas');
        }
        await customStatement(
          'INSERT INTO packing_volumes(trip_id,id,traveler,bag,name,limit_grams,empty_grams) VALUES(?,?,?,?,?,?,?) '
          'ON CONFLICT(trip_id,id) DO UPDATE SET name=excluded.name,limit_grams=excluded.limit_grams,empty_grams=excluded.empty_grams',
          [
            tripId,
            allowance.id,
            allowance.traveler,
            allowance.bag.name,
            allowance.name.trim(),
            allowance.limitGrams,
            allowance.emptyGrams,
          ],
        );
        return;
      }
      await customStatement(
        'INSERT INTO packing_allowances(trip_id,traveler,bag,limit_grams,empty_grams) VALUES(?,?,?,?,?) '
        'ON CONFLICT(trip_id,traveler,bag) DO UPDATE SET limit_grams=excluded.limit_grams,empty_grams=excluded.empty_grams',
        [
          tripId,
          allowance.traveler,
          allowance.bag.name,
          allowance.limitGrams,
          allowance.emptyGrams,
        ],
      );
    });
  }

  @override
  Future<List<PackingTemplate>> listPackingTemplates() async {
    final rows = await customSelect(
      'SELECT id,payload FROM packing_templates ORDER BY name_key',
    ).get();
    return [
      for (final row in rows)
        _decodePackingTemplate(
          row.read<String>('id'),
          row.read<String>('payload'),
        ),
    ];
  }

  PackingTemplate _decodePackingTemplate(String id, String payload) {
    final json = jsonDecode(payload) as Map;
    return PackingTemplate(
      id,
      json['name'] as String,
      (json['items'] as List)
          .map(
            (item) =>
                PackingItem.fromJson(Map<String, dynamic>.from(item as Map)),
          )
          .toList(),
    );
  }

  @override
  Future<void> savePackingTemplate(
    PackingTemplate template, {
    required bool editing,
  }) async {
    final error = template.validate();
    if (error != null) throw ArgumentError(error);
    final payload = jsonEncode({
      'name': template.name,
      'items': template.items.map((item) => item.toJson()).toList(),
    });
    await transaction(() async {
      if (editing) {
        final changed = await customUpdate(
          'UPDATE packing_templates SET name_key=?,payload=? WHERE id=?',
          variables: [
            Variable<String>(itemNameKey(template.name)),
            Variable<String>(payload),
            Variable<String>(template.id),
          ],
          updates: const {},
        );
        if (changed != 1) throw StateError('Modelo não encontrado');
      } else {
        final count = await customSelect(
          'SELECT count(*) AS n FROM packing_templates',
        ).getSingle();
        if (count.read<int>('n') >= 100) throw StateError('Limite de modelos');
        await customStatement(
          'INSERT INTO packing_templates(id,name_key,payload) VALUES(?,?,?)',
          [template.id, itemNameKey(template.name), payload],
        );
      }
    });
  }

  @override
  Future<void> deletePackingTemplate(String id) async {
    await transaction(() async {
      final changed = await customUpdate(
        'DELETE FROM packing_templates WHERE id=?',
        variables: [Variable<String>(id)],
        updates: const {},
      );
      if (changed != 1) throw StateError('Modelo não encontrado');
      await _removePackingDraftTree(packingTemplateDraftKey(id));
      // Applying a deleted template is no longer reachable by the user.
      await customStatement(
        "DELETE FROM trip_drafts WHERE draft_key LIKE 'packing:trip:%/apply/' || ? || '/%'",
        [id],
      );
    });
  }

  Future<void> _createPlaces() async {
    await customStatement('''
      CREATE TABLE saved_places (
        id TEXT PRIMARY KEY,
        payload TEXT NOT NULL
      )
    ''');
    await customStatement('''
      CREATE TABLE trip_places (
        trip_id INTEGER NOT NULL,
        place_id TEXT NOT NULL,
        PRIMARY KEY (trip_id,place_id)
      )
    ''');
    await customStatement('''
      CREATE TABLE activity_pins (
        trip_id INTEGER NOT NULL,
        activity_id INTEGER NOT NULL,
        place_id TEXT NOT NULL,
        PRIMARY KEY (trip_id,activity_id)
      )
    ''');
    await customStatement('''
      CREATE TABLE place_search_cache (
        query TEXT PRIMARY KEY,
        checked INTEGER NOT NULL,
        payload TEXT NOT NULL
      )
    ''');
  }

  @override
  Future<List<SavedPlace>> listPlaces() async {
    final rows = await customSelect(
      'SELECT payload FROM saved_places ORDER BY rowid',
    ).get();
    return [
      for (final row in rows)
        SavedPlace.fromJson(
          Map<String, dynamic>.from(
            jsonDecode(row.read<String>('payload')) as Map,
          ),
        ),
    ];
  }

  @override
  Future<void> savePlace(SavedPlace place, {required bool editing}) async {
    final error = place.validate();
    if (error != null) throw ArgumentError(error);
    await transaction(() async {
      final payload = jsonEncode(place.toJson());
      if (editing) {
        final changed = await customUpdate(
          'UPDATE saved_places SET payload=? WHERE id=?',
          variables: [Variable<String>(payload), Variable<String>(place.id)],
          updates: const {},
        );
        if (changed != 1) throw StateError('Lugar não encontrado');
      } else {
        final count = await customSelect(
          'SELECT count(*) AS n FROM saved_places',
        ).getSingle();
        if (count.read<int>('n') >= 2000) throw StateError('Limite de lugares');
        await customStatement(
          'INSERT INTO saved_places(id,payload) VALUES(?,?)',
          [place.id, payload],
        );
      }
    });
  }

  @override
  Future<void> deletePlace(String id) async {
    await transaction(() async {
      final changed = await customUpdate(
        'DELETE FROM saved_places WHERE id=?',
        variables: [Variable<String>(id)],
        updates: const {},
      );
      if (changed != 1) throw StateError('Lugar não encontrado');
      await customStatement('DELETE FROM trip_places WHERE place_id=?', [id]);
      await customStatement('DELETE FROM activity_pins WHERE place_id=?', [id]);
    });
  }

  @override
  Future<List<String>> listTripPlaces(int tripId) async {
    final rows = await customSelect(
      'SELECT place_id FROM trip_places WHERE trip_id=? ORDER BY rowid',
      variables: [Variable<int>(tripId)],
    ).get();
    return [for (final row in rows) row.read<String>('place_id')];
  }

  Future<void> _requirePlace(String id) async {
    final row = await customSelect(
      'SELECT id FROM saved_places WHERE id=?',
      variables: [Variable<String>(id)],
    ).getSingleOrNull();
    if (row == null) throw StateError('Lugar não encontrado');
  }

  @override
  Future<void> linkTripPlace(int tripId, String id, bool linked) async {
    await transaction(() async {
      await _requirePackingTrip(tripId);
      if (linked) {
        await _requirePlace(id);
        await customStatement(
          'INSERT OR IGNORE INTO trip_places(trip_id,place_id) VALUES(?,?)',
          [tripId, id],
        );
      } else {
        await customStatement(
          'DELETE FROM trip_places WHERE trip_id=? AND place_id=?',
          [tripId, id],
        );
      }
    });
  }

  @override
  Future<List<ActivityPin>> listActivityPins(int tripId) async {
    final rows = await customSelect(
      'SELECT p.activity_id,p.place_id FROM activity_pins p JOIN itinerary_activities a ON a.id=p.activity_id AND a.trip_id=p.trip_id WHERE p.trip_id=?',
      variables: [Variable<int>(tripId)],
    ).get();
    return [
      for (final row in rows)
        ActivityPin(row.read<int>('activity_id'), row.read<String>('place_id')),
    ];
  }

  @override
  Future<void> linkActivityPin(
    int tripId,
    int activityId,
    String? placeId,
  ) async {
    await transaction(() async {
      final activity = await customSelect(
        'SELECT id FROM itinerary_activities WHERE trip_id=? AND id=?',
        variables: [Variable<int>(tripId), Variable<int>(activityId)],
      ).getSingleOrNull();
      if (activity == null) throw StateError('Atividade não encontrada');
      if (placeId == null) {
        await customStatement(
          'DELETE FROM activity_pins WHERE trip_id=? AND activity_id=?',
          [tripId, activityId],
        );
      } else {
        await _requirePlace(placeId);
        await customStatement(
          'INSERT INTO activity_pins(trip_id,activity_id,place_id) VALUES(?,?,?) ON CONFLICT(trip_id,activity_id) DO UPDATE SET place_id=excluded.place_id',
          [tripId, activityId, placeId],
        );
      }
    });
  }

  @override
  Future<PlaceSearchCache?> loadPlaceSearch(String query) async {
    final row = await customSelect(
      'SELECT checked,payload FROM place_search_cache WHERE query=?',
      variables: [Variable<String>(query)],
    ).getSingleOrNull();
    if (row == null) return null;
    final matches = (jsonDecode(row.read<String>('payload')) as List)
        .map(
          (item) => PlaceMatch.fromJson(Map<String, dynamic>.from(item as Map)),
        )
        .toList();
    return PlaceSearchCache(
      DateTime.fromMillisecondsSinceEpoch(
        row.read<int>('checked'),
        isUtc: true,
      ),
      matches,
    );
  }

  @override
  Future<void> savePlaceSearch(String query, PlaceSearchCache cache) async {
    if (query.length < 3 ||
        query.length > 200 ||
        cache.matches.length > 8 ||
        cache.matches.any((m) => !m.valid)) {
      throw ArgumentError('Cache inválido');
    }
    await transaction(() async {
      await customStatement(
        'INSERT INTO place_search_cache(query,checked,payload) VALUES(?,?,?) ON CONFLICT(query) DO UPDATE SET checked=excluded.checked,payload=excluded.payload',
        [
          query,
          cache.checked.millisecondsSinceEpoch,
          jsonEncode(cache.matches.map((m) => m.toJson()).toList()),
        ],
      );
      await customStatement(
        'DELETE FROM place_search_cache WHERE query NOT IN (SELECT query FROM place_search_cache ORDER BY checked DESC,rowid DESC LIMIT 100)',
      );
    });
  }

  @override
  Future<void> clearPlaceSearch() =>
      customStatement('DELETE FROM place_search_cache');

  Future<void> _createTravelMode() => customStatement('''
    CREATE TABLE travel_data (
      trip_id INTEGER NOT NULL,
      key TEXT NOT NULL,
      payload TEXT NOT NULL,
      PRIMARY KEY (trip_id,key)
    )
  ''');

  @override
  Future<Map<String, dynamic>?> loadTravelData(int tripId, String key) async {
    final row = await customSelect(
      'SELECT payload FROM travel_data WHERE trip_id=? AND key=?',
      variables: [Variable<int>(tripId), Variable<String>(key)],
    ).getSingleOrNull();
    return row == null
        ? null
        : Map<String, dynamic>.from(
            jsonDecode(row.read<String>('payload')) as Map,
          );
  }

  @override
  Future<void> saveTravelData(
    int tripId,
    String key,
    Map<String, Object?> value,
  ) async {
    final payload = jsonEncode(value);
    if (!const ['zone', 'weather', 'weather-attempt'].contains(key) ||
        payload.length > 65536) {
      throw ArgumentError('Dados do modo viagem inválidos');
    }
    await transaction(() async {
      await _requirePackingTrip(tripId);
      await customStatement(
        'INSERT INTO travel_data(trip_id,key,payload) VALUES(?,?,?) ON CONFLICT(trip_id,key) DO UPDATE SET payload=excluded.payload',
        [tripId, key, payload],
      );
      if (schemaVersion >= 10 && key == 'zone') {
        for (final activity in await listActivities(tripId)) {
          if (activity.zone.trim().isEmpty && activity.id != null) {
            await _updateActivityReminderTimes(activity);
          }
        }
      }
    });
  }

  Future<void> _createLinkedReminders() => customStatement('''
    CREATE TABLE linked_reminders (
      alarm_key TEXT PRIMARY KEY,
      trip_id INTEGER NOT NULL,
      category TEXT NOT NULL CHECK(category IN ('itinerary','reservations','documents')),
      source_id TEXT NOT NULL,
      lead_minutes INTEGER NOT NULL,
      local_minute INTEGER,
      zone TEXT,
      trigger_at INTEGER,
      UNIQUE(trip_id,category,source_id,lead_minutes)
    )
  ''');

  @override
  Future<List<LinkedReminder>> listLinkedReminders(int tripId) async {
    final rows = await customSelect(
      'SELECT * FROM linked_reminders WHERE trip_id=? ORDER BY trigger_at,alarm_key',
      variables: [Variable<int>(tripId)],
    ).get();
    return [
      for (final row in rows)
        LinkedReminder(
          key: row.read<String>('alarm_key'),
          tripId: row.read<int>('trip_id'),
          category: ReminderCategory.values.byName(
            row.read<String>('category'),
          ),
          sourceId: row.read<String>('source_id'),
          leadMinutes: row.read<int>('lead_minutes'),
          localMinute: row.readNullable<int>('local_minute'),
          zone: row.readNullable<String>('zone'),
          triggerAt: _reminderDate(row.readNullable<int>('trigger_at')),
        ),
    ];
  }

  DateTime? _reminderDate(int? milliseconds) => milliseconds == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(milliseconds, isUtc: true);

  Future<String?> _activityReminderZone(int tripId, String explicit) async {
    if (explicit.trim().isNotEmpty) return explicit.trim();
    final data = await loadTravelData(tripId, 'zone');
    return data?['zone'] as String?;
  }

  Future<DateTime?> _linkedTrigger(
    String? day,
    int? minute,
    String? zone,
    int lead,
  ) async {
    if (day == null || minute == null || zone == null || zone.trim().isEmpty) {
      return null;
    }
    final resolver = reminderResolver;
    if (resolver == null) throw StateError('Fuso indisponível');
    final at = await resolver(day, minute, zone);
    return at?.toUtc().subtract(Duration(minutes: lead));
  }

  Future<void> _updateLinkedTrigger(
    LinkedReminder link,
    String? day,
    int? minute,
    String? zone,
  ) async {
    var at = await _linkedTrigger(day, minute, zone, link.leadMinutes);
    final now = (reminderNow?.call() ?? DateTime.now()).toUtc();
    // A deliberately moved-past appointment is not a late delivery. Keep
    // only an unchanged old trigger eligible for Android's delivery grace.
    if (at != null &&
        at != link.triggerAt &&
        (!at.isAfter(now) || at.isAfter(now.add(const Duration(days: 3660))))) {
      at = null;
    }
    await customStatement(
      'UPDATE linked_reminders SET trigger_at=? WHERE trip_id=? AND alarm_key=?',
      [at?.millisecondsSinceEpoch, link.tripId, link.key],
    );
  }

  Future<void> _updateActivityReminderTimes(ItineraryActivity activity) async {
    final links = (await listLinkedReminders(activity.tripId))
        .where(
          (link) =>
              link.category == ReminderCategory.itinerary &&
              link.sourceId == activity.id.toString(),
        )
        .toList();
    if (links.isEmpty) return;
    final zone = await _activityReminderZone(activity.tripId, activity.zone);
    for (final link in links) {
      await _updateLinkedTrigger(link, activity.day, activity.minute, zone);
    }
  }

  @override
  Future<LinkedReminder> saveLinkedReminder(
    LinkedReminderSource source, {
    required int leadMinutes,
    int? localMinute,
    String? zone,
  }) async {
    if (source.tripId <= 0 ||
        !linkedReminderLeads.contains(leadMinutes) ||
        parseCivilDate(source.day) == null) {
      throw ArgumentError('Lembrete inválido');
    }
    return transaction(() async {
      final trip = await customSelect(
        'SELECT status FROM trips WHERE id=?',
        variables: [Variable<int>(source.tripId)],
      ).getSingleOrNull();
      if (trip == null || trip.read<String>('status') == 'cancelled') {
        throw StateError('Viagem indisponível');
      }
      final category = source.category;
      String day = source.day;
      int? minute = localMinute;
      String? effectiveZone = zone?.trim();
      if (category == ReminderCategory.itinerary) {
        final activityId = int.tryParse(source.id);
        if (activityId == null ||
            activityId <= 0 ||
            activityId.toString() != source.id) {
          throw ArgumentError('Atividade inválida');
        }
        final row = await customSelect(
          'SELECT day,minute,zone FROM itinerary_activities WHERE trip_id=? AND id=?',
          variables: [Variable<int>(source.tripId), Variable<int>(activityId)],
        ).getSingleOrNull();
        if (row == null) throw StateError('Atividade não encontrada');
        day = row.read<String>('day');
        minute = row.readNullable<int>('minute');
        effectiveZone = await _activityReminderZone(
          source.tripId,
          row.read<String>('zone'),
        );
        if (day != source.day ||
            minute != source.minute ||
            effectiveZone != source.zone) {
          throw StateError('O compromisso mudou; abra-o novamente.');
        }
      } else if (category == ReminderCategory.reservations ||
          category == ReminderCategory.documents) {
        if (!validVaultId(source.id) ||
            source.protectedDigest == null ||
            !RegExp(r'^[0-9a-f]{64}$').hasMatch(source.protectedDigest!)) {
          throw ArgumentError('Registro protegido inválido');
        }
        final row = await customSelect(
          'SELECT envelope FROM vault_records WHERE trip_id=? AND id=?',
          variables: [
            Variable<int>(source.tripId),
            Variable<String>(source.id),
          ],
        ).getSingleOrNull();
        if (row == null ||
            sha256.convert(row.read<Uint8List>('envelope')).toString() !=
                source.protectedDigest) {
          throw StateError('Registro protegido mudou; abra-o novamente.');
        }
      } else {
        throw ArgumentError('Categoria sem vínculo');
      }
      if (minute == null ||
          minute < 0 ||
          minute >= 1440 ||
          effectiveZone == null ||
          effectiveZone.isEmpty ||
          effectiveZone.length > 80) {
        throw ArgumentError('Horário ou fuso inválido');
      }
      final at = await _linkedTrigger(day, minute, effectiveZone, leadMinutes);
      final now = (reminderNow?.call() ?? DateTime.now()).toUtc();
      if (at == null ||
          !at.isAfter(now) ||
          at.isAfter(now.add(const Duration(days: 3660)))) {
        throw ArgumentError('Horário futuro inválido');
      }
      final existing = await customSelect(
        'SELECT alarm_key FROM linked_reminders WHERE trip_id=? AND category=? AND source_id=? AND lead_minutes=?',
        variables: [
          Variable<int>(source.tripId),
          Variable<String>(category.name),
          Variable<String>(source.id),
          Variable<int>(leadMinutes),
        ],
      ).getSingleOrNull();
      if (existing == null) {
        final count = await customSelect(
          'SELECT count(*) AS n FROM linked_reminders',
        ).getSingle();
        if (count.read<int>('n') >= 200) throw const LinkedReminderLimit();
      }
      final key =
          existing?.read<String>('alarm_key') ??
          newLinkedReminderKey(source.tripId, category);
      final manualSettings = category != ReminderCategory.itinerary;
      await customStatement(
        'INSERT INTO linked_reminders(alarm_key,trip_id,category,source_id,lead_minutes,local_minute,zone,trigger_at) VALUES(?,?,?,?,?,?,?,?) '
        'ON CONFLICT(alarm_key) DO UPDATE SET local_minute=excluded.local_minute,zone=excluded.zone,trigger_at=excluded.trigger_at',
        [
          key,
          source.tripId,
          category.name,
          source.id,
          leadMinutes,
          manualSettings ? minute : null,
          manualSettings ? effectiveZone : null,
          at.millisecondsSinceEpoch,
        ],
      );
      return LinkedReminder(
        key: key,
        tripId: source.tripId,
        category: category,
        sourceId: source.id,
        leadMinutes: leadMinutes,
        localMinute: manualSettings ? minute : null,
        zone: manualSettings ? effectiveZone : null,
        triggerAt: at,
      );
    });
  }

  @override
  Future<void> deleteLinkedReminder(int tripId, String key) async {
    if (!isLinkedReminderKey(key)) throw ArgumentError('Vínculo inválido');
    await customStatement(
      'DELETE FROM linked_reminders WHERE trip_id=? AND alarm_key=?',
      [tripId, key],
    );
  }

  Future<void> _createDiary() async {
    await customStatement('''
      CREATE TABLE diary_entries (
        trip_id INTEGER NOT NULL,
        id TEXT NOT NULL,
        payload BLOB NOT NULL CHECK(length(payload) BETWEEN 30 AND ${256 * 1024 + diaryCipherOverhead}),
        PRIMARY KEY (trip_id,id)
      )
    ''');
    await customStatement('''
      CREATE TABLE diary_photos (
        trip_id INTEGER NOT NULL,
        entry_id TEXT NOT NULL,
        id TEXT NOT NULL,
        photo BLOB NOT NULL CHECK(length(photo) BETWEEN ${4 + diaryCipherOverhead} AND ${diaryPhotoLimit + diaryCipherOverhead}),
        thumbnail BLOB NOT NULL CHECK(length(thumbnail) BETWEEN ${8 + diaryCipherOverhead} AND ${diaryThumbnailLimit + diaryCipherOverhead}),
        PRIMARY KEY (trip_id,entry_id,id)
      )
    ''');
    await customStatement('''
      CREATE TABLE diary_drafts (
        trip_id INTEGER NOT NULL,
        draft_key TEXT NOT NULL,
        payload BLOB NOT NULL CHECK(length(payload) BETWEEN 30 AND ${256 * 1024 + diaryCipherOverhead}),
        PRIMARY KEY (trip_id,draft_key)
      )
    ''');
  }

  String _diaryScope(
    String type,
    int tripId,
    String entryId, [
    String? photoId,
  ]) {
    if (tripId <= 0 ||
        (!validDiaryId(entryId) && !(type == 'draft' && entryId == 'new')) ||
        (photoId != null && !validDiaryId(photoId))) {
      throw ArgumentError('Identidade de diário inválida');
    }
    return 'diary-$type:$tripId:$entryId${photoId == null ? '' : ':$photoId'}';
  }

  Future<void> _ensureDiaryKey() async {
    final count = await customSelect('''
      SELECT (EXISTS(SELECT 1 FROM diary_entries) OR
              EXISTS(SELECT 1 FROM diary_photos) OR
              EXISTS(SELECT 1 FROM diary_drafts)) AS existing
    ''').getSingle();
    await diaryCipher.ensureKey(hasRecords: count.read<int>('existing') != 0);
  }

  Future<Uint8List> _sealDiary(String scope, Uint8List bytes) async {
    final encrypted = await diaryCipher.seal(scope, bytes);
    if (encrypted.length != bytes.length + diaryCipherOverhead) {
      throw StateError('Envelope do diário inválido');
    }
    return encrypted;
  }

  Future<Uint8List> _openDiary(String scope, Uint8List bytes) async {
    final plain = await diaryCipher.open(scope, bytes);
    if (plain.length + diaryCipherOverhead != bytes.length) {
      throw StateError('Envelope do diário inválido');
    }
    return plain;
  }

  Uint8List _diaryJson(Map<String, Object?> fields) {
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode(fields)));
    if (bytes.length > 256 * 1024) {
      throw StateError('Conteúdo do diário muito grande');
    }
    return bytes;
  }

  Map<String, dynamic> _decodeDiary(Uint8List bytes) =>
      Map<String, dynamic>.from(jsonDecode(utf8.decode(bytes)) as Map);

  // A v11 beta may have saved plaintext. Encrypt every row inside the same
  // schema transaction; never discard an unreadable row or recreate a key
  // over existing v12 ciphertext. Process photos one at a time.
  Future<void> _migrateDiaryV11() async {
    await customStatement(
      'ALTER TABLE diary_entries RENAME TO diary_entries_v11',
    );
    await customStatement(
      'ALTER TABLE diary_photos RENAME TO diary_photos_v11',
    );
    await _createDiary();
    final entries = await customSelect(
      'SELECT trip_id,id,day,payload FROM diary_entries_v11 ORDER BY rowid',
    ).get();
    if (entries.isNotEmpty) await _ensureDiaryKey();
    for (final row in entries) {
      final tripId = row.read<int>('trip_id');
      final id = row.read<String>('id');
      final entry = DiaryEntry.fromJson(
        Map<String, dynamic>.from(
          jsonDecode(row.read<String>('payload')) as Map,
        ),
      );
      if (entry.tripId != tripId ||
          entry.id != id ||
          entry.day != row.read<String>('day') ||
          entry.validate() != null) {
        throw StateError('Memória antiga inválida');
      }
      await _requirePackingTrip(tripId);
      final payload = await _sealDiary(
        _diaryScope('entry', tripId, id),
        _diaryJson(entry.toJson()),
      );
      await customStatement(
        'INSERT INTO diary_entries(trip_id,id,payload) VALUES(?,?,?)',
        [tripId, id, payload],
      );
    }
    final photos = await customSelect(
      'SELECT rowid AS source_row FROM diary_photos_v11 ORDER BY rowid',
    ).get();
    for (final source in photos) {
      final row = await customSelect(
        'SELECT trip_id,entry_id,id,photo,thumbnail FROM diary_photos_v11 WHERE rowid=?',
        variables: [Variable<int>(source.read<int>('source_row'))],
      ).getSingle();
      final tripId = row.read<int>('trip_id');
      final entryId = row.read<String>('entry_id');
      final id = row.read<String>('id');
      final photo = DiaryPhotoInput(
        id,
        row.read<Uint8List>('photo'),
        row.read<Uint8List>('thumbnail'),
      );
      if (!photo.valid) throw StateError('Foto antiga inválida');
      await _requireDiary(tripId, entryId);
      await _insertDiaryPhoto(tripId, entryId, photo);
    }
    await customStatement('DROP TABLE diary_photos_v11');
    await customStatement('DROP TABLE diary_entries_v11');
  }

  @override
  Future<List<DiaryEntry>> listDiary(int tripId) async {
    final rows = await customSelect(
      'SELECT id,payload FROM diary_entries WHERE trip_id=? ORDER BY rowid DESC',
      variables: [Variable<int>(tripId)],
    ).get();
    final entries = <DiaryEntry>[];
    for (final row in rows) {
      final id = row.read<String>('id');
      final payload = await _openDiary(
        _diaryScope('entry', tripId, id),
        row.read<Uint8List>('payload'),
      );
      final entry = DiaryEntry.fromJson(_decodeDiary(payload));
      if (entry.tripId != tripId ||
          entry.id != id ||
          entry.validate() != null) {
        throw StateError('Memória protegida inválida');
      }
      entries.add(entry);
    }
    return filterDiary(entries, '');
  }

  @override
  Future<void> saveDiary(DiaryEntry entry, {required bool editing}) async {
    final error = entry.validate();
    if (error != null) throw ArgumentError(error);
    await transaction(() async {
      await _requirePackingTrip(entry.tripId);
      await _ensureDiaryKey();
      final scope = _diaryScope('entry', entry.tripId, entry.id);
      if (editing) {
        // Never overwrite a corrupted or undecryptable record.
        final old = await customSelect(
          'SELECT payload FROM diary_entries WHERE trip_id=? AND id=?',
          variables: [Variable<int>(entry.tripId), Variable<String>(entry.id)],
        ).getSingleOrNull();
        if (old == null) throw StateError('Memória não encontrada');
        final existing = DiaryEntry.fromJson(
          _decodeDiary(await _openDiary(scope, old.read<Uint8List>('payload'))),
        );
        if (existing.tripId != entry.tripId ||
            existing.id != entry.id ||
            existing.validate() != null) {
          throw StateError('Memória protegida inválida');
        }
        final payload = await _sealDiary(scope, _diaryJson(entry.toJson()));
        final changed = await customUpdate(
          'UPDATE diary_entries SET payload=? WHERE trip_id=? AND id=?',
          variables: [
            Variable<Uint8List>(payload),
            Variable<int>(entry.tripId),
            Variable<String>(entry.id),
          ],
          updates: const {},
        );
        if (changed != 1) throw StateError('Memória não encontrada');
      } else {
        final count = await customSelect(
          'SELECT count(*) AS n FROM diary_entries WHERE trip_id=?',
          variables: [Variable<int>(entry.tripId)],
        ).getSingle();
        if (count.read<int>('n') >= diaryEntryLimit) {
          throw StateError('Limite de memórias');
        }
        final payload = await _sealDiary(scope, _diaryJson(entry.toJson()));
        await customStatement(
          'INSERT INTO diary_entries(trip_id,id,payload) VALUES(?,?,?)',
          [entry.tripId, entry.id, payload],
        );
      }
    });
  }

  Future<void> _requireDiary(int tripId, String entryId) async {
    final row = await customSelect(
      'SELECT id FROM diary_entries WHERE trip_id=? AND id=?',
      variables: [Variable<int>(tripId), Variable<String>(entryId)],
    ).getSingleOrNull();
    if (row == null) throw StateError('Memória não encontrada');
  }

  @override
  Future<void> deleteDiary(int tripId, String entryId) async {
    await transaction(() async {
      await _requireDiary(tripId, entryId);
      await customStatement(
        'DELETE FROM diary_photos WHERE trip_id=? AND entry_id=?',
        [tripId, entryId],
      );
      await customStatement(
        'DELETE FROM diary_drafts WHERE trip_id=? AND draft_key=?',
        [tripId, entryId],
      );
      await customStatement(
        'DELETE FROM diary_entries WHERE trip_id=? AND id=?',
        [tripId, entryId],
      );
    });
  }

  @override
  Future<List<DiaryPhoto>> listDiaryPhotos(int tripId, String entryId) async {
    final rows = await customSelect(
      'SELECT id,thumbnail,length(photo)+length(thumbnail)-${2 * diaryCipherOverhead} AS size FROM diary_photos WHERE trip_id=? AND entry_id=? ORDER BY rowid',
      variables: [Variable<int>(tripId), Variable<String>(entryId)],
    ).get();
    final result = <DiaryPhoto>[];
    for (final row in rows) {
      final id = row.read<String>('id');
      final thumbnail = await _openDiary(
        _diaryScope('thumb', tripId, entryId, id),
        row.read<Uint8List>('thumbnail'),
      );
      result.add(DiaryPhoto(id, thumbnail, row.read<int>('size')));
    }
    return result;
  }

  @override
  Future<Uint8List> readDiaryPhoto(
    int tripId,
    String entryId,
    String photoId,
  ) async {
    final row = await customSelect(
      'SELECT photo FROM diary_photos WHERE trip_id=? AND entry_id=? AND id=?',
      variables: [
        Variable<int>(tripId),
        Variable<String>(entryId),
        Variable<String>(photoId),
      ],
    ).getSingleOrNull();
    if (row == null) throw StateError('Foto não encontrada');
    return _openDiary(
      _diaryScope('photo', tripId, entryId, photoId),
      row.read<Uint8List>('photo'),
    );
  }

  Future<(int, int)> _diaryPhotoTotals(int tripId) async {
    final row = await customSelect(
      'SELECT count(*) AS n,coalesce(sum(length(photo)+length(thumbnail)-${2 * diaryCipherOverhead}),0) AS bytes FROM diary_photos WHERE trip_id=?',
      variables: [Variable<int>(tripId)],
    ).getSingle();
    return (row.read<int>('n'), row.read<int>('bytes'));
  }

  Future<void> _insertDiaryPhoto(
    int tripId,
    String entryId,
    DiaryPhotoInput photo,
  ) async {
    final encrypted = await _sealDiary(
      _diaryScope('photo', tripId, entryId, photo.id),
      photo.bytes,
    );
    final thumbnail = await _sealDiary(
      _diaryScope('thumb', tripId, entryId, photo.id),
      photo.thumbnail,
    );
    await customStatement(
      'INSERT INTO diary_photos(trip_id,entry_id,id,photo,thumbnail) VALUES(?,?,?,?,?)',
      [tripId, entryId, photo.id, encrypted, thumbnail],
    );
  }

  @override
  Future<void> addDiaryPhoto(
    int tripId,
    String entryId,
    DiaryPhotoInput photo,
  ) async {
    if (!photo.valid) throw ArgumentError('Foto inválida');
    await transaction(() async {
      await _requireDiary(tripId, entryId);
      await _ensureDiaryKey();
      final count = await customSelect(
        'SELECT count(*) AS n FROM diary_photos WHERE trip_id=? AND entry_id=?',
        variables: [Variable<int>(tripId), Variable<String>(entryId)],
      ).getSingle();
      final totals = await _diaryPhotoTotals(tripId);
      if (count.read<int>('n') >= diaryPhotosPerEntry ||
          totals.$2 + photo.bytes.length + photo.thumbnail.length >
              diaryTripLimit) {
        throw StateError('Limite de fotos atingido');
      }
      await _insertDiaryPhoto(tripId, entryId, photo);
    });
  }

  @override
  Future<void> deleteDiaryPhoto(
    int tripId,
    String entryId,
    String photoId,
  ) async {
    final changed = await customUpdate(
      'DELETE FROM diary_photos WHERE trip_id=? AND entry_id=? AND id=?',
      variables: [
        Variable<int>(tripId),
        Variable<String>(entryId),
        Variable<String>(photoId),
      ],
      updates: const {},
    );
    if (changed != 1) throw StateError('Foto não encontrada');
  }

  @override
  Future<DiarySummary> diarySummary(int tripId) async {
    return transaction(() async {
      final entries = await listDiary(tripId);
      final totals = await _diaryPhotoTotals(tripId);
      return DiarySummary(entries, totals.$1, totals.$2);
    });
  }

  @override
  Future<Map<String, dynamic>?> loadDiaryDraft(
    int tripId,
    String? entryId,
  ) async {
    final draftKey = entryId ?? 'new';
    final scope = _diaryScope('draft', tripId, draftKey);
    final row = await customSelect(
      'SELECT payload FROM diary_drafts WHERE trip_id=? AND draft_key=?',
      variables: [Variable<int>(tripId), Variable<String>(draftKey)],
    ).getSingleOrNull();
    if (row == null) return null;
    final fields = _decodeDiary(
      await _openDiary(scope, row.read<Uint8List>('payload')),
    );
    return DiaryDraftSnapshot.fromJson(
      fields,
      tripId: tripId,
      editId: entryId,
    ).toJson();
  }

  @override
  Future<void> saveDiaryDraft(
    int tripId,
    String? entryId,
    Map<String, dynamic> fields,
  ) async {
    final draftKey = entryId ?? 'new';
    final scope = _diaryScope('draft', tripId, draftKey);
    await transaction(() async {
      await _requirePackingTrip(tripId);
      if (entryId != null) await _requireDiary(tripId, entryId);
      await _ensureDiaryKey();
      // Do not overwrite an unreadable draft.
      await loadDiaryDraft(tripId, entryId);
      final checked = DiaryDraftSnapshot.fromJson(
        fields,
        tripId: tripId,
        editId: entryId,
      ).checkedJson();
      final payload = await _sealDiary(scope, _diaryJson(checked));
      await customStatement(
        'INSERT INTO diary_drafts(trip_id,draft_key,payload) VALUES(?,?,?) ON CONFLICT(trip_id,draft_key) DO UPDATE SET payload=excluded.payload',
        [tripId, draftKey, payload],
      );
    });
  }

  @override
  Future<void> finishDiaryDraft(
    int tripId,
    String? entryId,
    Future<void> Function() commit,
  ) async {
    final draftKey = entryId ?? 'new';
    _diaryScope('draft', tripId, draftKey);
    await transaction(() async {
      await commit();
      await customStatement(
        'DELETE FROM diary_drafts WHERE trip_id=? AND draft_key=?',
        [tripId, draftKey],
      );
    });
  }

  Future<void> _createCollaboration() async {
    await customStatement('''
      CREATE TABLE collaboration_drafts (
        account TEXT NOT NULL,
        group_id TEXT NOT NULL,
        operation TEXT NOT NULL,
        payload BLOB NOT NULL CHECK (length(payload) BETWEEN 30 AND ${collaborationRecordLimit + collaborationCipherOverhead}),
        PRIMARY KEY(account,group_id)
      )
    ''');
    await customStatement('''
      CREATE TABLE collaboration_cache (
        account TEXT NOT NULL,
        group_id TEXT NOT NULL,
        payload BLOB NOT NULL CHECK (length(payload) BETWEEN 30 AND ${collaborationRecordLimit + collaborationCipherOverhead}),
        PRIMARY KEY(account,group_id)
      )
    ''');
  }

  String _collabScope(String kind, String account, String group) {
    if (!collaborationUuid(account) || !collaborationUuid(group)) {
      throw ArgumentError('Identidade inválida');
    }
    return 'collab-$kind:$account:$group';
  }

  Future<void> _ensureCollaborationKey() async {
    final row = await customSelect('''
      SELECT (EXISTS(SELECT 1 FROM collaboration_drafts) OR
              EXISTS(SELECT 1 FROM collaboration_cache)) AS existing
    ''').getSingle();
    await collaborationCipher.ensureKey(
      hasRecords: row.read<int>('existing') != 0,
    );
  }

  Future<Uint8List> _sealCollab(
    String scope,
    Map<String, Object?> fields,
  ) async {
    final plain = Uint8List.fromList(utf8.encode(jsonEncode(fields)));
    if (plain.isEmpty || plain.length > collaborationRecordLimit) {
      throw StateError('Espaço compartilhado muito grande');
    }
    final encrypted = await collaborationCipher.seal(scope, plain);
    if (encrypted.length != plain.length + collaborationCipherOverhead) {
      throw StateError('Envelope inválido');
    }
    return encrypted;
  }

  Future<Map<String, dynamic>> _openCollab(
    String scope,
    Uint8List encrypted,
  ) async {
    final plain = await collaborationCipher.open(scope, encrypted);
    if (plain.length + collaborationCipherOverhead != encrypted.length ||
        plain.length > collaborationRecordLimit) {
      throw StateError('Envelope inválido');
    }
    return Map<String, dynamic>.from(jsonDecode(utf8.decode(plain)) as Map);
  }

  Future<void> _migrateCollaborationV13() async {
    await customStatement(
      'ALTER TABLE collaboration_drafts RENAME TO collaboration_drafts_v13',
    );
    await _createCollaboration();
    final rows = await customSelect(
      'SELECT account,group_id FROM collaboration_drafts_v13',
    ).get();
    for (final identity in rows) {
      final account = identity.read<String>('account'),
          group = identity.read<String>('group_id');
      final row = await customSelect(
        'SELECT payload FROM collaboration_drafts_v13 WHERE account=? AND group_id=?',
        variables: [Variable<String>(account), Variable<String>(group)],
      ).getSingle();
      final draft = SharedDraft.fromJson(
        Map<String, dynamic>.from(
          jsonDecode(row.read<String>('payload')) as Map,
        ),
      );
      if (!draft.valid ||
          draft.groupId != group ||
          !collaborationUuid(account)) {
        throw const FormatException('Fila antiga inválida');
      }
      await saveSharedDraft(account, draft);
    }
    await customStatement('DROP TABLE collaboration_drafts_v13');
  }

  @override
  Future<SharedDraft?> loadSharedDraft(String account, String group) async {
    final scope = _collabScope('draft', account, group);
    final row = await customSelect(
      'SELECT payload,operation FROM collaboration_drafts WHERE account=? AND group_id=?',
      variables: [Variable<String>(account), Variable<String>(group)],
    ).getSingleOrNull();
    if (row == null) return null;
    final draft = SharedDraft.fromJson(
      await _openCollab(scope, row.read<Uint8List>('payload')),
    );
    if (!draft.valid ||
        draft.groupId != group ||
        draft.operation != row.read<String>('operation')) {
      throw const FormatException('Fila inválida');
    }
    return draft;
  }

  @override
  Future<List<String>> listSharedDraftGroups(String account) async {
    if (!collaborationUuid(account)) throw ArgumentError('Identidade inválida');
    final rows = await customSelect(
      'SELECT group_id FROM collaboration_drafts WHERE account=?',
      variables: [Variable<String>(account)],
    ).get();
    return [for (final row in rows) row.read<String>('group_id')];
  }

  @override
  Future<void> saveSharedDraft(String account, SharedDraft draft) async {
    if (!collaborationUuid(account) || !draft.valid) {
      throw ArgumentError('Fila inválida');
    }
    await transaction(() async {
      final groups = await listSharedDraftGroups(account);
      if (groups.length >= 50 && !groups.contains(draft.groupId)) {
        throw StateError('Limite de filas');
      }
      await _ensureCollaborationKey();
      // An unreadable pending operation must not be overwritten.
      await loadSharedDraft(account, draft.groupId);
      final payload = await _sealCollab(
        _collabScope('draft', account, draft.groupId),
        draft.toJson(),
      );
      await customStatement(
        'INSERT INTO collaboration_drafts(account,group_id,operation,payload) VALUES(?,?,?,?) ON CONFLICT(account,group_id) DO UPDATE SET operation=excluded.operation,payload=excluded.payload',
        [account, draft.groupId, draft.operation, payload],
      );
    });
  }

  @override
  Future<void> clearSharedDraft(String account, String group) async {
    _collabScope('draft', account, group);
    await customStatement(
      'DELETE FROM collaboration_drafts WHERE account=? AND group_id=?',
      [account, group],
    );
  }

  @override
  Future<bool> replaceSharedDraftIfOperation(
    String account,
    String? expectedOperation,
    SharedDraft draft,
  ) async {
    _collabScope('draft', account, draft.groupId);
    if (expectedOperation != null && !collaborationUuid(expectedOperation)) {
      throw ArgumentError('Operação inválida');
    }
    return transaction(() async {
      final current = await loadSharedDraft(account, draft.groupId);
      if (current?.operation != expectedOperation) return false;
      await saveSharedDraft(account, draft);
      return true;
    });
  }

  @override
  Future<bool> clearSharedDraftIfOperation(
    String account,
    String group,
    String operation,
  ) async {
    _collabScope('draft', account, group);
    if (!collaborationUuid(operation)) throw ArgumentError('Operação inválida');
    return transaction(() async {
      final current = await loadSharedDraft(account, group);
      if (current == null || current.operation != operation) return false;
      final changed = await customUpdate(
        'DELETE FROM collaboration_drafts WHERE account=? AND group_id=? AND operation=?',
        variables: [
          Variable<String>(account),
          Variable<String>(group),
          Variable<String>(operation),
        ],
        updates: const {},
      );
      return changed == 1;
    });
  }

  @override
  Future<SharedCacheEntry?> loadSharedCache(
    String account,
    String group,
  ) async {
    final scope = _collabScope('cache', account, group);
    final row = await customSelect(
      'SELECT payload FROM collaboration_cache WHERE account=? AND group_id=?',
      variables: [Variable<String>(account), Variable<String>(group)],
    ).getSingleOrNull();
    if (row == null) return null;
    final entry = SharedCacheEntry.fromJson(
      await _openCollab(scope, row.read<Uint8List>('payload')),
    );
    if (!entry.valid || entry.workspace.group.id != group) {
      throw const FormatException('Cache inválido');
    }
    return entry;
  }

  @override
  Future<List<String>> listSharedCacheGroups(String account) async {
    if (!collaborationUuid(account)) throw ArgumentError('Identidade inválida');
    final rows = await customSelect(
      'SELECT group_id FROM collaboration_cache WHERE account=?',
      variables: [Variable<String>(account)],
    ).get();
    return [for (final row in rows) row.read<String>('group_id')];
  }

  @override
  Future<List<SharedCacheEntry>> listSharedCache(String account) async {
    if (!collaborationUuid(account)) throw ArgumentError('Identidade inválida');
    final rows = await customSelect(
      'SELECT group_id FROM collaboration_cache WHERE account=?',
      variables: [Variable<String>(account)],
    ).get();
    final entries = <SharedCacheEntry>[];
    for (final row in rows) {
      try {
        final entry = await loadSharedCache(
          account,
          row.read<String>('group_id'),
        );
        if (entry != null) entries.add(entry);
      } catch (_) {
        // One damaged replica does not disable other verified workspaces.
        // It remains inaccessible until a fresh authorized fetch replaces it.
      }
    }
    return entries;
  }

  @override
  Future<void> saveSharedCache(String account, SharedCacheEntry entry) async {
    final group = entry.workspace.group.id;
    final scope = _collabScope('cache', account, group);
    if (!entry.valid) throw ArgumentError('Cache inválido');
    await transaction(() async {
      await _ensureCollaborationKey();
      SharedCacheEntry? current;
      try {
        current = await loadSharedCache(account, group);
      } catch (_) {
        // Cache is a replaceable replica, not an outbox. A caller with a
        // fresh verified server response may recover this individual row.
      }
      // Same-session older replies must never overwrite a newer verified snapshot.
      if (current != null &&
          current.sessionKey == entry.sessionKey &&
          (entry.workspace.revision < current.workspace.revision ||
              entry.verifiedAt.isBefore(current.verifiedAt))) {
        return;
      }
      final count = await customSelect(
        'SELECT count(*) AS n, sum(CASE WHEN group_id=? THEN 1 ELSE 0 END) AS same_group FROM collaboration_cache WHERE account=?',
        variables: [Variable<String>(group), Variable<String>(account)],
      ).getSingle();
      if ((count.readNullable<int>('same_group') ?? 0) == 0 &&
          count.read<int>('n') >= 80) {
        throw StateError('Limite de espaços');
      }
      final payload = await _sealCollab(scope, entry.toJson());
      await customStatement(
        'INSERT INTO collaboration_cache(account,group_id,payload) VALUES(?,?,?) ON CONFLICT(account,group_id) DO UPDATE SET payload=excluded.payload',
        [account, group, payload],
      );
    });
  }

  @override
  Future<void> clearSharedCache(String account, {String? group}) async {
    if (!collaborationUuid(account) ||
        group != null && !collaborationUuid(group)) {
      throw ArgumentError('Identidade inválida');
    }
    if (group == null) {
      await customStatement('DELETE FROM collaboration_cache WHERE account=?', [
        account,
      ]);
    } else {
      await customStatement(
        'DELETE FROM collaboration_cache WHERE account=? AND group_id=?',
        [account, group],
      );
    }
  }

  Future<void> _createCollaborationLinks() => customStatement('''
    CREATE TABLE IF NOT EXISTS collaboration_links (
      account TEXT NOT NULL,
      group_id TEXT NOT NULL,
      trip_id INTEGER NOT NULL,
      local_kind TEXT NOT NULL CHECK(local_kind IN ('activity','task','expense')),
      local_id TEXT NOT NULL,
      shared_id TEXT NOT NULL,
      base_digest TEXT NOT NULL CHECK(length(base_digest)=64),
      PRIMARY KEY(account,group_id,shared_id),
      UNIQUE(trip_id,local_kind,local_id)
    )
  ''');

  @override
  Future<T> collaborationLinkTransaction<T>(Future<T> Function() operation) =>
      transaction(operation);

  SharedLinkBinding _readSharedLink(QueryRow row) {
    final binding = SharedLinkBinding(
      tripId: row.read<int>('trip_id'),
      groupId: row.read<String>('group_id'),
      localKind: SharedKind.values.byName(row.read<String>('local_kind')),
      localId: row.read<String>('local_id'),
      sharedId: row.read<String>('shared_id'),
      baseDigest: row.read<String>('base_digest'),
    );
    if (!binding.valid) throw const FormatException('Vínculo inválido.');
    return binding;
  }

  @override
  Future<List<String>> listSharedLinkGroups(String account) async {
    if (!collaborationUuid(account)) throw ArgumentError('Identidade inválida');
    final rows = await customSelect(
      'SELECT DISTINCT group_id FROM collaboration_links WHERE account=?',
      variables: [Variable<String>(account)],
    ).get();
    return [for (final row in rows) row.read<String>('group_id')];
  }

  @override
  Future<List<SharedLinkBinding>> listSharedLinks(
    String account,
    String group,
  ) async {
    if (!collaborationUuid(account) || !collaborationUuid(group)) {
      throw ArgumentError('Identidade inválida');
    }
    final rows = await customSelect(
      'SELECT * FROM collaboration_links WHERE account=? AND group_id=? ORDER BY shared_id',
      variables: [Variable<String>(account), Variable<String>(group)],
    ).get();
    return rows.map(_readSharedLink).toList();
  }

  @override
  Future<List<SharedLinkBinding>> listTripSharedLinks(int tripId) async {
    if (tripId <= 0) throw ArgumentError('Viagem inválida');
    final rows = await customSelect(
      'SELECT * FROM collaboration_links WHERE trip_id=?',
      variables: [Variable<int>(tripId)],
    ).get();
    return rows.map(_readSharedLink).toList();
  }

  @override
  Future<void> saveSharedLink(String account, SharedLinkBinding binding) async {
    if (!collaborationUuid(account) || !binding.valid) {
      throw ArgumentError('Vínculo inválido');
    }
    await transaction(() async {
      await _requirePackingTrip(binding.tripId);
      final old = await listSharedLinks(account, binding.groupId);
      if (old.any((b) => b.tripId != binding.tripId)) {
        throw StateError('Este grupo já está vinculado a outra viagem.');
      }
      final matches = old.where((b) => b.sharedId == binding.sharedId).toList();
      if (matches.isNotEmpty) {
        final before = matches.single;
        if (before.localKind != binding.localKind ||
            before.localId != binding.localId) {
          throw StateError('Identidade do vínculo mudou; desvincule antes.');
        }
      } else if (old.length >= 200) {
        throw StateError('Limite de vínculos atingido.');
      }
      // Ensure the referenced record belongs to the given personal trip.
      final table = switch (binding.localKind) {
        SharedKind.activity => 'itinerary_activities',
        SharedKind.task => 'packing_items',
        SharedKind.expense => 'finance_entries',
      };
      final row = await customSelect(
        'SELECT id FROM $table WHERE trip_id=? AND id=?',
        variables: [
          Variable<int>(binding.tripId),
          if (binding.localKind == SharedKind.task)
            Variable<String>(binding.localId)
          else
            Variable<int>(int.parse(binding.localId)),
        ],
      ).getSingleOrNull();
      if (row == null) throw StateError('Registro pessoal não encontrado.');
      await customStatement(
        'INSERT INTO collaboration_links(account,group_id,trip_id,local_kind,local_id,shared_id,base_digest) '
        'VALUES(?,?,?,?,?,?,?) ON CONFLICT(account,group_id,shared_id) DO UPDATE SET base_digest=excluded.base_digest',
        [
          account,
          binding.groupId,
          binding.tripId,
          binding.localKind.name,
          binding.localId,
          binding.sharedId,
          binding.baseDigest,
        ],
      );
    });
  }

  @override
  Future<void> deleteSharedLink(
    String account,
    String group,
    String sharedId,
  ) async {
    if (!collaborationUuid(account) ||
        !collaborationUuid(group) ||
        !collaborationUuid(sharedId)) {
      throw ArgumentError('Identidade inválida');
    }
    await customStatement(
      'DELETE FROM collaboration_links WHERE account=? AND group_id=? AND shared_id=?',
      [account, group, sharedId],
    );
  }

  @override
  Future<void> clearSharedLinks(String account, String group) async {
    if (!collaborationUuid(account) || !collaborationUuid(group)) {
      throw ArgumentError('Identidade inválida');
    }
    await customStatement(
      'DELETE FROM collaboration_links WHERE account=? AND group_id=?',
      [account, group],
    );
  }

  Future<void> _createBackupReceipts() => customStatement('''
    CREATE TABLE IF NOT EXISTS backup_receipts (
      digest TEXT PRIMARY KEY CHECK(length(digest)=64),
      imported_at INTEGER NOT NULL
    )
  ''');

  @override
  Future<TravelBackup> prepareBackup(BackupSelection selection) async {
    final ids = selection.tripIds.toSet();
    if (ids.isEmpty ||
        ids.length > backupTripLimit ||
        ids.length != selection.tripIds.length) {
      throw ArgumentError('Seleção inválida');
    }
    return transaction(() async {
      // Preflight before reading attachments into memory.
      var coverTotal = 0;
      var recordTotal = ids.length;
      final trips = <BackupTrip>[];
      for (final id in ids) {
        final row = await customSelect(
          'SELECT * FROM trips WHERE id=?',
          variables: [Variable<int>(id)],
        ).getSingle();
        final digest = row.readNullable<String>('cover_digest');
        if (selection.covers && digest != null) {
          final file = _coverFile(digest);
          if (!await file.exists()) {
            throw const FormatException(
              'Uma capa está indisponível. Recupere-a ou desmarque a inclusão de capas.',
            );
          }
          final size = await file.length();
          if (size < 1 || size > maxCoverBytes) {
            throw const FormatException('Capa acima do limite individual');
          }
          coverTotal += size;
          if (coverTotal > backupCoverLimit) {
            throw const FormatException(
              'Capas somam mais de 10 MiB. Selecione menos viagens ou exclua as capas.',
            );
          }
        }
        for (final table in [
          'itinerary_activities',
          if (selection.passport) 'passport_visits',
          if (selection.finance) 'finance_entries',
          if (selection.packing) ...[
            'packing_items',
            'packing_volumes',
            'packing_allowances',
          ],
        ]) {
          final count = await customSelect(
            'SELECT count(*) AS n FROM $table WHERE trip_id=?',
            variables: [Variable<int>(id)],
          ).getSingle();
          recordTotal += count.read<int>('n');
          if (recordTotal > backupRecordLimit) {
            throw const FormatException(
              'Muitos registros. Selecione menos viagens.',
            );
          }
        }
      }
      for (final id in ids) {
        final row = await customSelect(
          'SELECT * FROM trips WHERE id=?',
          variables: [Variable<int>(id)],
        ).getSingle();
        final trip = Trip(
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
          cover: selection.covers
              ? await _readCover(row.readNullable<String>('cover_digest'))
              : null,
        );
        final stamps = <BackupPassportVisit>[];
        if (selection.passport) {
          final rows = await customSelect(
            'SELECT id,trip_id,day,unique_key,payload FROM passport_visits WHERE trip_id=? ORDER BY day,id',
            variables: [Variable<int>(id)],
          ).get();
          for (final stampRow in rows) {
            final stamp = PassportVisit.fromJson(
              backupMap(jsonDecode(stampRow.read<String>('payload'))),
            );
            if (stamp.tripId != id ||
                stampRow.read<int>('trip_id') != id ||
                stamp.id != stampRow.read<String>('id') ||
                stamp.day != stampRow.read<String>('day') ||
                stamp.uniqueKey != stampRow.read<String>('unique_key') ||
                stamp.validate(DateTime.now()) != null) {
              throw const FormatException('Carimbo armazenado inválido');
            }
            stamps.add(BackupPassportVisit.fromVisit(stamp));
          }
        }
        trips.add(
          BackupTrip(
            trip,
            await listActivities(id),
            selection.finance
                ? [
                    for (final e in await listFinance(id))
                      Map<String, dynamic>.from(e.toJson()),
                  ]
                : [],
            selection.packing ? await listAllowances(id) : [],
            selection.packing ? await listPacking(id) : [],
            passport: stamps,
          ),
        );
      }
      final backup = TravelBackup(trips);
      // Exact encoded size including Base64 and JSON overhead before asking for a password.
      backup.encode();
      return backup;
    });
  }

  @override
  Future<int> restoreBackup(TravelBackup backup) async {
    // Round-trip parse verifies every record, including untrusted import content.
    final checked = TravelBackup.decode(backup.encode());
    final digest = checked.digest;
    final createdCovers = <String>{};
    try {
      return await transaction(() async {
        final previous = await customSelect(
          'SELECT digest FROM backup_receipts WHERE digest=?',
          variables: [Variable<String>(digest)],
        ).getSingleOrNull();
        if (previous != null) return 0;
        for (final entry in checked.trips) {
          final t = entry.trip;
          final coverDigest = await _saveCover(t.cover);
          if (coverDigest != null) createdCovers.add(coverDigest);
          // Insert rather than call saveTrip: do not clear the user's unsaved new-trip draft.
          await customStatement(
            'INSERT INTO trips(title,destination,country,kind,status,start_date,end_date,companions,cover_style,cover_digest) VALUES (?,?,?,?,?,?,?,?,?,?)',
            [
              t.title.trim(),
              t.destination.trim(),
              t.country.trim(),
              t.kind.name,
              t.status.name,
              t.start,
              t.end,
              jsonEncode(t.companions),
              t.coverStyle.name,
              coverDigest,
            ],
          );
          final row = await customSelect('SELECT last_insert_rowid() AS id')
              .getSingle();
          final id = row.read<int>('id');
          for (final a in entry.activities) {
            await saveActivity(
              ItineraryActivity(
                tripId: id,
                day: a.day,
                title: a.title,
                kind: a.kind,
                minute: a.minute,
                duration: a.duration,
                place: a.place,
                notes: a.notes,
                zone: a.zone,
              ),
            );
          }
          for (final raw in entry.finance) {
            final e = FinanceEntry.fromJson(1, id, raw);
            await saveFinance(
              FinanceEntry(
                tripId: id,
                kind: e.kind,
                currency: e.currency,
                title: e.title,
                amount: e.amount,
                category: e.category,
                actual: e.actual,
                date: e.date,
                installments: e.installments,
                paid: e.paid,
                payer: e.payer,
                weights: e.weights,
                recipient: e.recipient,
                saved: e.saved,
                payments: e.payments,
                quote: e.quote,
                importKey: e.importKey,
              ),
            );
          }
          for (final allowance in entry.allowances) {
            await saveAllowance(id, allowance);
          }
          for (final item in entry.packing) {
            await savePacking(id, item, editing: false);
          }
          for (final stamp in entry.passport) {
            // Always allocate a fresh local identity and bind the copied trip.
            // Insert-only: no existing carimbo is modified or overwritten.
            await savePassportVisit(
              stamp.toVisit(id, placeId()),
              editing: false,
            );
          }
        }
        await customStatement(
          'INSERT INTO backup_receipts(digest,imported_at) VALUES(?,?)',
          [digest, DateTime.now().millisecondsSinceEpoch],
        );
        return checked.trips.length;
      });
    } catch (_) {
      for (final cover in createdCovers) {
        await _cleanCover(cover);
      }
      rethrow;
    }
  }

  Future<void> _createPassport() => customStatement('''
    CREATE TABLE IF NOT EXISTS passport_visits (
      id TEXT PRIMARY KEY,
      trip_id INTEGER NOT NULL,
      day TEXT NOT NULL,
      unique_key TEXT NOT NULL UNIQUE,
      payload TEXT NOT NULL
    )
  ''');

  @override
  Future<List<PassportVisit>> listPassportVisits() async {
    final rows = await customSelect(
      'SELECT p.payload FROM passport_visits p JOIN trips t ON t.id=p.trip_id ORDER BY p.day DESC,p.id',
    ).get();
    return [
      for (final row in rows)
        PassportVisit.fromJson(
          Map<String, dynamic>.from(
            jsonDecode(row.read<String>('payload')) as Map,
          ),
        ),
    ];
  }

  @override
  Future<void> savePassportVisit(
    PassportVisit visit, {
    required bool editing,
  }) async {
    final error = visit.validate(DateTime.now());
    if (error != null) throw ArgumentError(error);
    await transaction(() async {
      await _requirePackingTrip(visit.tripId);
      final duplicate = await customSelect(
        'SELECT id FROM passport_visits WHERE unique_key=? AND id<>?',
        variables: [
          Variable<String>(visit.uniqueKey),
          Variable<String>(visit.id),
        ],
      ).getSingleOrNull();
      if (duplicate != null) {
        throw StateError('Esta cidade já tem um carimbo nesta data e viagem.');
      }
      final payload = jsonEncode(visit.toJson());
      if (editing) {
        final changed = await customUpdate(
          'UPDATE passport_visits SET trip_id=?,day=?,unique_key=?,payload=? WHERE id=?',
          variables: [
            Variable<int>(visit.tripId),
            Variable<String>(visit.day),
            Variable<String>(visit.uniqueKey),
            Variable<String>(payload),
            Variable<String>(visit.id),
          ],
          updates: const {},
        );
        if (changed != 1) throw StateError('Carimbo não encontrado');
      } else {
        await customStatement(
          'INSERT INTO passport_visits(id,trip_id,day,unique_key,payload) VALUES(?,?,?,?,?)',
          [visit.id, visit.tripId, visit.day, visit.uniqueKey, payload],
        );
      }
    });
  }

  @override
  Future<void> deletePassportVisit(String id) async {
    await customStatement('DELETE FROM passport_visits WHERE id=?', [id]);
  }

  @override
  Future<Map<String,int>> storagePayloads() async {
    final sums = await customSelect('''
      SELECT
        (SELECT coalesce(sum(length(photo)+length(thumbnail)),0) FROM diary_photos) AS photos,
        (SELECT coalesce(sum(length(payload)),0) FROM diary_entries) AS diary,
        (SELECT coalesce(sum(length(envelope)),0) FROM vault_attachments) AS attachments,
        (SELECT coalesce(sum(length(envelope)),0) FROM vault_records) AS vault,
        (SELECT coalesce(sum(length(CAST(payload AS BLOB))),0) FROM place_search_cache) AS search
    ''').getSingle();
    final pageSize = await customSelect('PRAGMA page_size').getSingle();
    final freePages = await customSelect('PRAGMA freelist_count').getSingle();
    return {
      'Páginas livres do SQLite (reutilizáveis)': pageSize.read<int>('page_size') * freePages.read<int>('freelist_count'),
      'Fotos e miniaturas do diário': sums.read<int>('photos'),
      'Relatos do diário': sums.read<int>('diary'),
      'Anexos do cofre': sums.read<int>('attachments'),
      'Registros do cofre': sums.read<int>('vault'),
      'Cache de busca de lugares': sums.read<int>('search'),
    };
  }
}
