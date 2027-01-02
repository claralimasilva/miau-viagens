import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show MethodChannel;

import 'diary.dart';

class DiaryBridge {
  const DiaryBridge();

  Future<DiaryPhotoInput?> pick() async {
    const channel = MethodChannel('br.com.miau.viagens/covers');
    final bytes = await channel.invokeMethod<Uint8List>('pickCover');
    if (bytes == null) return null;
    if (bytes.length > diaryPhotoLimit) throw const FormatException();
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      final frame = await codec.getNextFrame();
      final image = frame.image;
      try {
        if (image.width > 1024 || image.height > 1024) {
          throw const FormatException();
        }
        final scale = 192 / (image.width > image.height ? image.width : image.height);
        final w = (image.width * scale).round().clamp(1,192).toInt();
        final h = (image.height * scale).round().clamp(1,192).toInt();
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder);
        canvas.drawImageRect(image,
          ui.Rect.fromLTWH(0,0,image.width.toDouble(),image.height.toDouble()),
          ui.Rect.fromLTWH(0,0,w.toDouble(),h.toDouble()),
          ui.Paint()..filterQuality=ui.FilterQuality.medium);
        final picture = recorder.endRecording();
        try {
          final thumbnail = await picture.toImage(w,h);
          try {
            final png = await thumbnail.toByteData(format:ui.ImageByteFormat.png);
            if (png == null) throw const FormatException();
            final result = DiaryPhotoInput(diaryId(),bytes,png.buffer.asUint8List(png.offsetInBytes,png.lengthInBytes));
            if (!result.valid) throw const FormatException();
            return result;
          } finally {thumbnail.dispose();}
        } finally {picture.dispose();}
      } finally {image.dispose();}
    } finally {codec.dispose();}
  }

  Future<void> share(String text,{Uint8List? photo}) =>
    const MethodChannel('br.com.miau.viagens/diary').invokeMethod<void>('share',{
      'text':text,if(photo!=null)'photo':photo,
    });
}
