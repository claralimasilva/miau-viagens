// Private opaque MVB v1 objects. No backup password or plaintext reaches the server.
export const MAX_BYTES = 16 * 1024 * 1024;
export const MIME = 'application/octet-stream';
export const HEX = /^[a-f0-9]{64}$/;
export const UUID = /^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/;
const headers = {'cache-control':'private, no-store','x-content-type-options':'nosniff'};
const json = (status,body) => new Response(JSON.stringify(body),{status,headers:{...headers,'content-type':'application/json'}});
export const sha256 = async bytes => Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',bytes)), x=>x.toString(16).padStart(2,'0')).join('');
export const envelope = bytes => bytes instanceof Uint8Array && bytes.length>=49 && bytes.length<=MAX_BYTES &&
  bytes[0]===77 && bytes[1]===86 && bytes[2]===66 && bytes[3]===1;
export function objectKey(owner,digest,generation) {
  if(!UUID.test(owner)||!HEX.test(digest)||!UUID.test(generation)) throw Error('invalid key');
  return `miau-viagens/backup-v1/${owner}/${generation}/${digest}.mvb`;
}
async function readBounded(req) {
  const claimed=req.headers.get('content-length');
  if(req.headers.get('content-type')!==MIME || !claimed || !/^[1-9][0-9]{1,7}$/.test(claimed)) throw Error('invalid');
  const length=Number(claimed);
  if(length>MAX_BYTES) throw Error('too_large');
  if(length<49||!req.body||req.headers.has('content-encoding')) throw Error('invalid');
  const bytes=new Uint8Array(length), reader=req.body.getReader();let offset=0;
  try {for(;;) {
    const {done,value}=await reader.read();if(done)break;
    if(!value||offset+value.length>length)throw Error('too_large');
    bytes.set(value,offset);offset+=value.length;
  }} finally {await reader.cancel().catch(()=>{});}
  if(offset!==length||!envelope(bytes))throw Error('invalid');
  return bytes;
}
function validRow(row) {
  return row && UUID.test(row.generation??'')&&HEX.test(row.digest??'') &&
    Number.isInteger(row.bytes)&&row.bytes>=49&&row.bytes<=MAX_BYTES &&
    ['pending','ready','deleting'].includes(row.state);
}
export function createHandler({enabled,verifyCaller,verifyMaintenance,ledger,objects}) {
  async function removeExact(owner,digest,generation) {
    const seal=await objects.sealAndErase(objectKey(owner,digest,generation));
    await ledger.finishRemove(owner,digest,generation,seal);
  }
  return async req => {
    const url=new URL(req.url), digest=url.searchParams.get('sha256'), generation=url.searchParams.get('id');
    if([...url.searchParams.keys()].some(k=>!['id','sha256'].includes(k))||
      url.searchParams.getAll('id').length>1||url.searchParams.getAll('sha256').length>1)return json(400,{code:'invalid'});
    // Secret-bound scheduled maintenance, no caller-controlled object selection.
    if(req.method==='POST'){
      if(url.search) return json(400,{code:'invalid'});
      if(!await verifyMaintenance(req))return json(401,{code:'auth'});
      // HTTP runtimes may represent a zero-byte POST as a non-null stream
      // (observed with pg_net). Permit only an actually empty stream, never
      // JSON, a caller-selected object, or a compressed payload.
      if(req.headers.has('content-encoding')||
         (req.headers.has('content-length')&&req.headers.get('content-length')!=='0'))
        return json(400,{code:'invalid'});
      if(req.body!==null){
        const reader=req.body.getReader();
        let empty=false;
        try{
          for(let i=0;i<2;i++){
            const {done,value}=await reader.read();
            if(done){empty=true;break;}
            if(!value||value.byteLength!==0)break;
          }
        }catch{}finally{await reader.cancel().catch(()=>{});}
        if(!empty)return json(400,{code:'invalid'});
      }
      try{
        const rows=await ledger.expired();
        if(!Array.isArray(rows)||rows.length>4)throw Error('cleanup limit');
        let failed=0;
        for(const row of rows)try{await removeExact(row.owner,row.digest,row.generation);}catch{failed++;}
        return json(failed?503:200,{processed:rows.length-failed});
      }catch{return json(503,{code:'temporary'});}
    }
    if(!enabled)return json(503,{code:'disabled'});
    const validMethod=['GET','PUT','DELETE'].includes(req.method);
    if(!validMethod)return json(405,{code:'method'});
    if(req.method==='PUT' ? !digest||!HEX.test(digest)||generation!==null :
      digest!==null|| (generation!==null&&!UUID.test(generation))|| (req.method==='DELETE'&&generation===null))
      return json(400,{code:'invalid'});
    let owner;
    try{owner=await verifyCaller(req);}catch{return json(401,{code:'auth'});}
    if(!UUID.test(owner??''))return json(401,{code:'auth'});
    try{
      if(!await ledger.limit(owner,req.method==='GET'?'read':req.method==='DELETE'?'delete':'write'))return json(429,{code:'rate_limit'});
      if(req.method==='GET'&&generation===null){
        const rows=await ledger.list(owner);
        if(!Array.isArray(rows)||rows.length>3||rows.some(row=>!validRow(row)))throw Error('list');
        return json(200,{backups:rows.map(row=>({
          generation:row.generation,digest:row.digest,bytes:row.bytes,state:row.state,
          created_at:row.created_at,expires_at:row.expires_at,
        }))});
      }
      if(req.method==='GET'){
        const row=await ledger.read(owner,generation);
        if(!row||row.state!=='ready')return json(404,{code:'not_found'});
        if(!validRow(row)||row.generation!==generation)throw Error('response');
        const bytes=await objects.read(objectKey(owner,row.digest,generation),row.bytes);
        if(!envelope(bytes)||bytes.length!==row.bytes||await sha256(bytes)!==row.digest)return json(503,{code:'integrity'});
        // Revalidate authorization and exact live generation before returning bytes.
        if(await verifyCaller(req)!==owner)return json(401,{code:'auth'});
        const latest=await ledger.read(owner,generation);
        if(!latest||latest.state!=='ready'||latest.generation!==generation||latest.digest!==row.digest||latest.bytes!==row.bytes)
          return json(404,{code:'not_found'});
        return new Response(bytes,{headers:{...headers,'content-type':MIME,'content-length':String(bytes.length)}});
      }
      if(req.method==='DELETE'){
        const row=await ledger.beginRemove(owner,generation);
        if(!row)return json(404,{code:'not_found'});
        if(!validRow(row)||row.generation!==generation||row.state!=='deleting')throw Error('response');
        await removeExact(owner,row.digest,generation);
        return json(200,{removed:true,id:generation});
      }
      let bytes;
      try{bytes=await readBounded(req);}catch(e){return json(e.message==='too_large'?413:400,{code:'invalid'});}
      if(await sha256(bytes)!==digest)return json(400,{code:'hash'});
      // Re-check live session immediately before reservation and write.
      if(await verifyCaller(req)!==owner)return json(401,{code:'auth'});
      const reservation=await ledger.reserve(owner,digest,bytes.length);
      if(reservation.status==='quota')return json(409,{code:'quota'});
      if(!UUID.test(reservation.generation??'')||!['ready','pending'].includes(reservation.status))
        return json(409,{code:'conflict'});
      const key=objectKey(owner,digest,reservation.generation);
      if(reservation.status==='pending')await objects.put(key,bytes,digest);
      const checked=await objects.read(key,bytes.length);
      if(!envelope(checked)||checked.length!==bytes.length||await sha256(checked)!==digest)
        return json(503,{code:'integrity'});
      if(await verifyCaller(req)!==owner)return json(401,{code:'auth'});
      await ledger.complete(owner,digest,reservation.generation,bytes.length);
      return json(200,{id:reservation.generation,sha256:digest,bytes:bytes.length});
    }catch{return json(503,{code:'temporary'});}
  };
}
