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
    private static final long MAX_DELAY=24L*60*60*1000;
    private static SharedPreferences prefs(Context c){return c.getSharedPreferences("travel_reminders_v1",Context.MODE_PRIVATE);}
    private static AlarmManager alarms(Context c){return (AlarmManager)c.getSystemService(Context.ALARM_SERVICE);}
    private static NotificationManager notifications(Context c){return (NotificationManager)c.getSystemService(Context.NOTIFICATION_SERVICE);}
    static int category(String value){for(int i=0;i<CATEGORIES.length;i++)if(CATEGORIES[i].equals(value))return i;return -1;}
    static boolean validKey(String key,long trip,String category,long at){
        return key!=null&&trip>0&&category(category)>=0&&key.equals("manual:"+trip+":"+category+":"+at);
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
    private static PendingIntent alarm(Context c,String key){
        Intent i=new Intent(c,TravelReminder.class).setAction(FIRE).setData(Uri.parse("miau-viagens://reminder/"+Uri.encode(key)));
        i.putExtra("key",key);
        return PendingIntent.getBroadcast(c,0,i,PendingIntent.FLAG_UPDATE_CURRENT|PendingIntent.FLAG_IMMUTABLE);
    }
    private static void arm(Context c,String key,long at){
        alarms(c).setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP,at,alarm(c,key));
    }
    static synchronized void schedule(Context c,String key,long trip,String cat,long at)throws Exception{
        if(!validKey(key,trip,cat,at)||at<=System.currentTimeMillis()||at>System.currentTimeMillis()+3660L*86400000L)throw new IllegalArgumentException();
        channels(c);
        if(!allowed(c,cat))throw new IllegalStateException("Notificações desativadas");
        SharedPreferences p=prefs(c);
        if(!p.contains(key)&&p.getAll().size()>=200)throw new IllegalStateException("Limite de lembretes");
        JSONObject j=new JSONObject().put("key",key).put("tripId",trip).put("category",cat).put("at",at);
        if(!p.edit().putString(key,j.toString()).commit())throw new IllegalStateException("Falha na gravação");
        try{arm(c,key,at);}catch(Exception e){remove(c,key);throw e;}
    }
    static synchronized void remove(Context c,String key){
        if(key==null||key.length()>100)return;
        prefs(c).edit().remove(key).commit();
        alarms(c).cancel(alarm(c,key));
        notifications(c).cancel(key,1);
    }
    static synchronized List<Map<String,Object>> list(Context c,long trip){
        List<Map<String,Object>> rows=new ArrayList<>();
        for(Map.Entry<String,?> entry:prefs(c).getAll().entrySet()){
            try{
                JSONObject j=new JSONObject((String)entry.getValue());
                long id=j.getLong("tripId"),at=j.getLong("at");
                String cat=j.getString("category");
                if(!validKey(entry.getKey(),id,cat,at))continue;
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
            try{if(!keep.contains(new JSONObject((String)entry.getValue()).getLong("tripId")))remove(c,entry.getKey());}
            catch(Exception ignored){remove(c,entry.getKey());}
        }
    }
    private static synchronized void restore(Context c){
        channels(c);
        long now=System.currentTimeMillis();
        for(Map.Entry<String,?> entry:prefs(c).getAll().entrySet()){
            try{
                JSONObject j=new JSONObject((String)entry.getValue());
                long at=j.getLong("at"),trip=j.getLong("tripId");
                if(!validKey(entry.getKey(),trip,j.getString("category"),at)||at<now-MAX_DELAY){remove(c,entry.getKey());continue;}
                arm(c,entry.getKey(),Math.max(now+1000,at));
            }catch(Exception ignored){remove(c,entry.getKey());}
        }
    }
    @Override public void onReceive(Context context,Intent intent){
        String action=intent.getAction();
        if(Intent.ACTION_BOOT_COMPLETED.equals(action)||Intent.ACTION_MY_PACKAGE_REPLACED.equals(action)){restore(context);return;}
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
                if(!validKey(key,trip,cat,at)){remove(context,key);return;}
                if(now<at){arm(context,key,at);return;}
                // Consume once before posting; duplicates and expired alarms are ignored.
                if(!prefs(context).edit().remove(key).commit())return;
                if(now-at>MAX_DELAY)return;
                channels(context);
                if(!allowed(context,cat))return;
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
            }catch(Exception ignored){remove(context,key);}
        }
    }
}
