package br.com.miau.viagens;

import android.app.Activity;
import android.content.Intent;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;

public final class PassportWidgetBridge {
    private final MethodChannel channel;
    private boolean tap;
    public PassportWidgetBridge(Activity activity,BinaryMessenger messenger){
        channel=new MethodChannel(messenger,"br.com.miau.viagens/passport-widget");
        capture(activity.getIntent());
        channel.setMethodCallHandler((call,result)->{
            try{
                switch(call.method){
                    case "enabled":result.success(PassportWidget.enabled(activity));break;
                    case "publish":
                        PassportWidget.publish(activity,((Number)call.arguments).intValue());
                        result.success(null);break;
                    case "configure":
                        Boolean enabled=call.argument("enabled");Number count=call.argument("count");
                        if(enabled==null||count==null||count.intValue()<0)throw new IllegalArgumentException();
                        PassportWidget.configure(activity,enabled,count.intValue());result.success(null);break;
                    case "tap":boolean value=tap;tap=false;result.success(value);break;
                    default:result.notImplemented();
                }
            }catch(Exception e){result.error("widget","Widget indisponível",null);}
        });
    }
    public void capture(Intent intent){
        if(intent==null||!PassportWidget.OPEN.equals(intent.getAction()))return;
        tap=true;intent.setAction(null);channel.invokeMethod("tapReady",null);
    }
}
