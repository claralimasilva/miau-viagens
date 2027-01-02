import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_viagens/diary.dart';
import 'package:miau_viagens/diary_page.dart';
import 'package:miau_viagens/trips.dart';

class FakeDiary implements DiaryStore {
  final entries = <DiaryEntry>[];
  @override
  Future<List<DiaryEntry>> listDiary(int tripId) async => List.of(entries);
  @override
  Future<void> saveDiary(DiaryEntry entry, {required bool editing}) async {
    entries.removeWhere((e) => e.id == entry.id);
    entries.add(entry);
  }

  @override
  Future<void> deleteDiary(int tripId, String id) async {
    entries.removeWhere((e) => e.id == id);
  }

  @override
  Future<List<DiaryPhoto>> listDiaryPhotos(int tripId, String id) async => [];
  @override
  Future<Uint8List> readDiaryPhoto(
    int tripId,
    String id,
    String photoId,
  ) async => Uint8List(0);
  @override
  Future<void> addDiaryPhoto(
    int tripId,
    String id,
    DiaryPhotoInput photo,
  ) async {}
  @override
  Future<void> deleteDiaryPhoto(int tripId, String id, String photoId) async {}
  @override
  Future<DiarySummary> diarySummary(int tripId) async =>
      DiarySummary(entries, 0, 0);
}

void main() {
  testWidgets('diary shows real retrospective at 320dp / 2x', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final store = FakeDiary();
    store.entries.add(
      DiaryEntry(
        id: diaryId(),
        tripId: 1,
        day: '2027-01-01',
        title: 'Museu',
        rating: 4,
        favorite: true,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: DiaryPage(
          trip: const Trip(
            id: 1,
            title: 'Viagem',
            destination: 'Lisboa',
            country: 'Portugal',
            kind: TripKind.international,
            status: TripStatus.planning,
          ),
          store: store,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 memória(s) · 0 foto(s)'), findsOneWidget);
    final retrospective = find.text('Retrospectiva da viagem');
    await tester.ensureVisible(retrospective);
    await tester.tap(retrospective);
    await tester.pumpAndSettle();
    expect(find.text('Sua viagem em registros reais'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('4.0 de 5 (1 avaliação(ões))'),
      120,
    );
    expect(find.text('4.0 de 5 (1 avaliação(ões))'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
