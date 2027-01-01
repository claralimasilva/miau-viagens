import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_viagens/finance.dart';
import 'package:miau_viagens/finance_page.dart';
import 'package:miau_viagens/trips.dart';

class MemoryFinance implements FinanceStore {
  final entries = <FinanceEntry>[];
  bool fail = false;
  int saveAttempts = 0;

  @override
  Future<List<FinanceEntry>> listFinance(int tripId) async => List.of(entries);

  @override
  Future<FinanceEntry> saveFinance(FinanceEntry entry) async {
    saveAttempts++;
    if (fail) throw StateError('Falha sintética');
    final saved = entry.withId(1);
    entries.removeWhere((e) => e.id == saved.id);
    entries.add(saved);
    return saved;
  }

  @override
  Future<void> deleteFinance(int tripId, int id) async {
    entries.removeWhere((e) => e.id == id);
  }
}

void main() {
  testWidgets('despesa e resumo em tela estreita e fonte 2x', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final store = MemoryFinance();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: FinancePage(
          trip: const Trip(
            id: 1,
            title: 'Viagem',
            destination: 'Lisboa',
            country: 'Portugal',
            kind: TripKind.international,
            status: TripStatus.planning,
            companions: ['Ana'],
          ),
          store: store,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final add = find.text('Nova despesa');
    await tester.ensureVisible(add);
    await tester.pumpAndSettle();
    await tester.tap(add);
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Hotel');
    await tester.ensureVisible(fields.at(1));
    await tester.enterText(fields.at(1), '100,00');
    final save = find.widgetWithText(FilledButton, 'Salvar registro');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    Future<void> revealSave() async {
      await tester.scrollUntilVisible(
        save.hitTestable(),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(save.hitTestable(), findsOneWidget);
    }

    store.fail = true;
    await revealSave();
    await tester.tap(save.hitTestable());
    await tester.pumpAndSettle();
    expect(store.saveAttempts, 1);
    expect(store.entries, isEmpty);
    expect(find.textContaining('campos foram mantidos'), findsOneWidget);
    expect(tester.widget<TextField>(fields.at(0)).controller?.text, 'Hotel');
    expect(tester.widget<TextField>(fields.at(1)).controller?.text, '100,00');
    store.fail = false;
    await revealSave();
    await tester.tap(save.hitTestable());
    await tester.pumpAndSettle();
    expect(store.saveAttempts, 2);
    expect(store.entries.single.amount, 10000);
    final total = find.text('Previsto: BRL 100,00');
    await tester.scrollUntilVisible(total, 150);
    expect(total, findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
