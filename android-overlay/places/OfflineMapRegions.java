package br.com.miau.viagens;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.Context;
import android.content.SharedPreferences;
import android.widget.TextView;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.concurrent.TimeUnit;
import okhttp3.*;
import org.maplibre.android.MapLibre;
import org.maplibre.android.ModuleProviderImpl;
import org.maplibre.android.geometry.LatLngBounds;
import org.maplibre.android.http.HttpRequest;
import org.maplibre.android.http.HttpResponder;
import org.maplibre.android.module.http.HttpRequestImpl;
import org.maplibre.android.module.http.HttpRequestUtil;
import org.maplibre.android.maps.MapLibreMap;
import org.maplibre.android.offline.*;

/** Explicit, one-at-a-time OpenFreeMap regions, no automatic resumption. */
final class OfflineMapRegions {
    private static final String HOST="tiles.openfreemap.org";
    private static final String UA="MiauViagens/Android (br.com.miau.viagens; OpenFreeMap)";
    private static final String PREFIX="miau-offline-v1:";
    private static final int MAX_REGIONS=5;
    private static final Object LOCK=new Object();
    private static final Dispatcher dispatcher=new Dispatcher();
    private static final OkHttpClient offlineClient;
    static {
        dispatcher.setMaxRequests(4);dispatcher.setMaxRequestsPerHost(4);
        offlineClient=new OkHttpClient.Builder().dispatcher(dispatcher)
            .followRedirects(false).followSslRedirects(false).retryOnConnectionFailure(false)
            .connectTimeout(15,TimeUnit.SECONDS).readTimeout(20,TimeUnit.SECONDS)
            .callTimeout(45,TimeUnit.SECONDS).build();
    }
    private static Session active;
    private static boolean installed;
    private static volatile boolean offlineView;
    private final Activity activity;
    private final TextView status;
    private final OfflineManager manager;
    private final SharedPreferences prefs;
    private java.util.function.Consumer<OfflineRegionDefinition> openArea;
    private Runnable beforeDownload;
    private OfflineRegion downloading;
    private Session session;
    private boolean destroyed, pending;
    private long generation;
    private AlertDialog dialog;

    static void install(){
        synchronized(LOCK){
            if(installed)return;
            HttpRequestUtil.setLogEnabled(false);
            HttpRequestUtil.setPrintRequestUrlOnFailure(false);
            HttpRequestUtil.setOkHttpClient(new OkHttpClient.Builder()
                .addInterceptor(chain->chain.proceed(chain.request().newBuilder().header("User-Agent",UA).build()))
                .build());
            // Pinned 11.8.0 exposes an explicit offlineUsage flag.
            MapLibre.setModuleProvider(new ModuleProviderImpl(){
                @Override public HttpRequest createHttpRequest(){return new BudgetHttpRequest();}
            });
            installed=true;
        }
    }
    OfflineMapRegions(Activity activity,TextView status){
        this.activity=activity;this.status=status;
        this.manager=OfflineManager.getInstance(activity);
        this.prefs=activity.getApplicationContext().getSharedPreferences("miau_offline_map_budget",Context.MODE_PRIVATE);
    }

    void setOpenArea(java.util.function.Consumer<OfflineRegionDefinition> callback){openArea=callback;}
    void setBeforeDownload(Runnable callback){beforeDownload=callback;}
    static void setOfflineView(boolean offline){
        offlineView=offline;
        MapLibre.setConnected(offline?Boolean.FALSE:null);
    }

    private static final class Session {
        final SharedPreferences prefs;final String key;final java.util.function.Consumer<Session> exhausted;
        Session(SharedPreferences prefs,String key,java.util.function.Consumer<Session> exhausted){this.prefs=prefs;this.key=key;this.exhausted=exhausted;}
        OfflineMapBudget.Usage read(){
            if(!prefs.contains(key+"-requests")||!prefs.contains(key+"-bytes"))
                throw new IllegalStateException("Missing budget");
            return new OfflineMapBudget.Usage(prefs.getInt(key+"-requests",-1),prefs.getLong(key+"-bytes",-1));
        }
        void write(OfflineMapBudget.Usage usage){
            if(!prefs.edit().putInt(key+"-requests",usage.requests()).putLong(key+"-bytes",usage.bytes()).commit())
                throw new IllegalStateException("Budget not durable");
        }
        void reserve(){
            synchronized(LOCK){if(active!=this)throw new IllegalStateException();write(read().reserve());}
        }
        void settle(long bytes){
            synchronized(LOCK){if(active==this)write(read().settle(bytes));}
        }
    }
    private static final class BudgetHttpRequest implements HttpRequest {
        private HttpRequest ordinary;
        private Call call;
        private volatile boolean cancelled;
        @Override public void executeRequest(HttpResponder responder,long ptr,String url,String range,
                             String etag,String modified,boolean offline){
            if(!offline){
                if(offlineView){responder.handleFailure(TEMPORARY_ERROR,"Modo offline");return;}
                synchronized(this){
                    if(cancelled)return;
                    ordinary=new HttpRequestImpl();
                    ordinary.executeRequest(responder,ptr,url,range,etag,modified,false);
                }return;
            }
            final Session selected;
            synchronized(LOCK){selected=active;}
            if(selected==null){responder.handleFailure(PERMANENT_ERROR,"Download não autorizado");return;}
            try{
                HttpUrl target=HttpUrl.parse(url);
                if(target==null||!target.isHttps()||!HOST.equals(target.host())||target.port()!=443||
                    !target.username().isEmpty()||!target.password().isEmpty())throw new IllegalArgumentException();
                selected.reserve();
                Request.Builder builder=new Request.Builder().url(target).header("User-Agent",UA)
                    .header("Accept-Encoding","identity");
                if(range!=null&&!range.isEmpty())builder.header("Range",range);
                if(etag!=null&&!etag.isEmpty())builder.header("If-None-Match",etag);
                else if(modified!=null&&!modified.isEmpty())builder.header("If-Modified-Since",modified);
                Call request=offlineClient.newCall(builder.build());
                synchronized(this){call=request;if(cancelled){request.cancel();return;}}
                synchronized(LOCK){if(active!=selected){request.cancel();return;}request.enqueue(new Callback(){
                    @Override public void onFailure(Call c,IOException ignored){
                        responder.handleFailure(TEMPORARY_ERROR,"Rede indisponível");
                        selected.exhausted.accept(selected); // Do not silently retry large batches.
                    }
                    @Override public void onResponse(Call c,Response response){
                        try(Response r=response){
                            ResponseBody body=r.body();
                            if(body==null||body.contentLength()>OfflineMapBudget.BODY_BYTES)throw new IOException();
                            byte[] data;
                            try(InputStream in=body.byteStream();ByteArrayOutputStream out=new ByteArrayOutputStream()){
                                byte[] buffer=new byte[8192];
                                int n;
                                while((n=in.read(buffer,0,(int)Math.min(buffer.length,OfflineMapBudget.BODY_BYTES+1-out.size())))!=-1){
                                    if(n==0||out.size()+n>OfflineMapBudget.BODY_BYTES)throw new IOException();
                                    out.write(buffer,0,n);
                                }
                                data=out.toByteArray();
                            }
                            long charge=data.length;
                            String encoding=r.header("Content-Encoding","identity");
                            if("gzip".equalsIgnoreCase(encoding)){
                                try(InputStream input=new java.util.zip.GZIPInputStream(new ByteArrayInputStream(data));
                                    ByteArrayOutputStream decoded=new ByteArrayOutputStream()){
                                    byte[] chunk=new byte[8192];int count;
                                    while((count=input.read(chunk))!=-1){
                                        if(decoded.size()+count>OfflineMapBudget.BODY_BYTES)throw new IOException();
                                        decoded.write(chunk,0,count);
                                    }
                                    data=decoded.toByteArray();
                                }
                                charge=Math.max(charge,data.length);
                            }else if(!"identity".equalsIgnoreCase(encoding))throw new IOException();
                            selected.settle(charge);
                            if(!r.isSuccessful()&&r.code()!=304)throw new IOException();
                            responder.onResponse(r.code(),r.header("ETag"),r.header("Last-Modified"),r.header("Cache-Control"),
                                r.header("Expires"),r.header("Retry-After"),r.header("x-rate-limit-reset"),data);
                        }catch(Exception e){responder.handleFailure(PERMANENT_ERROR,"Recurso offline indisponível");selected.exhausted.accept(selected);}
                    }
                });}
            }catch(Exception e){responder.handleFailure(PERMANENT_ERROR,"Limite ou origem inválida");selected.exhausted.accept(selected);}
        }
        @Override public synchronized void cancelRequest(){
            cancelled=true;if(ordinary!=null)ordinary.cancelRequest();if(call!=null)call.cancel();
        }
    }

    private void show(AlertDialog.Builder builder){if(destroyed)return;if(dialog!=null)dialog.dismiss();dialog=builder.show();}
    private void message(String text){if(!destroyed)status.setText(text);}
    private boolean valid(OfflineRegion region){
        String label=new String(region.getMetadata(),StandardCharsets.UTF_8);
        try{return label.startsWith(PREFIX)&&UUID.fromString(label.substring(PREFIX.length())).toString().equals(label.substring(PREFIX.length()));}
        catch(Exception ignored){return false;}
    }
    private String key(OfflineRegion region){return new String(region.getMetadata(),StandardCharsets.UTF_8);}
    private String display(OfflineRegion region){
        LatLngBounds b=region.getDefinition().getBounds();
        if(b==null)return "Área "+region.getId();
        return String.format(Locale.US,"Área %d · %.3f, %.3f · zoom %.0f–%.0f",region.getId(),
            (b.getLatNorth()+b.getLatSouth())/2,(b.getLonEast()+b.getLonWest())/2,
            region.getDefinition().getMinZoom(),region.getDefinition().getMaxZoom());
    }
    void choose(MapLibreMap map,String style){
        if(destroyed||pending||downloading!=null){message("Pause o download atual antes de criar outra região.");return;}
        try{
            if(!("https://tiles.openfreemap.org/styles/liberty".equals(style)||"https://tiles.openfreemap.org/styles/dark".equals(style)))
                throw new IllegalArgumentException();
            LatLngBounds bounds=map.getProjection().getVisibleRegion().latLngBounds;
            double zoom=map.getCameraPosition().zoom;
            int min=Math.max(0,Math.min(14,(int)Math.floor(zoom)-1)),max=Math.min(16,min+3);
            double north=bounds.getLatNorth(),south=bounds.getLatSouth(),east=bounds.getLonEast(),west=bounds.getLonWest();
            long estimate=OfflineMapBudget.tiles(north,east,south,west,min,max);
            if(estimate>OfflineMapBudget.MAX_ESTIMATED_TILES)throw new IllegalArgumentException();
            show(new AlertDialog.Builder(activity).setTitle("Baixar apenas esta área?")
                .setMessage("Área visível, zoom "+min+"–"+max+". Até "+estimate+" blocos de mapa estimados (não inclui fontes/estilo). Download limitado a 3.000 requisições e 49 MB; pode ficar incompleto. Use em Wi-Fi. Não é um mapa completo de país.")
                .setNegativeButton("Cancelar",null).setPositiveButton("Baixar",(d,w)->create(bounds,style,min,max)));
        }catch(Exception e){message("Aproxime o mapa e selecione uma área pequena, sem cruzar o antimeridiano.");}
    }
    private void create(LatLngBounds bounds,String style,int min,int max){
        if(destroyed||pending||downloading!=null)return;
        pending=true;final long request=++generation;
        manager.listOfflineRegions(new OfflineManager.ListOfflineRegionsCallback(){
            @Override public void onList(OfflineRegion[] regions){
                if(destroyed||!pending||request!=generation)return;
                if(regions!=null&&regions.length>=MAX_REGIONS){pending=false;message("Remova uma área salva antes de baixar outra.");return;}
                String key=PREFIX+UUID.randomUUID();
                manager.createOfflineRegion(new OfflineTilePyramidRegionDefinition(style,bounds,min,max,1f),
                    key.getBytes(StandardCharsets.UTF_8),new OfflineManager.CreateOfflineRegionCallback(){
                        @Override public void onCreate(OfflineRegion r){
                            boolean allowed=pending&&!destroyed&&request==generation;if(request==generation)pending=false;
                            if(!allowed){r.setDownloadState(OfflineRegion.STATE_INACTIVE);r.delete(new OfflineRegion.OfflineRegionDeleteCallback(){
                                @Override public void onDelete(){} @Override public void onError(String ignored){}
                            });return;}
                            if(!prefs.edit().putInt(key+"-requests",0).putLong(key+"-bytes",0).commit()){
                                message("Não foi possível salvar o limite. Exclua a área e tente novamente.");return;
                            }
                            start(r);
                        }
                        @Override public void onError(String error){if(request==generation){pending=false;message("Não foi possível criar a área.");}}
                    });
            }
            @Override public void onError(String e){if(request==generation){pending=false;message("Áreas salvas indisponíveis.");}}
        });
    }
    private void start(OfflineRegion r){
        if(destroyed||downloading!=null||!valid(r))return;
        if(beforeDownload!=null)beforeDownload.run();
        final Session created=new Session(prefs,key(r),owner->activity.runOnUiThread(()->{
            if(session==owner&&downloading==r){pause();message("Download pausado: limite, origem ou conexão indisponível.");}
        }));
        synchronized(LOCK){
            if(active!=null||dispatcher.runningCallsCount()!=0||dispatcher.queuedCallsCount()!=0){
                message("Aguarde o encerramento do download anterior.");return;
            }
            try{created.read().reserve();}catch(Exception e){message("Limite esgotado. Área mantida; não será retomada.");return;}
            active=created;session=created;downloading=r;
        }
        r.setObserver(new OfflineRegion.OfflineRegionObserver(){
            @Override public void onStatusChanged(OfflineRegionStatus s){
                if(destroyed||downloading!=r)return;
                if(s.getCompletedTileCount()>3000||s.getCompletedResourceSize()>50_000_000L){
                    pause();message("Área interrompida pelo limite de armazenamento.");return;
                }
                if(s.isComplete()&&s.isRequiredResourceCountPrecise()){
                    pause();message("Área pronta para uso offline.");return;
                }
                message(String.format(Locale.US,"Baixando área: %d recursos · %.1f MB",s.getCompletedResourceCount(),s.getCompletedResourceSize()/1e6));
            }
            @Override public void onError(OfflineRegionError error){if(downloading==r){pause();message("Download pausado por erro de rede ou recurso.");}}
            @Override public void mapboxTileCountLimitExceeded(long limit){if(downloading==r){pause();message("Limite de área atingido.");}}
        });
        r.setDownloadState(OfflineRegion.STATE_ACTIVE);
    }
    void manage(){
        if(destroyed||pending)return;final long request=generation;
        manager.listOfflineRegions(new OfflineManager.ListOfflineRegionsCallback(){
            @Override public void onList(OfflineRegion[] regions){
                if(destroyed||request!=generation)return;
                List<OfflineRegion> own=new ArrayList<>();
                if(regions!=null)for(OfflineRegion r:regions)if(valid(r))own.add(r);
                if(own.isEmpty()){message("Nenhuma área disponível offline.");return;}
                CharSequence[] labels=new CharSequence[own.size()];
                for(int i=0;i<own.size();i++)labels[i]=display(own.get(i));
                show(new AlertDialog.Builder(activity).setTitle("Áreas offline").setItems(labels,(d,i)->details(own.get(i)))
                    .setNegativeButton("Fechar",null));
            }
            @Override public void onError(String error){message("Não foi possível listar as áreas.");}
        });
    }
    private void details(OfflineRegion r){
        final long request=generation;
        r.getStatus(new OfflineRegion.OfflineRegionStatusCallback(){
            @Override public void onStatus(OfflineRegionStatus s){
                if(destroyed||request!=generation||s==null)return;
                boolean oversized=s.getCompletedTileCount()>3000||s.getCompletedResourceSize()>50_000_000L;
                boolean complete=!oversized&&s.isComplete()&&s.isRequiredResourceCountPrecise();
                AlertDialog.Builder box=new AlertDialog.Builder(activity).setTitle(display(r))
                    .setMessage(String.format(Locale.US,"%s · %d blocos · %.1f MB",oversized?"Acima do limite (remova a área)":complete?"Completa":"Incompleta",s.getCompletedTileCount(),s.getCompletedResourceSize()/1e6))
                    .setNegativeButton("Voltar",null).setNeutralButton("Excluir",(d,w)->delete(r));
                if(downloading!=null&&downloading.getId()==r.getId())box.setPositiveButton("Pausar",(d,w)->pause());
                else if(complete&&openArea!=null)box.setPositiveButton("Abrir offline",(d,w)->{pause();openArea.accept(r.getDefinition());});
                else if(!oversized&&!complete&&downloading==null)box.setPositiveButton("Retomar",(d,w)->start(r));
                show(box);
            }
            @Override public void onError(String e){message("Estado da área indisponível.");}
        });
    }
    private void delete(OfflineRegion r){
        show(new AlertDialog.Builder(activity).setTitle("Excluir esta área offline?")
            .setMessage("Os lugares salvos não serão apagados.").setNegativeButton("Cancelar",null)
            .setPositiveButton("Excluir",(d,w)->{
                if(destroyed)return;
                if(downloading!=null&&downloading.getId()==r.getId()){pause();message("Área pausada. Aguarde e exclua novamente.");return;}
                r.setDownloadState(OfflineRegion.STATE_INACTIVE);
                r.delete(new OfflineRegion.OfflineRegionDeleteCallback(){
                    @Override public void onDelete(){String k=key(r);prefs.edit().remove(k+"-requests").remove(k+"-bytes").apply();message("Área offline excluída.");}
                    @Override public void onError(String e){message("Não foi possível excluir a área.");}
                });
            }));
    }
    void pause(){
        ++generation;pending=false;if(dialog!=null){dialog.dismiss();dialog=null;}
        OfflineRegion r=downloading;
        synchronized(LOCK){if(active==session&&session!=null){active=null;dispatcher.cancelAll();}session=null;downloading=null;}
        if(r!=null){r.setDownloadState(OfflineRegion.STATE_INACTIVE);r.setObserver(null);message("Área pausada. Retome em Áreas offline.");}
    }
    void destroy(){pause();destroyed=true;}
}
