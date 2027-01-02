package br.com.miau.viagens;

import android.app.Activity;
import android.content.ClipData;
import android.content.Intent;
import android.net.Uri;
import androidx.core.content.FileProvider;
import java.io.File;
import java.io.FileOutputStream;
import java.util.UUID;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;

/** User-initiated sharing of diary content only. Never accesses vault or originals. */
public final class DiaryShare {
    private final Activity activity;
    private final File directory;
    private static final long TTL=24L*60*60*1000;
    private static final int MAX_FILES=12;

    public DiaryShare(Activity activity,BinaryMessenger messenger){
        this.activity=activity;
        directory=new File(activity.getCacheDir(),"diary-share");
        clean();
        new MethodChannel(messenger,"br.com.miau.viagens/diary").setMethodCallHandler((call,result)->{
            if(!"share".equals(call.method)){result.notImplemented();return;}
            File file=null;
            try{
                String text=call.argument("text");
                byte[] photo=call.argument("photo");
                if(text==null||text.length()>10000)throw new IllegalArgumentException();
                Intent send=new Intent(Intent.ACTION_SEND).putExtra(Intent.EXTRA_TEXT,text);
                if(photo!=null){
                    if(photo.length<4||photo.length>6*1024*1024||
                        (photo[0]&255)!=255||(photo[1]&255)!=216||
                        (photo[photo.length-2]&255)!=255||(photo[photo.length-1]&255)!=217)throw new IllegalArgumentException();
                    clean();
                    if(!directory.isDirectory()&&!directory.mkdirs())throw new IllegalStateException();
                    File[] existing=directory.listFiles();
                    if(existing==null||existing.length>=MAX_FILES)throw new IllegalStateException();
                    file=new File(directory,UUID.randomUUID()+".jpg");
                    try(FileOutputStream out=new FileOutputStream(file)){out.write(photo);}
                    Uri uri=FileProvider.getUriForFile(activity,activity.getPackageName()+".updates",file);
                    send.setType("image/jpeg").putExtra(Intent.EXTRA_STREAM,uri);
                    send.setClipData(ClipData.newRawUri("Foto do diário",uri));
                    send.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
                }else send.setType("text/plain");
                activity.startActivity(Intent.createChooser(send,"Compartilhar memória"));
                result.success(null);
            }catch(Exception ignored){
                if(file!=null)file.delete();
                result.error("share","Não foi possível abrir o compartilhamento",null);
            }
        });
    }
    private void clean(){
        File[] files=directory.listFiles();
        if(files==null)return;
        long now=System.currentTimeMillis();
        for(File f:files){
            if(f.isFile()&&now-f.lastModified()>TTL)f.delete();
        }
    }
}
