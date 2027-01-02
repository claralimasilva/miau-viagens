import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miau_viagens/collaboration.dart';
import 'package:miau_viagens/preferences.dart';
import 'package:miau_viagens/trips.dart';

SharedItem item(String title,{String? id,bool done=false})=>SharedItem(
  id:id??collaborationId(),kind:SharedKind.task,title:title,done:done,
);

void main(){
  test('three-way merge preserves independent additions and edits',(){
    final a=item('Mala');
    final b=item('Hotel');
    final edited=item('Mala pronta',id:a.id);
    final added=item('Museu');
    final result=mergeShared([a,b],[edited,b],[a,b,added]);
    expect(result.conflicts,isEmpty);
    expect(result.items.map((i)=>i.title),containsAll(['Mala pronta','Hotel','Museu']));
  });

  test('delete vs edit and divergent edits are explicit conflicts',(){
    final a=item('Mala');
    final b=item('Hotel');
    final changed=item('Hotel novo',id:b.id);
    final remote=item('Hotel antigo',id:b.id);
    final edited=item('Mala revisada',id:a.id);
    final result=mergeShared([a,b],[changed],[edited,remote]);
    expect(result.conflicts.length,2);
    expect(result.conflicts.singleWhere((c)=>c.id==a.id).local,isNull);
    expect(result.conflicts.singleWhere((c)=>c.id==b.id).remote?.title,'Hotel antigo');
    expect(result.items,isEmpty);
  });

  test('same change on both sides does not conflict; invalid and duplicate rejected',(){
    final a=item('Mala');
    final edited=item('Mala',id:a.id,done:true);
    expect(mergeShared([a],[edited],[edited]).conflicts,isEmpty);
    expect(mergeShared([a],[],[a]).items,isEmpty);
    expect(validSharedItems([a,a]),isFalse);
    expect(validSharedItems([item('')]),isFalse);
    expect(collaborationUuid(collaborationId()),isTrue);
  });

  test('outbox survives restart and is isolated by account and group',()async{
    final directory=await Directory.systemTemp.createTemp('collaboration');
    final file=File('${directory.path}/db.sqlite');
    final account=collaborationId(),other=collaborationId(),group=collaborationId();
    final a=item('Mala');
    final draft=SharedDraft(group,collaborationId(),2,[a],[item('Mala pronta',id:a.id)]);
    var db=LocalDatabase(NativeDatabase(file));
    try{
      await db.saveSharedDraft(account,draft);
      expect(await db.loadSharedDraft(other,group),isNull);
      expect(await db.listSharedDraftGroups(other),isEmpty);
      await db.close();
      db=LocalDatabase(NativeDatabase(file));
      final loaded=await db.loadSharedDraft(account,group);
      expect(loaded?.operation,draft.operation);
      expect(loaded?.pushArgs(),draft.pushArgs());
      expect(await db.listSharedDraftGroups(account),[group]);
      await db.clearSharedDraft(account,group);
      expect(await db.loadSharedDraft(account,group),isNull);
    }finally{await db.close();await directory.delete(recursive:true);}
  });

  test('v12 migration keeps personal trip and enables separate queue',()async{
    final directory=await Directory.systemTemp.createTemp('collaboration-v12');
    final file=File('${directory.path}/db.sqlite');
    var db=LocalDatabase(NativeDatabase(file));
    try{
      final trip=await db.saveTrip(const Trip(title:'Privada',destination:'Lisboa',country:'Portugal',kind:TripKind.international,status:TripStatus.planning));
      await db.customStatement('DROP TABLE collaboration_drafts');
      await db.customStatement('PRAGMA user_version=12');
      await db.close();
      db=LocalDatabase(NativeDatabase(file));
      expect((await db.listTrips()).single.id,trip.id);
      final account=collaborationId(),group=collaborationId();
      await db.saveSharedDraft(account,SharedDraft(group,collaborationId(),0,[],[item('Passeio')]));
      await db.deleteTrip(trip.id!);
      expect((await db.loadSharedDraft(account,group))?.items.single.title,'Passeio');
    }finally{await db.close();await directory.delete(recursive:true);}
  });
}
