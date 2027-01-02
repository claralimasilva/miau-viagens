package br.com.miau.viagens;

/** Conservative public-source limits. All offline network requests, including
 * style/font resources and failures, consume one request; a reservation is
 * persisted before starting a request and only unused bytes of a fully read
 * response may be released. */
final class OfflineMapBudget {
    static final double MERCATOR=85.05112878;
    static final int MAX_REQUESTS=3000, MAX_ESTIMATED_TILES=2400;
    // Leave headroom for HTTP transport framing and buffering.
    static final long MAX_BYTES=49_000_000L, BODY_BYTES=1_048_576L, RESERVATION=BODY_BYTES+16384L;
    static long tiles(double north,double east,double south,double west,int min,int max){
        if(!Double.isFinite(north)||!Double.isFinite(east)||!Double.isFinite(south)||!Double.isFinite(west)
            ||north>MERCATOR||south< -MERCATOR||north<=south||west< -180||east>180
            ||east<=west||east-west>180||min<0||max>16||min>max)
            throw new IllegalArgumentException("Limites do mapa inválidos");
        long total=0;
        for(int z=min;z<=max;z++){
            long n=1L<<z;
            long x1=clamp((long)Math.floor((west+180)/360*n),n);
            long x2=clamp((long)Math.floor((east+180)/360*n),n);
            long y1=clamp((long)Math.floor(y(north)*n),n);
            long y2=clamp((long)Math.floor(y(south)*n),n);
            // OpenFreeMap references vector and Natural Earth raster sources.
            // Count both even above raster maxzoom (conservative).
            total+=2*(x2-x1+1)*(y2-y1+1);
            if(total>MAX_ESTIMATED_TILES)return total;
        }
        return total;
    }
    private static double y(double lat){
        double r=Math.toRadians(lat);
        return (1-Math.log(Math.tan(r)+1/Math.cos(r))/Math.PI)/2;
    }
    private static long clamp(long x,long n){return Math.max(0,Math.min(n-1,x));}
    record Usage(int requests,long bytes){
        Usage{
            if(requests<0||requests>MAX_REQUESTS||bytes<0||bytes>MAX_BYTES)throw new IllegalArgumentException();
        }
        Usage reserve(){
            if(requests>=MAX_REQUESTS||bytes>MAX_BYTES-RESERVATION)throw new IllegalStateException("Limite da região");
            return new Usage(requests+1,bytes+RESERVATION);
        }
        Usage settle(long bodyBytes){
            if(bodyBytes<0||bodyBytes>BODY_BYTES||bytes<RESERVATION)throw new IllegalArgumentException();
            // Preserve framing/buffer allowance even after a complete response.
            return new Usage(requests,bytes-RESERVATION+bodyBytes+16384L);
        }
    }
}
