import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createHandler,sha256,jpegEnvelope,objectKey,MAX_BYTES} from './contract.mjs';
import {readFile} from 'node:fs/promises';
const jpg=new Uint8Array(await readFile(new URL('./fixture.jpg',import.meta.url)));
const digest=await sha256(jpg);
const a='11111111-1111-4111-8111-111111111111',b='22222222-2222-4222-8222-222222222222';
function fixture(enabled=true){
 let failRemove=false;
 const db=new Map(),s3=new Map(),seals=new Set();let puts=0;
 const id=(o,d)=>o+'/'+d;
 const handler=createHandler({enabled,verifyCaller:async req=>({a,b})[req.headers.get('authorization')]??null,
  ledger:{
   async limit(){return true;},
   async reserve(o,d,n){const key=id(o,d);if(!db.has(key)||db.get(key).state==='deleted')db.set(key,{bytes:n,state:'pending',generation:crypto.randomUUID()});const row=db.get(key);return row.state==='deleting'?{status:'conflict'}:{status:row.state,generation:row.generation};},
   async complete(o,d,g,n){const row=db.get(id(o,d));assert.equal(row.bytes,n);assert.equal(row.generation,g);if(!['ready','pending'].includes(row.state))throw Error('removed');row.state='ready';},
   async read(o,d){const row=db.get(id(o,d));return row?.state==='deleted'?null:row;},
   async list(o){return [...db].filter(([k,v])=>k.startsWith(o+'/')&&v.state!=='deleted').map(([k,v])=>({digest:k.split('/')[1],bytes:v.bytes,state:v.state}));},
   async beginRemove(o,d){const row=db.get(id(o,d));if(!row||row.state==='deleted')return null;row.state='deleting';return row;},
   async finishRemove(o,d,g,v){const row=db.get(id(o,d));assert.equal(row.generation,g);assert.equal(v,'seal');row.state='deleted';}
  },objects:{async put(k,v){puts++;if(seals.has(k))throw Error('sealed');if(!s3.has(k))s3.set(k,v);},async read(k){return s3.get(k)??new Uint8Array()},async sealAndErase(k){seals.add(k);if(failRemove)throw Error('network');s3.delete(k);return 'seal';}},
  decodeJpeg:async()=>true});
 const req=(method,owner,d,bytes)=>new Request('https://test/covers'+(d?'?sha256='+d:''),{method,headers:{authorization:owner,...(bytes?{'content-type':'image/jpeg','content-length':String(bytes.length)}:{})},body:bytes});
 return {handler,req,db,s3,seals,puts:()=>puts,failRemove:(v)=>{failRemove=v;}};
}
test('disabled endpoint never authorizes',async()=>{let f=fixture(false);assert.equal((await f.handler(f.req('GET','a'))).status,503)});
test('invalid identity cannot access',async()=>{let f=fixture();assert.equal((await f.handler(f.req('PUT','unknown',digest,jpg))).status,401);assert.equal(f.puts(),0)});
test('private immutable cover, cross-account isolation and idempotence',async()=>{
 let f=fixture();assert.equal((await f.handler(f.req('PUT','a',digest,jpg))).status,200);
 assert.equal((await f.handler(f.req('PUT','a',digest,jpg))).status,200);assert.equal(f.puts(),1);
 assert.deepEqual(new Uint8Array(await (await f.handler(f.req('GET','a',digest))).arrayBuffer()),jpg);
 assert.equal((await f.handler(f.req('GET','b',digest))).status,404);
 assert.equal((await f.handler(f.req('DELETE','b',digest))).status,404);
 assert.deepEqual((await (await f.handler(f.req('GET','b'))).json()).covers,[]);
 assert.equal((await (await f.handler(f.req('GET','a'))).json()).covers.length,1);
});
test('reject invalid hash, metadata, oversized image and arbitrary key',async()=>{
 let f=fixture();assert(jpegEnvelope(jpg));
 assert(!jpegEnvelope(Uint8Array.from([255,216,255,225,0,4,1,1,255,217])));
 assert.equal((await f.handler(f.req('PUT','a','f'.repeat(64),jpg))).status,400);
 assert.equal((await f.handler(f.req('PUT','a',digest,new Uint8Array(MAX_BYTES+1)))).status,413);
 assert.throws(()=>objectKey(a,'../../other',crypto.randomUUID()));assert.equal(f.puts(),0);
});
test('object read integrity failure cannot deliver corrupt bytes',async()=>{
 let f=fixture();await f.handler(f.req('PUT','a',digest,jpg));
 const row=f.db.get(a+'/'+digest);
 f.s3.set(objectKey(a,digest,row.generation),new Uint8Array(jpg.length));assert.equal((await f.handler(f.req('GET','a',digest))).status,503);
});
test('removal fences old generation and identical photo can be restored as new generation',async()=>{
 const f=fixture();
 assert.equal((await f.handler(f.req('PUT','a',digest,jpg))).status,200);
 const first=f.db.get(a+'/'+digest).generation;const oldKey=objectKey(a,digest,first);
 assert.equal((await f.handler(f.req('DELETE','a',digest))).status,200);
 assert(f.seals.has(oldKey));assert(!f.s3.has(oldKey));
 assert.equal((await f.handler(f.req('GET','a',digest))).status,404);
 assert.equal((await f.handler(f.req('PUT','a',digest,jpg))).status,200);
 const second=f.db.get(a+'/'+digest).generation;assert.notEqual(first,second);
 assert.equal((await f.handler(f.req('GET','a',digest))).status,200);
 assert(f.seals.has(oldKey));assert(!f.s3.has(oldKey));
});

test('failed physical cleanup hides removed generation, keeps reservation and supports retry',async()=>{
 const f=fixture();await f.handler(f.req('PUT','a',digest,jpg));
 f.failRemove(true);
 assert.equal((await f.handler(f.req('DELETE','a',digest))).status,503);
 assert.equal(f.db.get(a+'/'+digest).state,'deleting');
 assert.equal((await f.handler(f.req('GET','a',digest))).status,404);
 assert.equal((await f.handler(f.req('PUT','a',digest,jpg))).status,409);
 f.failRemove(false);
 assert.equal((await f.handler(f.req('DELETE','a',digest))).status,200);
 assert.equal(f.db.get(a+'/'+digest).state,'deleted');
});
