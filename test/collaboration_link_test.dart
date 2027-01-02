import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miau_viagens/collaboration.dart';
import 'package:miau_viagens/collaboration_link.dart';
import 'package:miau_viagens/finance.dart';
import 'package:miau_viagens/itinerary.dart';
import 'package:miau_viagens/packing.dart';
import 'package:miau_viagens/preferences.dart';
import 'package:miau_viagens/trips.dart';

import 'collaboration_test.dart' show TestCollaborationCipher;

void main() {
  late LocalDatabase db;
  late Trip trip;
  late String account, group;
  late SharedLinkService service;
  SharedWorkspace workspace(
    int revision,
    List<SharedItem> items, {
    String role = 'editor',
  }) => SharedWorkspace(SharedGroup(group, 'Grupo', role), revision, items, []);
  Future<SharedLinkResult> apply(
    SharedLinkReview review, {
    Set<String> exports = const {},
    Set<String> imports = const {},
    Map<String, bool> choices = const {},
    Set<String> unlink = const {},
    SharedWorkspace? fresh,
    bool Function()? current,
  }) => service.apply(
    account: account,
    trip: trip,
    reviewed: review,
    fresh: fresh ?? review.workspace,
    exports: exports,
    imports: imports,
    preferLocal: choices,
    unlink: unlink,
    current: current ?? () => true,
  );
  setUp(() async {
    db = LocalDatabase(
      NativeDatabase.memory(),
      collaborationCipher: TestCollaborationCipher(),
    );
    trip = await db.saveTrip(
      const Trip(
        title: 'Viagem privada',
        country: 'Brasil',
        destination: 'Fortaleza',
        kind: TripKind.national,
        status: TripStatus.planning,
        start: '2027-07-01',
        end: '2027-07-10',
      ),
    );
    account = collaborationId();
    group = collaborationId();
    service = SharedLinkService(db);
  });
  tearDown(() async => db.close());

  test('opt-in only, three typed projections, stable identity and private fields stay local', () async {
    final a = await db.saveActivity(
      ItineraryActivity(
        tripId: trip.id!,
        day: '2027-07-02',
        title: 'Museu',
        kind: ActivityKind.attraction,
        minute: 540,
        duration: 90,
        place: 'Lugar privado',
        notes: 'Segredo',
        zone: 'America/Fortaleza',
      ),
    );
    final e = await db.saveFinance(
      FinanceEntry(
        tripId: trip.id!,
        kind: FinanceKind.expense,
        currency: 'BRL',
        title: 'Ingresso',
        amount: 1001,
        category: ExpenseCategory.activities,
        actual: 1500,
        date: '2027-07-02',
        payer: 'person:Pedro',
        weights: {'person:Pedro': 1, selfParticipant: 1},
        payments: const [FinancePayment(0, 1000, '2027-07-01')],
      ),
    );
    final p = PackingItem(
      id: packingId(),
      name: 'Camisa',
      traveler: travelerKey('Pedro'),
      category: PackingCategory.clothing,
      quantity: 3,
      packed: 2,
      grams: 125,
      notes: 'Privado',
    );
    await db.savePacking(trip.id!, p, editing: false);
    await db.saveActivity(
      ItineraryActivity(
        tripId: trip.id!,
        day: '2027-07-03',
        title: 'Item não selecionado',
        kind: ActivityKind.other,
      ),
    );
    final review = await service.review(account, trip.id!, workspace(0, []));
    expect(review.exports.length, 4);
    final result = await apply(
      review,
      exports: {'activity:${a.id}', 'expense:${e.id}', 'task:${p.id}'},
    );
    expect(result.outgoing, isTrue);
    final draft = (await db.loadSharedDraft(account, group))!;
    expect(draft.items.length, 3);
    final payload = jsonEncode(draft.pushArgs());
    for (final text in [
      'Lugar privado',
      'Segredo',
      'America/Fortaleza',
      'Pedro',
      'Privado',
      'Item não selecionado',
      'payment',
      'actual',
      'payer',
      'weights',
      'tripId',
      'bagId',
    ]) {
      expect(payload, isNot(contains(text)));
    }
    final items = {for (final item in draft.items) item.kind: item};
    for (final item in draft.items) {
      expect(SharedProjection.decode(item), isNotNull);
    }
    expect(
      SharedProjection.decode(items[SharedKind.expense]!)!.fields['amount'],
      1001,
    );
    expect(
      SharedProjection.decode(items[SharedKind.task]!)!.fields['packed'],
      2,
    );
    expect(await db.listSharedLinks(collaborationId(), group), isEmpty);
    await db.clearSharedDraft(
      account,
      group,
    ); // simulated successful server ack
    final ack = await service.review(
      account,
      trip.id!,
      workspace(1, draft.items),
    );
    expect(ack.changes.every((c) => c.action == LinkAction.unchanged), isTrue);
    // Remote edit applies only selected fields; private metadata is preserved.
    final remote = SharedProjection.activity(
      items[SharedKind.activity]!.id,
      ItineraryActivity(
        tripId: trip.id!,
        day: '2027-07-03',
        title: 'Museu aberto',
        kind: ActivityKind.attraction,
        minute: 600,
        duration: 100,
      ),
    );
    final remoteExpense = SharedProjection.finance(
      items[SharedKind.expense]!.id,
      FinanceEntry(
        tripId: trip.id!,
        kind: FinanceKind.expense,
        currency: 'BRL',
        title: 'Ingresso',
        amount: 1300,
        category: ExpenseCategory.activities,
        date: '2027-07-02',
        weights: {selfParticipant: 1},
      ),
    );
    final remotePacking = SharedProjection.packing(
      items[SharedKind.task]!.id,
      PackingItem(
        id: packingId(),
        name: 'Camisa',
        traveler: packingSelf,
        category: PackingCategory.clothing,
        quantity: 4,
        packed: 3,
        grams: 150,
      ),
    );
    final changed = await service.review(
      account,
      trip.id!,
      workspace(2, [remote, remoteExpense, remotePacking]),
    );
    expect(changed.changes.every((c) => c.action == LinkAction.remote), isTrue);
    expect((await apply(changed)).imported, 3);
    final saved = (await db.listActivities(trip.id!))
        .singleWhere((v) => v.id == a.id);
    expect(saved.title, 'Museu aberto');
    expect(saved.minute, 600);
    expect(saved.place, 'Lugar privado');
    expect(saved.notes, 'Segredo');
    expect(saved.zone, 'America/Fortaleza');
    final expense = (await db.listFinance(trip.id!)).single;
    expect(expense.id, e.id);
    expect(expense.amount, 1300);
    expect(expense.actual, 1500);
    expect(expense.paidAmount, 1000);
    expect(expense.payer, 'person:Pedro');
    final pack = (await db.listPacking(trip.id!)).single;
    expect(pack.id, p.id);
    expect(pack.packed, 3);
    expect(pack.quantity, 4);
    expect(pack.grams, 150);
    expect(pack.traveler, travelerKey('Pedro'));
    expect(pack.notes, 'Privado');
    // Local edit sends the same shared ID, never a duplicate.
    await db.savePacking(
      trip.id!,
      PackingItem(
        id: p.id,
        name: 'Camisa nova',
        traveler: pack.traveler,
        category: pack.category,
        quantity: pack.quantity,
        packed: pack.packed,
        grams: pack.grams,
        notes: pack.notes,
      ),
      editing: true,
    );
    final send = await service.review(
      account,
      trip.id!,
      workspace(2, [remote, remoteExpense, remotePacking]),
    );
    expect(
      send.changes
          .singleWhere((c) => c.binding.localKind == SharedKind.task)
          .action,
      LinkAction.local,
    );
    await apply(send);
    final second = (await db.loadSharedDraft(account, group))!;
    expect(second.items.length, 3);
    expect(
      second.items.singleWhere((i) => i.kind == SharedKind.task).id,
      remotePacking.id,
    );
    expect(
      second.items.singleWhere((i) => i.kind == SharedKind.task).title,
      'Camisa nova',
    );
    // Discarded pending push must not reclassify the private edit as remote-only.
    await db.clearSharedDraft(account, group);
    final again = await service.review(
      account,
      trip.id!,
      workspace(2, [remote, remoteExpense, remotePacking]),
    );
    expect(
      again.changes
          .singleWhere((c) => c.binding.localKind == SharedKind.task)
          .action,
      LinkAction.local,
    );
  });

  test('incoming selection idempotent, explicit conflict and deletion detaches only', () async {
    final item = SharedProjection.activity(
      collaborationId(),
      ItineraryActivity(
        tripId: trip.id!,
        day: '2027-07-02',
        title: 'Novo',
        kind: ActivityKind.other,
      ),
    );
    final fresh = workspace(0, [item]);
    final before = await service.review(account, trip.id!, fresh);
    expect((await db.listActivities(trip.id!)), isEmpty);
    expect((await apply(before, imports: {item.id})).imported, 1);
    final copied = (await db.listActivities(trip.id!)).single;
    expect((await service.review(account, trip.id!, fresh)).imports, isEmpty);
    await db.saveActivity(
      ItineraryActivity(
        id: copied.id,
        tripId: trip.id!,
        day: copied.day,
        title: 'Minha versão',
        kind: copied.kind,
        notes: 'pessoal',
      ),
    );
    final revised = SharedProjection.activity(
      item.id,
      ItineraryActivity(
        tripId: trip.id!,
        day: copied.day,
        title: 'Grupo',
        kind: copied.kind,
      ),
    );
    final conflict = await service.review(
      account,
      trip.id!,
      workspace(1, [revised]),
    );
    expect(conflict.changes.single.action, LinkAction.conflict);
    await expectLater(apply(conflict), throwsStateError);
    expect((await db.listActivities(trip.id!)).single.title, 'Minha versão');
    await apply(conflict, choices: {item.id: false});
    expect((await db.listActivities(trip.id!)).single.title, 'Grupo');
    expect((await db.listActivities(trip.id!)).single.notes, 'pessoal');
    final deletion = await service.review(account, trip.id!, workspace(2, []));
    expect(deletion.changes.single.action, LinkAction.detach);
    expect((await apply(deletion)).detached, 1);
    expect(await db.listSharedLinks(account, group), isEmpty);
    expect((await db.listActivities(trip.id!)).single.id, copied.id);
    expect(await db.loadSharedDraft(account, group), isNull);
  });

  test('rejects stale review, pending draft, invalid typed data and account switch atomically', () async {
    final item = SharedProjection.packing(
      collaborationId(),
      PackingItem(
        id: packingId(),
        name: 'Óculos',
        traveler: packingSelf,
        category: PackingCategory.accessories,
        quantity: 1,
      ),
    );
    final bad = SharedItem(
      id: collaborationId(),
      kind: SharedKind.task,
      title: 'Dados inválidos',
      detail: '{"miauLink":1,"category":"other","quantity":1,"packed":999,"grams":null}',
    );
    final fresh = workspace(0, [item, bad]);
    final review = await service.review(account, trip.id!, fresh);
    expect(review.imports.map((x) => x.id), [item.id]);
    await expectLater(
      apply(review, imports: {item.id}, fresh: workspace(1, [item, bad])),
      throwsStateError,
    );
    await expectLater(
      apply(review, imports: {item.id}, current: () => false),
      throwsStateError,
    );
    expect(await db.listPacking(trip.id!), isEmpty);
    await db.saveSharedDraft(
      account,
      SharedDraft(group, collaborationId(), 0, [item, bad], [item, bad]),
    );
    await expectLater(apply(review, imports: {item.id}), throwsStateError);
    await db.clearSharedDraft(account, group);
    var checks = 0;
    await expectLater(
      apply(review, imports: {item.id}, current: () => ++checks < 5),
      throwsStateError,
    );
    expect(await db.listPacking(trip.id!), isEmpty);
    expect(await db.listSharedLinks(account, group), isEmpty);
  });

  test('finance import preserves unrelated draft and rejects duplicate budget transactionally', () async {
    final item = SharedProjection.finance(
      collaborationId(),
      FinanceEntry(
        tripId: trip.id!,
        kind: FinanceKind.budget,
        currency: 'BRL',
        title: 'Limite',
        amount: 10000,
      ),
    );
    final draftKey = financeDraftKey(FinanceKind.budget, null);
    await db.saveFinanceAux(trip.id!, draftKey, {'title': 'Rascunho privado'});
    final review = await service.review(
      account,
      trip.id!,
      workspace(0, [item]),
    );
    await apply(review, imports: {item.id});
    expect(await db.loadFinanceAux(trip.id!, draftKey), {
      'title': 'Rascunho privado',
    });
    final duplicate = SharedProjection.finance(
      collaborationId(),
      FinanceEntry(
        tripId: trip.id!,
        kind: FinanceKind.budget,
        currency: 'BRL',
        title: 'Outro limite',
        amount: 50000,
      ),
    );
    final p = SharedProjection.packing(
      collaborationId(),
      PackingItem(
        id: packingId(),
        name: 'Calça',
        traveler: packingSelf,
        category: PackingCategory.clothing,
      ),
    );
    final r = await service.review(
      account,
      trip.id!,
      workspace(1, [item, p, duplicate]),
    );
    await expectLater(
      apply(r, imports: {p.id, duplicate.id}),
      throwsStateError,
    );
    expect(await db.listPacking(trip.id!), isEmpty);
    expect((await db.listFinance(trip.id!)).length, 1);
    expect((await db.listSharedLinks(account, group)).length, 1);
  });

  test('one local item cannot be linked across accounts/groups, revocation keeps personal item', () async {
    final a = await db.saveActivity(
      ItineraryActivity(
        tripId: trip.id!,
        day: '2027-07-02',
        title: 'Selecionado',
        kind: ActivityKind.other,
      ),
    );
    final review = await service.review(account, trip.id!, workspace(0, []));
    await apply(review, exports: {'activity:${a.id}'});
    final otherGroup = SharedWorkspace(
      SharedGroup(collaborationId(), 'Outro', 'owner'),
      0,
      [],
      [],
    );
    final otherReview = await service.review(
      collaborationId(),
      trip.id!,
      otherGroup,
    );
    expect(otherReview.exports, isEmpty);
    await db.clearSharedLinks(account, group);
    expect(await db.listActivities(trip.id!), hasLength(1));
    expect(
      (await service.review(collaborationId(), trip.id!, otherGroup)).exports,
      hasLength(1),
    );
  });

  test(
    'v13 migration adds scoped mapping without deleting old queue',
    () async {
      final dir = await Directory.systemTemp.createTemp('links-v13');
      final file = File('${dir.path}/db.sqlite');
      final cipher = TestCollaborationCipher();
      var localDb = LocalDatabase(
        NativeDatabase(file),
        collaborationCipher: cipher,
      );
      try {
        final personal = await localDb.saveTrip(
          const Trip(
            title: 'V13',
            country: 'Brasil',
            destination: 'Fortaleza',
            kind: TripKind.national,
            status: TripStatus.planning,
          ),
        );
        final oldDraft = SharedDraft(group, collaborationId(), 0, [], []);
        await localDb.customStatement('DROP TABLE collaboration_links');
        await localDb.customStatement('DROP TABLE collaboration_cache');
        await localDb.customStatement('DROP TABLE collaboration_drafts');
        await localDb.customStatement(
          'CREATE TABLE collaboration_drafts(account TEXT NOT NULL,group_id TEXT NOT NULL,payload TEXT NOT NULL,PRIMARY KEY(account,group_id))',
        );
        await localDb.customStatement(
          'INSERT INTO collaboration_drafts(account,group_id,payload) VALUES(?,?,?)',
          [account, group, jsonEncode(oldDraft.toJson())],
        );
        await localDb.customStatement('PRAGMA user_version=13');
        await localDb.close();
        localDb = LocalDatabase(
          NativeDatabase(file),
          collaborationCipher: cipher,
        );
        expect((await localDb.listTrips()).single.id, personal.id);
        expect(await localDb.listSharedLinks(account, group), isEmpty);
        expect(await localDb.loadSharedDraft(account, group), isNotNull);
      } finally {
        await localDb.close();
        await dir.delete(recursive: true);
      }
    },
  );
  test('automatic reconciliation only touches consented items and stops for conflict/deletion', () async {
    final a = await db.saveActivity(
      ItineraryActivity(
        tripId: trip.id!,
        day: '2027-07-02',
        title: 'Vinculado',
        kind: ActivityKind.other,
        notes: 'Preservar',
      ),
    );
    final localOnly = await db.saveActivity(
      ItineraryActivity(
        tripId: trip.id!,
        day: '2027-07-02',
        title: 'Pessoal',
        kind: ActivityKind.other,
      ),
    );
    final review = await service.review(account, trip.id!, workspace(0, []));
    await apply(review, exports: {'activity:${a.id}'});
    final draft = (await db.loadSharedDraft(account, group))!;
    final shared = draft.items.single;
    expect(await db.listSharedLinkGroups(account), [group]);
    expect(await db.listSharedLinkGroups(collaborationId()), isEmpty);
    // Pending exact snapshot is never superseded.
    expect(
      await service.reconcileExisting(
        account: account,
        fresh: workspace(0, []),
        current: () => true,
      ),
      isNull,
    );
    await db.clearSharedDraft(account, group);
    final remote = SharedProjection.activity(
      shared.id,
      ItineraryActivity(
        tripId: trip.id!,
        day: '2027-07-02',
        title: 'Alterado pelo grupo',
        kind: ActivityKind.other,
      ),
    );
    final neverImported = SharedProjection.activity(
      collaborationId(),
      ItineraryActivity(
        tripId: trip.id!,
        day: '2027-07-03',
        title: 'Novo no grupo',
        kind: ActivityKind.other,
      ),
    );
    final live = workspace(1, [remote, neverImported]);
    final result = await service.reconcileExisting(
      account: account,
      fresh: live,
      current: () => true,
    );
    expect(result?.imported, 1);
    expect(result?.outgoing, isFalse);
    final activities = await db.listActivities(trip.id!);
    expect(activities, hasLength(2));
    expect(
      activities.singleWhere((x) => x.id == localOnly.id).title,
      'Pessoal',
    );
    expect(
      activities.singleWhere((x) => x.id == a.id).title,
      'Alterado pelo grupo',
    );
    expect(activities.singleWhere((x) => x.id == a.id).notes, 'Preservar');
    expect(
      await service.reconcileExisting(
        account: account,
        fresh: workspace(2, [neverImported]),
        current: () => true,
      ),
      isNull,
    );
    expect(await db.listSharedLinks(account, group), hasLength(1));
    await db.saveActivity(
      ItineraryActivity(
        id: a.id,
        tripId: trip.id!,
        day: '2027-07-02',
        title: 'Alteração pessoal',
        kind: ActivityKind.other,
      ),
    );
    final push = await service.reconcileExisting(
      account: account,
      fresh: live,
      current: () => true,
    );
    expect(push?.outgoing, isTrue);
    final queued = (await db.loadSharedDraft(account, group))!;
    expect(queued.items, hasLength(2));
    expect(
      queued.items.singleWhere((x) => x.id == shared.id).title,
      'Alteração pessoal',
    );
    expect(
      queued.items.singleWhere((x) => x.id == neverImported.id).title,
      'Novo no grupo',
    );
    await db.clearSharedDraft(account, group);
    final divergent = SharedProjection.activity(
      shared.id,
      ItineraryActivity(
        tripId: trip.id!,
        day: '2027-07-02',
        title: 'Concorrente remota',
        kind: ActivityKind.other,
      ),
    );
    expect(
      await service.reconcileExisting(
        account: account,
        fresh: workspace(2, [divergent, neverImported]),
        current: () => true,
      ),
      isNull,
    );
    expect(
      (await db.listActivities(trip.id!))
          .singleWhere((x) => x.id == a.id)
          .title,
      'Alteração pessoal',
    );
  });
}
