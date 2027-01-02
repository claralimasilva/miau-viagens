import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createHandler,objectKey,sha256,envelope,MAX_BYTES,MIME} from './contract.mjs';
import {sealAndErase} from './seal.mjs';
const a='11111111-1111-4111-8111-111111111111',b='22222222-2222-4222-8222-222222222222';
const ids=['33333333-3333-4333-8333-333333333333','44444444-4444-4444-8444-444444444444','55555555-5555-4555-8555-555555555555'];
function fixture(enabled=true){
  const rows=[], data=new Map(); let allowed=true, calls=0, allowedWrite=true;
  const ledger={
    async limit(){return allowedWrite;},
    async reserve(owner,digest,bytes){
      const found=rows.find(r=>r.owner===owner&&r.digest===digest&&r.state!=='deleted');
      if(found)return {status:found.state,generation:found.generation};
      const generation=ids[rows.length];rows.push({owner,digest,generation,bytes,state:'pending'});
      return {status:'pending',generation};
    },
    async complete(owner,digest,generation,bytes){
      const r=rows.find(r=>r.owner===owner&&r.digest===digest&&r.generation===generation&&r.bytes===bytes&&r.state!=='deleted');
      if(!r)throw Error('complete');r.state='ready';
    },
    async list(owner){return rows.filter(r=>r.owner===owner&&r.state!=='deleted').map(({owner,...r})=>r);},
    async read(owner,generation){return rows.find(r=>r.owner===owner&&r.generation===generation&&r.state==='ready');},
    async beginRemove(owner,generation){const r=rows.find(r=>r.owner===owner&&r.generation===generation&&r.state!=='deleted');if(r)r.state='deleting';return r;},
    async finishRemove(owner,digest,generation,seal){assert.equal(seal,'sealed');rows.find(r=>r.owner===owner&&r.generation===generation&&r.digest===digest).state='deleted';},
    async expired(){return rows.filter(r=>r.state==='deleting');},
  };
  const objects={
    async put(key,bytes){calls++;if(!data.has(key))data.set(key,bytes.slice());},
    async read(key){return data.get(key)?.slice();},
    async sealAndErase(key){calls++;data.set(key,new Uint8Array());return 'sealed';},
  };
  const handler=createHandler({enabled,verifyCaller:async req=>allowed?req.headers.get('x-fixture-owner'):null,verifyMaintenance:async req=>req.headers.get('x-fixture-maintenance')==='yes',ledger,objects});
  const req=(method,owner,query='',body,extra={})=>handler(new Request('https://fixture.invalid/backup'+query,{
    method,headers:{...(owner?{'x-fixture-owner':owner}:{}),...(body?{'content-type':MIME,'content-length':String(body.length)}:{}),...extra},body
  }));
  return {req,rows,data,ledger,objects,get calls(){return calls;},set allowed(v){allowed=v;},set allowedWrite(v){allowedWrite=v;}};
}
const archive=()=>new Uint8Array([77,86,66,1,...Array(77).fill(73)]);
test('strict envelope and object prefix',()=>{
  assert.equal(envelope(archive()),true);assert.equal(envelope(new Uint8Array(49)),false);
  const tooBig=new Uint8Array(MAX_BYTES+1);tooBig.set(archive());assert.equal(envelope(tooBig),false);
  assert.throws(()=>objectKey('../covers-v1','a'.repeat(64),ids[0]));
  assert.equal(objectKey(a,'a'.repeat(64),ids[0]),`miau-viagens/backup-v1/${a}/${ids[0]}/${'a'.repeat(64)}.mvb`);
});
test('explicit encrypted upload, idempotent retry, list/get owner isolation and delete exact generation',async()=>{
  const f=fixture(),bytes=archive(),digest=await sha256(bytes);
  const put=()=>f.req('PUT',a,'?sha256='+digest,bytes);
  assert.equal((await put()).status,200);assert.equal((await put()).status,200);assert.equal(f.calls,1);
  const list=await (await f.req('GET',a)).json();assert.equal(list.backups.length,1);
  assert.equal((await (await f.req('GET',b)).json()).backups.length,0);
  assert.equal((await f.req('GET',b,'?id='+ids[0])).status,404);
  assert.equal((await f.req('DELETE',b,'?id='+ids[0])).status,404);
  assert.deepEqual(new Uint8Array(await (await f.req('GET',a,'?id='+ids[0])).arrayBuffer()),bytes);
  assert.equal((await f.req('DELETE',a,'?id='+ids[0])).status,200);
  assert.equal((await f.req('GET',a,'?id='+ids[0])).status,404);
  assert.equal((await put()).status,200);
  assert.equal((await f.req('DELETE',a,'?id='+ids[0])).status,404);
  assert.equal((await f.req('GET',a,'?id='+ids[1])).status,200);
});
test('authorization, quota and malformed requests fail before object write',async()=>{
  const f=fixture(),bytes=archive(),digest=await sha256(bytes);
  assert.equal((await f.req('PUT',null,'?sha256='+digest,bytes)).status,401);
  assert.equal((await f.req('PUT',a,'?sha256='+digest+'&owner='+b,bytes)).status,400);
  assert.equal((await f.req('PUT',a,'?sha256='+digest+'&sha256='+digest,bytes)).status,400);
  assert.equal((await f.req('PUT',a,'?sha256='+'a'.repeat(64),bytes)).status,400);
  assert.equal((await f.req('PUT',a,'?sha256='+digest,bytes,{'content-length':String(MAX_BYTES+1)})).status,413);
  assert.equal((await f.req('PUT',a,'?sha256='+digest,bytes,{'content-encoding':'gzip'})).status,400);
  f.allowedWrite=false;assert.equal((await f.req('PUT',a,'?sha256='+digest,bytes)).status,429);assert.equal(f.calls,0);
});
test('revocation before read response and corrupted storage fail closed',async()=>{
  const f=fixture(),bytes=archive(),digest=await sha256(bytes);
  assert.equal((await f.req('PUT',a,'?sha256='+digest,bytes)).status,200);
  const key=objectKey(a,digest,ids[0]);
  f.data.get(key)[6]^=1;
  assert.equal((await f.req('GET',a,'?id='+ids[0])).status,503);
  f.data.set(key,bytes);
  const old=f.objects.read;f.objects.read=async key=>{f.allowed=false;return old(key);};
  assert.equal((await f.req('GET',a,'?id='+ids[0])).status,401);
});
test('maintenance is separate and only erases generations selected by ledger',async()=>{
  const f=fixture(),bytes=archive(),digest=await sha256(bytes);
  await f.req('PUT',a,'?sha256='+digest,bytes);
  f.rows[0].state='deleting';
  assert.equal((await f.req('POST',a)).status,401);
  assert.equal((await f.req('POST',a,'?id='+ids[0],undefined,{'x-fixture-maintenance':'yes'})).status,400);
  assert.equal((await f.req('POST',null,'',undefined,{'x-fixture-maintenance':'yes'})).status,200);
  assert.equal(f.rows[0].state,'deleted');assert.equal(f.data.get(objectKey(a,digest,ids[0])).length,0);
});
test('immutable seal prevents late write; only exact historical versions erased',async()=>{
  const digest='c'.repeat(64), key=objectKey(a,digest,ids[0]);
  let current={VersionId:'old',ETag:'etag',ContentLength:82,ContentType:MIME,Metadata:{sha256:digest}};
  let all=[{Key:key,VersionId:'old',IsLatest:true}],removed=[];
  const result=await sealAndErase(key,{
    async requireVersioning(){},
    async putSealAbsent(){throw {$metadata:{httpStatusCode:412}};},
    async putSealMatch(k,etag){assert.equal(k,key);assert.equal(etag,'etag');current={VersionId:'new',ContentLength:0,ContentType:MIME,Metadata:{'viagens-seal':'1'}};all=[{Key:key,VersionId:'new',IsLatest:true},{Key:key,VersionId:'old'}];},
    async head(){return current;},
    async versions(){return all;},
    async eraseVersion(k,v){assert.equal(k,key);removed.push(v);all=all.filter(r=>r.VersionId!==v);},
  });
  assert.equal(result,'new');assert.deepEqual(removed,['old']);assert.equal(current.ContentLength,0);
});

test('disabled user traffic preserves privately authenticated cleanup',async()=>{
  const f=fixture(false);
  assert.equal((await f.req('GET',a)).status,503);
  assert.equal((await f.req('POST',a)).status,401);
  assert.equal((await f.req('POST',null,'',undefined,{'x-fixture-maintenance':'yes'})).status,200);
});

test('pg_net zero-byte body works; nonempty body and encoding remain forbidden',async()=>{
  const f=fixture(false);
  const auth={'x-fixture-maintenance':'yes'};
  assert.equal((await f.req('POST',null,'',new Uint8Array(0),auth)).status,200);
  assert.equal((await f.req('POST',null,'',new Uint8Array([123,125]),auth)).status,400);
  assert.equal((await f.req('POST',null,'',new Uint8Array([123,125]),{...auth,'content-length':'0'})).status,400);
  assert.equal((await f.req('POST',null,'',new Uint8Array(0),{...auth,'content-encoding':'gzip'})).status,400);
  assert.equal(f.calls,0);
});
