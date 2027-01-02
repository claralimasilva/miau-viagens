package br.com.miau.viagens;

import android.app.AlarmManager;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.net.Uri;
import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;
import java.io.File;
import android.os.Build;
import org.json.JSONObject;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.HashSet;

/** Local alarms. Only opaque IDs, category and time are persisted; never titles/codes. */
public final class TravelReminder extends BroadcastReceiver {
    static final String FIRE="br.com.miau.viagens.TRAVEL_REMINDER";
    static final String TAP="br.com.miau.viagens.TRAVEL_TAP";
    static final String[] CATEGORIES={"itinerary","reservations","documents","packing","general"};
    static final String[] LABELS={"Roteiro","Reservas","Documentos","Bagagem","Viagem"};
    static final long MAX_DELAY=24L*60*60*1000;
    static final long SAFETY_DELAY=15L*60*1000;
    private static SharedPreferences options(Context c){return c.getSharedPreferences("travel_alarm_options_v1",Context.MODE_PRIVATE);}
    static boolean preciseRequested(Context c){return options(c).getBoolean("precise",false);}
    static boolean exactAvailable(Context c){
        try{return Build.VERSION.SDK_INT<31||alarms(c).canScheduleExactAlarms();}
        catch(RuntimeException unavailable){return false;}
    }
    static boolean exactMode(boolean requested,boolean available){return requested&&available;}
    static Map<String,Object> precision(Context c){
        boolean requested=preciseRequested(c),available=exactAvailable(c);
        Map<String,Object> result=new HashMap<>();
        result.put("requested",requested);result.put("available",available);
        result.put("mode",exactMode(requested,available)?"exact":"inexact");
        return result;
    }
    static synchronized Map<String,Object> setPrecise(Context c,boolean value){
        if(!options(c).edit().putBoolean("precise",value).commit())
            throw new IllegalStateException("Falha na gravação");
        boolean restored=restore(c);
        Map<String,Object> result=precision(c);
        result.put("recoveryPending",!restored);
        return result;
    }
    // Foreground changes of permissions or individual channels trigger one
    // reconciliation; routine navigation with unchanged settings does not.
    static String permissionState(Context c){
        StringBuilder state=new StringBuilder(preciseRequested(c)+":"+exactAvailable(c));
        for(String cat:CATEGORIES)state.append(':').append(allowed(c,cat));
        return state.toString();
    }
    static boolean recoveryAction(String action){
        return Intent.ACTION_BOOT_COMPLETED.equals(action)||Intent.ACTION_MY_PACKAGE_REPLACED.equals(action)
            ||Intent.ACTION_TIME_CHANGED.equals(action)||Intent.ACTION_TIMEZONE_CHANGED.equals(action)
            ||"android.app.action.SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED".equals(action);
    }
    static boolean expired(long now,long at){return at<=0||(at<=now&&now-at>MAX_DELAY);}
    static long restoredAt(long now,long at){return at<=now?now+1000:at;}

    private static SharedPreferences prefs(Context c){return c.getSharedPreferences("travel_reminders_v1",Context.MODE_PRIVATE);}
    private static AlarmManager alarms(Context c){return (AlarmManager)c.getSystemService(Context.ALARM_SERVICE);}
    private static NotificationManager notifications(Context c){return (NotificationManager)c.getSystemService(Context.NOTIFICATION_SERVICE);}
    static int category(String value){for(int i=0;i<CATEGORIES.length;i++)if(CATEGORIES[i].equals(value))return i;return -1;}
    static boolean validKey(String key,long trip,String category,long at){
        if(key==null||trip<=0||category(category)<0||at<=0)return false;
        if(key.equals("manual:"+trip+":"+category+":"+at))return true;
        return linked(key)&&("itinerary".equals(category)||"reservations".equals(category)||"documents".equals(category))
            &&key.matches("linked:"+trip+":"+category+":[a-f0-9]{32}");
    }
    private static boolean linked(String key){return key!=null&&key.startsWith("linked:");}
    private static JSONObject row(String key,long trip,String cat,long at)throws Exception{
        return new JSONObject().put("key",key).put("tripId",trip).put("category",cat).put("at",at);
    }
    private static long savedAt(SharedPreferences p,String key){
        try{return new JSONObject(p.getString(key,"")).getLong("at");}
        catch(Exception invalid){return -1;}
    }
    private static boolean delivered(SharedPreferences p,String key,long at){
        try{
            JSONObject j=new JSONObject(p.getString(key,""));
            return j.getLong("at")==at&&j.optBoolean("delivered",false);
        }catch(Exception invalid){return false;}
    }
    record Desired(String key,long trip,String cat,Long at){}
    private static SQLiteDatabase desiredDb(Context c){
        // path_provider Android getApplicationSupportDirectory maps to filesDir.
        return SQLiteDatabase.openDatabase(new File(c.getFilesDir(),"miau_viagens.sqlite").getPath(),
            null,SQLiteDatabase.OPEN_READONLY|SQLiteDatabase.NO_LOCALIZED_COLLATORS);
    }
    // null: nonexistent/invalid desired row. Exception: temporarily unavailable
    // (unopened, migrating, locked); fail closed and preserve for reconciliation.
    private static Desired desired(Context c,String key)throws Exception{
        try(SQLiteDatabase db=desiredDb(c);
            Cursor q=db.rawQuery("SELECT alarm_key,trip_id,category,trigger_at FROM linked_reminders WHERE alarm_key=?",
                new String[]{key})){
            if(!q.moveToFirst())return null;
            return readDesired(q);
        }
    }
    private static Desired readDesired(Cursor q){
        return new Desired(q.getString(0),q.getLong(1),q.getString(2),q.isNull(3)?null:q.getLong(3));
    }
    static boolean matchesDesired(Desired d,String key,long trip,String cat,long at){
        return d!=null&&d.at()!=null&&d.at()==at&&d.trip()==trip&&key.equals(d.key())
            &&cat.equals(d.cat())&&validKey(key,trip,cat,at);
    }
    static void channels(Context c){
        if(Build.VERSION.SDK_INT>=26){
            for(int i=0;i<CATEGORIES.length;i++){
                NotificationChannel channel=new NotificationChannel("travel_"+CATEGORIES[i],LABELS[i],NotificationManager.IMPORTANCE_DEFAULT);
                channel.setLockscreenVisibility(Notification.VISIBILITY_PRIVATE);
                notifications(c).createNotificationChannel(channel);
            }
        }
    }
    static boolean allowed(Context c){
        if(Build.VERSION.SDK_INT>=33&&c.checkSelfPermission("android.permission.POST_NOTIFICATIONS")!=android.content.pm.PackageManager.PERMISSION_GRANTED)return false;
        return Build.VERSION.SDK_INT<24||notifications(c).areNotificationsEnabled();
    }
    private static boolean allowed(Context c,String cat){
        if(!allowed(c))return false;
        if(Build.VERSION.SDK_INT>=26){
            NotificationChannel channel=notifications(c).getNotificationChannel("travel_"+cat);
            return channel!=null&&channel.getImportance()!=NotificationManager.IMPORTANCE_NONE;
        }
        return true;
    }
    private static Intent alarmIntent(Context c,String key,long at,boolean fallback){
        // Stable linked key + exact generation: old broadcasts cannot inherit
        // the new time when FLAG_UPDATE_CURRENT updates a PendingIntent.
        return new Intent(c,TravelReminder.class).setAction(FIRE)
            .setData(Uri.parse("miau-viagens://reminder/"+(fallback?"backup/":"")+Uri.encode(key)+(at>0?"/"+at:"")))
            .putExtra("key",key).putExtra("at",at);
    }
    private static PendingIntent alarm(Context c,String key,long at,boolean fallback){
        return PendingIntent.getBroadcast(c,0,alarmIntent(c,key,at,fallback),
            PendingIntent.FLAG_UPDATE_CURRENT|PendingIntent.FLAG_IMMUTABLE);
    }
    private static void cancelAlarm(Context c,String key,long at,boolean fallback){
        try{
            PendingIntent pending=PendingIntent.getBroadcast(c,0,alarmIntent(c,key,at,fallback),
                PendingIntent.FLAG_NO_CREATE|PendingIntent.FLAG_IMMUTABLE);
            if(pending!=null){alarms(c).cancel(pending);pending.cancel();}
        }catch(RuntimeException ignored){}
    }
    private static void cancelAlarms(Context c,String key,long at){
        cancelAlarm(c,key,at,false);cancelAlarm(c,key,at,true);
        // Existing manual reminders can still have the legacy URI.
        cancelAlarm(c,key,-1,false);
    }
    private static void arm(Context c,String key,long at,long when){
        AlarmManager manager=alarms(c);
        if(exactMode(preciseRequested(c),exactAvailable(c))){
            // Separate inexact safety alarm if access is revoked later.
            // Normal delivery cancels it before it can wake the phone again.
            try{manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP,when+SAFETY_DELAY,alarm(c,key,at,true));}
            catch(RuntimeException backupUnavailable){}
            try{
                manager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP,when,alarm(c,key,at,false));
                return;
            }catch(RuntimeException exactUnavailable){}
        }
        manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP,when,alarm(c,key,at,false));
        cancelAlarm(c,key,at,true);
    }
    static synchronized void schedule(Context c,String key,long trip,String cat,long at)throws Exception{
        if(!validKey(key,trip,cat,at)||at<=System.currentTimeMillis()||at>System.currentTimeMillis()+3660L*86400000L)throw new IllegalArgumentException();
        channels(c);
        if(!allowed(c,cat))throw new IllegalStateException("Notificações desativadas");
        if(linked(key)&&!matchesDesired(desired(c,key),key,trip,cat,at))
            throw new IllegalStateException("Compromisso alterado");
        SharedPreferences p=prefs(c);
        if(delivered(p,key,at))return;
        if(!p.contains(key)&&p.getAll().size()>=200)throw new IllegalStateException("Limite de lembretes");
        String old=p.getString(key,null);
        long oldAt=savedAt(p,key);
        JSONObject j=row(key,trip,cat,at);
        if(!p.edit().putString(key,j.toString()).commit())throw new IllegalStateException("Falha na gravação");
        try{
            arm(c,key,at,at);
            if(oldAt>0&&oldAt!=at)cancelAlarms(c,key,oldAt);
            cancelAlarm(c,key,-1,false);
        }catch(Exception e){
            cancelAlarms(c,key,at);
            SharedPreferences.Editor rollback=p.edit();
            if(old==null)rollback.remove(key);else rollback.putString(key,old);
            if(rollback.commit()&&oldAt>0&&!delivered(p,key,oldAt)){
                try{
                    JSONObject previous=new JSONObject(old);
                    if(!linked(key)||matchesDesired(desired(c,key),key,previous.getLong("tripId"),
                        previous.getString("category"),oldAt))
                        arm(c,key,oldAt,restoredAt(System.currentTimeMillis(),oldAt));
                }catch(Exception ignored){}
            }
            throw new IllegalStateException("Agendamento indisponível; tente novamente",e);
        }
    }
    static synchronized void remove(Context c,String key){remove(c,key,false);}
    private static void remove(Context c,String key,boolean dropDelivery){
        if(key==null||key.length()>100)return;
        SharedPreferences p=prefs(c);
        long at=savedAt(p,key);
        // Pre-cancel before SQLite source mutation preserves the delivery proof
        // if the source later rolls back. Reconciliation drops deleted links.
        if((dropDelivery||!linked(key)||!delivered(p,key,at))&&!p.edit().remove(key).commit())
            throw new IllegalStateException("Falha na gravação");
        cancelAlarms(c,key,at);
        notifications(c).cancel(key,1);
    }
    static synchronized List<Map<String,Object>> list(Context c,long trip){
        List<Map<String,Object>> rows=new ArrayList<>();
        for(Map.Entry<String,?> entry:prefs(c).getAll().entrySet()){
            try{
                JSONObject j=new JSONObject((String)entry.getValue());
                long id=j.getLong("tripId"),at=j.getLong("at");
                String cat=j.getString("category");
                if(!validKey(entry.getKey(),id,cat,at)||j.optBoolean("delivered",false))continue;
                if(id!=trip)continue;
                Map<String,Object> row=new HashMap<>();
                row.put("key",entry.getKey());row.put("tripId",id);row.put("category",cat);row.put("at",at);rows.add(row);
            }catch(Exception ignored){}
        }
        rows.sort((a,b)->Long.compare((Long)a.get("at"),(Long)b.get("at")));
        return rows;
    }
    static synchronized void retain(Context c,List<?> ids){
        Set<Long> keep=new HashSet<>();
        for(Object id:ids)if(id instanceof Number)keep.add(((Number)id).longValue());
        for(Map.Entry<String,?> entry:prefs(c).getAll().entrySet()){
            try{if(!keep.contains(new JSONObject((String)entry.getValue()).getLong("tripId")))remove(c,entry.getKey(),true);}
            catch(Exception ignored){remove(c,entry.getKey());}
        }
    }
    private static Map<String,Desired> desiredSnapshot(Context c)throws Exception{
        Map<String,Desired> rows=new HashMap<>();
        try(SQLiteDatabase db=desiredDb(c);
            Cursor q=db.rawQuery("SELECT alarm_key,trip_id,category,trigger_at FROM linked_reminders LIMIT 201",null)){
            while(q.moveToNext()){
                Desired d=readDesired(q);
                if(rows.put(d.key(),d)!=null||rows.size()>200)throw new IllegalStateException("Limite de lembretes");
            }
        }
        return rows;
    }
    static synchronized boolean restore(Context c){
        boolean success=true;
        try{channels(c);}catch(RuntimeException unavailable){return false;}
        long now=System.currentTimeMillis();
        SharedPreferences p=prefs(c);
        Map<String,Desired> desired=null;
        try{desired=desiredSnapshot(c);}
        catch(Exception unavailable){success=false;} // pre-migration or transient DB outage
        for(Map.Entry<String,?> entry:p.getAll().entrySet()){
            String key=entry.getKey(),cat;
            long at,trip;
            try{
                JSONObject j=new JSONObject((String)entry.getValue());
                trip=j.getLong("tripId");at=j.getLong("at");cat=j.getString("category");
                if(!validKey(key,trip,cat,at)){remove(c,key,true);continue;}
                if(linked(key)){
                    if(desired==null)continue; // keep existing alarm; fire rechecks authority
                    Desired d=desired.get(key);
                    if(d==null){remove(c,key,true);continue;}
                    if(!matchesDesired(d,key,trip,cat,at)){
                        // Retain delivered proof for a paused row; it may be
                        // resumed at the same timestamp after an edit rollback.
                        remove(c,key,d.at()!=null);continue;
                    }
                    if(j.optBoolean("delivered",false))continue;
                    if(j.optInt("retries",0)>0&&!p.edit().putString(key,j.put("retries",0).toString()).commit())
                        success=false;
                    // Linked past times are retained as delivery proof without
                    // infinite resurrection after expiry on reboot.
                    if(expired(now,at)){
                        p.edit().putString(key,j.put("delivered",true).toString()).commit();
                        cancelAlarms(c,key,at);continue;
                    }
                }else if(expired(now,at)){remove(c,key,true);continue;}
            }catch(Exception invalid){
                try{remove(c,key,true);}catch(RuntimeException ignored){}
                continue;
            }
            try{
                if(!allowed(c,cat)){cancelAlarms(c,key,at);continue;}
                arm(c,key,at,restoredAt(now,at));
                cancelAlarm(c,key,-1,false);
            }catch(RuntimeException unavailable){success=false;}
        }
        // A crash after SQLite commit but before mirror scheduling is recoverable.
        if(desired!=null){
            List<Desired> future=new ArrayList<>(desired.values());
            future.sort((a,b)->Long.compare(a.at()==null?Long.MAX_VALUE:a.at(),b.at()==null?Long.MAX_VALUE:b.at()));
            for(Desired d:future){
                String key=d.key();
                if(d.at()==null||!validKey(key,d.trip(),d.cat(),d.at())||expired(now,d.at())
                    ||d.at()>now+3660L*86400000L||p.contains(key))continue;
                if(p.getAll().size()>=200){success=false;continue;}
                try{
                    if(!allowed(c,d.cat()))continue;
                    // Recheck exact identity; SQLite may have changed during the sweep.
                    if(!matchesDesired(desired(c,key),key,d.trip(),d.cat(),d.at()))continue;
                    if(!p.edit().putString(key,row(key,d.trip(),d.cat(),d.at()).toString()).commit())continue;
                    arm(c,key,d.at(),restoredAt(now,d.at()));
                }catch(Exception unavailable){success=false;}
            }
        }
        return success;
    }
    @Override public void onReceive(Context context,Intent intent){
        String action=intent.getAction();
        if(recoveryAction(action)){restore(context);return;}
        if(!FIRE.equals(action))return;
        String key=intent.getStringExtra("key");
        if(key==null)return;
        synchronized(TravelReminder.class){
            String raw=prefs(context).getString(key,null);
            if(raw==null)return;
            try{
                JSONObject j=new JSONObject(raw);
                long at=j.getLong("at"),trip=j.getLong("tripId");
                String cat=j.getString("category");
                long now=System.currentTimeMillis();
                if(!validKey(key,trip,cat,at)){remove(context,key,true);return;}
                if(j.optBoolean("delivered",false))return;
                long expectedAt=intent.getLongExtra("at",-1);
                if((expectedAt>0&&expectedAt!=at)||(linked(key)&&expectedAt<=0))return;
                if(linked(key)){
                    // Unavailable DB means no permission to disclose a stale
                    // reminder. Preserve it for later foreground reconciliation.
                    Desired authority;
                    try{authority=desired(context,key);}
                    catch(Exception unavailable){
                        int attempts=j.optInt("retries",0);
                        if(!expired(now,at)&&attempts<3&&prefs(context).edit()
                            .putString(key,j.put("retries",attempts+1).toString()).commit()){
                            try{alarms(context).setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP,
                                Math.max(now+5*60_000L,at),alarm(context,key,at,false));}
                            catch(RuntimeException ignored){}
                        }
                        return;
                    }
                    if(!matchesDesired(authority,key,trip,cat,at)){
                        remove(context,key,true);return;
                    }
                }
                if(expired(now,at)){
                    if(linked(key)){
                        prefs(context).edit().putString(key,j.put("delivered",true).toString()).commit();
                        cancelAlarms(context,key,at);
                    }else remove(context,key,true);
                    return;
                }
                if(now<at){arm(context,key,at,at);return;}
                channels(context);
                // Permission/channel denial is recoverable on resume; never
                // consume the user's reminder before we can post it.
                if(!allowed(context,cat)){cancelAlarms(context,key,at);return;}
                // Consume once before posting; primary and delayed backup
                // use the same durable key and cannot create two notifications.
                SharedPreferences.Editor consume=prefs(context).edit();
                if(linked(key))consume.putString(key,j.put("delivered",true).toString());
                else consume.remove(key);
                if(!consume.commit())return;
                cancelAlarms(context,key,at);
                Intent launch=new Intent(context,MainActivity.class).setAction(TAP)
                    .setData(Uri.parse("miau-viagens://tap/"+Uri.encode(key)))
                    .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP|Intent.FLAG_ACTIVITY_SINGLE_TOP);
                launch.putExtra("tripId",trip);launch.putExtra("category",cat);
                PendingIntent tap=PendingIntent.getActivity(context,0,launch,PendingIntent.FLAG_UPDATE_CURRENT|PendingIntent.FLAG_IMMUTABLE);
                Notification.Builder b=Build.VERSION.SDK_INT>=26?new Notification.Builder(context,"travel_"+cat):new Notification.Builder(context);
                b.setSmallIcon(R.drawable.ic_travel_notification)
                    .setContentTitle("Miau Viagens")
                    .setContentText("Você tem um lembrete de viagem. Abra o aplicativo para conferir.")
                    .setVisibility(Notification.VISIBILITY_PRIVATE)
                    .setContentIntent(tap).setAutoCancel(true);
                if(Build.VERSION.SDK_INT<26)b.setDefaults(Notification.DEFAULT_ALL);
                notifications(context).notify(key,1,b.build());
            }catch(Exception ignored){}
        }
    }
}
