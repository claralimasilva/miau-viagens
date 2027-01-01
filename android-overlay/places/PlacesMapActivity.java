package br.com.miau.viagens;

import android.app.Activity;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.LinearLayout;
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

/** No location component, no GPS permission, no background tile prefetch. */
public final class PlacesMapActivity extends Activity {
    private MapView mapView;
    private MapLibreMap map;
    private TextView status;
    private final Handler handler=new Handler(Looper.getMainLooper());
    private JSONArray pins=new JSONArray();
    private boolean dark;
    private boolean fallback;
    private boolean ready;
    private boolean destroyed;
    private static final String LIGHT="https://tiles.openfreemap.org/styles/liberty";
    private static final String DARK="https://tiles.openfreemap.org/styles/dark";

    @Override public void onCreate(Bundle saved){
        super.onCreate(saved);
        try{
            dark=getIntent().getBooleanExtra("dark",false);
            pins=new JSONArray(getIntent().getStringExtra("pins"));
            if(pins.length()>300)throw new IllegalArgumentException();
            MapLibre.getInstance(this);
            LinearLayout layout=new LinearLayout(this);
            layout.setOrientation(LinearLayout.VERTICAL);
            Button back=new Button(this);
            back.setText("Voltar aos lugares");
            back.setOnClickListener(v->finish());
            layout.addView(back,new LinearLayout.LayoutParams(-1,-2));
            status=new TextView(this);
            status.setPadding(16,8,16,8);
            status.setText("Carregando mapa • lugares salvos no aparelho");
            layout.addView(status,new LinearLayout.LayoutParams(-1,-2));
            mapView=new MapView(this);
            mapView.onCreate(saved);
            layout.addView(mapView,new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,0,1));
            TextView attribution=new TextView(this);
            attribution.setText("OpenFreeMap · © OpenMapTiles · © OpenStreetMap");
            attribution.setPadding(16,8,16,8);
            attribution.setTextIsSelectable(true);
            attribution.setContentDescription("Créditos do mapa: OpenFreeMap, OpenMapTiles e OpenStreetMap. Atribuição detalhada no mapa.");
            layout.addView(attribution,new LinearLayout.LayoutParams(-1,-2));
            setContentView(layout);
            mapView.addOnDidFailLoadingMapListener(message->showFallback());
            mapView.getMapAsync(loaded->{
                if(destroyed)return;
                map=loaded;
                map.getUiSettings().setAttributionEnabled(true);
                map.getUiSettings().setLogoEnabled(true);
                map.setStyle(new Style.Builder().fromUri(dark?DARK:LIGHT),style->{
                    if(destroyed||fallback)return;
                    ready=true;
                    status.setText("Toque em um marcador. O mapa usa cache quando disponível.");
                    addPins();
                });
                handler.postDelayed(()->{if(!ready)showFallback();},15000);
            });
        }catch(Exception|LinkageError e){
            finish();
        }
    }

    private void showFallback(){
        if(destroyed||fallback||map==null)return;
        fallback=true;
        status.setText("Mapa-base indisponível. Apenas marcadores locais, sem ruas ou rotas.");
        String color=dark?"#302638":"#eee8f3";
        map.setStyle(new Style.Builder().fromJson("{\"version\":8,\"sources\":{},\"layers\":[{\"id\":\"background\",\"type\":\"background\",\"paint\":{\"background-color\":\""+color+"\"}}]}"),style->{
            if(!destroyed)addPins();
        });
    }

    @SuppressWarnings("deprecation")
    private void addPins(){
        if(map==null)return;
        map.clear();
        LatLng first=null;
        java.util.List<LatLng> points=new java.util.ArrayList<>();
        for(int i=0;i<pins.length();i++){
            JSONObject pin=pins.optJSONObject(i);
            if(pin==null)continue;
            double lat=pin.optDouble("lat"),lon=pin.optDouble("lon");
            if(!PlacesBridge.valid(lat,lon)||Math.abs(lat)>85.05112878)continue;
            LatLng point=new LatLng(lat,lon);
            if(first==null)first=point;
            points.add(point);
            map.addMarker(new MarkerOptions().position(point).title(pin.optString("name","Lugar")).snippet(String.format(java.util.Locale.US,"%.6f, %.6f",lat,lon)));
        }
        if(first==null){map.moveCamera(CameraUpdateFactory.zoomTo(2));return;}
        if(points.size()==1){map.moveCamera(CameraUpdateFactory.newLatLngZoom(first,14));return;}
        double west=180,east=-180,south=90,north=-90;
        for(LatLng point:points){west=Math.min(west,point.getLongitude());east=Math.max(east,point.getLongitude());south=Math.min(south,point.getLatitude());north=Math.max(north,point.getLatitude());}
        if(east-west>180){map.moveCamera(CameraUpdateFactory.newLatLngZoom(new LatLng(0,0),1));return;}
        if(east-west<0.00001&&north-south<0.00001){map.moveCamera(CameraUpdateFactory.newLatLngZoom(first,14));return;}
        try{map.moveCamera(CameraUpdateFactory.newLatLngBounds(new LatLngBounds.Builder().includes(points).build(),64));}
        catch(Exception ignored){map.moveCamera(CameraUpdateFactory.newLatLngZoom(first,3));}
    }

    @Override protected void onStart(){super.onStart();if(mapView!=null)mapView.onStart();}
    @Override protected void onResume(){super.onResume();if(mapView!=null)mapView.onResume();}
    @Override protected void onPause(){if(mapView!=null)mapView.onPause();super.onPause();}
    @Override protected void onStop(){if(mapView!=null)mapView.onStop();super.onStop();}
    @Override public void onLowMemory(){super.onLowMemory();if(mapView!=null)mapView.onLowMemory();}
    @Override protected void onSaveInstanceState(Bundle state){super.onSaveInstanceState(state);if(mapView!=null)mapView.onSaveInstanceState(state);}
    @Override protected void onDestroy(){destroyed=true;handler.removeCallbacksAndMessages(null);if(mapView!=null)mapView.onDestroy();super.onDestroy();}
}
