import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:drift/drift.dart' show Variable;
import 'package:crypto/crypto.dart';
import 'package:miau_viagens/diary_cipher.dart';
import 'package:miau_viagens/diary_drafts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miau_viagens/diary.dart';
import 'package:miau_viagens/preferences.dart';
import 'package:miau_viagens/trips.dart';

const trip = Trip(
  title: 'Viagem',
  destination: 'Lisboa',
  country: 'Portugal',
  kind: TripKind.international,
  status: TripStatus.planning,
);

DiaryEntry entry(
  int tripId, {
  String title = 'Café',
  String day = '2027-01-01',
  int? rating = 5,
  bool favorite = true,
}) => DiaryEntry(
  id: diaryId(),
  tripId: tripId,
  day: day,
  title: title,
  kind: MemoryKind.food,
  rating: rating,
  favorite: favorite,
  story: 'Uma memória.',
);

// Marker/size fixtures only. Actual decoding and EXIF removal occur in the Android picker.
DiaryPhotoInput photo([int size = 40]) {
  final data = Uint8List(size);
  data[0] = 255;
  data[1] = 216;
  data[size - 2] = 255;
  data[size - 1] = 217;
  return DiaryPhotoInput(
    diaryId(),
    data,
    Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10]),
  );
}

// A scoped test-double for the platform cipher. Production AES-GCM is
// independently exercised by DiaryEnvelopeTest, never by this fake.
class TestDiaryCipher implements DiaryCipher {
  bool keyPresent = false;
  bool failSeal = false;
  int _counter = 0;

  @override
  Future<void> ensureKey({required bool hasRecords}) async {
    if (hasRecords && !keyPresent) throw StateError('Missing test key');
    keyPresent = true;
  }

  List<int> _tag(String scope, List<int> payload) => Hmac(sha256, const [
    23,
    42,
    69,
  ]).convert([...utf8.encode(scope), ...payload]).bytes.take(16).toList();

  @override
  Future<Uint8List> seal(String scope, Uint8List bytes) async {
    if (!keyPresent || failSeal) throw StateError('Test encryption failure');
    final envelope = Uint8List(bytes.length + diaryCipherOverhead);
    envelope[0] = 1;
    ByteData.sublistView(envelope).setUint32(1, ++_counter);
    for (var i = 0; i < bytes.length; i++) {
      envelope[13 + i] = bytes[i] ^ 173;
    }
    envelope.setRange(
      envelope.length - 16,
      envelope.length,
      _tag(scope, envelope.sublist(0, envelope.length - 16)),
    );
    return envelope;
  }

  @override
  Future<Uint8List> open(String scope, Uint8List bytes) async {
    if (!keyPresent || bytes.length <= diaryCipherOverhead || bytes[0] != 1) {
      throw StateError('Test cipher unavailable');
    }
    final tag = _tag(scope, bytes.sublist(0, bytes.length - 16));
    for (var i = 0; i < tag.length; i++) {
      if (tag[i] != bytes[bytes.length - 16 + i]) {
        throw StateError('Test tamper');
      }
    }
    return Uint8List.fromList(
      bytes.sublist(13, bytes.length - 16).map((b) => b ^ 173).toList(),
    );
  }
}

void main() {
  test('model, dates, rating, search and retrospective use actual records', () {
    final a = entry(1);
    final b = entry(
      1,
      title: 'Passeio',
      day: '2027-01-02',
      rating: null,
      favorite: false,
    );
    final c = entry(1, title: 'Museu', rating: 3);
    expect(a.validate(), isNull);
    expect(entry(1, day: '2027-02-30').validate(), isNotNull);
    expect(entry(1, rating: 6).validate(), isNotNull);
    expect(entry(1, title: ' ').validate(), isNotNull);
    expect(filterDiary([a, b, c], 'cafe').single.id, a.id);
    expect(filterDiary([a, b, c], '', favorites: true).length, 2);
    expect(filterDiary([a, b, c], '').first.id, b.id);
    final summary = DiarySummary([a, b, c], 2, 1000);
    expect(summary.memories, 3);
    expect(summary.recordedDays, 2);
    expect(summary.favorites, 2);
    expect(summary.rated, 2);
    expect(summary.average, 4);
    expect(DiarySummary([], 0, 0).average, isNull);
    expect(a.shareText(), contains('Avaliação: 5/5'));
    expect(a.shareText(), isNot(contains(a.id)));
    expect(photo().valid, isTrue);
    expect(photo(diaryPhotoLimit + 1).valid, isFalse);
  });

  test('CRUD isolated by trip, thumbnail and image, photo limit and cascading deletion', () async {
    final db = LocalDatabase(
      NativeDatabase.memory(),
      diaryCipher: TestDiaryCipher(),
    );
    addTearDown(db.close);
    final first = (await db.saveTrip(trip)).id!;
    final second = (await db.saveTrip(trip)).id!;
    final a = entry(first);
    await db.saveDiary(a, editing: false);
    await db.saveDiary(a.withFavorite(false), editing: true);
    expect((await db.listDiary(first)).single.favorite, isFalse);
    expect(await db.listDiary(second), isEmpty);
    final p = photo();
    await db.addDiaryPhoto(first, a.id, p);
    expect(
      (await db.listDiaryPhotos(first, a.id)).single.thumbnail,
      p.thumbnail,
    );
    expect(await db.readDiaryPhoto(first, a.id, p.id), p.bytes);
    await expectLater(db.readDiaryPhoto(second, a.id, p.id), throwsStateError);
    await expectLater(
      db.addDiaryPhoto(second, a.id, photo()),
      throwsStateError,
    );
    for (var i = 1; i < diaryPhotosPerEntry; i++) {
      await db.addDiaryPhoto(first, a.id, photo());
    }
    await expectLater(db.addDiaryPhoto(first, a.id, photo()), throwsStateError);
    expect((await db.diarySummary(first)).photos, diaryPhotosPerEntry);
    await db.deleteDiaryPhoto(first, a.id, p.id);
    expect((await db.diarySummary(first)).photos, diaryPhotosPerEntry - 1);
    await db.deleteDiary(first, a.id);
    expect(await db.listDiary(first), isEmpty);
    expect((await db.diarySummary(first)).bytes, 0);
    await db.saveDiary(a, editing: false);
    await db.addDiaryPhoto(first, a.id, photo());
    await db.deleteTrip(first);
    expect(await db.listDiary(first), isEmpty);
    expect((await db.diarySummary(first)).photos, 0);
    expect((await db.listTrips()).single.id, second);
  });

  test(
    'aggregate cap includes thumbnails and rejects before writing',
    () async {
      final db = LocalDatabase(
        NativeDatabase.memory(),
        diaryCipher: TestDiaryCipher(),
      );
      addTearDown(db.close);
      final id = (await db.saveTrip(trip)).id!;
      final unit = diaryPhotoLimit + diaryThumbnailLimit;
      final fullRows = diaryTripLimit ~/ unit;
      // Use length-only fixture rows for quota accounting; no decoding and no
      // allocation of nearly 100 MiB in Dart or native channel tests.
      DiaryEntry? a;
      for (var i = 0; i < fullRows; i++) {
        if (i % (diaryPhotosPerEntry - 1) == 0) {
          a = entry(id, title: 'Memória $i');
          await db.saveDiary(a, editing: false);
        }
        await db.customStatement(
          'INSERT INTO diary_photos(trip_id,entry_id,id,photo,thumbnail) VALUES(?,?,?,zeroblob(?),zeroblob(?))',
          [
            id,
            a!.id,
            diaryId(),
            diaryPhotoLimit + diaryCipherOverhead,
            diaryThumbnailLimit + diaryCipherOverhead,
          ],
        );
      }
      final remainder = diaryTripLimit - fullRows * unit;
      if (remainder >= 12) {
        final last = entry(id, title: 'Espaço restante');
        await db.saveDiary(last, editing: false);
        var remaining = remainder;
        while (remaining >= 12) {
          final imageSize = (remaining - 8).clamp(4, diaryPhotoLimit).toInt();
          final thumbSize = (remaining - imageSize)
              .clamp(8, diaryThumbnailLimit)
              .toInt();
          await db.customStatement(
            'INSERT INTO diary_photos(trip_id,entry_id,id,photo,thumbnail) VALUES(?,?,?,zeroblob(?),zeroblob(?))',
            [
              id,
              last.id,
              diaryId(),
              imageSize + diaryCipherOverhead,
              thumbSize + diaryCipherOverhead,
            ],
          );
          remaining -= imageSize + thumbSize;
        }
      }
      final target = entry(id, title: 'Sem espaço');
      await db.saveDiary(target, editing: false);
      final summary = await db.diarySummary(id);
      expect(summary.bytes, greaterThan(diaryTripLimit - 12));
      await expectLater(
        db.addDiaryPhoto(id, target.id, photo()),
        throwsStateError,
      );
      expect((await db.diarySummary(id)).photos, summary.photos);
    },
  );

  test(
    'v10 migration preserves trip and travel settings, then persists diary',
    () async {
      final dir = await Directory.systemTemp.createTemp('diary-v10');
      final file = File('${dir.path}/db.sqlite');
      final cipher = TestDiaryCipher();
      var db = LocalDatabase(
        NativeDatabase(file),
        coverDirectory: Directory('${dir.path}/covers'),
        diaryCipher: cipher,
      );
      try {
        final id = (await db.saveTrip(trip)).id!;
        await db.saveTravelData(id, 'zone', {'zone': 'Europe/Lisbon'});
        await db.customStatement('DROP TABLE collaboration_cache');
        await db.customStatement('DROP TABLE collaboration_drafts');
        await db.customStatement('DROP TABLE diary_drafts');
        await db.customStatement('DROP TABLE diary_photos');
        await db.customStatement('DROP TABLE diary_entries');
        await db.customStatement('PRAGMA user_version=10');
        await db.close();
        db = LocalDatabase(
          NativeDatabase(file),
          coverDirectory: Directory('${dir.path}/covers'),
          diaryCipher: cipher,
        );
        expect((await db.listTrips()).single.id, id);
        expect((await db.loadTravelData(id, 'zone'))?['zone'], 'Europe/Lisbon');
        final a = entry(id);
        await db.saveDiary(a, editing: false);
        final p = photo();
        await db.addDiaryPhoto(id, a.id, p);
        await db.close();
        db = LocalDatabase(
          NativeDatabase(file),
          coverDirectory: Directory('${dir.path}/covers'),
          diaryCipher: cipher,
        );
        expect((await db.listDiary(id)).single.title, a.title);
        expect(await db.readDiaryPhoto(id, a.id, p.id), p.bytes);
      } finally {
        await db.close();
        await dir.delete(recursive: true);
      }
    },
  );

  test('records, thumbnails, photos and drafts are individually protected; tamper fails closed', () async {
    final cipher = TestDiaryCipher();
    final db = LocalDatabase(NativeDatabase.memory(), diaryCipher: cipher);
    addTearDown(db.close);
    final id = (await db.saveTrip(trip)).id!;
    final a = entry(id, title: 'Segredo de viagem');
    await db.saveDiary(a, editing: false);
    final p = photo();
    await db.addDiaryPhoto(id, a.id, p);
    final fields = DiaryDraftSnapshot(
      tripId: id,
      id: diaryId(),
      editId: null,
      fields: const DiaryDraftFields(
        title: 'Rascunho secreto',
        date: '01/0',
        place: '',
        story: '',
        kind: MemoryKind.moment,
        rating: null,
        favorite: false,
      ),
    ).toJson();
    await db.saveDiaryDraft(id, null, fields);
    final raw =
        (await db.customSelect('SELECT payload FROM diary_entries').getSingle())
            .read<Uint8List>('payload');
    expect(raw, isNot(containsAllInOrder(utf8.encode(a.title))));
    final pic = await db
        .customSelect('SELECT photo,thumbnail FROM diary_photos')
        .getSingle();
    expect(pic.read<Uint8List>('photo'), isNot(p.bytes));
    expect(pic.read<Uint8List>('thumbnail'), isNot(p.thumbnail));
    final draft =
        (await db.customSelect('SELECT payload FROM diary_drafts').getSingle())
            .read<Uint8List>('payload');
    expect(draft, isNot(containsAllInOrder(utf8.encode('Rascunho secreto'))));
    expect(await db.loadDiaryDraft(id, null), fields);
    await expectLater(
      db.finishDiaryDraft(id, null, () async {
        throw StateError('disk');
      }),
      throwsStateError,
    );
    expect(await db.loadDiaryDraft(id, null), fields);
    final newEntry = entry(id, title: 'Nova');
    await db.finishDiaryDraft(
      id,
      null,
      () => db.saveDiary(newEntry, editing: false),
    );
    expect(await db.loadDiaryDraft(id, null), isNull);
    cipher.keyPresent = false;
    await expectLater(
      db.saveDiary(a.withFavorite(false), editing: true),
      throwsStateError,
    );
    expect(
      (await db
              .customSelect(
                'SELECT payload FROM diary_entries WHERE id=?',
                variables: [Variable(a.id)],
              )
              .getSingle())
          .read<Uint8List>('payload'),
      raw,
    );
    cipher.keyPresent = true;
    // Move a valid encrypted row into another identity; authenticated scope rejects.
    await db.customStatement('UPDATE diary_entries SET payload=? WHERE id=?', [
      raw,
      newEntry.id,
    ]);
    await expectLater(db.listDiary(id), throwsStateError);
  });

  test(
    'legacy v11 plaintext migrates atomically, failure retains original data',
    () async {
      final dir = await Directory.systemTemp.createTemp('diary-v11');
      final file = File('${dir.path}/db.sqlite');
      final cipher = TestDiaryCipher();
      var db = LocalDatabase(NativeDatabase(file), diaryCipher: cipher);
      try {
        final id = (await db.saveTrip(trip)).id!;
        final a = entry(id, title: 'Memória antiga privada');
        final p = photo();
        for (final table in [
          'collaboration_cache',
          'collaboration_drafts',
          'diary_drafts',
          'diary_photos',
          'diary_entries',
        ]) {
          await db.customStatement('DROP TABLE $table');
        }
        await db.customStatement(
          'CREATE TABLE diary_entries(trip_id INTEGER NOT NULL,id TEXT NOT NULL,day TEXT NOT NULL,payload TEXT NOT NULL,PRIMARY KEY(trip_id,id))',
        );
        await db.customStatement(
          'CREATE TABLE diary_photos(trip_id INTEGER NOT NULL,entry_id TEXT NOT NULL,id TEXT NOT NULL,photo BLOB NOT NULL,thumbnail BLOB NOT NULL,PRIMARY KEY(trip_id,entry_id,id))',
        );
        await db.customStatement('INSERT INTO diary_entries VALUES(?,?,?,?)', [
          id,
          a.id,
          a.day,
          jsonEncode(a.toJson()),
        ]);
        await db.customStatement('INSERT INTO diary_photos VALUES(?,?,?,?,?)', [
          id,
          a.id,
          p.id,
          p.bytes,
          p.thumbnail,
        ]);
        await db.customStatement('PRAGMA user_version=11');
        await db.close();
        cipher.failSeal = true;
        db = LocalDatabase(NativeDatabase(file), diaryCipher: cipher);
        await expectLater(db.listTrips(), throwsA(anything));
        await db.close();
        cipher.failSeal = false;
        db = LocalDatabase(NativeDatabase(file), diaryCipher: cipher);
        expect((await db.listDiary(id)).single.title, a.title);
        expect(await db.readDiaryPhoto(id, a.id, p.id), p.bytes);
        expect(
          (await db.listDiaryPhotos(id, a.id)).single.thumbnail,
          p.thumbnail,
        );
        final raw =
            (await db
                    .customSelect('SELECT payload FROM diary_entries')
                    .getSingle())
                .read<Uint8List>('payload');
        expect(raw, isNot(containsAllInOrder(utf8.encode(a.title))));
        expect(
          await db
              .customSelect(
                "SELECT name FROM sqlite_master WHERE name LIKE 'diary_%_v11'",
              )
              .get(),
          isEmpty,
        );
      } finally {
        await db.close();
        await dir.delete(recursive: true);
      }
    },
  );

  test('encrypted draft survives a real SQLite close and reopen', () async {
    final dir = await Directory.systemTemp.createTemp('diary-durable-draft');
    final file = File('${dir.path}/db.sqlite');
    final cipher = TestDiaryCipher();
    var db = LocalDatabase(NativeDatabase(file), diaryCipher: cipher);
    try {
      final id = (await db.saveTrip(trip)).id!;
      final a = DiaryDraftSnapshot(
        tripId: id,
        id: diaryId(),
        editId: null,
        fields: const DiaryDraftFields(
          title: 'Rascunho',
          date: '01/0',
          place: '',
          story: 'Café',
          kind: MemoryKind.food,
          rating: null,
          favorite: false,
        ),
      );
      await db.saveDiaryDraft(id, null, a.toJson());
      await db.close();
      db = LocalDatabase(NativeDatabase(file), diaryCipher: cipher);
      expect(await db.loadDiaryDraft(id, null), a.toJson());
      await db.deleteTrip(id);
      expect(await db.loadDiaryDraft(id, null), isNull);
    } finally {
      await db.close();
      await dir.delete(recursive: true);
    }
  });
}
