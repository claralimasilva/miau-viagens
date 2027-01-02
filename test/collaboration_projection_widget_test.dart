import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_viagens/collaboration.dart';
import 'package:miau_viagens/collaboration_link.dart';
import 'package:miau_viagens/collaboration_link_page.dart';
import 'package:miau_viagens/packing.dart';

void main() {
  testWidgets(
    'typed packing editor at 320 dp/2x preserves identity and quantities',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final initial = SharedProjection.packing(
        collaborationId(),
        PackingItem(
          id: packingId(),
          name: 'Roupas',
          traveler: packingSelf,
          category: PackingCategory.clothing,
          quantity: 3,
          packed: 1,
          grams: 200,
        ),
      );
      SharedItem? output;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Builder(
            builder: (context) => Scaffold(
              body: FilledButton(
                onPressed: () async {
                  output = await Navigator.of(context).push<SharedItem>(
                    MaterialPageRoute(
                      builder: (_) => SharedProjectionEditor(initial: initial),
                    ),
                  );
                },
                child: const Text('Abrir'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Abrir'));
      await tester.pumpAndSettle();
      Finder field(String label) => find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == label,
      );
      final scroll = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      );
      final qty = field('Quantidade');
      await tester.scrollUntilVisible(qty, 100, scrollable: scroll.first);
      await tester.enterText(qty, '4');
      final packed = field('Quantidade guardada');
      await tester.scrollUntilVisible(packed, 100, scrollable: scroll.first);
      await tester.enterText(packed, '4');
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Guardar alteração local'),
        100,
        scrollable: scroll.first,
      );
      await tester.tap(find.text('Guardar alteração local'));
      await tester.pumpAndSettle();
      expect(output?.id, initial.id);
      final p = SharedProjection.decode(output!);
      expect(p?.fields['quantity'], 4);
      expect(p?.fields['packed'], 4);
      expect(p?.fields['grams'], 200);
      expect(p?.item.done, isTrue);
      expect(tester.takeException(), isNull);
    },
  );
}
