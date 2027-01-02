package br.com.miau.viagens;

import android.Manifest;
import android.app.Activity;
import android.content.Context;
import android.content.pm.PackageManager;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.location.Location;
import android.location.LocationListener;
import android.location.LocationManager;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;

import java.util.ArrayList;
import java.util.List;
import java.util.function.Consumer;

import org.maplibre.android.annotations.Icon;
import org.maplibre.android.annotations.IconFactory;
import org.maplibre.android.annotations.Marker;
import org.maplibre.android.annotations.MarkerOptions;
import org.maplibre.android.geometry.LatLng;
import org.maplibre.android.maps.MapLibreMap;

/**
 * Foreground-only, explicit GPS session. Coordinates are held in memory only;
 * they never enter the trip database, HTTP clients, telemetry, or logs.
 * Moving the map camera is an independent explicit user action.
 */
@SuppressWarnings("deprecation")
final class PlacesLiveLocation {
    static final int PERMISSION_REQUEST = 7341;
    private static final long MAX_AGE_MS = 30_000L;
    private static final long UPDATE_INTERVAL_MS = 1_000L;
    private final Activity activity;
    private final LocationManager manager;
    private final Consumer<String> status;
    private final Consumer<Boolean> activeChanged;
    private final Handler handler = new Handler(Looper.getMainLooper());
    private MapLibreMap map;
    private Marker marker;
    private Icon icon;
    private Location latest;
    private LocationListener listener;
    private boolean resumed, active, pendingPermission, pendingStart, destroyed, preciseSession;

    PlacesLiveLocation(Activity activity, Consumer<String> status,
                       Consumer<Boolean> activeChanged) {
        this.activity = activity;
        this.status = status;
        this.activeChanged = activeChanged;
        this.manager = (LocationManager) activity.getSystemService(Context.LOCATION_SERVICE);
    }

    boolean isActive() { return active || pendingPermission || pendingStart; }

    /** Call with null before clearing annotations/reloading style, then with
     * the map after saved pins have been recreated, including offline fallback. */
    void setMap(MapLibreMap value) {
        clearMarker();
        map = value;
        if (!destroyed && active && resumed && latest != null && current(latest)) render(latest);
    }

    private boolean fine() {
        return activity.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)
            == PackageManager.PERMISSION_GRANTED;
    }

    private boolean coarse() {
        return activity.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION)
            == PackageManager.PERMISSION_GRANTED;
    }

    void start() {
        if (destroyed || !resumed || isActive()) return;
        if (fine() || coarse()) {
            begin();
            return;
        }
        pendingPermission = true;
        activeChanged.accept(true);
        status.accept("Autorize a localização para mostrar sua posição.");
        try {
            activity.requestPermissions(new String[] {
                Manifest.permission.ACCESS_COARSE_LOCATION,
                Manifest.permission.ACCESS_FINE_LOCATION
            }, PERMISSION_REQUEST);
        } catch (RuntimeException failure) {
            end("Permissão de localização indisponível. Tente novamente.", true);
        }
    }

    boolean onRequestPermissionsResult(int requestCode, String[] permissions, int[] grants) {
        if (requestCode != PERMISSION_REQUEST) return false;
        if (!pendingPermission || destroyed) return true;
        pendingPermission = false;
        if (!(fine() || coarse())) {
            end("Localização não autorizada. Os lugares salvos continuam visíveis.", true);
            return true;
        }
        // The result can arrive before onResume; only this explicit request
        // may start exactly once when the permission dialog closes.
        pendingStart = true;
        if (resumed) begin();
        return true;
    }

    private void begin() {
        pendingStart = false;
        if (!resumed || destroyed || active) return;
        if (manager == null || !(fine() || coarse())) {
            end("Localização indisponível neste aparelho.", true);
            return;
        }
        List<String> providers = new ArrayList<>();
        try {
            // Approximate location is a valid choice; don't demand GPS when
            // precise permission was declined. Request no background updates.
            if (fine() && manager.isProviderEnabled(LocationManager.GPS_PROVIDER))
                providers.add(LocationManager.GPS_PROVIDER);
            if (manager.isProviderEnabled(LocationManager.NETWORK_PROVIDER))
                providers.add(LocationManager.NETWORK_PROVIDER);
            if (providers.isEmpty() && android.os.Build.VERSION.SDK_INT >= 31
                && manager.isProviderEnabled(LocationManager.FUSED_PROVIDER))
                providers.add(LocationManager.FUSED_PROVIDER);
        } catch (RuntimeException ignored) {
            end("Não foi possível consultar a localização do aparelho.", true);
            return;
        }
        if (providers.isEmpty()) {
            end("Ative a localização do aparelho e tente novamente.", true);
            return;
        }
        preciseSession = fine();
        active = true;
        activeChanged.accept(true);
        status.accept("Aguardando localização em tempo real…");
        LocationListener session = new LocationListener() {
            @Override public void onLocationChanged(Location value) {
                if (listener != this || !active || !resumed || destroyed) return;
                if (!(fine() || coarse()) || (preciseSession && !fine())) {
                    end("Permissão de localização alterada. Inicie novamente.", true);
                    return;
                }
                // Compare monotonic time rather than device wall-clock; a cached
                // or out-of-order reading cannot replace the current position.
                if (!current(value) || (latest != null &&
                    value.getElapsedRealtimeNanos() <= latest.getElapsedRealtimeNanos())) return;
                latest = new Location(value);
                render(latest);
            }
            @Override public void onProviderEnabled(String provider) { }
            @Override public void onProviderDisabled(String provider) {
                if (listener == this && active && latest != null
                    && provider.equals(latest.getProvider())) {
                    latest = null;
                    clearMarker();
                    status.accept("Sinal perdido. Aguardando localização…");
                }
            }
            @Override public void onStatusChanged(String provider, int state, Bundle extras) { }
        };
        listener = session;
        int registered = 0;
        for (String provider : providers) {
            try {
                manager.requestLocationUpdates(provider, UPDATE_INTERVAL_MS, 0f,
                    session, Looper.getMainLooper());
                registered++;
            } catch (RuntimeException ignored) {
                // Other enabled providers may still supply a valid fix.
            }
        }
        if (registered == 0) {
            end("Não foi possível iniciar a localização.", true);
            return;
        }
        handler.postDelayed(watch, UPDATE_INTERVAL_MS);
    }

    private final Runnable watch = new Runnable() {
        @Override public void run() {
            if (!active || !resumed || destroyed) return;
            if (!(fine() || coarse()) || (preciseSession && !fine())) {
                end("Permissão de localização alterada. Inicie novamente.", true);
                return;
            }
            if (latest != null && !current(latest)) {
                latest = null;
                clearMarker();
                status.accept("Sinal antigo. Aguardando uma posição atual…");
            }
            handler.postDelayed(this, UPDATE_INTERVAL_MS);
        }
    };

    private static boolean current(Location value) {
        if (value == null || !Double.isFinite(value.getLatitude())
            || !Double.isFinite(value.getLongitude()) || Math.abs(value.getLatitude()) > 90
            || Math.abs(value.getLongitude()) > 180) return false;
        long age = SystemClock.elapsedRealtimeNanos() - value.getElapsedRealtimeNanos();
        return value.getElapsedRealtimeNanos() > 0 && age >= 0
            && age <= MAX_AGE_MS * 1_000_000L;
    }

    private void render(Location fix) {
        if (!active || !resumed || destroyed || !current(fix)) return;
        String precision = preciseSession ? "Localização atual" : "Localização aproximada";
        if (fix.hasAccuracy() && Float.isFinite(fix.getAccuracy()) && fix.getAccuracy() >= 0)
            precision += " • precisão estimada de " + Math.max(1L, Math.round((double) fix.getAccuracy())) + " m";
        if (Math.abs(fix.getLatitude()) > 85.05112878) {
            clearMarker();
            status.accept(precision + " • fora da área deste mapa");
            return;
        }
        status.accept(precision);
        if (map == null) return;
        try {
            LatLng position = new LatLng(fix.getLatitude(), fix.getLongitude());
            if (marker == null) {
                if (icon == null) icon = makeIcon();
                marker = map.addMarker(new MarkerOptions().position(position)
                    .title("Minha localização").snippet(precision).icon(icon));
            } else {
                marker.setPosition(position);
                marker.setSnippet(precision);
            }
        } catch (RuntimeException ignored) { clearMarker(); }
    }

    private Icon makeIcon() {
        float density = activity.getResources().getDisplayMetrics().density;
        int size = Math.max(24, Math.min(160, Math.round(32 * density)));
        Bitmap bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888);
        Canvas canvas = new Canvas(bitmap);
        Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        float center = size / 2f;
        paint.setColor(0xAF1565C0);
        canvas.drawCircle(center, center, size * 0.46f, paint);
        paint.setColor(Color.WHITE);
        canvas.drawCircle(center, center, size * 0.36f, paint);
        paint.setColor(0xFF1565C0);
        canvas.drawCircle(center, center, size * 0.27f, paint);
        return IconFactory.getInstance(activity).fromBitmap(bitmap);
    }

    /** Optional separate user-tapped action. Never called automatically.
     * A changed viewport may fetch map tiles through MapLibre. */
    boolean center() {
        if (destroyed || !active || !resumed || map == null || latest == null
            || !current(latest) || Math.abs(latest.getLatitude()) > 85.05112878) return false;
        try {
            status.accept("Centralizando • o mapa pode consultar blocos da região próxima.");
            map.moveCamera(org.maplibre.android.camera.CameraUpdateFactory.newLatLngZoom(
                new LatLng(latest.getLatitude(), latest.getLongitude()), 15));
            return true;
        } catch (RuntimeException ignored) {
            status.accept("Não foi possível centralizar o mapa.");
            return false;
        }
    }

    private void clearMarker() {
        if (map != null && marker != null) {
            try { map.removeMarker(marker); } catch (RuntimeException ignored) { }
        }
        marker = null;
    }

    void stop() { end("Localização parada.", true); }

    private void end(String message, boolean cancelRequest) {
        boolean wasActive = isActive();
        if (cancelRequest) {
            pendingPermission = false;
            pendingStart = false;
        }
        active = false;
        handler.removeCallbacks(watch);
        LocationListener old = listener;
        listener = null; // late callbacks cannot enter a later session
        if (old != null && manager != null) {
            try { manager.removeUpdates(old); } catch (RuntimeException ignored) { }
        }
        latest = null;
        clearMarker();
        if (wasActive) {
            activeChanged.accept(isActive());
            if (!isActive() && message != null) status.accept(message);
        } else if (message != null) {
            status.accept(message);
        }
    }

    void onResume() {
        if (destroyed) return;
        resumed = true;
        if (pendingStart) begin();
    }

    void onPause() {
        resumed = false;
        // Preserve only the still-visible permission dialog's explicit request.
        end(active ? "Localização parada ao sair do mapa." : null, false);
    }

    void onStop() {
        resumed = false;
        end(isActive() ? "Localização parada ao sair do mapa." : null, true);
    }

    void onDestroy() {
        destroyed = true;
        resumed = false;
        end(null, true);
        map = null;
        icon = null;
    }
}
