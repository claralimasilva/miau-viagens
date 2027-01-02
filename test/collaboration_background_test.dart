import 'package:flutter_test/flutter_test.dart';
import 'package:miau_viagens/collaboration.dart';
import 'package:miau_viagens/collaboration_background.dart';
import 'package:miau_viagens/collaboration_cache.dart';
import 'package:miau_viagens/collaboration_storage.dart';

const account = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const group = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
const other = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';
final session = 'x' * 43;
final date = DateTime.utc(2027, 1, 1);
const operation = 'dddddddd-dddd-4ddd-8ddd-dddddddddddd';
const nextOperation = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee';

SharedDraft draft([String id = operation]) => SharedDraft(group, id, 2, [], []);
Map<String, Object?> listing({int revision = 2, int peerRevision = 1}) => {
  'id': group,
  'title': 'Teste',
  'role': 'editor',
  'revision': revision,
  'peerRevision': peerRevision,
};
Map<String, dynamic> workspace({int revision = 2}) => {
  'id': group,
  'title': 'Teste',
  'role': 'editor',
  'revision': revision,
  'peerRevision': 1,
  'items': [],
  'members': [],
};

class FakeStore
    implements
        CollaborationStore,
        CollaborationCasStore,
        CollaborationCacheStore {
  final drafts = <String, SharedDraft>{};
  final caches = <String, SharedCacheEntry>{};
  final removed = <String>[];
  void check(String actual) => expect(actual, account);

  @override
  Future<SharedDraft?> loadSharedDraft(String a, String id) async {
    check(a);
    return drafts[id];
  }

  @override
  Future<List<String>> listSharedDraftGroups(String a) async {
    check(a);
    return drafts.keys.toList();
  }

  @override
  Future<void> saveSharedDraft(String a, SharedDraft value) async {
    check(a);
    drafts[value.groupId] = value;
  }

  @override
  Future<void> clearSharedDraft(String a, String id) async {
    check(a);
    removed.add(id);
    drafts.remove(id);
  }

  @override
  Future<bool> replaceSharedDraftIfOperation(
    String account,
    String? expectedOperation,
    SharedDraft value,
  ) async {
    check(account);
    if (drafts[value.groupId]?.operation != expectedOperation) return false;
    drafts[value.groupId] = value;
    return true;
  }

  @override
  Future<bool> clearSharedDraftIfOperation(
    String a,
    String id,
    String op,
  ) async {
    check(a);
    if (drafts[id]?.operation != op) return false;
    drafts.remove(id);
    return true;
  }

  @override
  Future<SharedCacheEntry?> loadSharedCache(String a, String id) async {
    check(a);
    return caches[id];
  }

  @override
  Future<void> saveSharedCache(String a, SharedCacheEntry entry) async {
    check(a);
    caches[entry.workspace.group.id] = entry;
  }

  @override
  Future<List<String>> listSharedCacheGroups(String a) async {
    check(a);
    return caches.keys.toList();
  }

  @override
  Future<List<SharedCacheEntry>> listSharedCache(String a) async {
    check(a);
    return caches.values.toList();
  }

  @override
  Future<void> clearSharedCache(String a, {String? group}) async {
    check(a);
    if (group == null) {
      caches.clear();
    } else {
      caches.remove(group);
    }
  }
}

CollaborationBackgroundPass pass(
  FakeStore s,
  SharedRequest request, {
  Future<bool> Function()? active,
}) => CollaborationBackgroundPass(
  store: s,
  cache: s,
  cas: s,
  account: account,
  sessionKey: session,
  request: request,
  active: active ?? () async => true,
  denied: (e) => e == 'access denied',
  now: () => date,
);

void main() {
  test('first verified peer revision establishes a baseline', () async {
    final store = FakeStore();
    final service = pass(
      store,
      (action, args) async => action == 'list'
          ? {
              'groups': [listing()],
            }
          : workspace(),
    );
    final first = await service.run(const CollaborationWatermark({}));
    expect(first.changed, isFalse);
    expect(first.retry, isFalse);
    final observed = const CollaborationWatermark({}).observe(first.groups);
    expect(observed.revisions[group], 1);
    final unchanged = await service.run(observed);
    expect(unchanged.changed, isFalse);
    expect(store.caches[group]?.sessionKey, session);
  });

  test('peer edit triggers one notification; own revision does not', () async {
    final store = FakeStore();
    final service = pass(
      store,
      (action, args) async => action == 'list'
          ? {
              'groups': [listing(revision: 4, peerRevision: 3)],
            }
          : workspace(revision: 4),
    );
    const before = CollaborationWatermark({group: 2});
    final changed = await service.run(before);
    expect(changed.changed, isTrue);
    final observed = before.observe(changed.groups);
    expect(observed.revisions[group], 3);
    final next = await pass(
      store,
      (action, args) async => action == 'list'
          ? {
              'groups': [listing(revision: 5, peerRevision: 3)],
            }
          : workspace(revision: 5),
    ).run(observed);
    expect(next.changed, isFalse);
  });

  test('exact acknowledgement never clears a newer durable draft', () async {
    final store = FakeStore()..drafts[group] = draft();
    final calls = <String>[];
    final result = await pass(store, (action, args) async {
      calls.add(action);
      if (action == 'list') {
        return {
          'groups': [listing()],
        };
      }
      if (action == 'push') {
        expect(args['operation'], operation);
        store.drafts[group] = draft(nextOperation);
        return {'accepted': true, 'revision': 3};
      }
      return workspace(revision: 3);
    }).run(const CollaborationWatermark({}));
    expect(calls, ['list', 'push', 'get']);
    expect(store.drafts[group]?.operation, nextOperation);
    expect(store.caches[group]?.workspace.revision, 3);
    expect(result.retry, isFalse);
  });

  test('a failed push still receives remote changes', () async {
    final store = FakeStore()..drafts[group] = draft();
    final calls = <String>[];
    final result = await pass(store, (action, args) async {
      calls.add(action);
      if (action == 'list') {
        return {
          'groups': [listing(revision: 3, peerRevision: 2)],
        };
      }
      if (action == 'push') throw 'timeout';
      return workspace(revision: 3);
    }).run(const CollaborationWatermark({group: 1}));
    expect(calls, ['list', 'push', 'get']);
    expect(store.drafts[group]?.operation, operation);
    expect(store.caches[group]?.workspace.revision, 3);
    expect(result.changed, isTrue);
    expect(result.retry, isTrue);
  });

  test(
    'a conflict retains the original operation for explicit resolution',
    () async {
      final store = FakeStore()..drafts[group] = draft();
      await pass(store, (action, args) async {
        if (action == 'list') {
          return {
            'groups': [listing(revision: 3)],
          };
        }
        if (action == 'push') return {'accepted': false, 'revision': 3};
        return workspace(revision: 3);
      }).run(const CollaborationWatermark({}));
      expect(store.drafts[group]?.operation, operation);
      expect(store.caches[group]?.workspace.revision, 3);
    },
  );

  test(
    'only authoritative absence purges a revoked space; list error preserves',
    () async {
      final store = FakeStore()..drafts[group] = draft();
      await expectLater(
        pass(store, (action, args) async {
          throw 'timeout';
        }).run(const CollaborationWatermark({})),
        throwsA('timeout'),
      );
      expect(store.drafts[group]?.operation, operation);
      expect(store.removed, isEmpty);
      await pass(
        store,
        (action, args) async => {'groups': []},
      ).run(const CollaborationWatermark({group: 1, other: 1}));
      expect(store.drafts, isEmpty);
      expect(store.removed, [group]);
    },
  );

  test(
    'session invalidated while listing does not mutate durable data',
    () async {
      final store = FakeStore()..drafts[group] = draft();
      var valid = true;
      await expectLater(
        pass(store, (action, args) async {
          valid = false;
          return {'groups': []};
        }, active: () async => valid).run(const CollaborationWatermark({})),
        throwsStateError,
      );
      expect(store.drafts[group]?.operation, operation);
    },
  );
}
