package br.com.miau.viagens;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.Proxy;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.nio.charset.CodingErrorAction;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import okhttp3.Authenticator;
import okhttp3.Call;
import okhttp3.CookieJar;
import okhttp3.HttpUrl;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.Response;
import okhttp3.ResponseBody;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;
import org.json.JSONTokener;

/**
 * Explicit two-point car route on the FOSSGIS/OSRM public demo.
 * No names, IDs, GPS, cookies, auth, persistent cache, redirects or retries.
 * Parser and request contract are independently testable without Android/network.
 */
final class PlacesRouteData {
    static final String ABOUT = "https://routing.openstreetmap.de/about.html";
    static final String FIX_MAP = "https://www.openstreetmap.org/fixthemap";
    static final String COPYRIGHT = "https://www.openstreetmap.org/copyright";
    static final String HOST = "router.project-osrm.org";
    static final String USER_AGENT = "MiauViagens/0.7 (+https://github.com/claralimasilva/miau-viagens)";
    static final int MAX_BYTES = 512 * 1024;
    static final int MAX_POINTS = 10000;
    static final long MIN_INTERVAL_MS = 2000;
    private static final double MERCATOR_LAT = 85.05112878;
    private static final double MAX_SNAP_METERS = 1200.0; // request 1000 m + tolerance

    private PlacesRouteData() {}

    static final class Point {
        private final double lat, lon;

        Point(double lat, double lon) {
            if (!Double.isFinite(lat) || !Double.isFinite(lon) ||
                    Math.abs(lat) > MERCATOR_LAT || Math.abs(lon) > 180)
                throw new IllegalArgumentException("Coordenada inválida");
            this.lat = lat;
            this.lon = lon;
        }

        double lat() { return lat; }
        double lon() { return lon; }
        String api() {
            // OSRM uses longitude first. Canonical rounded coordinates avoid
            // sending unnecessary precision or permitting path/query injection.
            double longitude = Math.abs(lon) < 0.0000005 ? 0 : lon;
            double latitude = Math.abs(lat) < 0.0000005 ? 0 : lat;
            return String.format(Locale.US, "%.6f,%.6f", longitude, latitude);
        }
    }

    static final class Pair {
        final Point origin, destination;

        Pair(Point origin, Point destination) {
            if (origin == null || destination == null || origin.api().equals(destination.api()))
                throw new IllegalArgumentException("Escolha lugares diferentes");
            this.origin = origin;
            this.destination = destination;
        }

        boolean same(Pair other) {
            return other != null && origin.api().equals(other.origin.api())
                && destination.api().equals(other.destination.api());
        }
    }

    static final class Route {
        private final double meters, seconds;
        private final List<List<Point>> segments;

        Route(double meters, double seconds, List<List<Point>> segments) {
            this.meters = meters;
            this.seconds = seconds;
            this.segments = segments;
        }

        double meters() { return meters; }
        double seconds() { return seconds; }
        List<List<Point>> segments() { return segments; }
    }

    // Process-wide rate and concurrency guard, even across map Activities.
    // It is not a queue: callers must choose to retry later, never automatically.
    static final class Gate {
        private boolean busy;
        private long started = Long.MIN_VALUE;

        synchronized boolean tryStart(long monotonicMillis) {
            if (busy || (started != Long.MIN_VALUE &&
                (monotonicMillis < started || monotonicMillis - started < MIN_INTERVAL_MS)))
                return false;
            busy = true;
            started = monotonicMillis;
            return true;
        }

        synchronized void finish() { busy = false; }
    }

    // Cache belongs only to one map controller, never a process-wide map.
    static final class SessionCache {
        private static final long TTL_MS = 5 * 60 * 1000L;
        private Pair pair;
        private Route route;
        private long at;

        Route get(Pair wanted,long now) {
            if (route!=null && wanted.same(pair) && now>=at && now-at<=TTL_MS)
                return route;
            return null;
        }

        void put(Pair value,Route result,long now) {
            pair=value;route=result;at=now;
        }

        void clear() { pair=null;route=null;at=0; }
    }

    // UI/main-thread fence; an async response is usable only for its still
    // active foreground request. The controller also verifies Call identity.
    static final class Generation {
        private long current;
        long capture() { return current; }
        void invalidate() { current++; }
        boolean matches(long token) { return current==token; }
    }

    private static final class OneAttempt {
        final AtomicBoolean sent = new AtomicBoolean();
    }

    // Defensive network interceptor also prohibits OkHttp's HTTP follow-up
    // behavior (e.g. Retry-After: 0) even with connection retries disabled.
    private static final OkHttpClient CLIENT = new OkHttpClient.Builder()
        .proxy(Proxy.NO_PROXY)
        .cookieJar(CookieJar.NO_COOKIES)
        .authenticator(Authenticator.NONE)
        .proxyAuthenticator(Authenticator.NONE)
        .followRedirects(false)
        .followSslRedirects(false)
        .retryOnConnectionFailure(false)
        .connectTimeout(8, TimeUnit.SECONDS)
        .readTimeout(12, TimeUnit.SECONDS)
        .callTimeout(20, TimeUnit.SECONDS)
        .addNetworkInterceptor(chain -> {
            OneAttempt attempt = chain.request().tag(OneAttempt.class);
            if (attempt == null || !attempt.sent.compareAndSet(false, true))
                throw new IOException("Nova tentativa automática proibida");
            return chain.proceed(chain.request());
        })
        .build();

    static Request request(Pair pair) {
        HttpUrl url = HttpUrl.parse("https://" + HOST + "/route/v1/driving/" +
                pair.origin.api() + ";" + pair.destination.api() +
                "?geometries=geojson&overview=simplified&alternatives=false&steps=false" +
                "&generate_hints=false&radiuses=1000;1000");
        if (url == null) throw new IllegalArgumentException("Rota inválida");
        return new Request.Builder().url(url).get()
            .tag(OneAttempt.class, new OneAttempt())
            .header("User-Agent", USER_AGENT)
            .header("Accept", "application/json")
            .header("Accept-Encoding", "identity")
            .header("Cache-Control", "no-store")
            .build();
    }

    static Call newCall(Pair pair) { return CLIENT.newCall(request(pair)); }

    static Route fetch(Call call, Pair pair) throws IOException {
        try (Response response = call.execute()) {
            return decodeResponse(response, pair);
        }
    }

    static final class NoRoute extends IOException {
        NoRoute() { super("Não foi encontrada rota de carro entre esses lugares."); }
    }

    static final class BusyServer extends IOException {
        BusyServer() { super("Servidor público ocupado. Tente novamente mais tarde."); }
    }

    // Split out the exact HTTP/JSON validation used in production. Tests supply
    // synthetic Response objects and never send a coordinate over the network.
    static Route decodeResponse(Response response, Pair pair) throws IOException {
        int status = response.code();
        if (status == 429 || status == 503) throw new BusyServer();
        if (status != 200 && status != 400) throw new IOException("Rota indisponível");
        ResponseBody body = response.body();
        String encoding = response.header("Content-Encoding");
        if (body == null || (encoding != null && !"identity".equalsIgnoreCase(encoding)) ||
                body.contentType() == null || !"application".equalsIgnoreCase(body.contentType().type()) ||
                !"json".equalsIgnoreCase(body.contentType().subtype()))
            throw new IOException("Resposta inválida");
        byte[] bytes = boundedRead(body.byteStream(), body.contentLength());
        return parse(bytes, pair, status);
    }

    static byte[] boundedRead(InputStream input, long declared) throws IOException {
        if (declared == 0 || declared < -1 || declared > MAX_BYTES)
            throw new IOException("Resposta vazia ou muito grande");
        ByteArrayOutputStream out = new ByteArrayOutputStream(
                declared >= 0 ? (int) declared : 8192);
        byte[] buffer = new byte[8192];
        int count;
        while ((count = input.read(buffer)) != -1) {
            if (count == 0) throw new IOException("Resposta interrompida");
            if (out.size() > MAX_BYTES - count)
                throw new IOException("Resposta muito grande");
            out.write(buffer, 0, count);
        }
        if (out.size() == 0 || (declared != -1 && declared != out.size()))
            throw new IOException("Resposta incompleta");
        return out.toByteArray();
    }

    private static void checkDepth(String json) throws IOException {
        boolean quoted = false, escaped = false;
        int depth = 0;
        for (int i = 0; i < json.length(); i++) {
            char c = json.charAt(i);
            if (quoted) {
                if (escaped) escaped = false;
                else if (c == '\\') escaped = true;
                else if (c == '"') quoted = false;
            } else if (c == '"') quoted = true;
            // Android's JSONTokener accepts comments and single-quoted
            // strings; refuse those outside a JSON string so parser depth
            // cannot be hidden from the bounded structural scan.
            else if (c=='/' || c=='#' || c==39)
                throw new IOException("Resposta inválida");
            else if (c == '[' || c == '{') {
                if (++depth > 24) throw new IOException("Resposta muito complexa");
            } else if (c == ']' || c == '}') {
                if (--depth < 0) throw new IOException("Resposta inválida");
            }
        }
        if (quoted || depth != 0) throw new IOException("Resposta incompleta");
    }

    private static double number(Object raw) throws IOException {
        if (!(raw instanceof Number)) throw new IOException("Número esperado");
        double v = ((Number)raw).doubleValue();
        if (!Double.isFinite(v)) throw new IOException("Número inválido");
        return v;
    }

    static Route parse(byte[] bytes, Pair pair, int status) throws IOException {
        if (bytes == null || bytes.length == 0 || bytes.length > MAX_BYTES)
            throw new IOException("Resposta inválida");
        try {
            String json = StandardCharsets.UTF_8.newDecoder()
                .onMalformedInput(CodingErrorAction.REPORT)
                .onUnmappableCharacter(CodingErrorAction.REPORT)
                .decode(ByteBuffer.wrap(bytes)).toString();
            checkDepth(json);
            JSONTokener tokener = new JSONTokener(json);
            Object parsed = tokener.nextValue();
            if (!(parsed instanceof JSONObject) || tokener.nextClean() != 0)
                throw new IOException("Resposta inválida");
            JSONObject root = (JSONObject) parsed;
            Object code = root.get("code");
            if ("NoRoute".equals(code) || "NoSegment".equals(code)) throw new NoRoute();
            if (status != 200 || !"Ok".equals(code)) throw new IOException("Rota indisponível");
            JSONArray routes = root.getJSONArray("routes");
            if (routes.length() != 1) throw new IOException("Uma rota esperada");
            JSONObject first = routes.getJSONObject(0);
            double meters = number(first.get("distance"));
            double seconds = number(first.get("duration"));
            if (meters < 0 || meters > 50_000_000 || seconds < 0 || seconds > 10_000_000)
                throw new IOException("Estimativa inválida");
            JSONObject geometry = first.getJSONObject("geometry");
            if (!"LineString".equals(geometry.get("type"))) throw new IOException("Trajeto inválido");
            JSONArray coordinates = geometry.getJSONArray("coordinates");
            if (coordinates.length() < 2 || coordinates.length() > MAX_POINTS)
                throw new IOException("Trajeto muito curto ou muito grande");
            List<Point> points = new ArrayList<>();
            for (int i = 0; i < coordinates.length(); i++) {
                JSONArray xy = coordinates.getJSONArray(i);
                if (xy.length() != 2) throw new IOException("Coordenada inválida");
                points.add(new Point(number(xy.get(1)), number(xy.get(0))));
            }
            if (distance(pair.origin, points.get(0)) > MAX_SNAP_METERS ||
                    distance(pair.destination, points.get(points.size() - 1)) > MAX_SNAP_METERS)
                throw new IOException("Trajeto não corresponde aos pontos selecionados");
            List<List<Point>> segments = splitDateline(points);
            if (segments.isEmpty()) throw new IOException("Trajeto vazio");
            return new Route(meters, seconds, segments);
        } catch (JSONException | IllegalArgumentException e) {
            // No raw response, request URL or coordinates escape this boundary.
            throw new IOException("Resposta de rota inválida");
        }
    }

    private static double distance(Point a, Point b) {
        double lat = Math.toRadians(b.lat - a.lat);
        double lon = Math.toRadians(b.lon - a.lon);
        double h = Math.sin(lat / 2) * Math.sin(lat / 2) +
            Math.cos(Math.toRadians(a.lat)) * Math.cos(Math.toRadians(b.lat)) *
            Math.sin(lon / 2) * Math.sin(lon / 2);
        return 6371000 * 2 * Math.asin(Math.sqrt(Math.min(1, Math.max(0, h))));
    }

    /** Split at ±180° so straight annotation edges never cross the world. */
    private static List<List<Point>> splitDateline(List<Point> points) {
        List<List<Point>> segments = new ArrayList<>();
        List<Point> segment = new ArrayList<>();
        Point previous = points.get(0);
        segment.add(previous);
        for (int i = 1; i < points.size(); i++) {
            Point next = points.get(i);
            double diff = next.lon - previous.lon;
            if (Math.abs(diff) > 180) {
                double edge = diff < 0 ? 180 : -180;
                double unwrapped = next.lon + (diff < 0 ? 360 : -360);
                double denominator = unwrapped - previous.lon;
                double fraction = denominator == 0 ? 0 :
                    Math.max(0, Math.min(1, (edge - previous.lon) / denominator));
                double atLat = previous.lat + (next.lat - previous.lat) * fraction;
                append(segment, new Point(atLat, edge));
                addSegment(segments, segment);
                segment = new ArrayList<>();
                segment.add(new Point(atLat, -edge));
            }
            append(segment, next);
            previous = next;
        }
        addSegment(segments, segment);
        return Collections.unmodifiableList(segments);
    }

    private static void append(List<Point> points, Point next) {
        Point previous = points.get(points.size() - 1);
        if (previous.lat != next.lat || previous.lon != next.lon) points.add(next);
    }

    private static void addSegment(List<List<Point>> target, List<Point> points) {
        if (points.size() >= 2) target.add(Collections.unmodifiableList(points));
    }
}
