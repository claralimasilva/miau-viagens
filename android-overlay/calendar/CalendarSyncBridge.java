package br.com.miau.viagens;

import android.Manifest;
import android.app.Activity;
import android.content.ContentValues;
import android.content.ContentUris;
import android.content.pm.PackageManager;
import android.database.Cursor;
import android.net.Uri;
import android.provider.CalendarContract.Calendars;
import android.provider.CalendarContract.Events;
import android.os.Handler;
import android.os.Looper;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.*;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;

/** Device calendar only: no OAuth tokens, no private notes or calendar logging. */
final class CalendarSyncBridge {
    private static final int REQUEST = 7942;
    private final Activity activity;
    private final MethodChannel channel;
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final Handler main = new Handler(Looper.getMainLooper());
    private MethodChannel.Result permission;
    private volatile boolean closed;
    private static final String GOOGLE = "com.google";
    private static final String[] CAL = {Calendars._ID, Calendars.ACCOUNT_NAME,
        Calendars.ACCOUNT_TYPE, Calendars.NAME, Calendars.CALENDAR_DISPLAY_NAME,
        Calendars.CALENDAR_ACCESS_LEVEL, Calendars.SYNC_EVENTS};
    private static final String[] EVENT = {Events._ID, Events.CALENDAR_ID, Events.TITLE,
        Events.DTSTART, Events.DTEND, Events.EVENT_TIMEZONE, Events.ALL_DAY,
        Events.EVENT_LOCATION, Events.RRULE, Events.RDATE, Events.DELETED,
        Events.ORIGINAL_ID, Events.ORIGINAL_SYNC_ID, Events.STATUS};

    CalendarSyncBridge(Activity activity, BinaryMessenger messenger) {
        this.activity = activity;
        channel = new MethodChannel(messenger, "br.com.miau.viagens/calendar-sync");
        channel.setMethodCallHandler((call, result) -> {
            if (closed) { result.error("closed", "Agenda indisponível.", null); return; }
            if ("allowed".equals(call.method)) { result.success(allowed()); return; }
            if ("permission".equals(call.method)) {
                if (allowed()) { result.success(true); return; }
                if (permission != null) { result.error("busy", "Permissão em andamento.", null); return; }
                permission = result;
                activity.requestPermissions(new String[]{Manifest.permission.READ_CALENDAR,
                    Manifest.permission.WRITE_CALENDAR}, REQUEST);
                return;
            }
            if (!allowed()) { result.error("permission", "Permita acesso à agenda.", null); return; }
            worker.execute(() -> {
                try {
                    Object value;
                    switch (call.method) {
                        case "calendars": value = calendars(); break;
                        case "read": value = read(checkedCalendar(call.argument("calendar")),
                            number(call.argument("event"))); break;
                        case "tripEvents": value = tripEvents(checkedCalendar(call.argument("calendar")),
                            number(call.argument("from")), number(call.argument("to"))); break;
                        case "events": value = events(checkedCalendar(call.argument("calendar")),
                            number(call.argument("from")), number(call.argument("to"))); break;
                        case "create": value = create(checkedCalendar(call.argument("calendar")), call.argument("value")); break;
                        case "update": value = update(checkedCalendar(call.argument("calendar")),
                            number(call.argument("event")), call.argument("expected"), call.argument("value")); break;
                        default: main.post(result::notImplemented); return;
                    }
                    main.post(() -> { if (!closed) result.success(value); });
                } catch (Exception e) {
                    main.post(() -> { if (!closed) result.error("calendar", "Agenda alterada, indisponível ou evento incompatível. Nenhuma nova cópia automática foi criada.", null); });
                }
            });
        });
    }

    private boolean allowed() {
        return activity.checkSelfPermission(Manifest.permission.READ_CALENDAR) == PackageManager.PERMISSION_GRANTED &&
            activity.checkSelfPermission(Manifest.permission.WRITE_CALENDAR) == PackageManager.PERMISSION_GRANTED;
    }
    boolean permissionResult(int request) {
        if (request != REQUEST) return false;
        if (permission != null) { permission.success(allowed()); permission = null; }
        return true;
    }
    void destroy() {
        closed = true;
        if (permission != null) { permission.error("closed", "Agenda indisponível.", null); permission = null; }
        channel.setMethodCallHandler(null);
        worker.shutdownNow();
    }
    private static long number(Object n) { return ((Number)n).longValue(); }
    private static String str(Cursor c, int index) { return c.isNull(index) ? "" : c.getString(index); }
    private static Map<String,Object> map(Object... items) {
        Map<String,Object> m = new LinkedHashMap<>();
        for (int i=0;i<items.length;i+=2) m.put((String)items[i],items[i+1]);
        return m;
    }
    private static String key(Cursor c) throws Exception {
        MessageDigest digest=MessageDigest.getInstance("SHA-256");
        for (int i=0;i<4;i++) {
            digest.update(str(c,i).getBytes(StandardCharsets.UTF_8)); digest.update((byte)0);
        }
        StringBuilder out=new StringBuilder();
        for(byte b:digest.digest()) out.append(String.format(Locale.US,"%02x",b&255));
        // ID is needed for exact provider scoping; account identity is hashed.
        return str(c,0)+":"+out;
    }
    private static boolean writable(Cursor c) {
        return GOOGLE.equals(str(c,2)) && c.getInt(5)>=Calendars.CAL_ACCESS_CONTRIBUTOR && c.getInt(6)==1;
    }
    private List<Map<String,Object>> calendars() throws Exception {
        List<Map<String,Object>> list=new ArrayList<>();
        try(Cursor c=activity.getContentResolver().query(Calendars.CONTENT_URI,CAL,
            Calendars.ACCOUNT_TYPE+"=?",new String[]{GOOGLE},Calendars.CALENDAR_DISPLAY_NAME)){
            if(c==null)throw new IllegalStateException();
            while(c.moveToNext() && list.size()<100) if(writable(c))
                list.add(map("key",key(c),"label",str(c,4)+" · "+str(c,1)));
        }
        return list;
    }
    private long checkedCalendar(String key) throws Exception{
        if(key==null||!key.matches("[0-9]+:[a-f0-9]{64}"))throw new IllegalArgumentException();
        long id=Long.parseLong(key.substring(0,key.indexOf(':')));
        try(Cursor c=activity.getContentResolver().query(Calendars.CONTENT_URI,CAL,
            Calendars._ID+"=?",new String[]{Long.toString(id)},null)){
            if(c==null||!c.moveToFirst()||!writable(c)||!key.equals(key(c)))throw new IllegalStateException();
        }
        return id;
    }
    private static Map<String,Object> event(Cursor c) {
        if(c.getInt(10)!=0 || c.getInt(13)==Events.STATUS_CANCELED) return map("status","missing");
        if(!str(c,8).isEmpty()||!str(c,9).isEmpty()||!c.isNull(11)||!str(c,12).isEmpty()||
            c.isNull(3)||c.isNull(4))return map("status","unsupported");
        long start=c.getLong(3),end=c.getLong(4);
        boolean allDay=c.getInt(6)!=0;
        if(end<=start || end-start>86400000L || (end-start)%60000L!=0 || start%60000L!=0 ||
            (allDay&&(end-start!=86400000L||Math.floorMod(start,86400000L)!=0)))
            return map("status","unsupported");
        String zone=allDay?"UTC":str(c,5);
        if(!Arrays.asList(TimeZone.getAvailableIDs()).contains(zone)&&!zone.matches("GMT[+-][0-9]{2}:[0-9]{2}"))
            return map("status","unsupported");
        if(str(c,2).trim().isEmpty()||str(c,2).length()>120||str(c,7).length()>200)
            return map("status","unsupported");
        Calendar time=new GregorianCalendar(TimeZone.getTimeZone(zone),Locale.US);time.setTimeInMillis(start);
        String day=String.format(Locale.US,"%04d-%02d-%02d",time.get(Calendar.YEAR),time.get(Calendar.MONTH)+1,time.get(Calendar.DAY_OF_MONTH));
        return map("status","ok","id",c.getLong(0),"title",str(c,2),"day",day,"minute",time.get(Calendar.HOUR_OF_DAY)*60+time.get(Calendar.MINUTE),
            "start",start,"end",end,"zone",zone,"allDay",allDay,"place",str(c,7));
    }
    private Map<String,Object> read(long cal,long id) {
        try(Cursor c=activity.getContentResolver().query(Events.CONTENT_URI,EVENT,
            Events._ID+"=? AND "+Events.CALENDAR_ID+"=?",new String[]{Long.toString(id),Long.toString(cal)},null)){
            if(c==null)throw new IllegalStateException();
            return c.moveToFirst()?event(c):map("status","missing");
        }
    }
    private List<Map<String,Object>> events(long cal,long from,long to) {
        if(to<=from||to-from>367L*86400000L)throw new IllegalArgumentException();
        List<Map<String,Object>> list=new ArrayList<>();
        try(Cursor c=activity.getContentResolver().query(Events.CONTENT_URI,EVENT,
            Events.CALENDAR_ID+"=? AND "+Events.DTSTART+">=? AND "+Events.DTSTART+"<? AND "+Events.DELETED+"=0",
            new String[]{Long.toString(cal),Long.toString(from),Long.toString(to)},Events.DTSTART)){
            if(c==null)throw new IllegalStateException();
            int examined=0;
            while(c.moveToNext()&&list.size()<100&&examined++<500){
                Map<String,Object> item=event(c);
                if("ok".equals(item.get("status")))list.add(item);
            }
        }
        return list;
    }
    // Separate read-only projection: multi-day events must not enter the
    // existing one-day activity synchronization contract.
    private List<Map<String,Object>> tripEvents(long cal,long from,long to) {
        if(to<=from||to-from>367L*86400000L)throw new IllegalArgumentException();
        List<Map<String,Object>> list=new ArrayList<>();
        try(Cursor c=activity.getContentResolver().query(Events.CONTENT_URI,EVENT,
            Events.CALENDAR_ID+"=? AND "+Events.DTSTART+">=? AND "+Events.DTSTART+"<? AND "+Events.DELETED+"=0",
            new String[]{Long.toString(cal),Long.toString(from),Long.toString(to)},Events.DTSTART)){
            if(c==null)throw new IllegalStateException();
            int examined=0;
            while(c.moveToNext()&&list.size()<100&&examined++<500){
                if(c.getInt(10)!=0||c.getInt(13)==Events.STATUS_CANCELED||
                    !str(c,8).isEmpty()||!str(c,9).isEmpty()||!c.isNull(11)||
                    !str(c,12).isEmpty()||c.isNull(3)||c.isNull(4))continue;
                long start=c.getLong(3),end=c.getLong(4);
                if(end<=start||end-start>366L*86400000L)continue;
                String title=str(c,2).trim(),place=str(c,7).trim();
                if(title.isEmpty()||title.length()>120||place.length()>200)continue;
                String zone=c.getInt(6)!=0?"UTC":str(c,5);
                if(!Arrays.asList(TimeZone.getAvailableIDs()).contains(zone)&&!zone.matches("GMT[+-][0-9]{2}:[0-9]{2}"))continue;
                Calendar time=new GregorianCalendar(TimeZone.getTimeZone(zone),Locale.US);
                time.setTimeInMillis(start);
                String day=civil(time);
                time.setTimeInMillis(end-1);
                list.add(map("title",title,"place",place,"start",day,"end",civil(time)));
            }
        }
        return list;
    }
    private static String civil(Calendar time){
        return String.format(Locale.US,"%04d-%02d-%02d",time.get(Calendar.YEAR),
            time.get(Calendar.MONTH)+1,time.get(Calendar.DAY_OF_MONTH));
    }
    private static ContentValues values(long cal,Map<String,Object> data) {
        String title=(String)data.get("title"),place=(String)data.get("place"),zone=(String)data.get("zone");
        long start=number(data.get("start")),end=number(data.get("end"));
        boolean all=Boolean.TRUE.equals(data.get("allDay"));
        if(title==null||title.trim().isEmpty()||title.length()>120||place==null||place.length()>200||
            zone==null||zone.length()>80||end<=start||end-start>86400000L||
            (all&&(!"UTC".equals(zone)||end-start!=86400000L||Math.floorMod(start,86400000L)!=0))||
            (!Arrays.asList(TimeZone.getAvailableIDs()).contains(zone)&&!zone.matches("GMT[+-][0-9]{2}:[0-9]{2}")))
            throw new IllegalArgumentException();
        ContentValues v=new ContentValues();
        v.put(Events.CALENDAR_ID,cal);v.put(Events.TITLE,title);v.put(Events.EVENT_LOCATION,place);
        v.put(Events.DTSTART,start);v.put(Events.DTEND,end);v.put(Events.EVENT_TIMEZONE,zone);
        v.put(Events.ALL_DAY,all?1:0);
        return v;
    }
    private Map<String,Object> create(long cal,Map<String,Object> data) {
        Uri uri=activity.getContentResolver().insert(Events.CONTENT_URI,values(cal,data));
        if(uri==null)throw new IllegalStateException();
        return read(cal,ContentUris.parseId(uri));
    }
    private Map<String,Object> update(long cal,long id,Map<String,Object> expected,Map<String,Object> data) {
        // Compare all remotely representable fields in the actual update selection;
        // changes to notes/reminders (not synchronized) are left untouched.
        Map<String,Object> present=read(cal,id);
        if(!"ok".equals(present.get("status")))return present;
        for(String k:new String[]{"title","start","end","zone","allDay","place"})
            if(!String.valueOf(expected.get(k)).equals(String.valueOf(present.get(k))))return map("status","conflict");
        ContentValues values=values(cal,data);values.remove(Events.CALENDAR_ID);
        int changed=activity.getContentResolver().update(Events.CONTENT_URI,values,
            Events._ID+"=? AND "+Events.CALENDAR_ID+"=? AND "+Events.DELETED+"=0 AND "+
            Events.DTSTART+"=? AND "+Events.DTEND+"=? AND "+Events.ALL_DAY+"=? AND "+
            "COALESCE("+Events.TITLE+",'')=? AND COALESCE("+Events.EVENT_LOCATION+",'')=? AND "+
            "("+Events.ALL_DAY+"=1 OR "+Events.EVENT_TIMEZONE+"=?) AND "+
            "COALESCE("+Events.RRULE+",'')='' AND COALESCE("+Events.RDATE+",'')='' AND "+
            Events.ORIGINAL_ID+" IS NULL AND COALESCE("+Events.ORIGINAL_SYNC_ID+",'')='' AND "+
            "COALESCE("+Events.STATUS+",0)<>"+Events.STATUS_CANCELED,
            new String[]{""+id,""+cal,""+expected.get("start"),""+expected.get("end"),
                Boolean.TRUE.equals(expected.get("allDay"))?"1":"0",""+expected.get("title"),
                ""+expected.get("place"),""+expected.get("zone")});
        return changed==1?read(cal,id):map("status","conflict");
    }
}
