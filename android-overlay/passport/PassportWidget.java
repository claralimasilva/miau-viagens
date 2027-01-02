package br.com.miau.viagens;

import android.app.PendingIntent;
import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProvider;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.widget.RemoteViews;

/** Publishes only an explicitly opted-in aggregate count, no trip identities. */
public final class PassportWidget extends AppWidgetProvider {
    static final String OPEN="br.com.miau.viagens.OPEN_PASSPORT";
    private static SharedPreferences prefs(Context c){
        return c.getSharedPreferences("passport_widget_v1",Context.MODE_PRIVATE);
    }
    static boolean enabled(Context c){return prefs(c).getBoolean("enabled",false);}
    static void configure(Context c,boolean enabled,int count){
        SharedPreferences.Editor edit=prefs(c).edit().putBoolean("enabled",enabled);
        if(enabled)edit.putInt("count",Math.max(0,count));else edit.remove("count");
        if(!edit.commit())throw new IllegalStateException("widget settings");
        refresh(c);
    }
    static void publish(Context c,int count){
        if(!enabled(c))return;
        if(!prefs(c).edit().putInt("count",Math.max(0,count)).commit())throw new IllegalStateException("widget count");
        refresh(c);
    }
    private static void refresh(Context c){
        AppWidgetManager manager=AppWidgetManager.getInstance(c);
        update(c,manager,manager.getAppWidgetIds(new ComponentName(c,PassportWidget.class)));
    }
    private static void update(Context c,AppWidgetManager manager,int[] ids){
        boolean show=enabled(c);
        for(int id:ids){
            RemoteViews view=new RemoteViews(c.getPackageName(),R.layout.passport_widget);
            view.setTextViewText(R.id.passport_value,show?String.valueOf(prefs(c).getInt("count",0)):"—");
            view.setTextViewText(R.id.passport_caption,show?"Carimbos confirmados":"Ative em Meu passaporte");
            Intent launch=new Intent(c,MainActivity.class).setAction(OPEN)
                .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP|Intent.FLAG_ACTIVITY_SINGLE_TOP);
            PendingIntent tap=PendingIntent.getActivity(c,0,launch,PendingIntent.FLAG_UPDATE_CURRENT|PendingIntent.FLAG_IMMUTABLE);
            view.setOnClickPendingIntent(R.id.passport_root,tap);
            manager.updateAppWidget(id,view);
        }
    }
    @Override public void onUpdate(Context c,AppWidgetManager manager,int[] ids){update(c,manager,ids);}
}
