import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miau_viagens/diary.dart';
import 'package:miau_viagens/diary_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('br.com.miau.viagens/diary-photos');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('diary uses dedicated native photo and thumbnail maker', () async {
    final photo = Uint8List(2 * 1024 * 1024);
    photo[0] = 255;
    photo[1] = 216;
    photo[photo.length - 2] = 255;
    photo[photo.length - 1] = 217;
    final thumbnail = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10]);
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'pickPhoto');
      return {'photo': photo, 'thumbnail': thumbnail};
    });
    final selected = await const DiaryBridge().pick();
    expect(selected!.valid, isTrue);
    expect(selected.bytes.length, photo.length);
    expect(selected.thumbnail, thumbnail);
    expect(
      diaryTripLimit >=
          diaryPhotosPerEntry * (diaryPhotoLimit + diaryThumbnailLimit),
      isTrue,
    );
  });

  test('cancel and malformed native input preserve existing photos', () async {
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    expect(await const DiaryBridge().pick(), isNull);
    messenger.setMockMethodCallHandler(channel, (_) async => {'photo': 'bad'});
    await expectLater(const DiaryBridge().pick(), throwsFormatException);
    messenger.setMockMethodCallHandler(channel, (_) async {
      final tooLarge = Uint8List(diaryPhotoLimit + 1);
      tooLarge[0] = 255;
      tooLarge[1] = 216;
      tooLarge[tooLarge.length - 2] = 255;
      tooLarge[tooLarge.length - 1] = 217;
      return {
        'photo': tooLarge,
        'thumbnail': Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10]),
      };
    });
    await expectLater(const DiaryBridge().pick(), throwsFormatException);
  });
}
