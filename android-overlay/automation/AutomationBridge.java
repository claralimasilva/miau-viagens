package br.com.miau.viagens;

import android.Manifest;
import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.location.Address;
import android.location.Geocoder;
import android.location.Location;
import android.location.LocationListener;
import android.location.LocationManager;
import android.net.Uri;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.provider.Settings;
import java.io.File;
import java.util.*;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;

/** Foreground, one-shot assistance. No stored location, tracking or telemetry. */
final class AutomationBridge {
    private static final int REQUEST=7948;
    private final Activity activity;
    private final Handler main=new Handler(Looper.getMainLooper());
    private final ExecutorService worker=Executors.newSingleThreadExecutor();
    private final ExecutorService storageWorker=Executors.newSingleThreadExecutor();
    private final LocationManager manager;
    private final MethodChannel channel;
    private MethodChannel.Result pending;
    private LocationListener listener;
    private boolean permissionPending, lookupBusy, destroyed, storageBusy, resumed, pendingStart;
    private int generation;
    private Map<String,Object> fallback;
    private final Runnable timeout=()->finish(fallback,"Localização indisponível. Tente novamente.");

    AutomationBridge(Activity activity,BinaryMessenger messenger){
        this.activity=activity;
        manager=(LocationManager)activity.getSystemService(Context.LOCATION_SERVICE);
        channel=new MethodChannel(messenger,"br.com.miau.viagens/automation");
        channel.setMethodCallHandler((call,result)->{
            if(destroyed){result.error("closed","Recurso indisponível.",null);return;}
            switch(call.method){
                case "location": locate(result); break;
                case "storage": inspect(result); break;
                case "systemStorage":
                    try {
                        activity.startActivity(new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                            Uri.parse("package:"+activity.getPackageName())));
                        result.success(null);
                    }catch(Exception e){result.error("settings","Ajustes indisponíveis.",null);}
                    break;
                default:result.notImplemented();
            }
        });
    }
    private boolean fine(){return activity.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)==PackageManager.PERMISSION_GRANTED;}
    private boolean allowed(){return fine()||activity.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION)==PackageManager.PERMISSION_GRANTED;}
    private void locate(MethodChannel.Result result){
        if(pending!=null||lookupBusy){result.error("busy","Aguarde a consulta anterior.",null);return;}
        pending=result;fallback=null;generation++;
        if(!allowed()){
            permissionPending=true;
            try{activity.requestPermissions(new String[]{Manifest.permission.ACCESS_COARSE_LOCATION,
                Manifest.permission.ACCESS_FINE_LOCATION},REQUEST);}
            catch(Exception e){finish(null,"Permissão indisponível.");}
            return;
        }
        if(resumed)begin();else pendingStart=true;
    }
    boolean permissionResult(int request){
        if(request!=REQUEST)return false;
        permissionPending=false;
        if(pending!=null){
            if(allowed()){if(resumed)begin();else pendingStart=true;}
            else finish(null,"Localização não autorizada.");
        }
        return true;
    }
    private void begin(){
        pendingStart=false;
        if(!resumed){finish(null,"Abra o aplicativo para consultar a localização.");return;}
        if(manager==null||!allowed()){finish(null,"Localização indisponível.");return;}
        listener=new LocationListener(){
            @Override public void onLocationChanged(Location value){accept(value);}
            @Override public void onProviderEnabled(String name){}
            @Override public void onProviderDisabled(String name){}
            @Override public void onStatusChanged(String name,int state,Bundle extras){}
        };
        int count=0;
        for(String provider:new String[]{LocationManager.GPS_PROVIDER,LocationManager.NETWORK_PROVIDER}){
            try{
                if((!fine()&&provider.equals(LocationManager.GPS_PROVIDER))||!manager.isProviderEnabled(provider))continue;
                manager.requestLocationUpdates(provider,1000,0,listener,Looper.getMainLooper());count++;
            }catch(Exception ignored){}
        }
        if(count==0){finish(null,"Ative a localização do aparelho.");return;}
        main.postDelayed(timeout,20000);
    }
    private void accept(Location value){
        if(!resumed||pending==null||listener==null||!allowed()||value==null||
           !PlacesBridge.valid(value.getLatitude(),value.getLongitude()))return;
        long age=SystemClock.elapsedRealtimeNanos()-value.getElapsedRealtimeNanos();
        if(age<0||age>30_000_000_000L||!value.hasAccuracy()||value.getAccuracy()>25000)return;
        stopListener();
        // Approximate coordinates only, including the coordinates sent to Android's geocoder.
        double lat=Math.round(value.getLatitude()*100.0)/100.0;
        double lon=Math.round(value.getLongitude()*100.0)/100.0;
        Map<String,Object> point=new HashMap<>();
        point.put("lat",lat);point.put("lon",lon);
        fallback=new HashMap<>();
        fallback.put("point",point);fallback.put("accuracy",Math.max(1200.0,value.getAccuracy()));
        if(!Geocoder.isPresent()){finish(fallback,null);return;}
        final int token=generation;
        final Map<String,Object> found=new HashMap<>(fallback);
        lookupBusy=true;
        java.util.function.Consumer<List<Address>> done=addresses->main.post(()->{
            lookupBusy=false;
            if(destroyed||pending==null||token!=generation)return;
            if(!allowed()){finish(null,"Permissão alterada.");return;}
            if(addresses!=null&&!addresses.isEmpty()){
                Address a=addresses.get(0);
                put(found,"city",a.getLocality(),160);
                if(!found.containsKey("city"))put(found,"city",a.getSubAdminArea(),160);
                put(found,"region",a.getAdminArea(),100);
                put(found,"country",a.getCountryName(),100);
                put(found,"countryCode",a.getCountryCode(),2);
            }
            finish(found,null);
        });
        Geocoder geocoder=new Geocoder(activity,Locale.getDefault());
        try{
            if(android.os.Build.VERSION.SDK_INT>=33){
                geocoder.getFromLocation(lat,lon,1,new Geocoder.GeocodeListener(){
                    @Override public void onGeocode(List<Address> a){done.accept(a);}
                    @Override public void onError(String e){done.accept(null);}
                });
            }else{
                worker.execute(()->{
                    try{done.accept(geocoder.getFromLocation(lat,lon,1));}
                    catch(Exception e){done.accept(null);}
                });
            }
        }catch(Exception e){done.accept(null);}
    }
    private static void put(Map<String,Object> map,String key,String value,int max){
        if(value!=null&&!value.trim().isEmpty()&&value.length()<=max)map.put(key,value.trim());
    }
    private void stopListener(){
        if(listener!=null&&manager!=null){try{manager.removeUpdates(listener);}catch(Exception ignored){}}
        listener=null;
    }
    private void finish(Map<String,Object> value,String error){
        main.removeCallbacks(timeout);stopListener();
        MethodChannel.Result result=pending;pending=null;fallback=null;permissionPending=false;pendingStart=false;generation++;
        if(result==null)return;
        if(value!=null&&allowed())result.success(value);
        else result.error("location",error==null?"Localização indisponível.":error,null);
    }
    void onResume(){resumed=true;if(pendingStart&&pending!=null)begin();}
    void onStop(){resumed=false;if(pending!=null&&!permissionPending&&!pendingStart)finish(null,"Consulta interrompida ao sair do aplicativo.");}
    void destroy(){
        destroyed=true;finish(null,"Consulta encerrada.");
        channel.setMethodCallHandler(null);worker.shutdownNow();storageWorker.shutdownNow();
    }

    private void inspect(MethodChannel.Result result){
        if(storageBusy){result.error("busy","Medição em andamento.",null);return;}
        storageBusy=true;
        storageWorker.execute(()->{
            try{
                File root=new File(activity.getApplicationInfo().dataDir).getCanonicalFile();
                Map<String,Long> totals=new LinkedHashMap<>();
                for(String key:new String[]{"database","covers","maps","cache","other"})totals.put(key,0L);
                ArrayDeque<File> queue=new ArrayDeque<>();queue.add(root);
                int visited=0;
                boolean partial=false;
                while(!queue.isEmpty()){
                    if(Thread.currentThread().isInterrupted()||++visited>100000){partial=true;break;}
                    File file=queue.removeFirst();
                    String absolute=file.getAbsolutePath();
                    if(!file.getCanonicalPath().equals(absolute)){partial=true;continue;}
                    if(file.isDirectory()){
                        File[] children=file.listFiles();
                        if(children==null){partial=true;continue;}
                        for(File child:children)queue.add(child);
                    }else if(file.isFile()){
                        String path=absolute.substring(root.getPath().length()+1);
                        String lower=path.toLowerCase(Locale.ROOT);
                        String key=lower.contains("miau_viagens.sqlite")?"database":
                            lower.startsWith("files/trip-covers/")?"covers":
                            lower.contains("mbgl-offline")||lower.contains("maplibre")?"maps":
                            lower.startsWith("cache/")||lower.startsWith("code_cache/")?"cache":"other";
                        totals.put(key,totals.get(key)+file.length());
                    }
                }
                Map<String,Object> data=new HashMap<>(totals);
                data.put("partial",partial);
                main.post(()->{storageBusy=false;if(!destroyed)result.success(data);});
            }catch(Exception e){main.post(()->{storageBusy=false;if(!destroyed)result.error("storage","Medição indisponível.",null);});}
        });
    }
}
