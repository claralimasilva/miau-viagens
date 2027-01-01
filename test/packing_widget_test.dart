import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_viagens/packing.dart';
import 'package:miau_viagens/packing_page.dart';
import 'package:miau_viagens/trips.dart';

class MemoryPacking implements PackingStore {
  final items = <PackingItem>[];
  final allowances = <BagAllowance>[];
  final models = <PackingTemplate>[];

  @override
  Future<List<PackingItem>> listPacking(int tripId) async => List.of(items);
  @override
  Future<void> savePacking(
    int tripId,
    PackingItem item, {
    required bool editing,
  }) async {
    items.removeWhere((old) => old.id == item.id);
    items.add(item);
  }

  @override
  Future<int> importPacking(int tripId, List<PackingItem> selected) async {
    final additions = newPackingItems(items, selected);
    items.addAll(additions);
    return additions.length;
  }

  @override
  Future<void> deletePacking(int tripId, String id) async {
    items.removeWhere((item) => item.id == id);
  }

  @override
  Future<List<BagAllowance>> listAllowances(int tripId) async =>
      List.of(allowances);
  @override
  Future<void> saveAllowance(int tripId, BagAllowance allowance) async {
    allowances.removeWhere(
      (old) =>
          old.id == allowance.id &&
          (old.id != null ||
              (old.bag == allowance.bag && old.traveler == allowance.traveler)),
    );
    allowances.add(allowance);
  }

  @override
  Future<List<PackingTemplate>> listPackingTemplates() async => List.of(models);
  @override
  Future<void> savePackingTemplate(
    PackingTemplate template, {
    required bool editing,
  }) async {
    models.removeWhere((old) => old.id == template.id);
    models.add(template);
  }

  @override
  Future<void> deletePackingTemplate(String id) async {
    models.removeWhere((model) => model.id == id);
  }
}

void main() {
  testWidgets(
    'checklist 320dp e fonte 2x: sugestão não grava antes da confirmação, quantidade guarda de verdade',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final store = MemoryPacking();
      store.items.add(
        PackingItem(
          id: packingId(),
          name: 'Camiseta',
          traveler: packingSelf,
          category: PackingCategory.clothing,
          quantity: 3,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: PackingPage(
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
      final increment = find.byTooltip('Guardar uma unidade');
      await tester.scrollUntilVisible(increment, 150);
      await tester.ensureVisible(increment);
      await tester.pumpAndSettle();
      expect(increment.hitTestable(), findsOneWidget);
      await tester.tap(increment.hitTestable());
      await tester.pumpAndSettle();
      expect(store.items.single.packed, 1);
      final suggestions = find.text('Sugestões inteligentes');
      await tester.scrollUntilVisible(suggestions, -150);
      await tester.ensureVisible(suggestions);
      await tester.pumpAndSettle();
      expect(suggestions.hitTestable(), findsOneWidget);
      await tester.tap(suggestions.hitTestable());
      await tester.pumpAndSettle();
      final generate = find.text('Gerar sugestões');
      await tester.scrollUntilVisible(
        generate,
        150,
        scrollable: find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        ),
      );
      await tester.ensureVisible(generate);
      await tester.pumpAndSettle();
      expect(generate.hitTestable(), findsOneWidget);
      await tester.tap(generate.hitTestable());
      await tester.pumpAndSettle();
      expect(store.items.length, 1);
      expect(find.textContaining('selecionados.'), findsWidgets);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
