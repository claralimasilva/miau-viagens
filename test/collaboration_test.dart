import 'dart:io';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:drift/drift.dart' show Variable;
import 'package:flutter_test/flutter_test.dart';
import 'package:miau_viagens/collaboration.dart';
import 'package:miau_viagens/collaboration_storage.dart';
import 'package:miau_viagens/collaboration_cache.dart';

import 'diary_test.dart' show TestDiaryCipher;

import 'package:miau_viagens/preferences.dart';
import 'package:miau_viagens/trips.dart';

class TestCollaborationCipher extends TestDiaryCipher
    implements CollaborationCipher {}

SharedItem item(String title, {String? id, bool done = false}) => SharedItem(
  id: id ?? collaborationId(),
  kind: SharedKind.task,
  title: title,
  done: done,
);

void main() {
  test('three-way merge preserves independent additions and edits', () {
    final a = item('Mala');
    final b = item('Hotel');
    final edited = item('Mala pronta', id: a.id);
    final added = item('Museu');
    final result = mergeShared([a, b], [edited, b], [a, b, added]);
    expect(result.conflicts, isEmpty);
    expect(
      result.items.map((i) => i.title),
      containsAll(['Mala pronta', 'Hotel', 'Museu']),
    );
  });

  test('delete vs edit and divergent edits are explicit conflicts', () {
    final a = item('Mala');
    final b = item('Hotel');
    final changed = item('Hotel novo', id: b.id);
    final remote = item('Hotel antigo', id: b.id);
    final edited = item('Mala revisada', id: a.id);
    final result = mergeShared([a, b], [changed], [edited, remote]);
    expect(result.conflicts.length, 2);
    expect(result.conflicts.singleWhere((c) => c.id == a.id).local, isNull);
    expect(
      result.conflicts.singleWhere((c) => c.id == b.id).remote?.title,
      'Hotel antigo',
    );
    expect(result.items, isEmpty);
  });

  test('same change on both sides does not conflict; invalid and duplicate rejected', () {
    final a = item('Mala');
    final edited = item('Mala', id: a.id, done: true);
    expect(mergeShared([a], [edited], [edited]).conflicts, isEmpty);
    expect(mergeShared([a], [], [a]).items, isEmpty);
    expect(validSharedItems([a, a]), isFalse);
    expect(validSharedItems([item('')]), isFalse);
    expect(collaborationUuid(collaborationId()), isTrue);
  });

  test(
    'outbox survives restart and is isolated by account and group',
    () async {
      final directory = await Directory.systemTemp.createTemp('collaboration');
      final file = File('${directory.path}/db.sqlite');
      final account = collaborationId(),
          other = collaborationId(),
          group = collaborationId();
      final a = item('Mala');
      final draft = SharedDraft(
        group,
        collaborationId(),
        2,
        [a],
        [item('Mala pronta', id: a.id)],
      );
      final cipher = TestCollaborationCipher();
      var db = LocalDatabase(NativeDatabase(file), collaborationCipher: cipher);
      try {
        await db.saveSharedDraft(account, draft);
        expect(await db.loadSharedDraft(other, group), isNull);
        expect(await db.listSharedDraftGroups(other), isEmpty);
        await db.close();
        db = LocalDatabase(NativeDatabase(file), collaborationCipher: cipher);
        final loaded = await db.loadSharedDraft(account, group);
        expect(loaded?.operation, draft.operation);
        expect(loaded?.pushArgs(), draft.pushArgs());
        expect(await db.listSharedDraftGroups(account), [group]);
        await db.clearSharedDraft(account, group);
        expect(await db.loadSharedDraft(account, group), isNull);
      } finally {
        await db.close();
        await directory.delete(recursive: true);
      }
    },
  );

  test(
    'v12 migration keeps personal trip and enables separate queue',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'collaboration-v12',
      );
      final file = File('${directory.path}/db.sqlite');
      final cipher = TestCollaborationCipher();
      var db = LocalDatabase(NativeDatabase(file), collaborationCipher: cipher);
      try {
        final trip = await db.saveTrip(
          const Trip(
            title: 'Privada',
            destination: 'Lisboa',
            country: 'Portugal',
            kind: TripKind.international,
            status: TripStatus.planning,
          ),
        );
        await db.customStatement('DROP TABLE collaboration_links');
        await db.customStatement('DROP TABLE collaboration_cache');
        await db.customStatement('DROP TABLE collaboration_drafts');
        await db.customStatement('PRAGMA user_version=12');
        await db.close();
        db = LocalDatabase(NativeDatabase(file), collaborationCipher: cipher);
        expect((await db.listTrips()).single.id, trip.id);
        final account = collaborationId(), group = collaborationId();
        await db.saveSharedDraft(
          account,
          SharedDraft(group, collaborationId(), 0, [], [item('Passeio')]),
        );
        await db.deleteTrip(trip.id!);
        expect(
          (await db.loadSharedDraft(account, group))?.items.single.title,
          'Passeio',
        );
      } finally {
        await db.close();
        await directory.delete(recursive: true);
      }
    },
  );

  test('encrypted outbox CAS never clears a newer edit; cache is identity scoped and monotonic', () async {
    final cipher = TestCollaborationCipher();
    final db = LocalDatabase(
      NativeDatabase.memory(),
      collaborationCipher: cipher,
    );
    addTearDown(db.close);
    final account = collaborationId(),
        other = collaborationId(),
        group = collaborationId();
    final now = DateTime.utc(2027, 1, 2);
    final session = List.filled(43, 'a').join();
    final entry = item('Roteiro privado do grupo');
    final draft = SharedDraft(group, collaborationId(), 1, [], [entry]);
    final newer = SharedDraft(group, collaborationId(), 1, [], [
      entry,
      item('Museu'),
    ]);
    await db.saveSharedDraft(account, draft);
    await db.saveSharedDraft(account, newer);
    expect(
      await db.clearSharedDraftIfOperation(account, group, draft.operation),
      isFalse,
    );
    expect(
      (await db.loadSharedDraft(account, group))?.operation,
      newer.operation,
    );
    expect(
      await db.clearSharedDraftIfOperation(other, group, newer.operation),
      isFalse,
    );
    expect(
      await db.clearSharedDraftIfOperation(account, group, newer.operation),
      isTrue,
    );
    final latest = SharedCacheEntry(
      SharedWorkspace(SharedGroup(group, 'Viagem', 'editor'), 2, [entry], []),
      now,
      session,
    );
    await db.saveSharedCache(account, latest);
    await db.saveSharedCache(
      account,
      SharedCacheEntry(
        SharedWorkspace(latest.workspace.group, 1, [], []),
        now.subtract(const Duration(seconds: 1)),
        session,
      ),
    );
    expect(
      (await db.loadSharedCache(account, group))?.workspace.items.single.title,
      entry.title,
    );
    expect(await db.loadSharedCache(other, group), isNull);
    expect((await db.listSharedCache(account)).length, 1);
    final raw = await db
        .customSelect(
          'SELECT typeof(payload) AS kind, instr(payload,?) AS match FROM collaboration_cache',
          variables: [Variable<String>(entry.title)],
        )
        .getSingle();
    expect(raw.read<String>('kind'), 'blob');
    expect(raw.read<int>('match'), 0);
    await db.clearSharedCache(account, group: group);
    expect(await db.listSharedCache(account), isEmpty);
  });

  test('legacy v13 plaintext queue is transactionally sealed without losing operation', () async {
    final dir = await Directory.systemTemp.createTemp('collaboration-v13');
    final file = File('${dir.path}/db.sqlite');
    final cipher = TestCollaborationCipher();
    var db = LocalDatabase(NativeDatabase(file), collaborationCipher: cipher);
    try {
      final account = collaborationId(), group = collaborationId();
      final draft = SharedDraft(group, collaborationId(), 0, [], [
        item('Privado'),
      ]);
      await db.customStatement('DROP TABLE collaboration_links');
      await db.customStatement('DROP TABLE collaboration_cache');
      await db.customStatement('DROP TABLE collaboration_drafts');
      await db.customStatement(
        'CREATE TABLE collaboration_drafts(account TEXT NOT NULL,group_id TEXT NOT NULL,payload TEXT NOT NULL,PRIMARY KEY(account,group_id))',
      );
      await db.customStatement(
        'INSERT INTO collaboration_drafts VALUES(?,?,?)',
        [account, group, jsonEncode(draft.toJson())],
      );
      await db.customStatement('PRAGMA user_version=13');
      await db.close();
      cipher.failSeal = true;
      db = LocalDatabase(NativeDatabase(file), collaborationCipher: cipher);
      await expectLater(db.listTrips(), throwsA(anything));
      await db.close();
      cipher.failSeal = false;
      db = LocalDatabase(NativeDatabase(file), collaborationCipher: cipher);
      expect(
        (await db.loadSharedDraft(account, group))?.pushArgs(),
        draft.pushArgs(),
      );
      final raw = await db
          .customSelect(
            'SELECT typeof(payload) AS kind FROM collaboration_drafts',
          )
          .getSingle();
      expect(raw.read<String>('kind'), 'blob');
    } finally {
      await db.close();
      await dir.delete(recursive: true);
    }
  });
}
