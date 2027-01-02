import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'collaboration.dart';
import 'finance.dart';
import 'itinerary.dart';
import 'packing.dart';
import 'trips.dart';

/// Versioned subset of shared fields. Never includes local IDs, notes, place,
/// zone, traveler, payments, account details, documents or files.
class SharedProjection {
  const SharedProjection._(this.item, this.fields);
  final SharedItem item;
  final Map<String, dynamic> fields;

  static bool isLinked(SharedItem item) {
    if (item.detail.startsWith('{"miauLink":')) return true;
    try {
      final json = jsonDecode(item.detail);
      return json is Map && json.containsKey('miauLink');
    } catch (_) {
      return false;
    }
  }

  static SharedItem _make(
    String id,
    SharedKind kind,
    String title,
    String? day,
    Map<String, Object?> fields, {
    bool done = false,
  }) => SharedItem(
    id: id,
    kind: kind,
    title: title.trim(),
    day: day,
    detail: jsonEncode({'miauLink': 1, ...fields}),
    done: done,
  );
  static SharedItem activity(String id, ItineraryActivity a) => _make(
    id,
    SharedKind.activity,
    a.title,
    a.day,
    {'kind': a.kind.name, 'minute': a.minute, 'duration': a.duration},
  );
  static SharedItem finance(String id, FinanceEntry e) => _make(
    id,
    SharedKind.expense,
    e.title,
    e.kind == FinanceKind.expense ? e.date : null,
    {
      'kind': e.kind.name,
      'currency': e.currency,
      'amount': e.amount,
      'category': e.category?.name,
    },
  );
  static SharedItem packing(String id, PackingItem p) =>
      _make(id, SharedKind.task, p.name, null, {
        'category': p.category.name,
        'quantity': p.quantity,
        'packed': p.packed,
        'grams': p.grams,
      }, done: p.packed == p.quantity);
  static bool _intIn(Object? x, int min, int max) =>
      x is int && x >= min && x <= max;
  static bool _optionalInt(Object? x, int min, int max) =>
      x == null || _intIn(x, min, max);

  /// Authenticate data shape, reject unknown versions, canonicalize order.
  static SharedProjection? decode(SharedItem item) {
    if (!item.valid || !isLinked(item)) return null;
    try {
      final m = Map<String, dynamic>.from(jsonDecode(item.detail) as Map);
      if (m.remove('miauLink') != 1) return null;
      final Map<String, dynamic> f;
      switch (item.kind) {
        case SharedKind.activity:
          if (m.length != 3 ||
              !m.keys.toSet().containsAll(['kind', 'minute', 'duration']) ||
              item.day == null ||
              item.done ||
              !ActivityKind.values.any((k) => k.name == m['kind']) ||
              !_optionalInt(m['minute'], 0, 1439) ||
              !_optionalInt(m['duration'], 1, 1440)) {
            return null;
          }
          f = {
            'kind': m['kind'],
            'minute': m['minute'],
            'duration': m['duration'],
          };
        case SharedKind.expense:
          if (m.length != 4 ||
              !m.keys.toSet().containsAll([
                'kind',
                'currency',
                'amount',
                'category',
              ]) ||
              !const ['budget', 'expense'].contains(m['kind']) ||
              !currencyDigits.containsKey(m['currency']) ||
              !_intIn(m['amount'], 1, maxMoney) ||
              item.done ||
              (m['category'] != null &&
                  !ExpenseCategory.values.any(
                    (k) => k.name == m['category'],
                  )) ||
              (m['kind'] == 'expense' &&
                  (item.day == null || m['category'] == null)) ||
              (m['kind'] == 'budget' && item.day != null)) {
            return null;
          }
          f = {
            'kind': m['kind'],
            'currency': m['currency'],
            'amount': m['amount'],
            'category': m['category'],
          };
        case SharedKind.task:
          if (m.length != 4 ||
              !m.keys.toSet().containsAll([
                'category',
                'quantity',
                'packed',
                'grams',
              ]) ||
              item.day != null ||
              !PackingCategory.values.any((k) => k.name == m['category']) ||
              !_intIn(m['quantity'], 1, 999) ||
              !_intIn(m['packed'], 0, m['quantity'] as int) ||
              !_optionalInt(m['grams'], 1, 100000) ||
              item.done != (m['packed'] == m['quantity'])) {
            return null;
          }
          f = {
            'category': m['category'],
            'quantity': m['quantity'],
            'packed': m['packed'],
            'grams': m['grams'],
          };
      }
      return SharedProjection._(
        _make(item.id, item.kind, item.title, item.day, f, done: item.done),
        f,
      );
    } catch (_) {
      return null;
    }
  }

  String get digest =>
      sha256.convert(utf8.encode(jsonEncode(item.toJson()))).toString();
  static String? summary(SharedItem item) {
    if (!isLinked(item)) return null;
    final p = decode(item);
    if (p == null) return 'Item vinculado inválido ou de versão desconhecida.';
    final f = p.fields;
    switch (item.kind) {
      case SharedKind.activity:
        return '${ActivityKind.values.byName(f['kind'] as String).label} · ${formatDate(item.day)} · ${formatClock(f['minute'] as int?)}'
            '${f['duration'] == null ? '' : ' · ${f['duration']} min'}';
      case SharedKind.expense:
        return '${f['kind'] == 'budget' ? 'Orçamento' : 'Despesa prevista'} · ${money(f['amount'] as int, f['currency'] as String)}'
            '${f['category'] == null ? '' : ' · ${ExpenseCategory.values.byName(f['category'] as String).label}'}';
      case SharedKind.task:
        return '${PackingCategory.values.byName(f['category'] as String).label} · ${f['packed']}/${f['quantity']} guardados'
            '${f['grams'] == null ? '' : ' · ${f['grams']} g/un.'}';
    }
  }

  ItineraryActivity toActivity(int tripId, ItineraryActivity? old) =>
      ItineraryActivity(
        id: old?.id,
        tripId: tripId,
        day: item.day!,
        title: item.title,
        kind: ActivityKind.values.byName(fields['kind'] as String),
        minute: fields['minute'] as int?,
        duration: fields['duration'] as int?,
        place: old?.place ?? '',
        notes: old?.notes ?? '',
        zone: old?.zone ?? '',
        position: old?.position ?? 0,
      );

  FinanceEntry toFinance(int tripId, FinanceEntry? old) {
    final kind = FinanceKind.values.byName(fields['kind'] as String);
    final currency = fields['currency'] as String;
    if (old != null) {
      if (old.kind != kind) {
        throw StateError(
          'O tipo financeiro mudou; desvincule antes de importar novamente.',
        );
      }
      if (old.currency != currency &&
          (old.actual != null ||
              old.paymentHistory.isNotEmpty ||
              old.quote != null ||
              old.importKey != null)) {
        throw StateError(
          'Não altere a moeda de um item com pagamentos, cotação ou importação pessoal.',
        );
      }
      if (old.date != item.day && old.paymentHistory.isNotEmpty) {
        throw StateError(
          'A data de uma despesa paga deve ser revisada pessoalmente.',
        );
      }
    }
    return FinanceEntry(
      id: old?.id,
      tripId: tripId,
      kind: kind,
      currency: currency,
      title: item.title,
      amount: fields['amount'] as int,
      category: fields['category'] == null
          ? null
          : ExpenseCategory.values.byName(fields['category'] as String),
      actual: old?.actual,
      date: item.day,
      installments: old?.installments ?? 1,
      paid: old?.paid ?? 0,
      payer: old?.payer ?? selfParticipant,
      weights:
          old?.weights ??
          (kind == FinanceKind.expense
              ? {selfParticipant: 1}
              : const <String, int>{}),
      recipient: old?.recipient,
      saved: old?.saved ?? 0,
      payments: old?.payments,
      quote: old?.quote,
      importKey: old?.importKey,
    );
  }

  PackingItem toPacking(PackingItem? old) => PackingItem(
    id: old?.id ?? packingId(),
    name: item.title,
    traveler: old?.traveler ?? packingSelf,
    category: PackingCategory.values.byName(fields['category'] as String),
    bag: old?.bag ?? BagKind.undecided,
    bagId: old?.bagId,
    quantity: fields['quantity'] as int,
    packed: fields['packed'] as int,
    grams: fields['grams'] as int?,
    notes: old?.notes ?? '',
  );
}

/// Local mapping stores only IDs and digest of the common projection.
class SharedLinkBinding {
  const SharedLinkBinding({
    required this.tripId,
    required this.groupId,
    required this.localKind,
    required this.localId,
    required this.sharedId,
    required this.baseDigest,
  });
  final int tripId;
  final String groupId, localId, sharedId, baseDigest;
  final SharedKind localKind;
  String get localKey => '${localKind.name}:$localId';
  bool get valid =>
      tripId > 0 &&
      collaborationUuid(groupId) &&
      collaborationUuid(sharedId) &&
      (localKind == SharedKind.task
          ? validPackingId(localId)
          : RegExp(r'^[1-9][0-9]{0,18}$').hasMatch(localId) &&
                int.tryParse(localId) != null) &&
      RegExp(r'^[a-f0-9]{64}$').hasMatch(baseDigest);
  SharedLinkBinding withDigest(String digest) => SharedLinkBinding(
    tripId: tripId,
    groupId: groupId,
    localKind: localKind,
    localId: localId,
    sharedId: sharedId,
    baseDigest: digest,
  );
}

abstract interface class SharedLinkStore
    implements
        CollaborationStore,
        TripStore,
        ItineraryStore,
        FinanceStore,
        FinanceAuxStore,
        PackingStore {
  Future<T> collaborationLinkTransaction<T>(Future<T> Function() operation);
  Future<List<String>> listSharedLinkGroups(String account);
  Future<List<SharedLinkBinding>> listSharedLinks(String account, String group);
  Future<List<SharedLinkBinding>> listTripSharedLinks(int tripId);
  Future<void> saveSharedLink(String account, SharedLinkBinding binding);
  Future<void> deleteSharedLink(String account, String group, String sharedId);
  Future<void> clearSharedLinks(String account, String group);
}

class LinkedLocalRecord {
  LinkedLocalRecord.activity(ItineraryActivity value)
    : kind = SharedKind.activity,
      localId = value.id!.toString(),
      _value = value;
  LinkedLocalRecord.finance(FinanceEntry value)
    : kind = SharedKind.expense,
      localId = value.id!.toString(),
      _value = value;
  LinkedLocalRecord.packing(PackingItem value)
    : kind = SharedKind.task,
      localId = value.id,
      _value = value;
  final SharedKind kind;
  final String localId;
  final Object _value;
  String get key => '${kind.name}:$localId';
  SharedItem item(String sharedId) => switch (_value) {
    ItineraryActivity v => SharedProjection.activity(sharedId, v),
    FinanceEntry v => SharedProjection.finance(sharedId, v),
    PackingItem v => SharedProjection.packing(sharedId, v),
    _ => throw StateError('Registro inválido.'),
  };
}

enum LinkAction { unchanged, local, remote, conflict, detach }

class SharedLinkChange {
  const SharedLinkChange(this.binding, this.local, this.remote, this.action);
  final SharedLinkBinding binding;
  final SharedProjection? local, remote;
  final LinkAction action;
  static SharedLinkChange compare(
    SharedLinkBinding binding,
    SharedItem? local,
    SharedItem? remote,
  ) {
    final l = local == null ? null : SharedProjection.decode(local);
    final r = remote == null ? null : SharedProjection.decode(remote);
    final LinkAction action;
    if (l == null ||
        r == null ||
        l.item.kind != r.item.kind ||
        (l.item.kind == SharedKind.expense &&
            l.fields['kind'] != r.fields['kind'])) {
      action = LinkAction.detach; // No deletions propagated.
    } else if (l.digest == r.digest) {
      action = LinkAction.unchanged;
    } else if (l.digest == binding.baseDigest) {
      action = LinkAction.remote;
    } else if (r.digest == binding.baseDigest) {
      action = LinkAction.local;
    } else {
      action = LinkAction.conflict;
    }
    return SharedLinkChange(binding, l, r, action);
  }
}

class SharedLinkReview {
  SharedLinkReview._(this.workspace, this.local, this.bindings, this.reserved) {
    final remoteById = {for (final item in workspace.items) item.id: item};
    final bound = bindings.map((b) => b.sharedId).toSet();
    changes = [
      for (final b in bindings)
        SharedLinkChange.compare(
          b,
          local[b.localKey]?.item(b.sharedId),
          remoteById[b.sharedId],
        ),
    ];
    exports = [
      for (final r in local.values)
        if (!reserved.contains(r.key) &&
            SharedProjection.decode(r.item(_previewId)) != null)
          r,
    ];
    imports = [
      for (final item in workspace.items)
        if (!bound.contains(item.id) && SharedProjection.decode(item) != null)
          item,
    ];
  }
  static const _previewId = '00000000-0000-4000-8000-000000000000';
  final SharedWorkspace workspace;
  final Map<String, LinkedLocalRecord> local;
  final List<SharedLinkBinding> bindings;
  final Set<String> reserved;
  late final List<SharedLinkChange> changes;
  late final List<LinkedLocalRecord> exports;
  late final List<SharedItem> imports;
  SharedItem preview(LinkedLocalRecord r) => r.item(_previewId);
  String snapshot(Set<String> selectedExports) {
    final b = [...bindings]..sort((a, b) => a.sharedId.compareTo(b.sharedId));
    final keys = {...selectedExports, ...b.map((e) => e.localKey)}.toList()
      ..sort();
    return jsonEncode({
      'group': workspace.group.id,
      'revision': workspace.revision,
      'remote': workspace.items.map((e) => e.toJson()).toList(),
      'bindings': [
        for (final e in b) [e.sharedId, e.localKey, e.tripId, e.baseDigest],
      ],
      'local': [
        for (final key in keys)
          [key, local[key]?.item(_previewId).toJson(), reserved.contains(key)],
      ],
    });
  }
}

class SharedLinkResult {
  const SharedLinkResult(this.outgoing, this.imported, this.detached);
  final bool outgoing;
  final int imported, detached;
}

/// Authorize online before apply. The server rechecks revision/role on push.
/// Local changes, links and exact outgoing draft are committed atomically.
class SharedLinkService {
  const SharedLinkService(this.store);
  final SharedLinkStore store;
  Future<SharedLinkReview> review(
    String account,
    int tripId,
    SharedWorkspace workspace,
  ) async {
    if (!collaborationUuid(account) ||
        !collaborationUuid(workspace.group.id) ||
        !workspace.group.canEdit ||
        tripId <= 0 ||
        !validSharedItems(workspace.items)) {
      throw StateError(
        'O vínculo exige uma viagem e acesso de edição válidos.',
      );
    }
    final bindings = await store.listSharedLinks(account, workspace.group.id);
    if (bindings.any((b) => b.tripId != tripId || !b.valid)) {
      throw StateError('Este grupo está vinculado a outra viagem pessoal.');
    }
    final reserved = (await store.listTripSharedLinks(tripId))
        .map((b) => b.localKey)
        .toSet();
    final records = <LinkedLocalRecord>[
      for (final a in await store.listActivities(tripId))
        if (a.id != null) LinkedLocalRecord.activity(a),
      for (final e in await store.listFinance(tripId))
        if (e.id != null &&
            (e.kind == FinanceKind.expense || e.kind == FinanceKind.budget))
          LinkedLocalRecord.finance(e),
      for (final p in await store.listPacking(tripId))
        LinkedLocalRecord.packing(p),
    ];
    return SharedLinkReview._(
      workspace,
      {for (final r in records) r.key: r},
      bindings,
      reserved,
    );
  }

  /// On an authorized, freshly loaded workspace, reconcile previously
  /// consented linked records only. No new imports/exports, no detachments,
  /// no conflict resolution, and never over an existing outgoing draft.
  /// Returns null when there is nothing safe to do; caller offers manual review.
  Future<SharedLinkResult?> reconcileExisting({
    required String account,
    required SharedWorkspace fresh,
    required bool Function() current,
  }) async {
    if (!current() ||
        !fresh.group.canEdit ||
        await store.loadSharedDraft(account, fresh.group.id) != null) {
      return null;
    }
    final bindings = await store.listSharedLinks(account, fresh.group.id);
    if (!current() || bindings.isEmpty) return null;
    final tripId = bindings.first.tripId;
    final trips = await store.listTrips();
    if (!current()) return null;
    final matching = trips.where((t) => t.id == tripId).toList();
    if (matching.length != 1) return null;
    final trip = matching.single;
    final reviewed = await review(account, tripId, fresh);
    if (!current() ||
        reviewed.changes.any(
          (c) =>
              c.action == LinkAction.conflict || c.action == LinkAction.detach,
        )) {
      return null;
    }
    if (!reviewed.changes.any(
      (c) =>
          c.action != LinkAction.unchanged ||
          c.local!.digest != c.binding.baseDigest,
    )) {
      return null;
    }
    return apply(
      account: account,
      trip: trip,
      reviewed: reviewed,
      fresh: fresh,
      exports: const {},
      imports: const {},
      preferLocal: const {},
      current: current,
    );
  }

  Future<SharedLinkResult> apply({
    required String account,
    required Trip trip,
    required SharedLinkReview reviewed,
    required SharedWorkspace fresh,
    required Set<String> exports,
    required Set<String> imports,
    required Map<String, bool> preferLocal,
    required bool Function() current,
    Set<String> unlink = const {},
  }) async {
    final tripId = trip.id!;
    if (!current() ||
        fresh.group.id != reviewed.workspace.group.id ||
        !fresh.group.canEdit) {
      throw StateError('O acesso ao grupo mudou.');
    }
    return store.collaborationLinkTransaction(() async {
      final groupId = fresh.group.id;
      if (!current() || await store.loadSharedDraft(account, groupId) != null) {
        throw StateError(
          'Aguarde a sincronização pendente para revisar os vínculos.',
        );
      }
      final now = await review(account, tripId, fresh);
      if (!current() || now.snapshot(exports) != reviewed.snapshot(exports)) {
        throw StateError('O conteúdo mudou. Revise novamente.');
      }
      if (!now.exports.map((x) => x.key).toSet().containsAll(exports) ||
          !now.imports.map((x) => x.id).toSet().containsAll(imports) ||
          !now.bindings.map((x) => x.sharedId).toSet().containsAll(unlink)) {
        throw StateError('Seleção indisponível.');
      }
      final result = {for (final e in fresh.items) e.id: e};
      var pulled = 0, detached = 0;
      var outgoing = false;
      for (final change in now.changes) {
        if (!current()) throw StateError('A conta foi alterada.');
        final binding = change.binding;
        final action = unlink.contains(binding.sharedId)
            ? LinkAction.detach
            : change.action;
        switch (action) {
          case LinkAction.detach:
            await store.deleteSharedLink(account, groupId, binding.sharedId);
            detached++;
          case LinkAction.unchanged:
            if (binding.baseDigest != change.local!.digest) {
              await store.saveSharedLink(
                account,
                binding.withDigest(change.local!.digest),
              );
            }
          case LinkAction.local:
          case LinkAction.remote:
          case LinkAction.conflict:
            final choice = action == LinkAction.conflict
                ? preferLocal[binding.sharedId]
                : action == LinkAction.local;
            if (choice == null) {
              throw StateError('Escolha como resolver todos os conflitos.');
            }
            if (choice) {
              final local = change.local!;
              result[binding.sharedId] = local.item;
              outgoing = true;
              // Advance the common baseline only after a fresh server echo.
              // If the pending push is discarded, the local edit remains a local change.
            } else {
              final remote = change.remote!;
              await _save(trip, remote, now.local[binding.localKey]);
              pulled++;
              await store.saveSharedLink(
                account,
                binding.withDigest(remote.digest),
              );
            }
        }
      }
      for (final key in exports) {
        if (!current()) throw StateError('A conta foi alterada.');
        final record = now.local[key]!;
        final sharedId = collaborationId();
        final p = SharedProjection.decode(record.item(sharedId))!;
        result[sharedId] = p.item;
        outgoing = true;
        await store.saveSharedLink(
          account,
          SharedLinkBinding(
            tripId: tripId,
            groupId: groupId,
            localKind: record.kind,
            localId: record.localId,
            sharedId: sharedId,
            baseDigest: p.digest,
          ),
        );
      }
      for (final id in imports) {
        if (!current()) throw StateError('A conta foi alterada.');
        final p = SharedProjection.decode(result[id]!)!;
        final localId = await _save(trip, p, null);
        pulled++;
        await store.saveSharedLink(
          account,
          SharedLinkBinding(
            tripId: tripId,
            groupId: groupId,
            localKind: p.item.kind,
            localId: localId,
            sharedId: id,
            baseDigest: p.digest,
          ),
        );
      }
      if (!current()) throw StateError('A conta foi alterada.');
      if (outgoing) {
        final items = result.values.toList();
        if (!validSharedItems(items)) {
          throw StateError(
            'Limite de itens ou tamanho do espaço compartilhado excedido.',
          );
        }
        await store.saveSharedDraft(
          account,
          SharedDraft(
            groupId,
            collaborationId(),
            fresh.revision,
            fresh.items,
            items,
          ),
        );
      }
      if (!current()) throw StateError('A conta foi alterada.');
      return SharedLinkResult(outgoing, pulled, detached);
    });
  }

  Future<String> _save(
    Trip trip,
    SharedProjection p,
    LinkedLocalRecord? old,
  ) async {
    final id = trip.id!;
    if (old != null && old.kind != p.item.kind) {
      throw StateError('Tipo incompatível.');
    }
    switch (p.item.kind) {
      case SharedKind.activity:
        if (!isWithinTrip(trip, p.item.day!)) {
          throw StateError('Há uma atividade fora das datas da sua viagem.');
        }
        final saved = await store.saveActivity(
          p.toActivity(id, old?._value as ItineraryActivity?),
        );
        if (SharedProjection.decode(
              SharedProjection.activity(p.item.id, saved),
            )!.digest !=
            p.digest) {
          throw StateError('Não foi possível preservar a atividade.');
        }
        return saved.id!.toString();
      case SharedKind.expense:
        final value = p.toFinance(id, old?._value as FinanceEntry?);
        final draftKey = financeDraftKey(value.kind, value.id);
        final draft = await store.loadFinanceAux(id, draftKey);
        if (draft != null && old != null) {
          throw StateError(
            'Conclua ou descarte o rascunho financeiro pessoal antes de receber a alteração.',
          );
        }
        final saved = await store.saveFinance(value);
        // Importing a new estimate must not delete an unrelated unfinished form.
        if (draft != null) await store.saveFinanceAux(id, draftKey, draft);
        if (SharedProjection.decode(SharedProjection.finance(p.item.id, saved))!
                .digest !=
            p.digest) {
          throw StateError('Não foi possível preservar o valor previsto.');
        }
        return saved.id!.toString();
      case SharedKind.task:
        final value = p.toPacking(old?._value as PackingItem?);
        await store.savePacking(id, value, editing: old != null);
        if (SharedProjection.decode(SharedProjection.packing(p.item.id, value))!
                .digest !=
            p.digest) {
          throw StateError('Não foi possível preservar a bagagem.');
        }
        return value.id;
    }
  }
}
