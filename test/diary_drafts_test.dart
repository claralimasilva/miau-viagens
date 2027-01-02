import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:miau_viagens/diary.dart';
import 'package:miau_viagens/diary_drafts.dart';

/// In-memory test double. Production uses encrypted local transactions.
class MemoryDiaryDrafts implements DiaryDraftStore {
  final drafts = <(int, String?), Map<String, dynamic>>{};
  final writes = <Map<String, dynamic>>[];
  Completer<void>? blockNext;
  bool failWrite = false;
  bool failLoad = false;

  @override
  Future<Map<String, dynamic>?> loadDiaryDraft(
    int tripId,
    String? entryId,
  ) async {
    if (failLoad) throw StateError('Synthetic read failure');
    return drafts[(tripId, entryId)];
  }

  @override
  Future<void> saveDiaryDraft(
    int tripId,
    String? entryId,
    Map<String, dynamic> fields,
  ) async {
    writes.add(fields);
    final gate = blockNext;
    blockNext = null;
    if (gate != null) await gate.future;
    if (failWrite) throw StateError('Synthetic write failure');
    drafts[(tripId, entryId)] = fields;
  }

  @override
  Future<void> finishDiaryDraft(
    int tripId,
    String? entryId,
    Future<void> Function() commit,
  ) async {
    await commit();
    drafts.remove((tripId, entryId));
  }
}

DiaryDraftFields fields({
  String title = '   ',
  String date = '31/02/2027',
  String place = 'Ópera 🗺️',
  String story = '   relato incompleto\n',
  MemoryKind kind = MemoryKind.reflection,
  int? rating = 3,
  bool favorite = true,
}) => DiaryDraftFields(
  title: title,
  date: date,
  place: place,
  story: story,
  kind: kind,
  rating: rating,
  favorite: favorite,
);

DiaryDraftSnapshot snapshot(
  String id, {
  String title = '   ',
  int tripId = 1,
}) => DiaryDraftSnapshot(
  tripId: tripId,
  id: id,
  editId: null,
  fields: fields(title: title),
);

void main() {
  test('raw invalid input preserves exact text and stable new/edit scope', () {
    final id = diaryId();
    final original = snapshot(id);
    final json = original.checkedJson();
    final decoded = DiaryDraftSnapshot.fromJson(json, tripId: 1, editId: null);
    expect(decoded.id, id);
    expect(decoded.fields.toJson(), original.fields.toJson());
    expect(decoded.fields.date, '31/02/2027');
    expect(decoded.fields.title, '   ');
    expect(decoded.fields.story, '   relato incompleto\n');
    expect(
      () => DiaryDraftSnapshot.fromJson(json, tripId: 2, editId: null),
      throwsFormatException,
    );
    expect(
      () => DiaryDraftSnapshot.fromJson(json, tripId: 1, editId: id),
      throwsFormatException,
    );
    expect(
      () => DiaryDraftSnapshot.fromJson(
        {...json, 'version': 99},
        tripId: 1,
        editId: null,
      ),
      throwsFormatException,
    );
    expect(
      () => DiaryDraftSnapshot.fromJson(
        {
          ...json,
          'fields': {...original.fields.toJson(), 'rating': 8},
        },
        tripId: 1,
        editId: null,
      ),
      throwsFormatException,
    );
    expect(
      () => DiaryDraftSnapshot.fromJson(
        {...json, 'id': 'invalid'},
        tripId: 1,
        editId: null,
      ),
      throwsFormatException,
    );
    final tooLarge = DiaryDraftSnapshot(
      tripId: 1,
      id: id,
      editId: null,
      fields: fields(story: 'x' * (diaryDraftLimit + 1)),
    );
    expect(() => tooLarge.checkedJson(), throwsFormatException);
  });

  test(
    'saved favorite changes rebase, true conflicting fields require review',
    () {
      final id = diaryId();
      final base = DiaryEntry(
        tripId: 1,
        id: id,
        day: '2027-02-01',
        title: 'Original',
        story: 'Antes',
        favorite: false,
      );
      final draft = DiaryDraftSnapshot(
        tripId: 1,
        id: id,
        editId: id,
        baseline: DiaryDraftFields.fromEntry(base),
        fields: fields(
          title: 'Meu rascunho',
          date: '01/02/2027',
          story: 'Antes',
          place: '',
          kind: MemoryKind.moment,
          rating: null,
          favorite: false,
        ),
      );
      final restored = DiaryDraftSnapshot.fromJson(
        draft.checkedJson(),
        tripId: 1,
        editId: id,
      );
      final current = base.withFavorite(true);
      final recovery = restored.recover(current);
      expect(recovery.conflicts, isEmpty);
      expect(recovery.fields.title, 'Meu rascunho');
      expect(recovery.fields.favorite, isTrue);
      final conflict = restored.recover(
        DiaryEntry(
          tripId: 1,
          id: id,
          day: '2027-02-01',
          title: 'Outro título salvo',
          story: 'Novo relato salvo',
          favorite: true,
        ),
      );
      expect(conflict.conflicts, ['Título']);
      expect(conflict.fields.title, 'Meu rascunho');
      expect(conflict.fields.story, 'Novo relato salvo');
      expect(conflict.fields.favorite, isTrue);
      expect(
        () => restored.recover(
          DiaryEntry(tripId: 2, id: id, day: '2027-02-01', title: 'Outra'),
        ),
        throwsFormatException,
      );
    },
  );

  test('coalesced queued writes flush newest before atomic commit; late write cannot resurrect', () async {
    final store = MemoryDiaryDrafts();
    final id = diaryId();
    final writer = DiaryDraftWriter(store, 1, null, () {});
    final gate = Completer<void>();
    store.blockNext = gate;
    writer.enqueue(snapshot(id, title: 'Primeiro'));
    await Future<void>.delayed(Duration.zero);
    expect(store.writes.length, 1);
    writer.enqueue(snapshot(id, title: 'Intermediário'));
    writer.enqueue(snapshot(id, title: 'Último'));
    var committed = false;
    final finish = writer.finish(() async {
      expect((store.drafts[(1, null)]!['fields'] as Map)['title'], 'Último');
      committed = true;
    });
    await Future<void>.delayed(Duration.zero);
    expect(committed, isFalse);
    gate.complete();
    await finish;
    expect(store.writes.length, 2);
    expect(committed, isTrue);
    expect(store.drafts, isEmpty);
    expect(() => writer.enqueue(snapshot(id)), throwsStateError);
  });

  test('failed write and failed commit preserve draft; explicit discard only clears scoped record', () async {
    final store = MemoryDiaryDrafts();
    final id = diaryId();
    final writer = DiaryDraftWriter(store, 1, null, () {});
    await writer.flush(snapshot(id, title: 'Original'));
    final other = snapshot(diaryId(), tripId: 2).checkedJson();
    await store.saveDiaryDraft(2, null, other);
    store.failWrite = true;
    await expectLater(
      writer.flush(snapshot(id, title: 'Alterado')),
      throwsStateError,
    );
    expect((store.drafts[(1, null)]!['fields'] as Map)['title'], 'Original');
    expect(writer.failed, isTrue);
    store.failWrite = false;
    await writer.flush(snapshot(id, title: 'Alterado'));
    await expectLater(
      writer.finish(() async {
        throw StateError('Synthetic DB failure');
      }),
      throwsStateError,
    );
    expect((store.drafts[(1, null)]!['fields'] as Map)['title'], 'Alterado');
    await writer.finish(() async {});
    expect(store.drafts.keys, [(2, null)]);
    expect(store.drafts[(2, null)], other);
  });
}
