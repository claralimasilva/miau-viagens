import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel;

import 'diary.dart';

class DiaryBridge {
  const DiaryBridge();

  Future<DiaryPhotoInput?> pick() async {
    const channel = MethodChannel('br.com.miau.viagens/diary-photos');
    final result = await channel.invokeMapMethod<String, Object?>('pickPhoto');
    if (result == null) return null;
    final bytes = result['photo'];
    final thumbnail = result['thumbnail'];
    if (bytes is! Uint8List || thumbnail is! Uint8List) {
      throw const FormatException('Foto inválida.');
    }
    final photo = DiaryPhotoInput(diaryId(), bytes, thumbnail);
    if (!photo.valid) throw const FormatException('Foto acima do limite.');
    return photo;
  }

  Future<void> share(String text, {Uint8List? photo}) =>
      const MethodChannel('br.com.miau.viagens/diary').invokeMethod<void>(
        'share',
        {'text': text, if (photo != null) 'photo': photo},
      );
}
