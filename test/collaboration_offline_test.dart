import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_viagens/collaboration.dart';
import 'package:miau_viagens/collaboration_cache.dart';
import 'package:miau_viagens/collaboration_page.dart';
import 'package:miau_viagens/cover_cloud.dart';

const account = '11111111-1111-4111-a111-111111111111';
const other = '22222222-2222-4222-a222-222222222222';
const group = '33333333-3333-4333-a333-333333333333';
const item = '44444444-4444-4444-a444-444444444444';
final session = List.filled(43, 'a').join();
final otherSession = List.filled(43, 'b').join();

const workspace = SharedWorkspace(
  SharedGroup(group, 'Viagem conjunta', 'editor'),
  10,
  [
    SharedItem(
      id: item,
      kind: SharedKind.activity,
      title: 'Museu compartilhado',
    ),
  ],
  [],
);

Map<String, dynamic> workspaceJson() => Map<String, dynamic>.from(
  SharedCacheEntry(workspace, DateTime.now(), session).toJson()['workspace']
      as Map,
);

class TestStore implements CollaborationStore, CollaborationCacheStore {
  final cache = <String, Map<String, SharedCacheEntry>>{};
  final drafts = <String, Map<String, SharedDraft>>{};
  final forgotten = <String>[];
  int writes = 0;

  @override
  Future<SharedCacheEntry?> loadSharedCache(
    String account,
    String group,
  ) async => cache[account]?[group];
  @override
  Future<List<SharedCacheEntry>> listSharedCache(String account) async =>
      cache[account]?.values.toList() ?? [];
  @override
  Future<List<String>> listSharedCacheGroups(String account) async =>
      cache[account]?.keys.toList() ?? [];
  @override
  Future<void> saveSharedCache(String account, SharedCacheEntry entry) async {
    writes++;
    (cache[account] ??= {})[entry.workspace.group.id] = entry;
  }

  @override
  Future<void> clearSharedCache(String account, {String? group}) async {
    if (group == null) {
      cache.remove(account);
    } else {
      cache[account]?.remove(group);
    }
  }

  @override
  Future<SharedDraft?> loadSharedDraft(String account, String group) async =>
      drafts[account]?[group];
  @override
  Future<List<String>> listSharedDraftGroups(String account) async =>
      drafts[account]?.keys.toList() ?? [];
  @override
  Future<void> saveSharedDraft(String account, SharedDraft draft) async {
    (drafts[account] ??= {})[draft.groupId] = draft;
  }

  @override
  Future<void> clearSharedDraft(String account, String group) async {
    forgotten.add('$account:$group');
    drafts[account]?.remove(group);
  }
}

class TestCloud extends CoverCloud {
  String? localAccount = account;
  String key = session;
  int epoch = 1;
  bool offline = false, denyRead = false, omitGroup = false;
  Completer<Map<String, dynamic>>? waiting;
  final requests = <String>[];

  @override
  bool get collaborationConfigured => true;
  @override
  String? get collaborationOwner => localAccount;
  @override
  String? get owner => offline ? null : localAccount;
  @override
  String? get collaborationSessionKey => localAccount == null ? null : key;
  @override
  int get collaborationRevision => epoch;
  @override
  Future<void> resume() async {}
  void changeSession() {
    key = otherSession;
    epoch++;
    notifyListeners();
  }

  @override
  Future<Map<String, dynamic>> collaboration(
    String expectedOwner,
    String action,
    Map<String, Object?> args,
  ) async {
    requests.add(action);
    if (offline) throw const CoverCloudFailure('Sem rede', transient: true);
    if (action == 'list') {
      return {
        'groups': omitGroup
            ? []
            : [
                {'id': group, 'title': 'Viagem conjunta', 'role': 'editor'},
              ],
      };
    }
    if (action == 'get') {
      if (denyRead) {
        throw const CoverCloudFailure(
          'Sem acesso',
          denied: true,
          statusCode: 403,
        );
      }
      if (waiting != null) return waiting!.future;
      return workspaceJson();
    }
    throw StateError('Unexpected RPC');
  }
}

Future<void> mount(
  WidgetTester tester,
  TestCloud cloud,
  TestStore store,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 720);
  tester.platformDispatcher.textScaleFactorTestValue = 2;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(
    MaterialApp(
      home: CollaborationPage(cloud: cloud, store: store),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      target,
      180,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await tester.ensureVisible(target.first);
  await tester.tap(target.first);
  await tester.pumpAndSettle();
}

Future<void> reveal(WidgetTester tester, Finder target) async {
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      target,
      200,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await tester.ensureVisible(target.first);
  await tester.pumpAndSettle();
}

Future<void> close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpAndSettle();
}

void main() {
  test('cache is valid only for exact session and last verified time', () {
    final verified = DateTime.utc(2027, 1, 1);
    final entry = SharedCacheEntry(workspace, verified, session);
    final copy = SharedCacheEntry.fromJson(
      Map<String, dynamic>.from(entry.toJson()),
    );
    expect(copy.workspace.items.single.title, 'Museu compartilhado');
    expect(
      copy.usableAt(verified.add(const Duration(days: 7)), session),
      isTrue,
    );
    expect(
      copy.usableAt(
        verified.add(const Duration(days: 7, milliseconds: 1)),
        session,
      ),
      isFalse,
    );
    expect(
      copy.usableAt(
        verified.subtract(const Duration(milliseconds: 1)),
        session,
      ),
      isFalse,
    );
    expect(copy.usableAt(verified, otherSession), isFalse);
    expect(SharedCacheEntry(workspace, verified, 'invalid').valid, isFalse);
    final invalid = {...entry.toJson(), 'session': 'not-valid'};
    expect(() => SharedCacheEntry.fromJson(invalid), throwsFormatException);
  });

  testWidgets(
    'cold offline reopens only verified same-session cache at 320dp/2x; no edit or RPC',
    (tester) async {
      final cloud = TestCloud()..offline = true;
      final store = TestStore();
      await store.saveSharedCache(
        account,
        SharedCacheEntry(workspace, DateTime.now(), session),
      );
      final writes = store.writes;
      await mount(tester, cloud, store);
      await tap(tester, 'Viagem conjunta');
      await reveal(tester, find.text('Museu compartilhado'));
      expect(find.text('Museu compartilhado'), findsOneWidget);
      expect(find.text('Adicionar item compartilhado'), findsNothing);
      expect(find.text('Sincronizar alterações'), findsNothing);
      expect(cloud.requests, isEmpty);
      expect(store.writes, writes);
      expect(tester.takeException(), isNull);
      await close(tester);
    },
  );

  testWidgets(
    '403 on revalidation removes the local replica and pending group queue, never switches to offline',
    (tester) async {
      final cloud = TestCloud();
      final store = TestStore();
      await store.saveSharedCache(
        account,
        SharedCacheEntry(workspace, DateTime.now(), session),
      );
      await store.saveSharedDraft(
        account,
        SharedDraft(
          group,
          collaborationId(),
          10,
          workspace.items,
          workspace.items,
        ),
      );
      await mount(tester, cloud, store);
      await tap(tester, 'Viagem conjunta');
      await reveal(tester, find.text('Museu compartilhado'));
      expect(find.text('Museu compartilhado'), findsOneWidget);
      cloud.denyRead = true;
      await tester.drag(find.byType(ListView).first, const Offset(0, 2500));
      await tester.pumpAndSettle();
      await tap(tester, 'Verificar acesso e atualizar');
      expect(find.text('Museu compartilhado'), findsNothing);
      expect(find.textContaining('não está autorizada'), findsOneWidget);
      expect(await store.loadSharedCache(account, group), isNull);
      expect(await store.loadSharedDraft(account, group), isNull);
      cloud.offline = true;
      await tap(tester, 'Verificar acesso e atualizar');
      expect(find.text('Museu compartilhado'), findsNothing);
      expect(find.textContaining('Sem conexão'), findsOneWidget);
      await close(tester);
    },
  );

  testWidgets(
    'expired and different-session copies never become visible on cold reopen',
    (tester) async {
      final cloud = TestCloud()..offline = true;
      final store = TestStore();
      await store.saveSharedCache(
        account,
        SharedCacheEntry(
          workspace,
          DateTime.now().subtract(const Duration(days: 8)),
          session,
        ),
      );
      await store.saveSharedCache(
        other,
        SharedCacheEntry(workspace, DateTime.now(), session),
      );
      await mount(tester, cloud, store);
      expect(find.text('Viagem conjunta'), findsNothing);
      await close(tester);
      await store.saveSharedCache(
        account,
        SharedCacheEntry(workspace, DateTime.now(), otherSession),
      );
      await mount(tester, cloud, store);
      expect(find.text('Viagem conjunta'), findsNothing);
      await close(tester);
    },
  );

  testWidgets(
    'late old-session workspace response never displays or writes a cache',
    (tester) async {
      final cloud = TestCloud();
      final store = TestStore();
      await mount(tester, cloud, store);
      final future = Completer<Map<String, dynamic>>();
      cloud.waiting = future;
      await reveal(tester, find.text('Viagem conjunta'));
      await tester.tap(find.text('Viagem conjunta'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(cloud.requests, contains('get'));
      cloud.changeSession();
      await tester.pump();
      future.complete(workspaceJson());
      await tester.pumpAndSettle();
      expect(find.text('Museu compartilhado'), findsNothing);
      expect(await store.loadSharedCache(account, group), isNull);
      expect(store.writes, 0);
      await close(tester);
    },
  );

  testWidgets(
    'authorized list excluding prior membership purges metadata, cache and queue',
    (tester) async {
      final cloud = TestCloud()..omitGroup = true;
      final store = TestStore();
      await store.saveSharedCache(
        account,
        SharedCacheEntry(workspace, DateTime.now(), session),
      );
      await store.saveSharedDraft(
        account,
        SharedDraft(
          group,
          collaborationId(),
          10,
          workspace.items,
          workspace.items,
        ),
      );
      await mount(tester, cloud, store);
      expect(find.text('Viagem conjunta'), findsNothing);
      await reveal(
        tester,
        find.textContaining('acesso a um espaço foi encerrado'),
      );
      expect(
        find.textContaining('acesso a um espaço foi encerrado'),
        findsOneWidget,
      );
      expect(await store.loadSharedCache(account, group), isNull);
      expect(await store.loadSharedDraft(account, group), isNull);
      await close(tester);
    },
  );
}
