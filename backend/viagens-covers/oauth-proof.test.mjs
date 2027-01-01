import assert from 'node:assert/strict';
import {test} from 'node:test';
import {verifyLiveConsent} from './oauth-proof.mjs';
const token='Bearer xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx';
const key='public-key';
test('uses exact protected RPC and user bearer, returns only boolean true',async()=>{
 let called=0;
 assert.equal(await verifyLiveConsent(token,key,async(url,options)=>{
  called++;assert.equal(url,'https://gpdlrimrskohvgcanuod.supabase.co/rest/v1/rpc/viagens_cover_authorized');
  assert.equal(options.method,'POST');assert.deepEqual(options.headers,{Authorization:token,apikey:key,'Content-Type':'application/json'});
  assert.equal(options.body,'{}');assert.equal(options.redirect,'error');assert.equal(options.cache,'no-store');assert.ok(options.signal);
  return new Response('true',{status:200});
 }),true); assert.equal(called,1);
});
test('revoked, disabled or foreign client and failed gateway deny',async()=>{
 for(const status of [401,403,429,500])assert.equal(await verifyLiveConsent(token,key,async()=>new Response('true',{status})),false);
 assert.equal(await verifyLiveConsent(token,key,async()=>new Response('false')),false);
});
test('invalid shape/JSON/oversized responses fail closed',async()=>{
 for(const value of ['null','{"allowed":true}','"true"','invalid',' '.repeat(100)+'true'])assert.equal(await verifyLiveConsent(token,key,async()=>new Response(value)),false);
});
test('network rejection fails closed; invalid inputs never invoke',async()=>{
 assert.equal(await verifyLiveConsent(token,key,async()=>{throw Error('offline');}),false);
 let called=false;const f=async()=>{called=true;return new Response('true');};
 assert.equal(await verifyLiveConsent('wrong',key,f),false);assert.equal(await verifyLiveConsent(token,'',f),false);assert.equal(called,false);
});
