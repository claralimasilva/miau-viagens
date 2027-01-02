// Candidate for Supabase Edge deployment. Do not deploy until the ledger
// migration, exact S3 IAM/prefix, dedicated OAuth client and gate are approved.
import { createClient } from "npm:@supabase/supabase-js@2.121.0";
import { S3Client, PutObjectCommand, GetObjectCommand, HeadObjectCommand, GetBucketVersioningCommand, ListObjectVersionsCommand, DeleteObjectCommand } from "npm:@aws-sdk/client-s3@3.1200.0";
import { createHandler, MAX_BYTES, MIME, UUID } from "./contract.mjs";
import { sealAndErase, versionOk } from "./seal.mjs";
import { verifyLiveConsent } from "./oauth-proof.mjs";
const env = (key: string) => Deno.env.get(key) ?? "";
const origin="https://gpdlrimrskohvgcanuod.supabase.co";
const clientId=env("MIAU_VIAGENS_OAUTH_CLIENT_ID");
const bucket=env("MIAU_VIAGENS_BACKUP_S3_BUCKET");
const region=env("MIAU_VIAGENS_BACKUP_S3_REGION");
const configured=env("SUPABASE_URL")===origin &&
  clientId==="3bee197a-a755-40b8-aee8-c755012e040e" &&
  /^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$/.test(bucket) &&
  bucket===env("MIAU_VIAGENS_BACKUP_S3_APPROVED_BUCKET") &&
  region==="us-east-2" &&
  !!env("SUPABASE_SERVICE_ROLE_KEY") &&
  !!env("MIAU_VIAGENS_BACKUP_AWS_ACCESS_KEY_ID") &&
  !!env("MIAU_VIAGENS_BACKUP_AWS_SECRET_ACCESS_KEY") &&
  /^[a-f0-9]{64}$/.test(env("MIAU_VIAGENS_BACKUP_MAINTENANCE_SECRET"));
const disabled=()=>new Response('{"code":"disabled"}',{status:503,headers:{"content-type":"application/json","cache-control":"private, no-store"}});
if (!configured) {
  Deno.serve(disabled);
} else {
  const admin=createClient(origin,env("SUPABASE_SERVICE_ROLE_KEY"),{auth:{persistSession:false,autoRefreshToken:false}});
  const s3=new S3Client({region,maxAttempts:1,credentials:{
    accessKeyId:env("MIAU_VIAGENS_BACKUP_AWS_ACCESS_KEY_ID"),
    secretAccessKey:env("MIAU_VIAGENS_BACKUP_AWS_SECRET_ACCESS_KEY"),
    ...(env("MIAU_VIAGENS_BACKUP_AWS_SESSION_TOKEN")?{sessionToken:env("MIAU_VIAGENS_BACKUP_AWS_SESSION_TOKEN")}:{})
  }});
  async function rpc(name:string,args:Record<string,unknown>) {
    const {data,error}=await admin.rpc(name,args);
    if(error) throw Error("ledger");
    return data;
  }
  const verifyCaller=async(req:Request)=>{
    const header=req.headers.get("authorization")??"";
    if(!/^Bearer [A-Za-z0-9._-]{20,16384}$/.test(header)) return null;
    const token=header.slice(7);
    // getClaims verifies JWT signature/expiry; do not authorize from raw JWT JSON.
    const {data,error}=await admin.auth.getClaims(token);
    const c=data?.claims;
    if(error||!c||c.iss!==origin+"/auth/v1"||c.role!=="authenticated"||
       c.is_anonymous!==false||c.client_id!==clientId||typeof c.sub!=="string"||!UUID.test(c.sub)||
       typeof c.session_id!=="string"||!UUID.test(c.session_id)) return null;
    // Confirm the OAuth subject and verified email against Auth itself.
    const user=await fetch(origin+"/auth/v1/oauth/userinfo",{headers:{
      Authorization:header,apikey:env("SUPABASE_ANON_KEY")
    },redirect:"error",signal:AbortSignal.timeout(10000)});
    if(!user.ok) return null;
    const identity=await user.json();
    if(identity.sub!==c.sub || identity.email_verified!==true) return null;
    // The central pre-request/RPC checks the live OAuth session, client and
    // consent on every operation; a valid cached JWT alone is insufficient.
    if(!await verifyLiveConsent(header,env("SUPABASE_ANON_KEY"))) return null;
    return c.sub;
  };
  const ledger={
    async limit(owner:string,kind:string) {
      return await rpc("viagens_backup_limit",{p_owner:owner,p_kind:kind})===true;
    },
    async reserve(owner:string,digest:string,bytes:number) {
      return rpc("viagens_backup_reserve",{p_owner:owner,p_digest:digest,p_bytes:bytes});
    },
    async complete(owner:string,digest:string,generation:string,bytes:number) {
      if(await rpc("viagens_backup_complete",{p_owner:owner,p_digest:digest,p_gen:generation,p_bytes:bytes})!==true) throw Error("complete");
    },
    async beginRemove(owner:string,generation:string) {
      const rows=await rpc("viagens_backup_begin_remove",{p_owner:owner,p_gen:generation});
      return rows?.[0]??null;
    },
    async finishRemove(owner:string,digest:string,generation:string,version:string) {
      if(await rpc("viagens_backup_finish_remove",{p_owner:owner,p_digest:digest,p_gen:generation,p_seal:version})!==true) throw Error("remove");
    },
    async list(owner:string) {
      return rpc("viagens_backup_list",{p_owner:owner});
    },
    async expired() { return rpc("viagens_backup_expired",{}); },
    async read(owner:string,generation:string) {
      const rows=await rpc("viagens_backup_read",{p_owner:owner,p_gen:generation});
      return rows?.[0]??null;
    },
  };
  const keyOk=(key:string)=>/^miau-viagens\/backup-v1\/[0-9a-f-]{36}\/[0-9a-f-]{36}\/[a-f0-9]{64}\.mvb$/.test(key);
  async function requireVersioning() {
    const status=await s3.send(new GetBucketVersioningCommand({Bucket:bucket}),{abortSignal:AbortSignal.timeout(10000)});
    if(status.Status!=="Enabled") throw Error("versioning required");
  }
  async function head(key:string) {
    try {return await s3.send(new HeadObjectCommand({Bucket:bucket,Key:key}),{abortSignal:AbortSignal.timeout(10000)});}
    catch(e) {
      if((e as {$metadata?:{httpStatusCode?:number}}).$metadata?.httpStatusCode===404) return null;
      throw e;
    }
  }
  async function versions(key:string) {
    const data=await s3.send(new ListObjectVersionsCommand({Bucket:bucket,Prefix:key,MaxKeys:32}),{abortSignal:AbortSignal.timeout(10000)});
    if(data.IsTruncated) throw Error("version limit");
    const entries=[...(data.Versions??[]),...(data.DeleteMarkers??[])].filter(x=>x.Key===key);
    if(entries.some(x=>!versionOk(x.VersionId))) throw Error("invalid version");
    return entries;
  }
  const objects={
    async put(key:string,bytes:Uint8Array,digest:string) {
      if(!keyOk(key)||bytes.length>MAX_BYTES) throw Error("scope");
      await requireVersioning();
      try {
        await s3.send(new PutObjectCommand({Bucket:bucket,Key:key,Body:bytes,
          ContentType:MIME,ContentLength:bytes.length,IfNoneMatch:"*",
          ServerSideEncryption:"AES256",CacheControl:"private, no-store",
          Metadata:{sha256:digest}}),{abortSignal:AbortSignal.timeout(20000)});
      } catch(e) {
        if((e as {$metadata?:{httpStatusCode?:number}}).$metadata?.httpStatusCode!==412) throw e;
      }
    },
    async read(key:string,expected:number) {
      if(!keyOk(key)||expected<49||expected>MAX_BYTES) throw Error("scope");
      const result=await s3.send(new GetObjectCommand({Bucket:bucket,Key:key}),{abortSignal:AbortSignal.timeout(20000)});
      if(result.ContentLength!==expected||result.ContentType!==MIME||!result.Body) throw Error("length");
      const reader=result.Body.transformToWebStream().getReader();
      const bytes=new Uint8Array(expected); let offset=0;
      try { while(true) {const {value,done}=await reader.read();if(done)break;
        if(!value||offset+value.length>expected)throw Error("length");
        bytes.set(value,offset);offset+=value.length;
      } } finally {await reader.cancel().catch(()=>{});}
      if(offset!==expected)throw Error("length");
      return bytes;
    },
    async sealAndErase(key:string) {
      if(!keyOk(key))throw Error("scope");
      const body={
        Bucket:bucket,Key:key,Body:new Uint8Array(),ContentLength:0,
        ContentType:"application/octet-stream",ServerSideEncryption:"AES256" as const,
        CacheControl:"private, no-store",Metadata:{"viagens-seal":"1"},
      };
      return sealAndErase(key,{
        requireVersioning,
        head,
        versions,
        async putSealAbsent() {
          await s3.send(new PutObjectCommand({...body,IfNoneMatch:"*"}),{abortSignal:AbortSignal.timeout(20000)});
        },
        async putSealMatch(_key:string,etag:string) {
          await s3.send(new PutObjectCommand({...body,IfMatch:etag}),{abortSignal:AbortSignal.timeout(20000)});
        },
        async eraseVersion(_key:string,version:string) {
          await s3.send(new DeleteObjectCommand({Bucket:bucket,Key:key,VersionId:version}),
            {abortSignal:AbortSignal.timeout(10000)});
        }
      });
    },
  };
  const verifyMaintenance=async(req:Request)=>{
    const supplied=req.headers.get("x-miau-backup-maintenance")??"";
    if(!/^[a-f0-9]{64}$/.test(supplied))return false;
    // Constant-time comparison of equal-length secret digests.
    const expected=env("MIAU_VIAGENS_BACKUP_MAINTENANCE_SECRET");
    const enc=new TextEncoder();
    const key=await crypto.subtle.importKey("raw",enc.encode(expected),{name:"HMAC",hash:"SHA-256"},false,["sign","verify"]);
    const probe=enc.encode("viagens-backup-maintenance-v1");
    const suppliedKey=await crypto.subtle.importKey("raw",enc.encode(supplied),{name:"HMAC",hash:"SHA-256"},false,["sign"]);
    return crypto.subtle.verify("HMAC",key,await crypto.subtle.sign("HMAC",suppliedKey,probe),probe);
  };
  Deno.serve(createHandler({enabled:env("MIAU_VIAGENS_BACKUP_S3_ENABLED")==="true",verifyCaller,verifyMaintenance,ledger,objects}));
}
