import 'dart:math';
import 'dart:typed_data';

import 'trips.dart';

const diaryPhotoLimit = 6 * 1024 * 1024;
const diaryThumbnailLimit = 256 * 1024;
const diaryTripLimit = 96 * 1024 * 1024;
const diaryEntryLimit = 500;
const diaryPhotosPerEntry = 12;

enum MemoryKind {
  moment('Memória'),
  attraction('Passeio'),
  food('Gastronomia'),
  lodging('Hospedagem'),
  transport('Deslocamento'),
  reflection('Reflexão');

  const MemoryKind(this.label);
  final String label;
}

String diaryId() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256),
  ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
}

bool validDiaryId(String id) => RegExp(r'^[a-f0-9]{32}$').hasMatch(id);

class DiaryEntry {
  const DiaryEntry({
    required this.id,
    required this.tripId,
    required this.day,
    required this.title,
    this.kind = MemoryKind.moment,
    this.story = '',
    this.place = '',
    this.rating,
    this.favorite = false,
  });

  final String id;
  final int tripId;
  final String day;
  final String title;
  final MemoryKind kind;
  final String story;
  final String place;
  final int? rating;
  final bool favorite;

  DiaryEntry withFavorite(bool value) => DiaryEntry(
    id: id,
    tripId: tripId,
    day: day,
    title: title,
    kind: kind,
    story: story,
    place: place,
    rating: rating,
    favorite: value,
  );

  String? validate() {
    if (!validDiaryId(id) || tripId <= 0 || parseCivilDate(day) == null) {
      return 'Viagem ou data inválida.';
    }
    if (title.trim().isEmpty || title.length > 120) {
      return 'Informe um título de até 120 caracteres.';
    }
    if (story.length > 8000 ||
        place.length > 200 ||
        (rating != null && (rating! < 1 || rating! > 5))) {
      return 'Confira relato, local e avaliação.';
    }
    return null;
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'tripId': tripId,
    'day': day,
    'title': title,
    'kind': kind.name,
    'story': story,
    'place': place,
    'rating': rating,
    'favorite': favorite,
  };

  factory DiaryEntry.fromJson(Map<String, dynamic> json) => DiaryEntry(
    id: json['id'] as String,
    tripId: json['tripId'] as int,
    day: json['day'] as String,
    title: json['title'] as String,
    kind: MemoryKind.values.byName(json['kind'] as String),
    story: json['story'] as String,
    place: json['place'] as String,
    rating: json['rating'] as int?,
    favorite: json['favorite'] as bool,
  );

  String shareText() => [
    title,
    formatDate(day),
    kind.label,
    if (place.isNotEmpty) place,
    if (rating != null) 'Avaliação: $rating/5',
    if (story.isNotEmpty) story,
  ].join('\n');
}

class DiaryPhoto {
  const DiaryPhoto(this.id, this.thumbnail, this.size);
  final String id;
  final Uint8List thumbnail;
  final int size;
}

class DiaryPhotoInput {
  const DiaryPhotoInput(this.id, this.bytes, this.thumbnail);
  final String id;
  final Uint8List bytes;
  final Uint8List thumbnail;
  bool get valid =>
      validDiaryId(id) &&
      bytes.length >= 4 &&
      bytes.length <= diaryPhotoLimit &&
      bytes[0] == 255 &&
      bytes[1] == 216 &&
      bytes[bytes.length - 2] == 255 &&
      bytes.last == 217 &&
      thumbnail.length >= 8 &&
      thumbnail.length <= diaryThumbnailLimit &&
      thumbnail[0] == 137 &&
      thumbnail[1] == 80 &&
      thumbnail[2] == 78 &&
      thumbnail[3] == 71;
}

class DiarySummary {
  DiarySummary(List<DiaryEntry> entries, this.photos, this.bytes)
    : memories = entries.length,
      favorites = entries.where((e) => e.favorite).length,
      recordedDays = entries.map((e) => e.day).toSet().length,
      rated = entries.where((e) => e.rating != null).length,
      totalRating = entries.fold(0, (sum, e) => sum + (e.rating ?? 0));

  final int memories;
  final int favorites;
  final int recordedDays;
  final int rated;
  final int totalRating;
  final int photos;
  final int bytes;

  double? get average => rated == 0 ? null : totalRating / rated;
}

List<DiaryEntry> filterDiary(
  List<DiaryEntry> entries,
  String query, {
  bool favorites = false,
  MemoryKind? kind,
}) {
  final needle = normalizedSearch(query);
  return entries
      .where(
        (e) =>
            (!favorites || e.favorite) &&
            (kind == null || e.kind == kind) &&
            normalizedSearch('${e.title} ${e.place} ${e.story}')
                .contains(needle),
      )
      .toList()
    ..sort((a, b) {
      final day = b.day.compareTo(a.day);
      return day == 0 ? b.id.compareTo(a.id) : day;
    });
}

abstract interface class DiaryStore {
  Future<List<DiaryEntry>> listDiary(int tripId);
  Future<void> saveDiary(DiaryEntry entry, {required bool editing});
  Future<void> deleteDiary(int tripId, String entryId);
  Future<List<DiaryPhoto>> listDiaryPhotos(int tripId, String entryId);
  Future<Uint8List> readDiaryPhoto(int tripId, String entryId, String photoId);
  Future<void> addDiaryPhoto(int tripId, String entryId, DiaryPhotoInput photo);
  Future<void> deleteDiaryPhoto(int tripId, String entryId, String photoId);
  Future<DiarySummary> diarySummary(int tripId);
}
