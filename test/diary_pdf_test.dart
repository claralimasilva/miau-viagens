import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miau_viagens/diary.dart';
import 'package:miau_viagens/diary_pdf.dart';
import 'package:miau_viagens/trips.dart';

import 'diary_widget_test.dart' show FakeDiary;

class _Album extends FakeDiary {
  final photoId = diaryId();
  bool corrupt = false;
  int reads = 0;
  @override
  Future<List<DiaryPhoto>> listDiaryPhotos(int tripId, String entryId) async =>
      [DiaryPhoto(photoId, Uint8List(8), 12)];
  @override
  Future<Uint8List> readDiaryPhoto(
    int tripId,
    String entryId,
    String id,
  ) async {
    reads++;
    return Uint8List.fromList(corrupt ? [0, 1] : [255, 216, 255, 217]);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('br.com.miau.viagens/diary-pdf');
  const trip = Trip(
    id: 1,
    title: 'Viagem',
    destination: 'Lisboa',
    country: 'Portugal',
    kind: TripKind.international,
    status: TripStatus.completed,
  );
  final entries = [
    DiaryEntry(
      id: diaryId(),
      tripId: 1,
      day: '2027-01-03',
      title: 'Museu',
      story: 'Descrição com acentos: ç, ó, ã.',
    ),
    DiaryEntry(
      id: diaryId(),
      tripId: 1,
      day: '2027-01-02',
      title: 'Chegada',
      favorite: true,
    ),
  ];
  final methods = <MethodCall>[];
  setUp(() {
    methods.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          methods.add(call);
          return null;
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Future<void> export(
    _Album store, {
    bool Function()? active,
    bool saveLocal = false,
  }) => const DiaryPdfExport().share(
    trip: trip,
    store: store,
    entries: entries,
    summary: DiarySummary(entries, 2, 24),
    introduction: 'Retrospectiva: viagem',
    saveLocal: saveLocal,
    active: active ?? () => true,
    progress: (_, _) {},
  );

  test('all entries, all photos, chronological order, one finish', () async {
    final store = _Album();
    await export(store);
    expect(methods.map((c) => c.method), [
      'begin',
      'entry',
      'photo',
      'entry',
      'photo',
      'finish',
    ]);
    final texts = methods.where((c) => c.method == 'entry').toList();
    expect(texts.first.arguments['title'], 'Chegada');
    expect(texts.last.arguments['text'], contains('ç, ó, ã.'));
    expect(store.reads, 2);
  });

  test('direct local export requests Android document save', () async {
    await export(_Album(), saveLocal: true);
    expect(methods.last.method, 'finish');
    expect(methods.last.arguments['saveLocal'], isTrue);
  });

  test('invalid photo aborts without finish', () async {
    final store = _Album()..corrupt = true;
    await expectLater(export(store), throwsStateError);
    expect(methods.map((c) => c.method), ['begin', 'entry', 'cancel']);
  });

  test('cancellation between files never shares', () async {
    final store = _Album();
    await expectLater(
      export(store, active: () => store.reads == 0),
      throwsStateError,
    );
    expect(methods.map((c) => c.method), ['begin', 'entry', 'cancel']);
  });
}
