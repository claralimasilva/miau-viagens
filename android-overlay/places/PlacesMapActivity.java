package br.com.miau.viagens;

import android.app.Activity;
import android.app.AlertDialog;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.PopupMenu;
import android.widget.TextView;
import org.json.JSONArray;
import org.json.JSONObject;
import org.maplibre.android.MapLibre;
import org.maplibre.android.maps.MapView;
import org.maplibre.android.maps.MapLibreMap;
import org.maplibre.android.maps.Style;
import org.maplibre.android.geometry.LatLng;
import org.maplibre.android.geometry.LatLngBounds;
import org.maplibre.android.camera.CameraUpdateFactory;
import org.maplibre.android.annotations.MarkerOptions;
import org.maplibre.android.annotations.Polyline;
import org.maplibre.android.annotations.PolylineOptions;
import org.maplibre.android.offline.OfflineRegionDefinition;
import java.util.ArrayList;
import java.util.List;

/** Explicit map entry point. Location is foreground-only; routes use only
 * confirmed saved pins; offline downloads have per-region budgets. */
@SuppressWarnings("deprecation")
public final class PlacesMapActivity extends Activity {
    private MapView mapView;
    private MapLibreMap map;
    private TextView status,gpsStatus;
    private Button tools;
    private PlacesLiveLocation gps;
    private PlacesRoadRoute road;
    private OfflineMapRegions offline;
    private final List<Polyline> routeLines=new ArrayList<>();
    private final Handler handler=new Handler(Looper.getMainLooper());
    private JSONArray pins=new JSONArray();
    private boolean dark,fallback,ready,destroyed,offlineOnly;
    private long styleGeneration;
    private String styleUrl;
    private static final String LIGHT="https://tiles.openfreemap.org/styles/liberty";
    private static final String DARK="https://tiles.openfreemap.org/styles/dark";

    private int dp(int value){return Math.round(value*getResources().getDisplayMetrics().density);}
    private int foreground(){return dark?0xfff4edf5:0xff423249;}
    private TextView label(String text){
        TextView view=new TextView(this);view.setText(text);view.setTextColor(foreground());
        view.setPadding(dp(12),dp(6),dp(12),dp(6));return view;
    }

    @Override public void onCreate(Bundle saved){
        super.onCreate(saved);
        try{
            dark=getIntent().getBooleanExtra("dark",false);
            styleUrl=dark?DARK:LIGHT;
            pins=new JSONArray(getIntent().getStringExtra("pins"));
            if(pins.length()>300)throw new IllegalArgumentException();
            MapLibre.getInstance(this);
            OfflineMapRegions.install();
            OfflineMapRegions.setOfflineView(false);
            LinearLayout layout=new LinearLayout(this);
            layout.setOrientation(LinearLayout.VERTICAL);
            layout.setBackgroundColor(dark?0xff2d2334:0xfffcf7fa);
            LinearLayout header=new LinearLayout(this);
            header.setOrientation(LinearLayout.HORIZONTAL);
            Button back=new Button(this);
            back.setText("Voltar");
            back.setContentDescription("Voltar aos lugares");
            back.setOnClickListener(v->finish());
            header.addView(back,new LinearLayout.LayoutParams(0,-2,1));
            tools=new Button(this);
            tools.setText("Mapa ⋮");
            tools.setContentDescription("Ferramentas do mapa");
            tools.setOnClickListener(this::showTools);
            header.addView(tools,new LinearLayout.LayoutParams(0,-2,1));
            layout.addView(header,new LinearLayout.LayoutParams(-1,-2));
            status=label("Carregando mapa • lugares salvos no aparelho");
            status.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
            layout.addView(status,new LinearLayout.LayoutParams(-1,-2));
            gpsStatus=label("");
            gpsStatus.setVisibility(View.GONE);
            // Avoid a screen-reader announcement on every fresh GPS sample.
            layout.addView(gpsStatus,new LinearLayout.LayoutParams(-1,-2));
            gps=new PlacesLiveLocation(this,msg->{if(!destroyed){gpsStatus.setText(msg);gpsStatus.setVisibility(View.VISIBLE);}},active->{});
            offline=new OfflineMapRegions(this,status);
            offline.setOpenArea(this::openOfflineArea);
            offline.setBeforeDownload(this::enableInternetMap);
            road=new PlacesRoadRoute(this,pins,new PlacesRoadRoute.Listener(){
                @Override public void showRoute(PlacesRouteData.Route route){drawRoute(route,true);}
                @Override public void clearRoute(){clearRouteLines();}
            });
            road.hideMainButton();
            road.setTextColors(foreground(),dark?0xffefbefa:0xff753281);
            layout.addView(road.panel(),new LinearLayout.LayoutParams(-1,-2));
            mapView=new MapView(this);
            mapView.onCreate(saved);
            layout.addView(mapView,new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,0,1));
            TextView attribution=label("OpenFreeMap · © OpenMapTiles · © OpenStreetMap");
            attribution.setTextIsSelectable(true);
            attribution.setContentDescription("Créditos do mapa: OpenFreeMap, OpenMapTiles e OpenStreetMap. Atribuição detalhada no mapa.");
            layout.addView(attribution,new LinearLayout.LayoutParams(-1,-2));
            layout.addView(road.attribution(),new LinearLayout.LayoutParams(-1,-2));
            setContentView(layout);
            mapView.addOnDidFailLoadingMapListener(message->{if(!ready)showFallback(styleGeneration);});
            mapView.getMapAsync(loaded->{
                if(destroyed)return;
                map=loaded;
                map.getUiSettings().setAttributionEnabled(true);
                map.getUiSettings().setLogoEnabled(true);
                loadStyle(styleUrl,null);
            });
        }catch(Exception|LinkageError e){finish();}
    }

    private void showTools(View anchor){
        if(destroyed)return;
        PopupMenu menu=new PopupMenu(this,anchor);
        var items=menu.getMenu();
        items.add(0,1,0,gps!=null&&gps.isActive()?"Parar minha localização":"Mostrar minha localização").setEnabled(map!=null&&gps!=null);
        items.add(0,2,1,"Centralizar na minha posição").setEnabled(gps!=null&&gps.isActive()&&map!=null);
        items.add(0,3,2,"Traçar rota de carro online").setEnabled(road!=null&&map!=null);
        items.add(0,4,3,"Baixar área visível").setEnabled(offline!=null&&map!=null&&ready&&!fallback);
        items.add(0,5,4,"Áreas offline").setEnabled(offline!=null);
        if(offlineOnly)items.add(0,6,5,"Voltar ao mapa online");
        menu.setOnMenuItemClickListener(item->{
            switch(item.getItemId()){
                case 1: if(gps.isActive())gps.stop();else gps.start();return true;
                case 2: centerOnLocation();return true;
                case 3: road.showPicker();return true;
                case 4: offline.choose(map,styleUrl);return true;
                case 5: offline.manage();return true;
                case 6: enableInternetMap();loadStyle(dark?DARK:LIGHT,null);return true;
                default:return false;
            }
        });
        menu.show();
    }

    private void centerOnLocation(){
        if(gps==null||!gps.isActive()||destroyed)return;
        if(offlineOnly){gps.center();return;}
        new AlertDialog.Builder(this)
            .setTitle("Centralizar na minha posição?")
            .setMessage("O mapa online pode solicitar os blocos de ruas próximos ao OpenFreeMap. Sua posição não será enviada ao serviço de rotas nem salva no histórico.")
            .setNegativeButton("Cancelar",null)
            .setPositiveButton("Centralizar",(dialog,which)->{if(!destroyed)gps.center();})
            .show();
    }

    private void enableInternetMap(){
        if(offlineOnly){
            offlineOnly=false;
            OfflineMapRegions.setOfflineView(false);
            status.setText("Mapa online. Áreas baixadas continuam salvas.");
        }
    }

    private void openOfflineArea(OfflineRegionDefinition definition){
        if(destroyed||map==null||definition==null||definition.getBounds()==null)return;
        String url=definition.getStyleURL();
        if(!LIGHT.equals(url)&&!DARK.equals(url)){
            status.setText("Estilo da área offline indisponível.");return;
        }
        offlineOnly=true;
        OfflineMapRegions.setOfflineView(true);
        loadStyle(url,definition);
    }

    private void loadStyle(String url,OfflineRegionDefinition area){
        if(destroyed||map==null)return;
        styleUrl=url;ready=false;fallback=false;
        final long generation=++styleGeneration;
        if(gps!=null)gps.setMap(null);
        clearRouteLines();
        status.setText(offlineOnly?"Abrindo área offline…":"Carregando mapa…");
        map.setStyle(new Style.Builder().fromUri(url),style->{
            if(destroyed||generation!=styleGeneration||fallback)return;
            ready=true;
            status.setText(offlineOnly?"Área offline • Fora da região pode não haver ruas.":"Toque em um marcador. O mapa usa cache quando disponível.");
            addPins(area==null);
            if(area!=null){
                double zoom=Math.min(area.getMaxZoom(),area.getMinZoom()+1);
                map.moveCamera(CameraUpdateFactory.newLatLngZoom(area.getBounds().getCenter(),zoom));
            }
        });
        handler.postDelayed(()->{if(!ready&&generation==styleGeneration)showFallback(generation);},15000);
    }

    private void showFallback(long generation){
        if(destroyed||fallback||map==null||generation!=styleGeneration)return;
        fallback=true;
        status.setText(offlineOnly?"Área não carregada por completo. Marcadores locais disponíveis.":"Mapa-base indisponível. Apenas marcadores locais; sem ruas.");
        String color=dark?"#302638":"#eee8f3";
        if(gps!=null)gps.setMap(null);
        clearRouteLines();
        map.setStyle(new Style.Builder().fromJson("{\"version\":8,\"sources\":{},\"layers\":[{\"id\":\"background\",\"type\":\"background\",\"paint\":{\"background-color\":\""+color+"\"}}]}"),style->{
            if(!destroyed&&generation==styleGeneration)addPins(false);
        });
    }

    private void addPins(boolean fit){
        if(map==null)return;
        if(gps!=null)gps.setMap(null);
        clearRouteLines();
        map.clear();
        List<LatLng> points=new ArrayList<>();
        for(int i=0;i<pins.length();i++){
            JSONObject pin=pins.optJSONObject(i);
            if(pin==null)continue;
            double lat=pin.optDouble("lat"),lon=pin.optDouble("lon");
            if(!PlacesBridge.valid(lat,lon)||Math.abs(lat)>85.05112878)continue;
            LatLng point=new LatLng(lat,lon);
            points.add(point);
            map.addMarker(new MarkerOptions().position(point).title(pin.optString("name","Lugar")).snippet(String.format(java.util.Locale.US,"%.6f, %.6f",lat,lon)));
        }
        if(fit||fallback&&!offlineOnly)fit(points);
        if(gps!=null)gps.setMap(map);
        if(road!=null)drawRoute(road.currentRoute(),false);
    }

    private void clearRouteLines(){
        if(map!=null)for(Polyline line:routeLines)try{map.removePolyline(line);}catch(RuntimeException ignored){}
        routeLines.clear();
    }
    private void drawRoute(PlacesRouteData.Route route,boolean fitRoute){
        if(map==null||destroyed)return;
        clearRouteLines();
        if(route==null)return;
        List<LatLng> all=new ArrayList<>();
        try{
            for(var segment:route.segments()){
                List<LatLng> path=new ArrayList<>();
                for(var point:segment)path.add(new LatLng(point.lat(),point.lon()));
                if(path.size()<2)continue;
                all.addAll(path);
                routeLines.add(map.addPolyline(new PolylineOptions().addAll(path)
                        .color(dark?0xffe4b8fc:0xff843d91).width(5)));
            }
            if(fitRoute&&!all.isEmpty())fit(all);
        }catch(RuntimeException failure){clearRouteLines();status.setText("Rota calculada, mas não foi possível desenhá-la.");}
    }
    private void fit(List<LatLng> points){
        if(points.isEmpty()){map.moveCamera(CameraUpdateFactory.zoomTo(2));return;}
        LatLng first=points.get(0);
        if(points.size()==1){map.moveCamera(CameraUpdateFactory.newLatLngZoom(first,14));return;}
        double west=180,east=-180,south=90,north=-90;
        for(LatLng point:points){west=Math.min(west,point.getLongitude());east=Math.max(east,point.getLongitude());south=Math.min(south,point.getLatitude());north=Math.max(north,point.getLatitude());}
        if(east-west>180){map.moveCamera(CameraUpdateFactory.newLatLngZoom(new LatLng(0,0),1));return;}
        if(east-west<0.00001&&north-south<0.00001){map.moveCamera(CameraUpdateFactory.newLatLngZoom(first,14));return;}
        try{map.moveCamera(CameraUpdateFactory.newLatLngBounds(new LatLngBounds.Builder().includes(points).build(),dp(32)));}
        catch(Exception ignored){map.moveCamera(CameraUpdateFactory.newLatLngZoom(first,3));}
    }
    @Override public void onRequestPermissionsResult(int requestCode,String[] permissions,int[] grants){
        super.onRequestPermissionsResult(requestCode,permissions,grants);
        if(gps!=null)gps.onRequestPermissionsResult(requestCode,permissions,grants);
    }
    @Override protected void onStart(){super.onStart();if(mapView!=null)mapView.onStart();}
    @Override protected void onResume(){super.onResume();if(mapView!=null)mapView.onResume();if(gps!=null)gps.onResume();}
    @Override protected void onPause(){if(gps!=null)gps.onPause();if(offline!=null)offline.pause();if(road!=null)road.onStop();if(mapView!=null)mapView.onPause();super.onPause();}
    @Override protected void onStop(){if(gps!=null)gps.onStop();if(mapView!=null)mapView.onStop();super.onStop();}
    @Override public void onLowMemory(){super.onLowMemory();if(mapView!=null)mapView.onLowMemory();}
    @Override protected void onSaveInstanceState(Bundle state){super.onSaveInstanceState(state);if(mapView!=null)mapView.onSaveInstanceState(state);}
    @Override protected void onDestroy(){
        destroyed=true;handler.removeCallbacksAndMessages(null);
        try{if(road!=null)road.destroy();}catch(RuntimeException ignored){}
        try{if(gps!=null)gps.onDestroy();}catch(RuntimeException ignored){}
        try{if(offline!=null)offline.destroy();}catch(RuntimeException ignored){}
        try{OfflineMapRegions.setOfflineView(false);}catch(RuntimeException ignored){}
        if(mapView!=null)mapView.onDestroy();
        super.onDestroy();
    }
}
