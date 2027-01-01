package br.com.miau.viagens;

import android.app.Activity;
import android.content.Intent;
import android.location.Address;
import android.location.Geocoder;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;
import org.json.JSONArray;
import org.json.JSONObject;

public final class PlacesBridge {
    private final Activity activity;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private boolean searching = false;
    private volatile boolean destroyed = false;

    public PlacesBridge(Activity activity, BinaryMessenger messenger) {
        this.activity = activity;
        new MethodChannel(messenger,"br.com.miau.viagens/places")
            .setMethodCallHandler((call,result) -> {
                try {
                    switch (call.method) {
                        case "search":
                            search((String)call.arguments,result);
                            break;
                        case "map":
                            List<?> pins = call.argument("pins");
                            if (pins == null || pins.size() > 300) throw new IllegalArgumentException();
                            JSONArray array = new JSONArray();
                            for (Object raw : pins) {
                                Map<?,?> pin = (Map<?,?>) raw;
                                double lat = ((Number)pin.get("lat")).doubleValue();
                                double lon = ((Number)pin.get("lon")).doubleValue();
                                String name = (String)pin.get("name");
                                if (!valid(lat,lon) || Math.abs(lat)>85.05112878 || name==null || name.length()>200) throw new IllegalArgumentException();
                                JSONObject item = new JSONObject();
                                item.put("lat",lat); item.put("lon",lon); item.put("name",name);
                                array.put(item);
                            }
                            Intent map = new Intent(activity, PlacesMapActivity.class);
                            map.putExtra("pins",array.toString());
                            map.putExtra("dark",Boolean.TRUE.equals(call.argument("dark")));
                            activity.startActivity(map);
                            result.success(null);
                            break;
                        case "external":
                            Uri uri=Uri.parse((String)call.arguments);
                            if (!"https".equals(uri.getScheme()) || !"www.google.com".equals(uri.getHost())
                                || uri.getPort()!=-1 || uri.getUserInfo()!=null || uri.getFragment()!=null
                                || !("/maps/dir/".equals(uri.getPath()) || "/maps/search/".equals(uri.getPath()))) throw new IllegalArgumentException();
                            activity.startActivity(new Intent(Intent.ACTION_VIEW,uri));
                            result.success(null);
                            break;
                        default: result.notImplemented();
                    }
                } catch(Exception ignored) {
                    result.error("places","Não foi possível abrir este recurso",null);
                }
            });
    }

    static boolean valid(double lat,double lon) {
        return Double.isFinite(lat)&&Double.isFinite(lon)&&lat>=-90&&lat<=90&&lon>=-180&&lon<=180;
    }

    private void search(String query,MethodChannel.Result result) {
        if (searching || destroyed || query==null || query.trim().length()<3 || query.length()>200 || !Geocoder.isPresent()) {
            result.error("geocoder","Busca de endereços indisponível",null);
            return;
        }
        searching=true;
        Geocoder geocoder=new Geocoder(activity,Locale.getDefault());
        // One outstanding native request, even if Flutter times out. Avoid stacking
        // blocking legacy geocoder requests or retrying automatically.
        final java.util.concurrent.atomic.AtomicBoolean finished=new java.util.concurrent.atomic.AtomicBoolean(false);
        Runnable timeout=()->{
            if (finished.compareAndSet(false,true)) result.error("timeout","Busca sem resposta",null);
        };
        main.postDelayed(timeout,12000);
        java.util.function.Consumer<List<Address>> complete=addresses->main.post(()->{
            searching=false;
            main.removeCallbacks(timeout);
            if (destroyed || !finished.compareAndSet(false,true)) return;
            if(addresses==null){
                result.error("geocoder","Busca indisponível",null);
                return;
            }
            List<Map<String,Object>> matches=new ArrayList<>();
            for(Address address:addresses){
                if(!address.hasLatitude() || !address.hasLongitude() || !valid(address.getLatitude(),address.getLongitude()))continue;
                String line=address.getMaxAddressLineIndex()>=0?address.getAddressLine(0):"";
                if(line==null)line="";
                String name=address.getFeatureName();
                if(name==null||name.trim().isEmpty())name=line.isEmpty()?query:nameOrQuery(line,query);
                Map<String,Object> match=new HashMap<>();
                match.put("name",nameOrQuery(name,query));
                match.put("address",line.length()>400?line.substring(0,400):line);
                Map<String,Object> point=new HashMap<>();
                point.put("lat",address.getLatitude());point.put("lon",address.getLongitude());
                match.put("point",point);matches.add(match);
                if(matches.size()>=8)break;
            }
            result.success(matches);
        });
        try{
            if(Build.VERSION.SDK_INT>=33){
                geocoder.getFromLocationName(query,8,new Geocoder.GeocodeListener(){
                    @Override public void onGeocode(List<Address> addresses){complete.accept(addresses);}
                    @Override public void onError(String message){complete.accept(null);}
                });
            }else{
                worker.execute(()->{
                    try{complete.accept(geocoder.getFromLocationName(query,8));}
                    catch(Exception ignored){complete.accept(null);}
                });
            }
        }catch(Exception ignored){complete.accept(null);}
    }

    private static String nameOrQuery(String value,String query){
        String text=value==null||value.trim().isEmpty()?query:value.trim();
        return text.length()>120?text.substring(0,120):text;
    }

    public void destroy(){destroyed=true;main.removeCallbacksAndMessages(null);worker.shutdownNow();}
}
