import {test} from 'node:test';
import assert from 'node:assert/strict';
import {sealAndErase} from './seal.mjs';
const digest='a'.repeat(64),key='miau-viagens/covers-v1/11111111-1111-4111-8111-111111111111/22222222-2222-4222-8222-222222222222/'+digest+'.jpg';
const photo={VersionId:'photo-v1',ETag:'"photo"',ContentType:'image/jpeg',ContentLength:20,Metadata:{sha256:digest}};
const seal={VersionId:'seal-v1',ETag:'"seal"',ContentLength:0,ContentType:'application/octet-stream',Metadata:{'viagens-seal':'1'}};
function fixture(initial=true){
 let history=initial?[photo]:[],removed=[],calls=[];
 const failure=()=>Object.assign(Error('412'),{$metadata:{httpStatusCode:412}});
 const ports={
   requireVersioning:async()=>{calls.push('versioning')},
   putSealAbsent:async()=>{calls.push('absent');if(history.length)throw failure();history.unshift(seal)},
   putSealMatch:async(k,e)=>{assert.equal(k,key);assert.equal(e,history[0].ETag);calls.push('match');history.unshift(seal)},
   head:async()=>history[0]??null,
   versions:async()=>history.map((v,i)=>({Key:key,VersionId:v.VersionId,IsLatest:i===0})),
   eraseVersion:async(k,v)=>{assert.equal(k,key);assert.notEqual(v,seal.VersionId);removed.push(v);history=history.filter(x=>x.VersionId!==v)},
 };
 return {ports,removed,calls,tryLatePut:()=>{if(history.length)throw failure();history.unshift(photo)},current:()=>history[0]};
}
test('seals exact current version, erases photo only, and prevents late PUT',async()=>{
 const f=fixture();assert.equal(await sealAndErase(key,f.ports),'seal-v1');assert.deepEqual(f.removed,['photo-v1']);assert.equal(f.current(),seal);
 assert.throws(f.tryLatePut);assert.equal(await sealAndErase(key,f.ports),'seal-v1');assert.deepEqual(f.removed,['photo-v1']);
});
test('pending absent photo is sealed without broad listing',async()=>{
 const f=fixture(false);assert.equal(await sealAndErase(key,f.ports),'seal-v1');assert.deepEqual(f.removed,[]);assert.throws(f.tryLatePut);
});
test('unexpected key in list aborts before deletion',async()=>{
 const f=fixture();f.ports.versions=async()=>[{Key:key,VersionId:'seal-v1',IsLatest:true},{Key:'ebooks/other',VersionId:'other'}];
 await assert.rejects(sealAndErase(key,f.ports));assert.deepEqual(f.removed,[]);
});
test('failed erase keeps seal for retry and does not return success',async()=>{
 const f=fixture();const good=f.ports.eraseVersion;f.ports.eraseVersion=async()=>{throw Error('network')};
 await assert.rejects(sealAndErase(key,f.ports));assert.equal(f.current(),seal);assert.throws(f.tryLatePut);
 f.ports.eraseVersion=good;assert.equal(await sealAndErase(key,f.ports),'seal-v1');
});
test('versioning disabled stops before writes',async()=>{
 const f=fixture();f.ports.requireVersioning=async()=>{throw Error('disabled')};
 await assert.rejects(sealAndErase(key,f.ports));assert.deepEqual(f.calls,[]);assert.deepEqual(f.removed,[]);
});
