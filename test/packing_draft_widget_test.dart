import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_viagens/packing.dart';
import 'package:miau_viagens/packing_drafts.dart';
import 'package:miau_viagens/packing_page.dart';
import 'package:miau_viagens/trips.dart';

import 'packing_widget_test.dart' show MemoryPacking;

class _MemoryDraftStore extends MemoryPacking implements PackingDraftStore {
  final drafts = <String, Map<String, dynamic>>{};

  @override
  Future<Map<String, dynamic>?> loadPackingDraft(String key) async =>
      drafts[key];

  @override
  Future<void> savePackingDraft(String key, Map<String, dynamic> fields) async {
    drafts[key] = fields;
  }

  @override
  Future<R> finishPackingDraft<R>(String key, Future<R> Function() save) async {
    final result = await save();
    drafts.removeWhere((name, _) => name == key || name.startsWith('$key/'));
    return result;
  }
}

void main() {
  testWidgets(
    'formulário de item recupera texto inválido após recriação e limpa no sucesso',
    (tester) async {
      final store = _MemoryDraftStore();
      const trip = Trip(
        id: 1,
        title: 'Viagem',
        destination: 'Lisboa',
        country: 'Portugal',
        kind: TripKind.international,
        status: TripStatus.planning,
      );
      Future<void> open() async {
        await tester.pumpWidget(
          MaterialApp(
            home: PackingPage(trip: trip, store: store),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Adicionar item'));
        await tester.pumpAndSettle();
      }

      Finder field(String label) => find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.labelText == label,
      );
      await open();
      await tester.enterText(field('Nome do item'), 'Casaco');
      final quantity = field('Quantidade');
      await tester.ensureVisible(quantity);
      await tester.enterText(quantity, '');
      await tester.pumpAndSettle();
      expect(store.drafts.values.single['quantity'], '');
      expect(store.items, isEmpty);

      // Simulate a new UI process without a normal cancel/save callback.
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      await open();
      expect(find.text('Rascunho recuperado.'), findsOneWidget);
      expect(
        tester.widget<TextField>(field('Nome do item')).controller!.text,
        'Casaco',
      );
      expect(tester.widget<TextField>(quantity).controller!.text, '');
      await tester.ensureVisible(quantity);
      await tester.enterText(quantity, '2');
      await tester.pumpAndSettle();
      final save = find.text('Salvar item');
      await tester.ensureVisible(save);
      await tester.tap(save.hitTestable());
      await tester.pumpAndSettle();
      expect(store.items.single.name, 'Casaco');
      expect(store.items.single.quantity, 2);
      expect(store.drafts, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'mala individual recupera nome e limite, e associa item ao volume',
    (tester) async {
      final store = _MemoryDraftStore();
      const trip = Trip(
        id: 1,
        title: 'Viagem',
        destination: 'Lisboa',
        country: 'Portugal',
        kind: TripKind.international,
        status: TripStatus.planning,
      );
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      Future<void> click(Finder target) async {
        if (target.evaluate().isEmpty) {
          await tester.scrollUntilVisible(
            target,
            100,
            scrollable: find.byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
            ),
          );
        }
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        expect(target.hitTestable(), findsOneWidget);
        await tester.tap(target.hitTestable());
        await tester.pumpAndSettle();
      }

      Finder field(String label) => find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == label,
      );
      Future<void> open() async {
        await tester.pumpWidget(
          MaterialApp(
            home: PackingPage(trip: trip, store: store),
          ),
        );
        await tester.pumpAndSettle();
        await click(find.text('Malas e limites'));
        await click(find.text('Adicionar mala'));
      }

      await open();
      await tester.enterText(field('Nome da mala'), 'Mala azul');
      await tester.pumpAndSettle();
      final limit = field('Limite em kg (opcional)');
      if (limit.evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          limit,
          100,
          scrollable: find.byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          ),
        );
      }
      await tester.ensureVisible(limit);
      await tester.pumpAndSettle();
      await tester.enterText(limit, '23,5');
      await tester.pumpAndSettle();
      expect(store.drafts.values.single['limit'], '23,5');
      expect(store.allowances, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      await open();
      expect(find.text('Rascunho recuperado.'), findsOneWidget);
      expect(
        tester.widget<TextField>(field('Nome da mala')).controller!.text,
        'Mala azul',
      );
      await click(find.text('Salvar mala'));
      expect(store.allowances.single.limitGrams, 23500);
      expect(store.drafts, isEmpty);
      await click(find.text('Adicionar mala'));
      await tester.enterText(field('Nome da mala'), 'Mala rosa');
      await tester.pumpAndSettle();
      await click(find.text('Salvar mala'));
      expect(store.allowances.length, 2);
      expect(store.allowances.map((a) => a.id).toSet().length, 2);
      expect(find.widgetWithText(AppBar, 'Malas e limites'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(AppBar, 'Bagagem e checklist'),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.text('Adicionar item'),
        -150,
        scrollable: find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        ),
      );
      await tester.pumpAndSettle();
      await click(find.text('Adicionar item'));
      await tester.enterText(field('Nome do item'), 'Camisa');
      await tester.pumpAndSettle();
      final type = find.byWidgetPredicate((w) => w is DropdownButton<BagKind>);
      await click(type);
      await tester.tap(find.text('Bagagem de mão').hitTestable().last);
      await tester.pumpAndSettle();
      final individual = find.byWidgetPredicate(
        (w) =>
            w is DropdownButton<String> &&
            w.items?.any((i) => i.value == store.allowances.first.id) == true,
      );
      await click(individual);
      await tester.tap(find.text('Mala azul').hitTestable().last);
      await tester.pumpAndSettle();
      await click(find.text('Salvar item'));
      expect(store.items.single.bagId, store.allowances.first.id);
      expect(store.drafts, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}
