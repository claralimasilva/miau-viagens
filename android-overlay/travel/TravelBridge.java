package br.com.miau.viagens;

import android.app.Activity;
import android.content.Intent;
import android.net.Uri;
import android.os.Build;
import android.provider.Settings;
import java.text.SimpleDateFormat;
import java.util.Arrays;
import java.util.Calendar;
import java.util.GregorianCalendar;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.TimeZone;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;

public final class TravelBridge {
    static final int PERMISSION=7341;
    private static final Set<String> ZONES=new HashSet<>(Arrays.asList(TimeZone.getAvailableIDs()));
    private final Activity activity;
    private MethodChannel.Result pending;
    private Map<String,Object> tap;
    private final MethodChannel channel;
    private String permissionState;
    private boolean restorePending=true;

    public TravelBridge(Activity activity,BinaryMessenger messenger){
        this.activity=activity;
        TravelReminder.channels(activity);
        channel=new MethodChannel(messenger,"br.com.miau.viagens/travel");
        capture(activity.getIntent());
        resume();
        channel.setMethodCallHandler((call,result)->{
            try{
                switch(call.method){
                    case "zone":result.success(TimeZone.getDefault().getID());break;
                    case "day":{
                        TimeZone zone=zone(call.argument("zone"));
                        Number at=call.argument("at");
                        if(zone==null||at==null){result.success(null);break;}
                        SimpleDateFormat fmt=new SimpleDateFormat("yyyy-MM-dd",Locale.US);
                        fmt.setTimeZone(zone);result.success(fmt.format(new java.util.Date(at.longValue())));break;
                    }
                    case "resolve":{
                        Number minute=call.argument("minute");
                        result.success(minute==null?null:resolve(call.argument("day"),minute.intValue(),call.argument("zone")));break;
                    }
                    case "allowed":result.success(TravelReminder.allowed(activity));break;
                    case "precision":result.success(precision());break;
                    case "setPrecise":
                        if(!(call.arguments instanceof Boolean)){result.error("travel","Escolha inválida",null);break;}
                        var updated=TravelReminder.setPrecise(activity,(Boolean)call.arguments);
                        restorePending=Boolean.TRUE.equals(updated.get("recoveryPending"));
                        permissionState=TravelReminder.permissionState(activity);
                        result.success(updated);
                        break;
                    case "exactSettings":
                        if(Build.VERSION.SDK_INT<31||TravelReminder.exactAvailable(activity)||!TravelReminder.preciseRequested(activity)){result.success(false);break;}
                        // Only a direct user tap from the settings screen opens
                        // the OS "Alarms & reminders" special-access screen.
                        try{
                            activity.startActivity(new Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM,
                                Uri.parse("package:"+activity.getPackageName())));
                            result.success(true);
                        }catch(RuntimeException unavailable){result.success(false);}
                        break;
                    case "reconcile":
                        restorePending=true;resume();
                        result.success(precision());break;
                    case "permission":
                        if(Build.VERSION.SDK_INT>=33&&activity.checkSelfPermission("android.permission.POST_NOTIFICATIONS")!=android.content.pm.PackageManager.PERMISSION_GRANTED){
                            if(pending!=null){result.success(false);break;}
                            pending=result;
                            activity.requestPermissions(new String[]{"android.permission.POST_NOTIFICATIONS"},PERMISSION);
                        }else result.success(TravelReminder.allowed(activity));
                        break;
                    case "schedule":{
                        Number trip=call.argument("tripId"),at=call.argument("at");
                        TravelReminder.schedule(activity,call.argument("key"),trip.longValue(),call.argument("category"),at.longValue());
                        result.success(null);break;
                    }
                    case "list":result.success(TravelReminder.list(activity,((Number)call.arguments).longValue()));break;
                    case "remove":TravelReminder.remove(activity,(String)call.arguments);result.success(null);break;
                    case "retain":TravelReminder.retain(activity,(java.util.List<?>)call.arguments);result.success(null);break;
                    case "tap":Map<String,Object> value=tap;tap=null;result.success(value);break;
                    case "settings":
                        if(Build.VERSION.SDK_INT>=26)activity.startActivity(new Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE,activity.getPackageName()));
                        else activity.startActivity(new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,Uri.parse("package:"+activity.getPackageName())));
                        result.success(null);break;
                    case "attribution":activity.startActivity(new Intent(Intent.ACTION_VIEW,Uri.parse("https://open-meteo.com/")));result.success(null);break;
                    default:result.notImplemented();
                }
            }catch(Exception e){result.error("travel","Operação indisponível; confira horário e permissões",null);}
        });
    }
    public void capture(Intent intent){
        if(intent==null||!TravelReminder.TAP.equals(intent.getAction()))return;
        long trip=intent.getLongExtra("tripId",-1);
        String cat=intent.getStringExtra("category");
        if(trip>0&&TravelReminder.category(cat)>=0){
            tap=new HashMap<>();tap.put("tripId",trip);tap.put("category",cat);
            channel.invokeMethod("tapReady",null);
        }
        intent.setAction(null);intent.removeExtra("tripId");intent.removeExtra("category");intent.setData(null);
    }
    public boolean permissionResult(int request){
        if(request!=PERMISSION)return false;
        if(pending!=null){pending.success(TravelReminder.allowed(activity));pending=null;}
        resume();
        return true;
    }
    private Map<String,Object> precision(){
        var result=TravelReminder.precision(activity);
        result.put("recoveryPending",restorePending);
        return result;
    }
    public void resume(){
        String now=TravelReminder.permissionState(activity);
        if(restorePending||!now.equals(permissionState)){
            restorePending=!TravelReminder.restore(activity);
            permissionState=now;
        }
    }
    public void destroy(){if(pending!=null){pending.success(false);pending=null;}}
    static TimeZone zone(String value){
        if(value==null)return null;
        String id=value.trim();
        if(ZONES.contains(id)||"UTC".equals(id)||"GMT".equals(id))return TimeZone.getTimeZone(id);
        if(id.matches("(UTC|GMT)?[+-](0[0-9]|1[0-4]):[0-5][0-9]")){
            String offset=id.replaceFirst("^(UTC|GMT)","");
            if(offset.substring(1,3).equals("14")&&!offset.endsWith(":00"))return null;
            return TimeZone.getTimeZone("GMT"+offset);
        }
        return null;
    }
    static Long resolve(String day,int minute,String zoneId){
        TimeZone zone=zone(zoneId);
        if(zone==null||day==null||!day.matches("[0-9]{4}-[0-9]{2}-[0-9]{2}")||minute<0||minute>=1440)return null;
        try{
            int year=Integer.parseInt(day.substring(0,4));
            if(year<1900||year>2200)return null;
            Calendar c=new GregorianCalendar(zone,Locale.US);
            c.clear();c.setLenient(false);
            c.set(year,Integer.parseInt(day.substring(5,7))-1,Integer.parseInt(day.substring(8,10)),minute/60,minute%60,0);
            long at=c.getTimeInMillis();
            // Reject ambiguous repeated wall-clock times rather than guessing.
            int offset=zone.getOffset(at);
            for(long other:new long[]{at-86400000L,at+86400000L}){
                int delta=offset-zone.getOffset(other);
                if(delta!=0&&zone.getOffset(at+delta)==zone.getOffset(other))return null;
            }
            return at;
        }catch(Exception e){return null;}
    }
}
