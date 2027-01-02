import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_viagens/miau_integration_page.dart';
import 'package:miau_viagens/miau_travel_handoff.dart';
import 'package:miau_viagens/trips.dart';

void main() {
  testWidgets(
    'handoff preview, cancel and copy only selected fields at 320dp',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(320, 640);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final copied = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: const MiauIntegrationPage(
            trips: [
              Trip(
                id: 23,
                title: 'Viagem sintética',
                destination: 'Destino privado',
                country: 'País privado',
                kind: TripKind.national,
                status: TripStatus.confirmed,
                start: '2027-07-15',
                end: '2027-07-29',
                companions: ['Nome privado'],
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      final scrollable = find.byWidgetPredicate(
        (widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.down,
      );
      final dropdown = find.byKey(const Key('handoff-trip'));
      await tester.scrollUntilVisible(dropdown, 100, scrollable: scrollable);
      await tester.pumpAndSettle();
      await tester.ensureVisible(dropdown);
      await tester.pumpAndSettle();
      expect(dropdown.hitTestable(), findsOneWidget);
      await tester.tap(dropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Viagem sintética').last);
      await tester.pumpAndSettle();
      final copy = find.byKey(const ValueKey('handoff-miau-duo'));
      await tester.scrollUntilVisible(copy, 100, scrollable: scrollable);
      await tester.pumpAndSettle();
      await tester.ensureVisible(copy);
      await tester.pumpAndSettle();
      expect(copy.hitTestable(), findsOneWidget);
      await tester.tap(copy);
      await tester.pumpAndSettle();
      final cancel = find.widgetWithText(TextButton, 'Cancelar');
      await tester.ensureVisible(cancel);
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      expect(copied, isEmpty);
      await tester.pumpAndSettle();
      await tester.ensureVisible(copy);
      await tester.pumpAndSettle();
      expect(copy.hitTestable(), findsOneWidget);
      await tester.tap(copy);
      await tester.pumpAndSettle();
      final approve = find.widgetWithText(FilledButton, 'Copiar');
      await tester.ensureVisible(approve);
      await tester.tap(approve);
      await tester.pumpAndSettle();
      expect(copied, hasLength(1));
      final handoff = TravelHandoff.decode(
        copied.single,
        TravelHandoffAction.duo,
      );
      expect(handoff.fields, {
        'title': 'Viagem sintética',
        'start': '2027-07-15',
        'end': '2027-07-29',
      });
      expect(tester.takeException(), isNull);
    },
  );
}
