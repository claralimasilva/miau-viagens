package br.com.miau.viagens;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.Intent;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.text.SpannableString;
import android.text.Spanned;
import android.text.method.LinkMovementMethod;
import android.text.style.ClickableSpan;
import android.view.View;
import android.widget.AdapterView;
import android.widget.ArrayAdapter;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.Spinner;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.Executors;
import java.util.concurrent.ExecutorService;
import okhttp3.Call;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * One foreground map session. The user selects two saved pins and explicitly
 * authorizes a single request. No automatic route lookup or location APIs.
 */
final class PlacesRoadRoute {
    interface Listener {
        void showRoute(PlacesRouteData.Route route);
        void clearRoute();
    }

    private static final PlacesRouteData.Gate GATE = new PlacesRouteData.Gate();
    private static final Locale BRAZIL = Locale.forLanguageTag("pt-BR");
    private final Activity activity;
    private final Listener listener;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final List<Pin> pins = new ArrayList<>();
    private final LinearLayout panel;
    private final TextView status;
    private final TextView credits;
    private final Button action;
    private final PlacesRouteData.Generation generation = new PlacesRouteData.Generation();
    private final PlacesRouteData.SessionCache cache = new PlacesRouteData.SessionCache();
    private volatile boolean destroyed;
    private Call pending;
    private AlertDialog picker;
    private PlacesRouteData.Route displayed;

    private static final class Pin {
        final PlacesRouteData.Point point;
        final String label;

        Pin(PlacesRouteData.Point point, String name) {
            this.point = point;
            label = name + " (" + String.format(BRAZIL,"%.5f; %.5f",point.lat(),point.lon()) + ")";
        }
    }

    PlacesRoadRoute(Activity activity, JSONArray savedPins, Listener listener) {
        this.activity = activity;
        this.listener = listener;
        if (savedPins != null && savedPins.length() <= 300) {
            for (int i=0; i<savedPins.length(); i++) {
                JSONObject item = savedPins.optJSONObject(i);
                if (item == null) continue;
                Object lat = item.opt("lat"), lon = item.opt("lon"), name = item.opt("name");
                if (!(lat instanceof Number) || !(lon instanceof Number) || !(name instanceof String))
                    continue;
                String label = ((String)name).trim().replaceAll("[\\p{Cntrl}]", " ");
                if (label.isEmpty()) label = "Lugar salvo";
                if (label.length() > 200) label = label.substring(0,200);
                try {
                    pins.add(new Pin(new PlacesRouteData.Point(((Number)lat).doubleValue(),
                            ((Number)lon).doubleValue()),label));
                } catch (IllegalArgumentException invalid) { /* Ignore unusable map pin. */ }
            }
        }
        panel = new LinearLayout(activity);
        panel.setOrientation(LinearLayout.VERTICAL);
        action = new Button(activity);
        action.setText("Traçar rota");
        action.setOnClickListener(v -> showPicker());
        panel.addView(action,new LinearLayout.LayoutParams(-1,-2));
        status = new TextView(activity);
        status.setPadding(dp(8),dp(4),dp(8),dp(4));
        status.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);
        status.setVisibility(View.GONE);
        panel.addView(status,new LinearLayout.LayoutParams(-1,-2));

        // Optional footer, only when the route is displayed. Fixed links do
        // not include any selected location, account or query information.
        credits = text("");
        String attribution = "OSRM/FOSSGIS · © OpenStreetMap · Corrigir mapa";
        SpannableString links = new SpannableString(attribution);
        link(links,attribution,"OSRM/FOSSGIS",PlacesRouteData.ABOUT);
        link(links,attribution,"© OpenStreetMap",PlacesRouteData.COPYRIGHT);
        link(links,attribution,"Corrigir mapa",PlacesRouteData.FIX_MAP);
        credits.setText(links);
        credits.setMovementMethod(LinkMovementMethod.getInstance());
        credits.setPadding(dp(8),dp(4),dp(8),dp(4));
        credits.setVisibility(View.GONE);
        if (firstDifferent() == -1) panel.setVisibility(View.GONE);
    }

    /** Use the map's overflow action instead of a fixed button. With no
     * active status this panel has zero height. */
    void hideMainButton() {
        action.setVisibility(View.GONE);
        panel.setVisibility(View.VISIBLE);
    }

    void setTextColors(int textColor,int linkColor) {
        status.setTextColor(textColor);
        credits.setTextColor(textColor);
        credits.setLinkTextColor(linkColor);
    }
    View panel() { return panel; }
    boolean canRoute() { return firstDifferent() != -1; }
    View attribution() { return credits; }
    PlacesRouteData.Route currentRoute() { return displayed; }

    private void link(SpannableString links, String text, String label, String url) {
        int start = text.indexOf(label);
        links.setSpan(new ClickableSpan() {
            @Override public void onClick(View view) {
                try { activity.startActivity(new Intent(Intent.ACTION_VIEW,Uri.parse(url))); }
                catch (Exception unavailable) { message("Não foi possível abrir o link."); }
            }
        }, start, start+label.length(), Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
    }

    private int dp(int value) {
        return Math.round(value*activity.getResources().getDisplayMetrics().density);
    }

    private TextView text(String value) {
        TextView text = new TextView(activity);
        text.setText(value);
        return text;
    }

    private int firstDifferent() {
        if (pins.size() < 2) return -1;
        String first = pins.get(0).point.api();
        for (int i=1; i<pins.size(); i++)
            if (!first.equals(pins.get(i).point.api())) return i;
        return -1;
    }

    /** Exposed for overflow-menu use, in addition to the compact panel. */
    void showPicker() {
        if (destroyed || picker != null || activity.isFinishing()) return;
        int second = firstDifferent();
        if (second == -1) {
            message("Salve dois lugares com coordenadas diferentes para calcular a rota.");
            return;
        }
        ScrollView scroll = new ScrollView(activity);
        LinearLayout content = new LinearLayout(activity);
        content.setOrientation(LinearLayout.VERTICAL);
        content.setPadding(dp(20),dp(12),dp(20),dp(12));
        scroll.addView(content,new ScrollView.LayoutParams(-1,-2));

        String[] labels = new String[pins.size()];
        for (int i=0; i<pins.size(); i++) labels[i] = pins.get(i).label;
        Spinner origin = new Spinner(activity);
        Spinner destination = new Spinner(activity);
        ArrayAdapter<String> options = new ArrayAdapter<>(activity,android.R.layout.simple_spinner_item,labels);
        options.setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item);
        origin.setAdapter(options);
        destination.setAdapter(options);
        origin.setContentDescription("Lugar de origem");
        destination.setContentDescription("Lugar de destino");
        origin.setSelection(0);
        destination.setSelection(second);
        content.addView(text("Origem"),new LinearLayout.LayoutParams(-1,-2));
        content.addView(origin,new LinearLayout.LayoutParams(-1,-2));
        content.addView(text("Destino"),new LinearLayout.LayoutParams(-1,-2));
        content.addView(destination,new LinearLayout.LayoutParams(-1,-2));
        TextView validation = text("");
        validation.setVisibility(View.GONE);
        content.addView(validation,new LinearLayout.LayoutParams(-1,-2));
        TextView disclosure = text(
            "Para calcular a rota online, serão enviadas ao servidor público FOSSGIS/OSRM apenas as coordenadas desses dois lugares, além dos dados normais da conexão (como IP). " +
            "O servidor registra pedidos. Nenhum nome de lugar, anotação ou localização atual do celular será enviado. " +
            "Não há navegação em tempo real. Uma consulta recente pode ser reutilizada nesta tela sem novo envio.");
        disclosure.setPadding(0,dp(12),0,dp(8));
        content.addView(disclosure,new LinearLayout.LayoutParams(-1,-2));

        AlertDialog.Builder builder = new AlertDialog.Builder(activity)
            .setTitle("Rota de carro")
            .setView(scroll)
            .setNegativeButton("Cancelar",null)
            .setPositiveButton("Calcular rota",null);
        if (displayed != null || pending != null)
            builder.setNeutralButton("Limpar rota",(dialog,which) -> clear());
        AlertDialog dialog = builder.create();
        picker = dialog;
        dialog.setOnDismissListener(d -> { if(picker==dialog)picker=null; });
        dialog.show();

        Runnable validate = () -> {
            try {
                chosen(origin,destination);
                validation.setVisibility(View.GONE);
                dialog.getButton(AlertDialog.BUTTON_POSITIVE).setEnabled(true);
            } catch (IllegalArgumentException invalid) {
                validation.setText("Escolha dois lugares com coordenadas diferentes.");
                validation.setVisibility(View.VISIBLE);
                dialog.getButton(AlertDialog.BUTTON_POSITIVE).setEnabled(false);
            }
        };
        AdapterView.OnItemSelectedListener selection = new AdapterView.OnItemSelectedListener() {
            @Override public void onItemSelected(AdapterView<?> parent,View view,int position,long id) { validate.run(); }
            @Override public void onNothingSelected(AdapterView<?> parent) { validate.run(); }
        };
        origin.setOnItemSelectedListener(selection);
        destination.setOnItemSelectedListener(selection);
        validate.run();
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(v -> {
            try {
                PlacesRouteData.Pair pair = chosen(origin,destination);
                dialog.dismiss();
                calculate(pair);
            } catch (IllegalArgumentException invalid) { validate.run(); }
        });
    }

    private PlacesRouteData.Pair chosen(Spinner origin, Spinner destination) {
        int from = origin.getSelectedItemPosition(), to = destination.getSelectedItemPosition();
        if (from < 0 || from >= pins.size() || to < 0 || to >= pins.size())
            throw new IllegalArgumentException("Seleção inválida");
        return new PlacesRouteData.Pair(pins.get(from).point,pins.get(to).point);
    }

    private void message(String value) {
        status.setText(value);
        status.setVisibility(View.VISIBLE);
        status.announceForAccessibility(value);
    }

    private boolean cancelPending() {
        generation.invalidate();
        Call old = pending;
        pending = null;
        if (old != null) old.cancel();
        return old != null;
    }

    private void clear() {
        cancelPending();
        displayed = null;
        listener.clearRoute();
        credits.setVisibility(View.GONE);
        status.setVisibility(View.GONE);
        action.setText("Traçar rota");
    }

    private void calculate(PlacesRouteData.Pair pair) {
        if (destroyed || activity.isFinishing()) return;
        clear();
        long now = SystemClock.elapsedRealtime();
        PlacesRouteData.Route recent = cache.get(pair,now);
        if (recent != null) {
            display(recent,true);
            return;
        }
        final long token = generation.capture();
        final Call call = PlacesRouteData.newCall(pair);
        pending = call;
        action.setText("Rota em consulta");
        message("Calculando rota de carro…");
        worker.execute(() -> {
            PlacesRouteData.Route result = null;
            String failure = null;
            boolean acquired = false;
            try {
                if (call.isCanceled() || destroyed) return;
                acquired = GATE.tryStart(SystemClock.elapsedRealtime());
                if (!acquired) {
                    failure = "Aguarde alguns segundos antes de calcular outra rota.";
                } else if (!call.isCanceled() && !destroyed) {
                    result = PlacesRouteData.fetch(call,pair);
                }
            } catch (PlacesRouteData.NoRoute noRoute) {
                failure = "Não há rota de carro disponível entre esses lugares.";
            } catch (PlacesRouteData.BusyServer busy) {
                failure = "Servidor público ocupado. Tente novamente mais tarde.";
            } catch (Exception unavailable) {
                failure = "Não foi possível calcular a rota. Volte aos lugares para usar a navegação externa.";
            } finally {
                if (acquired) GATE.finish();
            }
            final PlacesRouteData.Route route = result;
            final String error = failure;
            if (destroyed) return;
            main.post(() -> {
                if (destroyed || !generation.matches(token) || pending != call || activity.isFinishing()) return;
                pending = null;
                if (route == null) {
                    action.setText("Traçar rota");
                    message(error==null?"Consulta interrompida. Calcule novamente se quiser.":error);
                    return;
                }
                cache.put(pair,route,SystemClock.elapsedRealtime());
                display(route,false);
            });
        });
    }

    private void display(PlacesRouteData.Route route, boolean cached) {
        displayed = route;
        credits.setVisibility(View.VISIBLE);
        action.setText("Outra rota / limpar");
        long minutes = Math.round(route.seconds()/60.0);
        String duration = minutes == 0 ? "menos de 1 min" :
            minutes < 60 ? minutes+" min" :
            (minutes/60)+" h"+(minutes%60==0?"":" "+minutes%60+" min");
        message(String.format(BRAZIL,"Carro: %.1f km · %s (estimativa sem trânsito em tempo real)%s",
            route.meters()/1000.0,duration,cached?" · Consulta recente":""));
        listener.showRoute(route);
    }

    /** No request survives leaving the foreground; no auto-refresh on return. */
    void onStop() {
        if (picker != null) picker.dismiss();
        if (cancelPending()) {
            action.setText("Traçar rota");
            message("Consulta interrompida. Calcule novamente se quiser.");
        }
    }

    void destroy() {
        destroyed = true;
        if (picker != null) picker.dismiss();
        cancelPending();
        main.removeCallbacksAndMessages(null);
        worker.shutdownNow();
        displayed = null;
        cache.clear();
        pins.clear();
    }
}
