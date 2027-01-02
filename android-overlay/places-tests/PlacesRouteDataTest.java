package br.com.miau.viagens;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.List;
import okhttp3.MediaType;
import okhttp3.Protocol;
import okhttp3.Request;
import okhttp3.Response;
import okhttp3.ResponseBody;
import org.junit.Test;
import static org.junit.Assert.*;

/** Synthetic contract only. No call is ever executed against a route provider. */
public final class PlacesRouteDataTest {
    private static final PlacesRouteData.Pair POINTS = new PlacesRouteData.Pair(
        new PlacesRouteData.Point(10.1,20.2),new PlacesRouteData.Point(10.2,20.3));

    private static String geo(String coordinates) {
        return "{\"code\":\"Ok\",\"routes\":[{\"distance\":14000.5,\"duration\":654.3," +
            "\"geometry\":{\"type\":\"LineString\",\"coordinates\":"+coordinates+"}}]}";
    }

    private static PlacesRouteData.Route parse(String value) throws IOException {
        return PlacesRouteData.parse(value.getBytes(StandardCharsets.UTF_8),POINTS,200);
    }

    private interface Action { void run() throws Exception; }
    private static void rejected(Action action) throws Exception {
        try { action.run(); fail("Expected IO/validation denial"); }
        catch (IOException | IllegalArgumentException expected) { /* expected */ }
    }

    @Test public void fixedEndpointAndDataMinimization() throws Exception {
        Request request = PlacesRouteData.request(POINTS);
        assertTrue(request.url().isHttps());
        assertEquals(PlacesRouteData.HOST,request.url().host());
        assertEquals(443,request.url().port());
        assertEquals("/route/v1/driving/20.200000,10.100000;20.300000,10.200000",request.url().encodedPath());
        assertEquals("geojson",request.url().queryParameter("geometries"));
        assertEquals("simplified",request.url().queryParameter("overview"));
        for(String p : Arrays.asList("alternatives","steps","generate_hints"))
            assertEquals("false",request.url().queryParameter(p));
        assertEquals("1000;1000",request.url().queryParameter("radiuses"));
        assertEquals(6,request.url().querySize());
        assertEquals("GET",request.method());
        assertNull(request.body());
        assertNull(request.header("Authorization"));
        assertNull(request.header("Cookie"));
        assertNull(request.header("Referer"));
        assertEquals("identity",request.header("Accept-Encoding"));
        assertEquals("no-store",request.header("Cache-Control"));
        assertEquals(PlacesRouteData.USER_AGENT,request.header("User-Agent"));
        rejected(() -> new PlacesRouteData.Point(Double.NaN,20.2));
        rejected(() -> new PlacesRouteData.Point(86,20.2));
        rejected(() -> new PlacesRouteData.Point(10,181));
        rejected(() -> new PlacesRouteData.Pair(new PlacesRouteData.Point(10.1,20.2),
            new PlacesRouteData.Point(10.10000001,20.20000001)));
    }

    @Test public void parsesRoadDistanceDurationAndGeometry() throws Exception {
        var route = parse(geo("[[20.2,10.1],[20.23,10.15],[20.3,10.2]]"));
        assertEquals(14000.5,route.meters(),0.001);
        assertEquals(654.3,route.seconds(),0.001);
        assertEquals(1,route.segments().size());
        var points = route.segments().get(0);
        assertEquals(3,points.size());
        assertEquals(10.1,points.get(0).lat(),0.00001);
        assertEquals(20.2,points.get(0).lon(),0.00001);
        try { points.clear(); fail("Geometry must be immutable"); }
        catch(UnsupportedOperationException expected) { }
        try {
            parse("{\"code\":\"NoRoute\"}");
            fail("NoRoute must not be represented as a straight line");
        } catch (PlacesRouteData.NoRoute expected) { }
        rejected(() -> parse(geo("[[20.2,10.1],[20.3,10.2]]").replace("14000.5","-1")));
        rejected(() -> parse(geo("[[20.2,10.1],[20.3,10.2]]").replace("654.3","\"654.3\"")));
        rejected(() -> parse(geo("[[20.2,10.1],[20.3,10.2]]").replace("LineString","Polygon")));
        rejected(() -> parse(geo("[[20.2,10.1],[180.1,10.2]]")));
        rejected(() -> parse(geo("[[20.2,10.1],[20.2,10.1]]")));
        rejected(() -> parse(geo("[[10.1,20.2],[10.2,20.3]]")));
        rejected(() -> parse(geo("[[20.2,10.1],[20.3,10.2]]")+" trailing"));
        rejected(() -> parse("{\"code\":\"Ok\",\"routes\":[] }"));
        rejected(() -> parse("[".repeat(26)+"0"+"]".repeat(26)));
        rejected(() -> parse("/* hidden */"+geo("[[20.2,10.1],[20.3,10.2]]")));
        String huge = "[20.2,10.1],".repeat(PlacesRouteData.MAX_POINTS)+"[20.3,10.2]";
        rejected(() -> parse(geo("["+huge+"]")));
    }

    @Test public void datelineGeometryStaysLocal() throws Exception {
        var crossing = new PlacesRouteData.Pair(new PlacesRouteData.Point(10,179.95),
            new PlacesRouteData.Point(10.1,-179.95));
        var route = PlacesRouteData.parse(geo("[[179.95,10],[-179.95,10.1]]")
            .getBytes(StandardCharsets.UTF_8),crossing,200);
        assertEquals(2,route.segments().size());
        assertEquals(180,route.segments().get(0).get(1).lon(),0.000001);
        assertEquals(-180,route.segments().get(1).get(0).lon(),0.000001);
        for(List<PlacesRouteData.Point> segment:route.segments())
            for(int i=1;i<segment.size();i++)
                assertTrue(Math.abs(segment.get(i).lon()-segment.get(i-1).lon())<=180);
    }

    private static Response response(int code,String mime,String body,String encoding) {
        Response.Builder builder = new Response.Builder()
            .request(PlacesRouteData.request(POINTS)).protocol(Protocol.HTTP_1_1)
            .code(code).message("synthetic")
            .body(ResponseBody.create(MediaType.parse(mime),body));
        if (encoding != null) builder.header("Content-Encoding",encoding);
        return builder.build();
    }

    @Test public void responseErrorsNeverFallbackToStraightLineOrLeakBody() throws Exception {
        try(Response ok=response(200,"application/json; charset=utf-8",
                geo("[[20.2,10.1],[20.3,10.2]]"),null)) {
            assertEquals(14000.5,PlacesRouteData.decodeResponse(ok,POINTS).meters(),0.001);
        }
        try(Response no=response(400,"application/json","{\"code\":\"NoSegment\"}",null)) {
            try { PlacesRouteData.decodeResponse(no,POINTS); fail(); }
            catch(PlacesRouteData.NoRoute expected) { }
        }
        for (int code : new int[]{301,302,401,403,404,500}) {
            try(Response failed=response(code,"application/json","{}",null)) {
                rejected(() -> PlacesRouteData.decodeResponse(failed,POINTS));
            }
        }
        for (int code : new int[]{429,503}) {
            try(Response failed=response(code,"application/json","{}",null)) {
                try { PlacesRouteData.decodeResponse(failed,POINTS); fail(); }
                catch(PlacesRouteData.BusyServer expected) { }
            }
        }
        try(Response fake=response(200,"text/html","<html>not a route</html>",null)) {
            rejected(() -> PlacesRouteData.decodeResponse(fake,POINTS));
        }
        try(Response compressed=response(200,"application/json","{}", "gzip")) {
            rejected(() -> PlacesRouteData.decodeResponse(compressed,POINTS));
        }
        try(Response errorWithOk=response(400,"application/json",
                geo("[[20.2,10.1],[20.3,10.2]]"),null)) {
            rejected(() -> PlacesRouteData.decodeResponse(errorWithOk,POINTS));
        }
    }

    @Test public void boundedResponseAndStrictUtf8() throws Exception {
        byte[] ok = new byte[]{'o','k'};
        assertArrayEquals(ok,PlacesRouteData.boundedRead(new ByteArrayInputStream(ok),-1));
        assertArrayEquals(ok,PlacesRouteData.boundedRead(new ByteArrayInputStream(ok),2));
        rejected(() -> PlacesRouteData.boundedRead(new ByteArrayInputStream(ok),1));
        rejected(() -> PlacesRouteData.boundedRead(new ByteArrayInputStream(ok),3));
        rejected(() -> PlacesRouteData.boundedRead(new ByteArrayInputStream(ok),PlacesRouteData.MAX_BYTES+1L));
        rejected(() -> PlacesRouteData.boundedRead(new ByteArrayInputStream(new byte[PlacesRouteData.MAX_BYTES+1]),-1));
        rejected(() -> PlacesRouteData.boundedRead(new ByteArrayInputStream(new byte[0]),-1));
        rejected(() -> PlacesRouteData.parse(new byte[]{(byte)0xc3,0x28},POINTS,200));
    }

    @Test public void noQueueOrBurstAcrossMapSessions() {
        var gate=new PlacesRouteData.Gate();
        assertTrue(gate.tryStart(1000));
        assertFalse(gate.tryStart(5000)); // one outstanding request globally
        gate.finish();
        assertFalse(gate.tryStart(1000));
        assertFalse(gate.tryStart(2999));
        assertTrue(gate.tryStart(3000));
        gate.finish();
        assertFalse(gate.tryStart(2500)); // monotonic clock guard
        assertTrue(gate.tryStart(5000));
    }

    @Test public void sessionCacheAndLateResponseFence() throws Exception {
        var route=parse(geo("[[20.2,10.1],[20.3,10.2]]"));
        var cache=new PlacesRouteData.SessionCache();
        assertNull(cache.get(POINTS,1000));
        cache.put(POINTS,route,1000);
        assertSame(route,cache.get(POINTS,301000));
        assertNull(cache.get(POINTS,301001));
        assertNull(cache.get(POINTS,999));
        assertNull(cache.get(new PlacesRouteData.Pair(POINTS.destination,POINTS.origin),1001));
        assertNull(new PlacesRouteData.SessionCache().get(POINTS,1001));
        cache.clear();
        assertNull(cache.get(POINTS,1001));

        var generation=new PlacesRouteData.Generation();
        long first=generation.capture();
        assertTrue(generation.matches(first));
        generation.invalidate(); // clear, another request, leave or destroy
        assertFalse(generation.matches(first));
        long second=generation.capture();
        generation.invalidate();
        assertFalse(generation.matches(second));
    }
}
