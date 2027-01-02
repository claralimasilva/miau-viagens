import 'dart:convert';

import 'collaboration.dart';

/// Maximum time a last verified group may be read without a new authorization.
/// The device cannot learn about access revocations while it is offline.
const sharedCacheMaxAge = Duration(days: 7);
const sharedCacheMaxBytes = 256 * 1024;

/// An encrypted local replica, not a source of permission to edit or send.
abstract interface class CollaborationCacheStore {
  Future<SharedCacheEntry?> loadSharedCache(String account, String group);
  Future<void> saveSharedCache(String account, SharedCacheEntry entry);
  Future<List<SharedCacheEntry>> listSharedCache(String account);
  Future<List<String>> listSharedCacheGroups(String account);
  Future<void> clearSharedCache(String account, {String? group});
}

final _sessionKey = RegExp(r'^[A-Za-z0-9_-]{43}$');

bool validCollaborationSessionKey(String value) => _sessionKey.hasMatch(value);

bool validSharedGroup(SharedGroup group) =>
    collaborationUuid(group.id) &&
    group.title.trim().isNotEmpty &&
    group.title.length <= 120 &&
    const ['owner', 'editor', 'viewer'].contains(group.role);

List<SharedGroup> verifiedSharedGroups(Map<String, dynamic> json) {
  final raw = json['groups'];
  if (raw is! List || raw.length > 80) {
    throw const FormatException('Lista compartilhada inválida.');
  }
  final groups = raw
      .map((row) => SharedGroup.fromJson(Map<String, dynamic>.from(row as Map)))
      .toList();
  if (!groups.every(validSharedGroup) ||
      groups.map((group) => group.id).toSet().length != groups.length) {
    throw const FormatException('Lista compartilhada inválida.');
  }
  return groups;
}

class SharedCacheEntry {
  const SharedCacheEntry(this.workspace, this.verifiedAt, this.sessionKey);

  final SharedWorkspace workspace;
  final DateTime verifiedAt;

  /// Non-secret, random identity of the local sign-in. Refresh keeps this
  /// value; a fresh sign-in (even to the same account) uses a new value.
  final String sessionKey;

  Map<String, Object?> toJson() => {
    'version': 1,
    'session': sessionKey,
    'verifiedAt': verifiedAt.toUtc().millisecondsSinceEpoch,
    'workspace': {
      'id': workspace.group.id,
      'title': workspace.group.title,
      'role': workspace.group.role,
      'revision': workspace.revision,
      'items': workspace.items.map((item) => item.toJson()).toList(),
      'members': [
        for (final member in workspace.members)
          {'id': member['id'], 'name': member['name'], 'role': member['role']},
      ],
    },
  };

  bool get valid {
    final group = workspace.group;
    final members = workspace.members;
    if (!validSharedGroup(group) ||
        !validCollaborationSessionKey(sessionKey) ||
        workspace.revision < 0 ||
        workspace.revision > 2147483647 ||
        verifiedAt.millisecondsSinceEpoch <= 0 ||
        verifiedAt.year > 2200 ||
        !validSharedItems(workspace.items) ||
        members.length > 50) {
      return false;
    }
    final ids = <String>{};
    for (final member in members) {
      final id = member['id'], name = member['name'], role = member['role'];
      if (id is! String ||
          !collaborationUuid(id) ||
          !ids.add(id) ||
          name is! String ||
          name.trim().isEmpty ||
          name.length > 80 ||
          !const ['editor', 'viewer'].contains(role)) {
        return false;
      }
    }
    return utf8.encode(jsonEncode(toJson())).length <= sharedCacheMaxBytes;
  }

  factory SharedCacheEntry.fromJson(Map<String, dynamic> json) {
    if (json['version'] != 1 ||
        json['verifiedAt'] is! int ||
        json['session'] is! String ||
        utf8.encode(jsonEncode(json)).length > sharedCacheMaxBytes) {
      throw const FormatException('Cópia compartilhada inválida.');
    }
    final entry = SharedCacheEntry(
      SharedWorkspace.fromJson(
        Map<String, dynamic>.from(json['workspace'] as Map),
      ),
      DateTime.fromMillisecondsSinceEpoch(
        json['verifiedAt'] as int,
        isUtc: true,
      ),
      json['session'] as String,
    );
    if (!entry.valid) {
      throw const FormatException('Cópia compartilhada inválida.');
    }
    return entry;
  }

  bool usableAt(DateTime now, String currentSessionKey) {
    if (!valid || sessionKey != currentSessionKey) return false;
    final age = now.toUtc().difference(verifiedAt.toUtc());
    return !age.isNegative && age <= sharedCacheMaxAge;
  }
}
