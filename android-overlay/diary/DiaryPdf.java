package br.com.miau.viagens;

import android.app.Activity;
import android.content.ClipData;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.RectF;
import android.graphics.pdf.PdfDocument;
import android.net.Uri;
import android.text.Layout;
import android.text.StaticLayout;
import android.text.TextPaint;
import androidx.core.content.FileProvider;
import java.io.File;
import java.io.FileOutputStream;
import java.io.FileInputStream;
import android.provider.DocumentsContract;
import java.io.FilterOutputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.util.UUID;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/** A local, explicit export. Each call runs off the Android UI thread. */
public final class DiaryPdf {
    private static final int W=595,H=842,MARGIN=42,TOP=52,BOTTOM=788;
    private static final int SAVE_REQUEST=7343;
    private static final int MAX_PHOTOS=6000,MAX_ENTRIES=500,MAX_PAGES=10000;
    private static final int MAX_IMAGE_BYTES=6*1024*1024;
    private static final long MAX_PDF_BYTES=192L*1024*1024;
    private static final long TTL=24L*60*60*1000;
    private final Activity activity;
    private final File directory;
    private final ExecutorService worker=Executors.newSingleThreadExecutor();
    private final MethodChannel channel;
    private volatile boolean destroyed;
    // All document and session state belongs to the worker.
    private PdfDocument document;
    private String id,title;
    private int expectedEntries,expectedPhotos,entries,photos,remaining,entryPhotos,pages;
    private long receivedBytes;
    private File pending;
    // SAF result ownership lives on the activity thread.
    private File saveFile;
    private MethodChannel.Result saveResult;

    public DiaryPdf(Activity activity,BinaryMessenger messenger) {
        this.activity=activity;
        directory=new File(activity.getCacheDir(),"diary-share");
        channel=new MethodChannel(messenger,"br.com.miau.viagens/diary-pdf");
        channel.setMethodCallHandler((call,result)->{
            if(destroyed){result.error("pdf","Exportação indisponível.",null);return;}
            try { worker.execute(()->handle(call,result)); }
            catch(RuntimeException ex){result.error("pdf","Exportação indisponível.",null);}
        });
        worker.execute(this::clean);
    }

    private void handle(MethodCall call,MethodChannel.Result result){
        String token=null;
        try {
            token=call.argument("id");
            if(destroyed||token==null||!token.matches("[a-f0-9]{32}"))throw new IOException();
            switch(call.method){
                case "begin":
                    if(document!=null)throw new IOException();
                    expectedEntries=integer(call,"entries",MAX_ENTRIES);
                    expectedPhotos=integer(call,"photos",MAX_PHOTOS);
                    if(expectedPhotos>expectedEntries*12)throw new IOException();
                    String introduction=string(call,"introduction",2000);
                    id=token;
                    document=new PdfDocument();
                    entries=photos=remaining=entryPhotos=pages=0;
                    receivedBytes=0;
                    textPages("Retrospectiva da viagem",introduction);
                    break;
                case "entry":
                    require(token);
                    if(remaining!=0||entries>=expectedEntries)throw new IOException();
                    title=string(call,"title",120);
                    entryPhotos=remaining=integer(call,"photos",12);
                    if(remaining>expectedPhotos-photos)throw new IOException();
                    textPages(title,string(call,"text",9000));
                    entries++;
                    break;
                case "photo":
                    require(token);
                    if(remaining<=0||photos>=expectedPhotos)throw new IOException();
                    byte[] image=call.argument("bytes");
                    try {
                        if(image==null||image.length<4||image.length>MAX_IMAGE_BYTES||
                           (image[0]&255)!=255||(image[1]&255)!=216||
                           (image[image.length-2]&255)!=255||(image[image.length-1]&255)!=217||
                           receivedBytes+image.length>96L*1024*1024)throw new IOException();
                        photoPage(image);
                        receivedBytes+=image.length;
                    }finally{if(image!=null)java.util.Arrays.fill(image,(byte)0);}
                    remaining--;photos++;
                    break;
                case "finish":
                    require(token);
                    if(entries!=expectedEntries||photos!=expectedPhotos||remaining!=0)throw new IOException();
                    finish(Boolean.TRUE.equals(call.argument("saveLocal")),result);
                    return;
                case "cancel":
                    if(token.equals(id))clear();
                    break;
                default:
                    activity.runOnUiThread(result::notImplemented);
                    return;
            }
            activity.runOnUiThread(()->result.success(null));
        }catch(Exception|OutOfMemoryError ex){
            if(token!=null&&token.equals(id))clear();
            activity.runOnUiThread(()->result.error("pdf","Não foi possível criar o álbum completo.",null));
        }
    }

    private void require(String token)throws IOException{
        if(document==null||!token.equals(id))throw new IOException();
    }
    private static int integer(MethodCall call,String name,int max)throws IOException{
        Integer value=call.argument(name);
        if(value==null||value<0||value>max)throw new IOException();
        return value;
    }
    private static String string(MethodCall call,String name,int max)throws IOException{
        String value=call.argument(name);
        if(value==null||value.length()>max)throw new IOException();
        return value;
    }
    private PdfDocument.Page page()throws IOException{
        if(++pages>MAX_PAGES||destroyed)throw new IOException();
        PdfDocument.Page page=document.startPage(new PdfDocument.PageInfo.Builder(W,H,pages).create());
        Canvas c=page.getCanvas();
        c.drawColor(Color.WHITE);
        Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);
        paint.setColor(Color.rgb(105,70,111));
        paint.setTextSize(12);
        c.drawText("Miau Viagens",MARGIN,30,paint);
        paint.setColor(Color.DKGRAY);
        paint.setTextSize(10);
        c.drawText("Página "+pages,MARGIN,H-20,paint);
        return page;
    }
    private static StaticLayout layout(String text,float size){
        TextPaint paint=new TextPaint(Paint.ANTI_ALIAS_FLAG);
        paint.setColor(Color.rgb(38,29,39));
        paint.setTextSize(size);
        return StaticLayout.Builder.obtain(text,0,text.length(),paint,W-2*MARGIN)
            .setAlignment(Layout.Alignment.ALIGN_NORMAL)
            .setLineSpacing(3,1)
            .setIncludePad(true)
            .setBreakStrategy(Layout.BREAK_STRATEGY_HIGH_QUALITY)
            .build();
    }
    private static void draw(Canvas canvas,StaticLayout layout,int from,int to,int y){
        int offset=layout.getLineTop(from),height=layout.getLineBottom(to-1)-offset;
        canvas.save();
        canvas.clipRect(MARGIN,y,W-MARGIN,y+height);
        canvas.translate(MARGIN,y-offset);
        layout.draw(canvas);
        canvas.restore();
    }
    private void textPages(String heading,String text)throws IOException{
        StaticLayout content=layout(heading+"\n\n"+text,15);
        int line=0;
        while(line<content.getLineCount()){
            int end=line+1;
            while(end<content.getLineCount()&&
                  content.getLineBottom(end)-content.getLineTop(line)<=BOTTOM-TOP)end++;
            PdfDocument.Page page=page();
            try{draw(page.getCanvas(),content,line,end,TOP);}
            finally{document.finishPage(page);}
            line=end;
        }
    }
    private void photoPage(byte[] data)throws IOException{
        BitmapFactory.Options bounds=new BitmapFactory.Options();bounds.inJustDecodeBounds=true;
        BitmapFactory.decodeByteArray(data,0,data.length,bounds);
        if(bounds.outWidth<=0||bounds.outHeight<=0||bounds.outWidth>3000||
                bounds.outHeight>3000||!"image/jpeg".equals(bounds.outMimeType))throw new IOException();
        BitmapFactory.Options options=new BitmapFactory.Options();
        options.inSampleSize=Math.max(bounds.outWidth,bounds.outHeight)>1800?2:1;
        Bitmap image=BitmapFactory.decodeByteArray(data,0,data.length,options);
        if(image==null)throw new IOException();
        try {
            StaticLayout heading=layout(title+" — Foto "+(entryPhotos-remaining+1)+" de "+entryPhotos,15);
            PdfDocument.Page page=page();
            try {
                Canvas canvas=page.getCanvas();
                draw(canvas,heading,0,heading.getLineCount(),TOP);
                int y=TOP+heading.getHeight()+16;
                float scale=Math.min((W-2f*MARGIN)/image.getWidth(),(BOTTOM-y)/(float)image.getHeight());
                if(scale<=0)throw new IOException();
                float w=image.getWidth()*scale,h=image.getHeight()*scale;
                canvas.drawBitmap(image,null,new RectF((W-w)/2,y,(W+w)/2,y+h),
                    new Paint(Paint.ANTI_ALIAS_FLAG|Paint.FILTER_BITMAP_FLAG));
            }finally{document.finishPage(page);}
        }finally{image.recycle();}
    }

    private void finish(boolean saveLocal,MethodChannel.Result result)throws IOException{
        clean();
        if(!directory.isDirectory()&&!directory.mkdirs())throw new IOException();
        File[] existing=directory.listFiles();
        if(existing==null||existing.length>=12)throw new IOException();
        pending=new File(directory,UUID.randomUUID()+".pdf");
        try(OutputStream out=new LimitedOutput(new FileOutputStream(pending))){
            document.writeTo(out);
        }
        document.close();document=null;id=null;
        File ready=pending;pending=null;
        activity.runOnUiThread(()->{
            try {
                if(destroyed||activity.isFinishing()||activity.isDestroyed()||!activity.hasWindowFocus())throw new IOException();
                if(saveLocal){
                    if(saveResult!=null)throw new IOException();
                    saveFile=ready;saveResult=result;
                    Intent create=new Intent(Intent.ACTION_CREATE_DOCUMENT)
                        .setType("application/pdf").addCategory(Intent.CATEGORY_OPENABLE)
                        .putExtra(Intent.EXTRA_TITLE,"Miau-Viagens-album.pdf")
                        .addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION);
                    activity.startActivityForResult(create,SAVE_REQUEST);
                }else{
                    Uri uri=FileProvider.getUriForFile(activity,activity.getPackageName()+".updates",ready);
                    Intent send=new Intent(Intent.ACTION_SEND).setType("application/pdf")
                        .putExtra(Intent.EXTRA_STREAM,uri)
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
                    send.setClipData(ClipData.newRawUri("Álbum de viagem",uri));
                    activity.startActivity(Intent.createChooser(send,"Compartilhar álbum PDF"));
                    result.success(null);
                }
            }catch(Exception ex){
                if(saveFile==ready){saveFile=null;saveResult=null;}
                ready.delete();result.error("pdf","Não foi possível abrir a exportação.",null);
            }
        });
    }

    public boolean onActivityResult(int request,int code,Intent data){
        if(request!=SAVE_REQUEST)return false;
        final File file=saveFile;
        final MethodChannel.Result result=saveResult;
        saveFile=null;saveResult=null;
        if(file==null||result==null)return true;
        final Uri target=data==null?null:data.getData();
        if(code!=Activity.RESULT_OK||target==null){
            file.delete();result.success(null);return true;
        }
        try{
            worker.execute(()->{
                boolean written=false;
                try{
                    if(!"content".equals(target.getScheme())||destroyed)throw new IOException();
                    try(FileInputStream in=new FileInputStream(file);
                        OutputStream out=activity.getContentResolver().openOutputStream(target,"wt")){
                        if(out==null)throw new IOException();
                        byte[] buffer=new byte[65536];int n;
                        while((n=in.read(buffer))!=-1){
                            if(destroyed)throw new IOException();
                            out.write(buffer,0,n);
                        }
                    }
                    written=true;
                }catch(Exception|OutOfMemoryError ignored){
                    // The destination was explicitly created by this export.
                    try{DocumentsContract.deleteDocument(activity.getContentResolver(),target);}
                    catch(Exception cannotRemove){/* provider may refuse; user gets a clear error */}
                }finally{file.delete();}
                final boolean ok=written;
                activity.runOnUiThread(()->{
                    if(ok)result.success(null);
                    else result.error("pdf-save","Não foi possível completar o arquivo; confira o destino escolhido.",null);
                });
            });
        }catch(RuntimeException ignored){file.delete();result.error("pdf-save","Exportação interrompida.",null);}
        return true;
    }

    private static final class LimitedOutput extends FilterOutputStream{
        private long count;
        LimitedOutput(OutputStream out){super(out);}
        @Override public void write(int b)throws IOException{
            if(count>=MAX_PDF_BYTES)throw new IOException();out.write(b);count++;
        }
        @Override public void write(byte[] b,int offset,int length)throws IOException{
            if(length<0||length>MAX_PDF_BYTES-count)throw new IOException();
            out.write(b,offset,length);count+=length;
        }
    }
    private void clean(){
        File[] files=directory.listFiles();
        if(files==null)return;
        long now=System.currentTimeMillis();
        for(File file:files)if(file.isFile()&&file.getName().endsWith(".pdf")&&
                now-file.lastModified()>TTL)file.delete();
    }
    private void clear(){
        if(document!=null){try{document.close();}catch(RuntimeException ignored){}}
        document=null;id=null;title=null;
        if(pending!=null)pending.delete();pending=null;
    }
    public void destroy(){
        destroyed=true;channel.setMethodCallHandler(null);
        if(saveFile!=null)saveFile.delete();
        if(saveResult!=null)saveResult.error("pdf-save","Exportação interrompida.",null);
        saveFile=null;saveResult=null;
        try{worker.execute(this::clear);}finally{worker.shutdown();}
    }
}
