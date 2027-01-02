// Immutable generation deletion. The current zero-byte seal must survive
// every cleanup; it fences any delayed ordinary If-None-Match write.
export const versionOk=v=>typeof v==='string'&&v.length>0&&v.length<=1024&&v!=='null';
export const isSeal=item=>item?.ContentLength===0&&item.ContentType==='application/octet-stream'&&
  item.Metadata?.['viagens-seal']==='1'&&versionOk(item.VersionId);
export async function sealAndErase(key,ports) {
  await ports.requireVersioning();
  try { await ports.putSealAbsent(key); } catch(e) {
    if(e?.$metadata?.httpStatusCode!==412) throw e;
  }
  let current=await ports.head(key);
  if(!isSeal(current)) {
    if(!current||!versionOk(current.VersionId)||!current.ETag||current.ContentType!=='application/octet-stream'||
       current.Metadata?.sha256!==key.split('/').at(-1).slice(0,-4))throw Error('unexpected object');
    await ports.putSealMatch(key,current.ETag);
    current=await ports.head(key);
  }
  if(!isSeal(current))throw Error('seal');
  const seal=current.VersionId;
  const before=await ports.versions(key);
  if(before.some(x=>x.Key!==key||!versionOk(x.VersionId)))throw Error('scope');
  if(!before.some(x=>x.VersionId===seal&&x.IsLatest===true))throw Error('seal absent');
  for(const item of before) if(item.VersionId!==seal)await ports.eraseVersion(key,item.VersionId);
  const after=await ports.versions(key);
  const latest=await ports.head(key);
  if(after.length!==1||after[0].Key!==key||after[0].VersionId!==seal||after[0].IsLatest!==true||
     !isSeal(latest)||latest.VersionId!==seal)throw Error('cleanup incomplete');
  return seal;
}
