import 'dart:convert';
import 'dart:math';

import 'trips.dart';

enum SharedKind {
  activity('Roteiro'),
  task('Checklist'),
  expense('Despesa');

  const SharedKind(this.label);
  final String label;
}

String collaborationId() {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final s = bytes.map((n) => n.toRadixString(16).padLeft(2, '0')).join();
  return '${s.substring(0, 8)}-${s.substring(8, 12)}-${s.substring(12, 16)}-${s.substring(16, 20)}-${s.substring(20)}';
}

bool collaborationUuid(String value) =>
    RegExp(r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$')
        .hasMatch(value);

class SharedItem {
  const SharedItem({
    required this.id,
    required this.kind,
    required this.title,
    this.day,
    this.detail = '',
    this.done = false,
  });
  final String id;
  final SharedKind kind;
  final String title;
  final String? day;
  final String detail;
  final bool done;

  bool get valid =>
      collaborationUuid(id) &&
      title.trim().isNotEmpty &&
      title.length <= 120 &&
      detail.length <= 500 &&
      (day == null || parseCivilDate(day!) != null);

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind.name,
    'title': title,
    'day': day,
    'detail': detail,
    'done': done,
  };
  factory SharedItem.fromJson(Map<String, dynamic> json) => SharedItem(
    id: json['id'] as String,
    kind: SharedKind.values.byName(json['kind'] as String),
    title: json['title'] as String,
    day: json['day'] as String?,
    detail: json['detail'] as String,
    done: json['done'] as bool,
  );
}

List<SharedItem> readSharedItems(Object? raw) => (raw as List)
    .map((item) => SharedItem.fromJson(Map<String, dynamic>.from(item as Map)))
    .toList();

bool validSharedItems(List<SharedItem> items) =>
    items.length <= 200 &&
    items.every((i) => i.valid) &&
    items.map((i) => i.id).toSet().length == items.length &&
    utf8.encode(jsonEncode(items.map((i) => i.toJson()).toList())).length <=
        100000;

class SharedGroup {
  const SharedGroup(this.id, this.title, this.role);
  final String id;
  final String title;
  final String role;
  bool get canEdit => role == 'owner' || role == 'editor';
  bool get isOwner => role == 'owner';
  factory SharedGroup.fromJson(Map<String, dynamic> json) => SharedGroup(
    json['id'] as String,
    json['title'] as String,
    json['role'] as String,
  );
}

class SharedWorkspace {
  const SharedWorkspace(this.group, this.revision, this.items, this.members);
  final SharedGroup group;
  final int revision;
  final List<SharedItem> items;
  final List<Map<String, dynamic>> members;

  factory SharedWorkspace.fromJson(Map<String, dynamic> json) {
    final items = readSharedItems(json['items']);
    final group = SharedGroup.fromJson(json);
    final revision = json['revision'] as int;
    if (!validSharedItems(items) ||
        !collaborationUuid(group.id) ||
        revision < 0 ||
        !const ['owner', 'editor', 'viewer'].contains(group.role)) {
      throw const FormatException('Espaço inválido');
    }
    return SharedWorkspace(
      group,
      revision,
      items,
      (json['members'] as List)
          .map((m) => Map<String, dynamic>.from(m as Map))
          .toList(),
    );
  }
}

class SharedDraft {
  const SharedDraft(
    this.groupId,
    this.operation,
    this.revision,
    this.base,
    this.items,
  );
  final String groupId;
  final String operation;
  final int revision;
  final List<SharedItem> base;
  final List<SharedItem> items;

  bool get valid =>
      collaborationUuid(groupId) &&
      collaborationUuid(operation) &&
      revision >= 0 &&
      validSharedItems(base) &&
      validSharedItems(items);
  Map<String, Object?> toJson() => {
    'group': groupId,
    'operation': operation,
    'baseRevision': revision,
    'base': base.map((i) => i.toJson()).toList(),
    'items': items.map((i) => i.toJson()).toList(),
  };
  Map<String, Object?> pushArgs() => {
    'group': groupId,
    'operation': operation,
    'base': revision,
    'items': items.map((i) => i.toJson()).toList(),
  };
  factory SharedDraft.fromJson(Map<String, dynamic> json) => SharedDraft(
    json['group'] as String,
    json['operation'] as String,
    json['baseRevision'] as int,
    readSharedItems(json['base']),
    readSharedItems(json['items']),
  );
}

String? _value(SharedItem? item) =>
    item == null ? null : jsonEncode(item.toJson());

class SharedConflict {
  const SharedConflict(this.id, this.local, this.remote);
  final String id;
  final SharedItem? local;
  final SharedItem? remote;
}

class SharedMerge {
  const SharedMerge(this.items, this.conflicts);
  final List<SharedItem> items;
  final List<SharedConflict> conflicts;
}

/// Three-way, per item. A delete vs an edit is a conflict, not data loss.
SharedMerge mergeShared(
  List<SharedItem> base,
  List<SharedItem> local,
  List<SharedItem> remote,
) {
  final b = {for (final i in base) i.id: i};
  final l = {for (final i in local) i.id: i};
  final r = {for (final i in remote) i.id: i};
  final ids = {...r.keys, ...l.keys, ...b.keys};
  final result = <SharedItem>[];
  final conflicts = <SharedConflict>[];
  for (final id in ids) {
    final original = _value(b[id]),
        mine = _value(l[id]),
        theirs = _value(r[id]);
    if (mine != original && theirs != original && mine != theirs) {
      conflicts.add(SharedConflict(id, l[id], r[id]));
    } else {
      final selected = mine != original ? l[id] : r[id];
      if (selected != null) result.add(selected);
    }
  }
  return SharedMerge(result, conflicts);
}

abstract interface class CollaborationStore {
  Future<SharedDraft?> loadSharedDraft(String account, String group);
  Future<List<String>> listSharedDraftGroups(String account);
  Future<void> saveSharedDraft(String account, SharedDraft draft);
  Future<void> clearSharedDraft(String account, String group);
}
