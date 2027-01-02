import test from 'node:test';
import assert from 'node:assert/strict';
import { makeHandler, buildMessage } from './handler.mjs';
const origin='https://gpdlrimrskohvgcanuod.supabase.co';
const ticket='11111111-1111-4111-8111-111111111111';
const group='22222222-2222-4222-8222-222222222222';
const operation='33333333-3333-4333-8333-333333333333';
const token='synthetic_device_token_1234';
const credentials={origin,adminKey:'service-only',serviceAccount:'fixture',mint:async()=> 'mock-fcm-oauth'};
const request=(body={group,operation},auth=true)=>new Request(origin+'/functions/v1/viagens-push-notify',{
 method:'POST',headers:auth?{Authorization:'Bearer signed.user.token.fixture',apikey:'publishable'}:{},body:JSON.stringify(body)
});
const response=(body,status=200)=>new Response(JSON.stringify(body),{status});
test('rejects missing auth and oversized/extra input before requests',async()=>{
 const handler=makeHandler({...credentials,fetcher:()=>assert.fail('network')});
 assert.equal((await handler(request({},false))).status,401);
 assert.equal((await handler(request({group,operation,target:token}))).status,400);
 assert.equal((await handler(request({group:'x'.repeat(2000),operation}))).status,400);
});
test('actual accepted change resolves targets only with service role and generic FCM',async()=>{
 const calls=[];
 const handler=makeHandler({...credentials,fetcher:async(url,init)=>{
   calls.push({url,body:JSON.parse(init.body),headers:init.headers});
   if(url.endsWith('ticket_v1')) return response(ticket);
   if(url.endsWith('claim_v1')) return response([token,token]);
   if(url.endsWith('messages:send')) return response({name:'ok'});
   assert.fail('unexpected destination');
 }});
 const result=await handler(request());
 assert.equal(result.status,200);assert.deepEqual(await result.json(),{ok:true});
 assert.equal(calls.length,3);assert.equal(calls[0].headers.Authorization,'Bearer signed.user.token.fixture');
 assert.equal(calls[1].headers.Authorization,'Bearer service-only');
 assert.deepEqual(calls[2].body,buildMessage(token));
 assert.deepEqual(calls[2].body.message.data,{kind:'viagens_collab_wake_v1'});
 assert.equal(calls[2].body.message.android.restricted_package_name,'br.com.miau.viagens');
 assert.equal(calls[2].body.message.notification,undefined);
});
test('no-op, replay and denied auth never look up tokens or contact Firebase',async()=>{
 for(const [status,body,expected] of [[200,null,200],[403,{},403],[401,{},403]]){
  let n=0;
  const h=makeHandler({...credentials,fetcher:async()=>{assert.equal(++n,1);return response(body,status);}});
  assert.equal((await h(request())).status,expected);
 }
});
test('failure returns generic retry status, does not reveal target or token',async()=>{
 const handler=makeHandler({...credentials,fetcher:async url=>{
  if(url.endsWith('ticket_v1')) return response(ticket);
  if(url.endsWith('claim_v1')) return response([token]);
  return response({error:token},429);
 }});
 const r=await handler(request());assert.equal(r.status,503);assert.deepEqual(await r.json(),{ok:false});
});
test('wrong target format and excessive fanout fail closed',async()=>{
 for(const body of [['not a valid target'],Array(205).fill(token)]){
  let n=0;const handler=makeHandler({...credentials,fetcher:async()=>{assert.ok(++n<=2);return response(n===1?ticket:body);}});
  assert.equal((await handler(request())).status,503);
 }
});
test('shares the short-lived Google access token across verified sends',async()=>{
 let minted=0;
 const handler=makeHandler({...credentials,mint:async()=>{minted++;return 'short-lived';},
  fetcher:async url=>url.endsWith('ticket_v1')?response(ticket):url.endsWith('claim_v1')?response([token]):response({name:'ok'})});
 await Promise.all([handler(request()),handler(request())]);
 assert.equal(minted,1);
});
test('missing configured service account never calls external services',async()=>{
 const h=makeHandler({...credentials,serviceAccount:'',fetcher:()=>assert.fail('network')});
 assert.equal((await h(request())).status,503);
});
