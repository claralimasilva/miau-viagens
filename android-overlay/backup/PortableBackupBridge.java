package br.com.miau.viagens;

import android.app.Activity;
import android.content.Intent;
import android.net.Uri;
import android.provider.DocumentsContract;
import android.provider.CalendarContract;
import android.os.Handler;
import android.os.Looper;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.Arrays;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;

/** Explicit SAF import/export. Never logs data, passwords or URIs. */
final class PortableBackupBridge {
    private static final int EXPORT=7811,IMPORT=7812;
    private final Activity activity;
    private final ExecutorService worker=Executors.newSingleThreadExecutor();
    private final Handler main=new Handler(Looper.getMainLooper());
    private MethodChannel.Result pending;
    private byte[] encrypted;
    private boolean destroyed;
    PortableBackupBridge(Activity activity,BinaryMessenger messenger){
        this.activity=activity;
        new MethodChannel(messenger,"br.com.miau.viagens/portable-backup").setMethodCallHandler((call,result)->{
            if(destroyed||pending!=null){result.error("busy","Operação em andamento.",null);return;}
            try {
                switch(call.method){
                    case "encrypt":
                    case "decrypt":
                        byte[] data=call.argument("bytes");
                        String password=call.argument("password");
                        if(data==null||password==null||data.length>PortableBackupCipher.MAX)throw new IllegalArgumentException();
                        pending=result;
                        char[] secret=password.toCharArray();
                        boolean seal="encrypt".equals(call.method);
                        worker.execute(()->{
                            try { byte[] value=seal?PortableBackupCipher.encrypt(data,secret):PortableBackupCipher.decrypt(data,secret); done(value,null); }
                            catch(Exception e){done(null,"Senha incorreta, arquivo inválido ou operação indisponível.");}
                            finally{Arrays.fill(secret,'\0');Arrays.fill(data,(byte)0);}
                        });
                        break;
                    case "export":
                        encrypted=call.arguments();
                        if(encrypted==null||encrypted.length>PortableBackupCipher.MAX||encrypted.length<=48)throw new IllegalArgumentException();
                        pending=result;
                        activity.startActivityForResult(new Intent(Intent.ACTION_CREATE_DOCUMENT)
                            .addCategory(Intent.CATEGORY_OPENABLE).setType("application/octet-stream")
                            .putExtra(Intent.EXTRA_TITLE,"miau-viagens.mvb"),EXPORT);
                        break;
                    case "import":
                        pending=result;
                        activity.startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT)
                            .addCategory(Intent.CATEGORY_OPENABLE).setType("application/octet-stream"),IMPORT);
                        break;
                    case "calendar":
                        String title=call.argument("title");
                        Number start=call.argument("start"),end=call.argument("end");
                        Boolean allDay=call.argument("allDay");
                        if(title==null||title.trim().isEmpty()||title.length()>120||start==null||end==null||end.longValue()<=start.longValue())throw new IllegalArgumentException();
                        Intent intent=new Intent(Intent.ACTION_INSERT,CalendarContract.Events.CONTENT_URI)
                            .putExtra(CalendarContract.Events.TITLE,title)
                            .putExtra(CalendarContract.EXTRA_EVENT_BEGIN_TIME,start.longValue())
                            .putExtra(CalendarContract.EXTRA_EVENT_END_TIME,end.longValue())
                            .putExtra(CalendarContract.EXTRA_EVENT_ALL_DAY,Boolean.TRUE.equals(allDay));
                        activity.startActivity(intent);
                        result.success(true);
                        break;
                    default:result.notImplemented();
                }
            }catch(Exception e){
                if(pending==result){pending=null;encrypted=null;}
                result.error("unavailable","Não foi possível concluir a operação.",null);
            }
        });
    }
    private byte[] read(Uri uri)throws Exception{
        try(InputStream input=activity.getContentResolver().openInputStream(uri);ByteArrayOutputStream out=new ByteArrayOutputStream()){
            if(input==null)throw new IllegalStateException();
            byte[] buffer=new byte[32768];int n;
            while((n=input.read(buffer))!=-1){
                if(out.size()+n>PortableBackupCipher.MAX)throw new IllegalArgumentException("size");
                out.write(buffer,0,n);
            }
            return out.toByteArray();
        }
    }
    private void done(Object value,String error){
        main.post(()->{
            MethodChannel.Result result=pending;pending=null;encrypted=null;
            if(destroyed||result==null)return;
            if(error==null)result.success(value);else result.error("backup",error,null);
        });
    }
    boolean onActivityResult(int request,int code,Intent data){
        if(request!=EXPORT&&request!=IMPORT)return false;
        if(pending==null)return true;
        if(code!=Activity.RESULT_OK||data==null||data.getData()==null){done(null,null);return true;}
        Uri uri=data.getData();
        if(!"content".equals(uri.getScheme())){done(null,"Arquivo indisponível.");return true;}
        final byte[] archive=encrypted;
        worker.execute(()->{
            try{
                if(request==IMPORT){done(read(uri),null);return;}
                try(OutputStream out=activity.getContentResolver().openOutputStream(uri,"wt")){
                    if(out==null)throw new IllegalStateException();
                    out.write(archive);out.flush();
                }
                // Reopen and compare exact ciphertext; SAF providers cannot promise atomic rename.
                if(!Arrays.equals(archive,read(uri)))throw new IllegalStateException();
                done(true,null);
            }catch(Exception e){
                if(request==EXPORT){try{DocumentsContract.deleteDocument(activity.getContentResolver(),uri);}catch(Exception ignored){}}
                done(null,"Arquivo não confirmado. Verifique o destino; os dados locais continuam intactos.");
            }
        });
        return true;
    }
    void destroy(){
        destroyed=true;
        if(pending!=null){pending.error("closed","Operação encerrada.",null);pending=null;}
        encrypted=null;worker.shutdownNow();
    }
}
