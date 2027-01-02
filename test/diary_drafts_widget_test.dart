import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_viagens/diary.dart';
import 'package:miau_viagens/diary_drafts.dart';
import 'package:miau_viagens/diary_page.dart';
import 'package:miau_viagens/trips.dart';

import 'diary_widget_test.dart' show FakeDiary;
import 'diary_drafts_test.dart' show MemoryDiaryDrafts;

/// Draft and saved data survive the simulated widget/process recreation.
/// This is not cryptography or device process-death instrumentation.
class DraftDiary extends FakeDiary implements DiaryDraftStore {
  final memory = MemoryDiaryDrafts();
  bool failSave = false;
  @override
  Future<void> saveDiary(DiaryEntry entry, {required bool editing}) async {
    if (failSave) throw StateError('Synthetic DB failure');
    await super.saveDiary(entry, editing: editing);
  }

  @override
  Future<Map<String, dynamic>?> loadDiaryDraft(int tripId, String? entryId) =>
      memory.loadDiaryDraft(tripId, entryId);
  @override
  Future<void> saveDiaryDraft(
    int tripId,
    String? entryId,
    Map<String, dynamic> fields,
  ) => memory.saveDiaryDraft(tripId, entryId, fields);
  @override
  Future<void> finishDiaryDraft(
    int tripId,
    String? entryId,
    Future<void> Function() commit,
  ) => memory.finishDiaryDraft(tripId, entryId, commit);
}

const trip = Trip(
  id: 1,
  title: 'Viagem',
  destination: 'Lisboa',
  country: 'Portugal',
  kind: TripKind.international,
  status: TripStatus.planning,
);

Finder field(String label) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.labelText == label,
);
String value(WidgetTester tester, String label) =>
    tester.widget<TextField>(field(label)).controller!.text;

Future<void> tapVisible(
  WidgetTester tester,
  Finder finder, {
  double delta = 100,
}) async {
  await tester.scrollUntilVisible(
    finder.hitTestable(),
    delta,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  await tester.tap(finder.hitTestable());
  await tester.pumpAndSettle();
}

Future<void> typeVisible(WidgetTester tester, String label, String text) async {
  final target = field(label);
  await tester.scrollUntilVisible(
    target.hitTestable(),
    100,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  await tester.enterText(target, text);
  await tester.pumpAndSettle();
}

Future<void> home(WidgetTester tester, DraftDiary store) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.dark(),
      home: DiaryPage(trip: trip, store: store),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> newMemory(WidgetTester tester, DraftDiary store) async {
  await home(tester, store);
  await tapVisible(tester, find.widgetWithText(FilledButton, 'Nova memória'));
}

void main() {
  testWidgets(
    '320dp/2x: interrupted new diary recovers raw fields and same ID, save failure keeps draft',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final store = DraftDiary();
      await newMemory(tester, store);
      await typeVisible(tester, 'Título', '  Rascunho da viagem  ');
      await typeVisible(tester, 'Data (dd/mm/aaaa)', '31/02/2027');
      await typeVisible(tester, 'Local (opcional)', 'Lugar 🗺️');
      await typeVisible(
        tester,
        'Relato ou avaliação (opcional)',
        '  Relato ainda sendo escrito\n',
      );
      final draft = DiaryDraftSnapshot.fromJson(
        store.memory.drafts[(1, null)]!,
        tripId: 1,
        editId: null,
      );
      expect(draft.fields.date, '31/02/2027');
      expect(store.entries, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      await newMemory(tester, store);
      expect(find.text('Rascunho recuperado.'), findsOneWidget);
      expect(value(tester, 'Título'), '  Rascunho da viagem  ');
      await typeVisible(tester, 'Data (dd/mm/aaaa)', '02/02/2027');
      expect(value(tester, 'Data (dd/mm/aaaa)'), '02/02/2027');
      await tester.scrollUntilVisible(
        field('Relato ou avaliação (opcional)'),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        value(tester, 'Relato ou avaliação (opcional)'),
        '  Relato ainda sendo escrito\n',
      );
      final save = find.widgetWithText(FilledButton, 'Salvar memória');
      store.failSave = true;
      await tapVisible(tester, save);
      expect(
        find.text('Não foi possível salvar. Os campos foram mantidos.'),
        findsOneWidget,
      );
      expect(store.entries, isEmpty);
      expect(store.memory.drafts[(1, null)]!['id'], draft.id);
      store.failSave = false;
      await tapVisible(tester, save);
      expect(store.entries.single.id, draft.id);
      expect(store.entries.single.title, 'Rascunho da viagem');
      expect(store.entries.single.story, 'Relato ainda sendo escrito');
      expect(store.memory.drafts, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'back offers keep, reopening preserves draft; discard is explicit and scoped',
    (tester) async {
      final store = DraftDiary();
      await newMemory(tester, store);
      await typeVisible(tester, 'Título', 'Guardar para depois');
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Guardar rascunho'));
      await tester.pumpAndSettle();
      expect(store.memory.drafts[(1, null)], isNotNull);
      expect(store.entries, isEmpty);
      await tapVisible(
        tester,
        find.widgetWithText(FilledButton, 'Nova memória'),
      );
      expect(value(tester, 'Título'), 'Guardar para depois');
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Descartar rascunho'));
      await tester.pumpAndSettle();
      expect(store.memory.drafts, isEmpty);
      expect(store.entries, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'unreadable draft cannot overwrite; retry or explicitly discard',
    (tester) async {
      final store = DraftDiary();
      store.memory.drafts[(1, null)] = {'version': 99, 'sentinel': 'preserve'};
      await newMemory(tester, store);
      expect(
        find.text(
          'Não foi possível abrir o rascunho. Nenhum dado foi apagado.',
        ),
        findsOneWidget,
      );
      expect(find.widgetWithText(FilledButton, 'Salvar memória'), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, 'Tentar novamente'));
      await tester.pumpAndSettle();
      expect(store.memory.drafts[(1, null)], {
        'version': 99,
        'sentinel': 'preserve',
      });
      await tester.tap(find.widgetWithText(TextButton, 'Descartar rascunho'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Cancelar'));
      await tester.pumpAndSettle();
      expect(store.memory.drafts[(1, null)], isNotNull);
      await tester.tap(find.widgetWithText(TextButton, 'Descartar rascunho'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Descartar'));
      await tester.pumpAndSettle();
      expect(store.memory.drafts, isEmpty);
      expect(store.entries, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}
