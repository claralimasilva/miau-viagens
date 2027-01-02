import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miau_viagens/diary.dart';
import 'package:miau_viagens/preferences.dart';
import 'package:miau_viagens/trips.dart';

const trip = Trip(title:'Viagem',destination:'Lisboa',country:'Portugal',
  kind:TripKind.international,status:TripStatus.planning);

DiaryEntry entry(int tripId,{String title='Café',String day='2027-01-01',int? rating=5,bool favorite=true}) =>
  DiaryEntry(id:diaryId(),tripId:tripId,day:day,title:title,kind:MemoryKind.food,rating:rating,favorite:favorite,story:'Uma memória.');

// Marker/size fixtures only. Actual decoding and EXIF removal occur in the Android picker.
DiaryPhotoInput photo([int size=40]) {
  final data=Uint8List(size);
  data[0]=255;data[1]=216;data[size-2]=255;data[size-1]=217;
  return DiaryPhotoInput(diaryId(),data,Uint8List.fromList([137,80,78,71,13,10,26,10]));
}

void main(){
  test('model, dates, rating, search and retrospective use actual records',(){
    final a=entry(1);
    final b=entry(1,title:'Passeio',day:'2027-01-02',rating:null,favorite:false);
    final c=entry(1,title:'Museu',rating:3);
    expect(a.validate(),isNull);
    expect(entry(1,day:'2027-02-30').validate(),isNotNull);
    expect(entry(1,rating:6).validate(),isNotNull);
    expect(entry(1,title:' ').validate(),isNotNull);
    expect(filterDiary([a,b,c],'cafe').single.id,a.id);
    expect(filterDiary([a,b,c],'',favorites:true).length,2);
    expect(filterDiary([a,b,c],'').first.id,b.id);
    final summary=DiarySummary([a,b,c],2,1000);
    expect(summary.memories,3);
    expect(summary.recordedDays,2);
    expect(summary.favorites,2);
    expect(summary.rated,2);
    expect(summary.average,4);
    expect(DiarySummary([],0,0).average,isNull);
    expect(a.shareText(),contains('Avaliação: 5/5'));
    expect(a.shareText(),isNot(contains(a.id)));
    expect(photo().valid,isTrue);
    expect(photo(diaryPhotoLimit+1).valid,isFalse);
  });

  test('CRUD isolated by trip, thumbnail and image, photo limit and cascading deletion',()async{
    final db=LocalDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final first=(await db.saveTrip(trip)).id!;
    final second=(await db.saveTrip(trip)).id!;
    final a=entry(first);
    await db.saveDiary(a,editing:false);
    await db.saveDiary(a.withFavorite(false),editing:true);
    expect((await db.listDiary(first)).single.favorite,isFalse);
    expect(await db.listDiary(second),isEmpty);
    final p=photo();
    await db.addDiaryPhoto(first,a.id,p);
    expect((await db.listDiaryPhotos(first,a.id)).single.thumbnail,p.thumbnail);
    expect(await db.readDiaryPhoto(first,a.id,p.id),p.bytes);
    await expectLater(db.readDiaryPhoto(second,a.id,p.id),throwsStateError);
    await expectLater(db.addDiaryPhoto(second,a.id,photo()),throwsStateError);
    for(var i=1;i<diaryPhotosPerEntry;i++){
      await db.addDiaryPhoto(first,a.id,photo());
    }
    await expectLater(db.addDiaryPhoto(first,a.id,photo()),throwsStateError);
    expect((await db.diarySummary(first)).photos,diaryPhotosPerEntry);
    await db.deleteDiaryPhoto(first,a.id,p.id);
    expect((await db.diarySummary(first)).photos,diaryPhotosPerEntry-1);
    await db.deleteDiary(first,a.id);
    expect(await db.listDiary(first),isEmpty);
    expect((await db.diarySummary(first)).bytes,0);
    await db.saveDiary(a,editing:false);
    await db.addDiaryPhoto(first,a.id,photo());
    await db.deleteTrip(first);
    expect(await db.listDiary(first),isEmpty);
    expect((await db.diarySummary(first)).photos,0);
    expect((await db.listTrips()).single.id,second);
  });

  test('aggregate cap includes thumbnails and rejects before writing',()async{
    final db=LocalDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final id=(await db.saveTrip(trip)).id!;
    final large=photo(diaryPhotoLimit);
    for(var i=0;i<4;i++){
      final a=entry(id,title:'Memória $i');
      await db.saveDiary(a,editing:false);
      final count=i==3?11:12;
      for(var j=0;j<count;j++){
        await db.addDiaryPhoto(id,a.id,DiaryPhotoInput(diaryId(),large.bytes,large.thumbnail));
      }
      if(i==3){
        await expectLater(db.addDiaryPhoto(id,a.id,DiaryPhotoInput(diaryId(),large.bytes,large.thumbnail)),throwsStateError);
      }
    }
    final summary=await db.diarySummary(id);
    expect(summary.photos,47);
    expect(summary.bytes,47*(diaryPhotoLimit+8));
  });

  test('v10 migration preserves trip and travel settings, then persists diary',()async{
    final dir=await Directory.systemTemp.createTemp('diary-v10');
    final file=File('${dir.path}/db.sqlite');
    var db=LocalDatabase(NativeDatabase(file),coverDirectory:Directory('${dir.path}/covers'));
    try{
      final id=(await db.saveTrip(trip)).id!;
      await db.saveTravelData(id,'zone',{'zone':'Europe/Lisbon'});
      await db.customStatement('DROP TABLE diary_photos');
      await db.customStatement('DROP TABLE diary_entries');
      await db.customStatement('PRAGMA user_version=10');
      await db.close();
      db=LocalDatabase(NativeDatabase(file),coverDirectory:Directory('${dir.path}/covers'));
      expect((await db.listTrips()).single.id,id);
      expect((await db.loadTravelData(id,'zone'))?['zone'],'Europe/Lisbon');
      final a=entry(id);
      await db.saveDiary(a,editing:false);
      final p=photo();
      await db.addDiaryPhoto(id,a.id,p);
      await db.close();
      db=LocalDatabase(NativeDatabase(file),coverDirectory:Directory('${dir.path}/covers'));
      expect((await db.listDiary(id)).single.title,a.title);
      expect(await db.readDiaryPhoto(id,a.id,p.id),p.bytes);
    }finally{await db.close();await dir.delete(recursive:true);}
  });
}
