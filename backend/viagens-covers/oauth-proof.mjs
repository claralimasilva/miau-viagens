// The project's existing pre-request guard permits exactly this boolean
// RPC for the dedicated Viagens client, only with a live session + consent.
// Calling with the user's bearer (never the service role) is essential.
const URL = 'https://gpdlrimrskohvgcanuod.supabase.co/rest/v1/rpc/viagens_cover_authorized';
export async function verifyLiveConsent(authorization, apikey, fetcher=fetch) {
  if (typeof authorization!=='string' || !/^Bearer [A-Za-z0-9._-]{20,16384}$/.test(authorization) ||
      typeof apikey!=='string' || !apikey || apikey.length>4096) return false;
  try {
    const response=await fetcher(URL,{
      method:'POST',headers:{Authorization:authorization,apikey,'Content-Type':'application/json'},
      body:'{}',redirect:'error',cache:'no-store',signal:AbortSignal.timeout(10000),
    });
    if(response.status!==200) return false;
    const body=await response.text();
    return body.length<=64 && JSON.parse(body)===true;
  } catch (_) { return false; }
}
