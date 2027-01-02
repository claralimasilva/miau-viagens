const PROJECT = 'miauboxd';
const KIND = 'viagens_collab_wake_v1';
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const tokenPattern = /^[A-Za-z0-9:_-]{20,4096}$/;
const json = (object,status=200) => new Response(JSON.stringify(object),{
  status,headers:{'Content-Type':'application/json','Cache-Control':'no-store'}
});
const b64 = bytes => btoa(String.fromCharCode(...new Uint8Array(bytes)))
  .replaceAll('+','-').replaceAll('/','_').replaceAll('=','');
const encode = value => b64(new TextEncoder().encode(JSON.stringify(value)));
const call = (fetcher,url,headers,body,timeout=7000) =>
  fetcher(url,{method:'POST',headers,body:JSON.stringify(body),
    redirect:'error',cache:'no-store',signal:AbortSignal.timeout(timeout)});
async function smallJson(response,max=1024*1024) {
  const reader=response.body?.getReader();
  if (!reader) throw Error('empty body');
  const chunks=[];let count=0;
  try {
    for (;;) {
      const {done,value}=await reader.read();
      if(done) break;
      count+=value.byteLength;
      if(count>max) throw Error('response limit');
      chunks.push(value);
    }
  } finally { await reader.cancel().catch(()=>{}); }
  const all=new Uint8Array(count);let offset=0;
  for(const chunk of chunks){all.set(chunk,offset);offset+=chunk.byteLength;}
  return JSON.parse(new TextDecoder().decode(all));
}
async function googleToken(raw,fetcher) {
  const account=JSON.parse(raw);
  if (account.type!=='service_account' || account.project_id!==PROJECT ||
      typeof account.client_email!=='string' ||
      !(account.client_email.endsWith('@miauboxd.iam.gserviceaccount.com') || account.client_email==='miauboxd@appspot.gserviceaccount.com') ||
      typeof account.private_key!=='string' ||
      !account.private_key.startsWith('-----BEGIN PRIVATE KEY-----')) throw Error('invalid FCM config');
  const key=await crypto.subtle.importKey('pkcs8',Uint8Array.from(atob(
    account.private_key.replace(/-----BEGIN PRIVATE KEY-----|-----END PRIVATE KEY-----|\s/g,'')),c=>c.charCodeAt(0)),
    {name:'RSASSA-PKCS1-v1_5',hash:'SHA-256'},false,['sign']);
  const iat=Math.floor(Date.now()/1000);
  const assertion=encode({alg:'RS256',typ:'JWT'})+'.'+encode({
    iss:account.client_email,scope:'https://www.googleapis.com/auth/firebase.messaging',
    aud:'https://oauth2.googleapis.com/token',iat,exp:iat+600,
  });
  const signature=b64(await crypto.subtle.sign('RSASSA-PKCS1-v1_5',key,new TextEncoder().encode(assertion)));
  const response=await fetcher('https://oauth2.googleapis.com/token',{
    method:'POST',headers:{'Content-Type':'application/x-www-form-urlencoded'},
    body:new URLSearchParams({grant_type:'urn:ietf:params:oauth:grant-type:jwt-bearer',assertion:assertion+'.'+signature}),
    redirect:'error',cache:'no-store',signal:AbortSignal.timeout(5000)
  });
  if(!response.ok) throw Error('FCM authentication failed');
  const data=await smallJson(response,8192);
  if(typeof data.access_token!=='string' || data.access_token.length>8192) throw Error('FCM authentication failed');
  return data.access_token;
}
export function buildMessage(token) {
  if(!tokenPattern.test(token)) throw Error('invalid target');
  return {message:{token,data:{kind:KIND},android:{
    priority:'HIGH',ttl:'300s',collapse_key:KIND,restricted_package_name:'br.com.miau.viagens'
  }}};
}

export function makeHandler({origin,adminKey,serviceAccount,fetcher=fetch,mint=googleToken}) {
  let cached=null;
  let inFlight=null;
  const accessToken=async()=>{
    if(cached && cached.until>Date.now())return cached.value;
    if(!inFlight){
      inFlight=Promise.resolve().then(()=>mint(serviceAccount,fetcher))
        .then(value=>{cached={value,until:Date.now()+240000};return value;})
        .finally(()=>{inFlight=null;});
    }
    return inFlight;
  };
  // This deployment is specific to the existing Supabase project, not a
  // user-controlled host or arbitrary proxy.
  return async req => {
    if(req.method!=='POST') return json({ok:false},405);
    if(origin!=='https://gpdlrimrskohvgcanuod.supabase.co' || !adminKey || !serviceAccount) return json({ok:false},503);
    const authorization=req.headers.get('Authorization')??'';
    const apikey=req.headers.get('apikey')??'';
    if(!/^Bearer [A-Za-z0-9._-]{20,16384}$/.test(authorization)||!apikey||apikey.length>4096) return json({ok:false},401);
    let args;
    try{
      args=await smallJson(req,1024);
      if(!args||typeof args!=='object'||Array.isArray(args)||Object.keys(args).sort().join(',')!=='group,operation'
        ||typeof args.group!=='string'||typeof args.operation!=='string'||!uuid.test(args.group)||!uuid.test(args.operation))
        return json({ok:false},400);
    }catch{return json({ok:false},400);}
    try{
      const ticketRes=await call(fetcher,origin+'/rest/v1/rpc/viagens_push_ticket_v1',
        {Authorization:authorization,apikey,'Content-Type':'application/json'},{g:args.group,op:args.operation});
      if(ticketRes.status===401||ticketRes.status===403) return json({ok:false},403);
      if(!ticketRes.ok) return json({ok:false},503);
      const ticket=await smallJson(ticketRes,128);
      if(ticket===null) return json({ok:true});
      if(typeof ticket!=='string'||!uuid.test(ticket)) return json({ok:false},503);
      const claimRes=await call(fetcher,origin+'/rest/v1/rpc/viagens_push_claim_v1',
        {Authorization:'Bearer '+adminKey,apikey:adminKey,'Content-Type':'application/json'},{t:ticket});
      if(!claimRes.ok) return json({ok:false},503);
      const tokens=await smallJson(claimRes);
      if(!Array.isArray(tokens)||tokens.length>204||tokens.some(t=>typeof t!=='string'||!tokenPattern.test(t)))return json({ok:false},503);
      if(tokens.length===0)return json({ok:true});
      const bearer=await accessToken();
      // Firebase is a best-effort hint, not the data authority. Parallel but
      // bounded and with explicit timeouts; periodic sync covers any failure.
      let failed=false;
      const targets=[...new Set(tokens)];
      for(let offset=0;offset<targets.length;offset+=16){
        const batch=targets.slice(offset,offset+16);
        const result=await Promise.allSettled(batch.map(async token=>{
          const response=await call(fetcher,'https://fcm.googleapis.com/v1/projects/'+PROJECT+'/messages:send',
            {Authorization:'Bearer '+bearer,'Content-Type':'application/json'},buildMessage(token),4000);
          await response.body?.cancel().catch(()=>{});
          if(response.status===401 && cached?.value===bearer) cached=null;
          return response.ok;
        }));
        failed ||= result.some(x=>x.status==='rejected'||x.value!==true);
      }
      return json({ok:!failed},failed?503:200);
    }catch{return json({ok:false},503);}
  };
}
