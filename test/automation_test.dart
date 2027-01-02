import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_viagens/automation.dart';
import 'package:miau_viagens/automation_page.dart';
import 'package:miau_viagens/places.dart';

const fortaleza = PlaceMatch(
  'Fortaleza',
  'Ceará, Brasil, (BR)',
  Coordinates(-3.73,-38.52),
  source: 'geonames',
  externalId: '3399415',
);

void main(){
  test('calendar seed preserves inclusive dates and rejects invalid ranges',(){
    const trip=CalendarTripSeed('Férias','Lisboa','2027-02-03','2027-02-08');
    expect(trip.valid,isTrue);
    expect(const CalendarTripSeed('Férias','','2027-02-30','2027-03-03').valid,isFalse);
    expect(const CalendarTripSeed('Férias','','2027-02-08','2027-02-03').valid,isFalse);
  });
  test('country inference is restricted to the known offline catalog format',(){
    expect(offlineCountry(fortaleza),'Brasil');
    expect(offlineCountry(const PlaceMatch('Museu','Brasil, (BR)',Coordinates(-3.7,-38.5))),isNull);
  });
  test('storage totals physical categories without adding logical subgroups',(){
    final usage=StorageUsage.fromMap({'database':100,'covers':20,'maps':30,'cache':5,'other':10,'partial':false});
    expect(usage.total,165);
    expect(usage.partial,isFalse);
    expect(()=>StorageUsage.fromMap({'database':-1,'covers':0,'maps':0,'cache':0,'other':0}),throwsFormatException);
  });
  test('location rejects nonfinite and out-of-range coordinates',(){
    expect(()=>LocationSuggestion.fromMap({'point':{'lat':91,'lon':0},'accuracy':1200}),throwsFormatException);
    final result=LocationSuggestion.fromMap({'point':{'lat':-3.73,'lon':-38.52},'accuracy':1200});
    expect(result.city,isEmpty);
    expect(result.point.valid,isTrue);
  });
  testWidgets('suggestions are debounced, explicit and ignore stale completions',(tester)async{
    final controller=TextEditingController();
    final first=Completer<List<PlaceMatch>>();
    final queries=<String>[];
    PlaceMatch? chosen;
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:ListView(children:[
      TextField(controller:controller),
      CitySuggestions(controller:controller,search:(query){
        queries.add(query);
        return query=='Fo'?first.future:Future.value([fortaleza]);
      },onSelected:(match){chosen=match;controller.text=match.name;}),
    ]))));
    await tester.enterText(find.byType(TextField),'Fo');
    await tester.pump(const Duration(milliseconds:200));
    expect(queries,isEmpty);
    await tester.pump(const Duration(milliseconds:200));
    expect(queries,['Fo']);
    await tester.enterText(find.byType(TextField),'Fort');
    await tester.pump(const Duration(milliseconds:400));
    first.complete([const PlaceMatch('Resultado antigo','',Coordinates(0,0))]);
    await tester.pumpAndSettle();
    expect(queries,['Fo','Fort']);
    expect(find.text('Resultado antigo'),findsNothing);
    expect(chosen,isNull);
    await tester.tap(find.text('Fortaleza'));
    await tester.pumpAndSettle();
    expect(chosen,fortaleza);
    expect(queries,['Fo','Fort']);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });
}
