// Small private cover objects, no direct S3 credentials or signed PUT to an APK.
export const MAX_BYTES = 1024 * 1024;
export const HEX = /^[a-f0-9]{64}$/;
const UUID = /^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/;
const json = (status, body) => new Response(JSON.stringify(body), {
  status, headers: {'content-type':'application/json','cache-control':'private, no-store','x-content-type-options':'nosniff'},
});
const bytesResponse = bytes => new Response(bytes, {
  status:200, headers:{'content-type':'image/jpeg','content-length':String(bytes.length),'cache-control':'private, no-store','x-content-type-options':'nosniff'},
});
export const sha256 = async bytes => Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',bytes)), x=>x.toString(16).padStart(2,'0')).join('');
export function objectKey(owner, digest, gen) {
  if (!UUID.test(owner)||!HEX.test(digest)||!UUID.test(gen)) throw Error('key');
  return `miau-viagens/covers-v1/${owner}/${gen}/${digest}.jpg`;
}
// Require the output of the native JPEG encoder: bound dimensions, reject
// EXIF/XMP/IPTC/comment segments and non-JPEG before passing to the decoder.
export function jpegEnvelope(bytes) {
  if (bytes.length < 20 || bytes[0]!==255 || bytes[1]!==216 ||
      bytes.at(-2)!==255 || bytes.at(-1)!==217) return false;
  let p=2, frame=false;
  while (p<bytes.length-2) {
    if (bytes[p++]!==255) return false;
    while (bytes[p]===255) p++;
    const marker=bytes[p++];
    if (marker===0xda) return frame && p+2<bytes.length;
    if (marker===0xd9 || marker===0xd8 || marker===0 || marker>=0xd0&&marker<=0xd7) return false;
    if (marker===0xfe || marker>=0xe1&&marker<=0xef) return false;
    if (p+2>bytes.length) return false;
    const len=bytes[p]*256+bytes[p+1];
    if (len<2||p+len>bytes.length-2) return false;
    if ([0xc0,0xc1,0xc2].includes(marker)) {
      if (frame||len<8||bytes[p+2]!==8) return false;
      const h=bytes[p+3]*256+bytes[p+4],w=bytes[p+5]*256+bytes[p+6];
      if (!w||!h||w>1024||h>1024) return false;
      frame=true;
    }
    p+=len;
  }
  return false;
}
async function readBounded(req) {
  const claimed=req.headers.get('content-length');
  if (req.headers.get('content-type')!=='image/jpeg' || !claimed || !/^[1-9][0-9]{0,6}$/.test(claimed)) throw Error('invalid_image');
  const expected=Number(claimed);
  if(expected>MAX_BYTES||!req.body) throw Error('too_large');
  const reader=req.body.getReader();
  const bytes=new Uint8Array(expected); let offset=0;
  try {
    while(true) {
      const {value,done}=await reader.read();
      if(done) break;
      if(!value||offset+value.length>expected) throw Error('too_large');
      bytes.set(value,offset); offset+=value.length;
    }
  } finally {await reader.cancel().catch(()=>{});}
  if(offset!==expected||!jpegEnvelope(bytes)) throw Error('invalid_image');
  return bytes;
}
// verifyCaller must validate a genuine, non-anonymous, dedicated Conta Miau
// OAuth access token. All ledger and object operations use only its subject.
// reserve is an atomic DB reservation including quotas and rate limits.
export function createHandler({enabled,verifyCaller,ledger,objects,decodeJpeg}) {
  return async req => {
    if(!enabled) return json(503,{code:'disabled'});
    let owner;
    try {owner=await verifyCaller(req);} catch (_) {return json(401,{code:'auth'});}
    if(typeof owner!=='string'||!UUID.test(owner)) return json(401,{code:'auth'});
    const url=new URL(req.url), digest=url.searchParams.get('sha256');
    if([...url.searchParams.keys()].some(k=>k!=='sha256')||url.searchParams.getAll('sha256').length>1) return json(400,{code:'invalid'});
    try {
      if(!(await ledger.limit(owner,req.method==='GET'?'read':req.method==='DELETE'?'delete':'write'))) return json(429,{code:'rate_limit'});
      if(req.method==='GET'&&digest===null) {
        return json(200,{covers:await ledger.list(owner)});
      }
      if(!digest||!HEX.test(digest)) return json(400,{code:'invalid'});
      if(req.method==='GET'){
        const row=await ledger.read(owner,digest);
        if(!row||row.state!=='ready') return json(404,{code:'not_found'});
        const bytes=await objects.read(objectKey(owner,digest,row.generation),row.bytes);
        if(!(bytes instanceof Uint8Array)||bytes.length!==row.bytes||await sha256(bytes)!==digest) return json(503,{code:'integrity'});
        return bytesResponse(bytes);
      }
      if(req.method==='DELETE') {
        const row=await ledger.beginRemove(owner,digest);
        if(!row) return json(404,{code:'not_found'});
        const key=objectKey(owner,digest,row.generation);
        const version=await objects.sealAndErase(key);
        await ledger.finishRemove(owner,digest,row.generation,version);
        return json(200,{removed:true,sha256:digest});
      }
      if(req.method!=='PUT') return json(405,{code:'method'});
      let bytes;
      try {bytes=await readBounded(req);} catch(e){return json(e.message==='too_large'?413:400,{code:'invalid_image'});}
      if(await sha256(bytes)!==digest) return json(400,{code:'hash'});
      try {if(!await decodeJpeg(bytes))return json(400,{code:'invalid_image'});} catch(_){return json(400,{code:'invalid_image'});}
      const reservation=await ledger.reserve(owner,digest,bytes.length);
      if(reservation.status==='quota') return json(409,{code:'quota'});
      if(reservation.status==='rate_limit') return json(429,{code:'rate_limit'});
      if(!UUID.test(reservation.generation??'')||(reservation.status!=='ready'&&reservation.status!=='pending')) return json(409,{code:'conflict'});
      const key=objectKey(owner,digest,reservation.generation);
      if(reservation.status==='ready') {
        const verified=await objects.read(key,bytes.length);
        if(verified.length!==bytes.length||await sha256(verified)!==digest) return json(503,{code:'integrity'});
        return json(200,{sha256:digest,bytes:bytes.length});
      }
      // conditional immutable write; retry after lost reply can only verify the same bytes
      await objects.put(key,bytes,digest);
      const checked=await objects.read(key,bytes.length);
      if(checked.length!==bytes.length||await sha256(checked)!==digest) return json(503,{code:'integrity'});
      await ledger.complete(owner,digest,reservation.generation,bytes.length);
      return json(200,{sha256:digest,bytes:bytes.length});
    } catch (_) {return json(503,{code:'temporary'});}
  };
}
