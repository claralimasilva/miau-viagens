import 'package:flutter/services.dart' show MethodChannel;

import 'diary.dart';
import 'trips.dart';

/// Streams an explicitly requested, complete diary export to Android. Each photo
/// is read individually from the authorized trip's existing local store.
class DiaryPdfExport {
  const DiaryPdfExport();
  static const _channel = MethodChannel('br.com.miau.viagens/diary-pdf');

  Future<void> share({
    required Trip trip,
    required DiaryStore store,
    required List<DiaryEntry> entries,
    required DiarySummary summary,
    required String introduction,
    bool saveLocal = false,
    required bool Function() active,
    required void Function(int done, int total) progress,
  }) async {
    final tripId = trip.id;
    if (tripId == null ||
        entries.length != summary.memories ||
        entries.length > diaryEntryLimit ||
        entries.any(
          (entry) => entry.tripId != tripId || entry.validate() != null,
        )) {
      throw StateError('Diário indisponível.');
    }
    final id = diaryId();
    var done = 0;
    final total = entries.length + summary.photos;
    void check() {
      if (!active()) throw StateError('Exportação cancelada.');
    }

    try {
      check();
      await _channel.invokeMethod<void>('begin', {
        'id': id,
        'introduction': introduction,
        'entries': entries.length,
        'photos': summary.photos,
      });
      final ordered = [...entries]
        ..sort((a, b) {
          final day = a.day.compareTo(b.day);
          return day == 0 ? a.id.compareTo(b.id) : day;
        });
      for (final entry in ordered) {
        check();
        final photos = await store.listDiaryPhotos(tripId, entry.id);
        if (photos.length > diaryPhotosPerEntry ||
            photos.any(
              (p) =>
                  !validDiaryId(p.id) ||
                  p.size <= 0 ||
                  p.size > diaryPhotoLimit + diaryThumbnailLimit,
            ) ||
            photos.map((p) => p.id).toSet().length != photos.length) {
          throw StateError('Fotografia indisponível.');
        }
        check();
        await _channel.invokeMethod<void>('entry', {
          'id': id,
          'title': entry.title,
          'text': [
            formatDate(entry.day),
            entry.kind.label,
            if (entry.place.isNotEmpty) entry.place,
            if (entry.favorite) 'Memória favorita',
            if (entry.rating != null) 'Avaliação: ${entry.rating}/5',
            if (entry.story.isNotEmpty) entry.story,
          ].join('\n\n'),
          'photos': photos.length,
        });
        progress(++done, total);
        for (final photo in photos) {
          check();
          final bytes = await store.readDiaryPhoto(tripId, entry.id, photo.id);
          if (bytes.length > diaryPhotoLimit ||
              bytes.length < 4 ||
              bytes[0] != 255 ||
              bytes[1] != 216 ||
              bytes[bytes.length - 2] != 255 ||
              bytes.last != 217) {
            throw StateError('Fotografia indisponível.');
          }
          check();
          await _channel.invokeMethod<void>('photo', {
            'id': id,
            'bytes': bytes,
          });
          progress(++done, total);
        }
      }
      check();
      if (done != total) {
        throw StateError('O diário mudou durante a exportação.');
      }
      await _channel.invokeMethod<void>('finish', {
        'id': id,
        'saveLocal': saveLocal,
      });
    } catch (_) {
      try {
        await _channel.invokeMethod<void>('cancel', {'id': id});
      } catch (_) {
        // The platform also clears failed sessions and reaps expired files.
      }
      rethrow;
    }
  }
}
