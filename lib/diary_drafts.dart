import 'dart:async';
import 'dart:convert';

import 'diary.dart';
import 'trips.dart';

/// Diary implementations must encrypt this payload before persisting it.
/// The scope is the exact trip and edit ID (null = a new diary entry).
/// Final save and draft removal belong to the SAME local transaction.
abstract interface class DiaryDraftStore {
  Future<Map<String, dynamic>?> loadDiaryDraft(int tripId, String? entryId);
  Future<void> saveDiaryDraft(
    int tripId,
    String? entryId,
    Map<String, dynamic> fields,
  );
  Future<void> finishDiaryDraft(
    int tripId,
    String? entryId,
    Future<void> Function() commit,
  );
}

const diaryDraftLimit = 256 * 1024;
const _fieldNames = {
  'title': 'Título',
  'date': 'Data',
  'place': 'Local',
  'story': 'Relato',
  'kind': 'Categoria',
  'rating': 'Avaliação',
  'favorite': 'Favorito',
};

/// The raw form is deliberately independent of DiaryEntry.validate(): a user
/// can recover incomplete dates, whitespace and other still-invalid input.
class DiaryDraftFields {
  const DiaryDraftFields({
    required this.title,
    required this.date,
    required this.place,
    required this.story,
    required this.kind,
    required this.rating,
    required this.favorite,
  });

  factory DiaryDraftFields.fromEntry(DiaryEntry entry) => DiaryDraftFields(
    title: entry.title,
    date: formatDate(entry.day),
    place: entry.place,
    story: entry.story,
    kind: entry.kind,
    rating: entry.rating,
    favorite: entry.favorite,
  );

  final String title, date, place, story;
  final MemoryKind kind;
  final int? rating;
  final bool favorite;

  Map<String, dynamic> toJson() => {
    'title': title,
    'date': date,
    'place': place,
    'story': story,
    'kind': kind.name,
    'rating': rating,
    'favorite': favorite,
  };

  factory DiaryDraftFields.fromJson(Map<String, dynamic> json) {
    if (json.length != _fieldNames.length ||
        !_fieldNames.keys.every(json.containsKey)) {
      throw const FormatException('Campos de rascunho inválidos.');
    }
    final value = DiaryDraftFields(
      title: json['title'] as String,
      date: json['date'] as String,
      place: json['place'] as String,
      story: json['story'] as String,
      kind: MemoryKind.values.byName(json['kind'] as String),
      rating: json['rating'] as int?,
      favorite: json['favorite'] as bool,
    );
    if (value.rating != null && (value.rating! < 1 || value.rating! > 5)) {
      throw const FormatException('Avaliação do rascunho inválida.');
    }
    return value;
  }
}

class DiaryDraftSnapshot {
  const DiaryDraftSnapshot({
    required this.tripId,
    required this.id,
    required this.editId,
    required this.fields,
    this.baseline,
  });

  final int tripId;
  final String id;
  final String? editId;
  final DiaryDraftFields fields;
  final DiaryDraftFields? baseline;

  Map<String, dynamic> toJson() => {
    'version': 1,
    'tripId': tripId,
    'id': id,
    'editId': editId,
    'fields': fields.toJson(),
    'baseline': baseline?.toJson(),
  };

  Map<String, dynamic> checkedJson() {
    _checkScope(tripId, editId);
    final json = toJson();
    _checkSize(json);
    return json;
  }

  void _checkScope(int expectedTripId, String? expectedEditId) {
    if (tripId <= 0 ||
        tripId != expectedTripId ||
        !validDiaryId(id) ||
        editId != expectedEditId ||
        (editId != null && (editId != id || !validDiaryId(editId!))) ||
        ((editId == null) != (baseline == null))) {
      throw const FormatException('Escopo do rascunho inválido.');
    }
  }

  static void _checkSize(Map<String, dynamic> json) {
    if (utf8.encode(jsonEncode(json)).length > diaryDraftLimit) {
      throw const FormatException('Rascunho muito grande.');
    }
  }

  factory DiaryDraftSnapshot.fromJson(
    Map<String, dynamic> json, {
    required int tripId,
    required String? editId,
  }) {
    _checkSize(json);
    if (json['version'] != 1 ||
        json.length != 6 ||
        !const [
          'tripId',
          'id',
          'editId',
          'fields',
          'baseline',
        ].every(json.containsKey)) {
      throw const FormatException('Versão de rascunho inválida.');
    }
    final rawBase = json['baseline'];
    final snapshot = DiaryDraftSnapshot(
      tripId: json['tripId'] as int,
      id: json['id'] as String,
      editId: json['editId'] as String?,
      fields: DiaryDraftFields.fromJson(
        Map<String, dynamic>.from(json['fields'] as Map),
      ),
      baseline: rawBase == null
          ? null
          : DiaryDraftFields.fromJson(
              Map<String, dynamic>.from(rawBase as Map),
            ),
    );
    snapshot._checkScope(tripId, editId);
    return snapshot;
  }

  /// Rebase edits on the exact current saved entry. A field changed only in
  /// the saved version (e.g. a favorite toggled on the list) is preserved.
  /// Concurrent differing changes require explicit review before the editor
  /// can write a rebased snapshot or replace the saved record.
  DiaryDraftRecovery recover(DiaryEntry? current) {
    if (editId == null && current == null) {
      return DiaryDraftRecovery(fields, null, const []);
    }
    if (current == null ||
        current.tripId != tripId ||
        current.id != editId ||
        baseline == null) {
      throw const FormatException('Memória original inválida.');
    }
    final fresh = DiaryDraftFields.fromEntry(current);
    final before = baseline!.toJson();
    final draft = fields.toJson();
    final live = fresh.toJson();
    final merged = <String, dynamic>{};
    final conflicts = <String>[];
    for (final key in _fieldNames.keys) {
      final b = before[key], d = draft[key], c = live[key];
      if (d == b) {
        merged[key] = c;
      } else {
        merged[key] = d;
        if (c != b && c != d) conflicts.add(_fieldNames[key]!);
      }
    }
    return DiaryDraftRecovery(
      DiaryDraftFields.fromJson(merged),
      fresh,
      List.unmodifiable(conflicts),
    );
  }
}

class DiaryDraftRecovery {
  const DiaryDraftRecovery(this.fields, this.baseline, this.conflicts);
  final DiaryDraftFields fields;
  final DiaryDraftFields? baseline;
  final List<String> conflicts;
}

/// Queue immutable snapshots as soon as input changes. Only one encrypted
/// write is in flight; rapid changes coalesce to the newest pending snapshot.
/// Commit/discard drains all writes before the atomic persistence transition,
/// so a late async write can never recreate a draft after successful removal.
class DiaryDraftWriter {
  DiaryDraftWriter(this.store, this.tripId, this.editId, this.onStatus);

  final DiaryDraftStore store;
  final int tripId;
  final String? editId;
  final void Function() onStatus;
  Map<String, dynamic>? _pending;
  Future<void>? _writing;
  bool _failed = false;
  bool _finishing = false;
  bool _finished = false;

  bool get writing => _writing != null;
  bool get failed => _failed;

  void enqueue(DiaryDraftSnapshot snapshot) {
    if (_finishing || _finished) throw StateError('Rascunho encerrado.');
    snapshot._checkScope(tripId, editId);
    // The JSON contains only freshly allocated maps and immutable scalars.
    _pending = snapshot.checkedJson();
    _start();
  }

  void _start() {
    if (_writing != null || _pending == null) return;
    _writing = Future<void>.microtask(_drain).whenComplete(() {
      _writing = null;
      if (_pending != null) _start();
      onStatus();
    });
    onStatus();
  }

  Future<void> _drain() async {
    while (_pending != null) {
      final next = _pending!;
      _pending = null;
      try {
        await store.saveDiaryDraft(tripId, editId, next);
        _failed = false;
      } catch (_) {
        _failed = true;
      }
      onStatus();
    }
  }

  Future<void> _settle() async {
    while (_writing != null) {
      await _writing;
    }
  }

  /// Retry the newest complete snapshot before leaving or attempting a save.
  /// A failure keeps the editor open and never claims recovery is durable.
  Future<void> flush(DiaryDraftSnapshot snapshot) async {
    enqueue(snapshot);
    await _settle();
    if (_failed) throw StateError('Não foi possível guardar o rascunho.');
  }

  Future<void> finish(Future<void> Function() commit) async {
    if (_finishing || _finished) throw StateError('Rascunho encerrado.');
    _finishing = true;
    try {
      await _settle();
      await store.finishDiaryDraft(tripId, editId, commit);
      _finished = true;
    } finally {
      _finishing = false;
    }
  }
}
