package br.com.miau.viagens;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Matrix;
import android.graphics.Paint;
import android.graphics.RectF;
import android.net.Uri;
import androidx.exifinterface.media.ExifInterface;
import java.io.*;
import java.util.*;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;

/** Explicit SAF photo selection. No URI persistence, no sharing or original files. */
public final class DiaryPhotoPicker {
    private static final int REQUEST=7342;
    private final Activity activity;
    private MethodChannel.Result pending;
    private volatile boolean destroyed;
    public DiaryPhotoPicker(Activity activity,BinaryMessenger messenger){
        this.activity=activity;
        new MethodChannel(messenger,"br.com.miau.viagens/diary-photos")
            .setMethodCallHandler((call,result)->{
                if(!"pickPhoto".equals(call.method)){result.notImplemented();return;}
                if(pending!=null||destroyed){result.error("busy","Escolha já aberta",null);return;}
                pending=result;
                try{
                    Intent intent=new Intent(Intent.ACTION_OPEN_DOCUMENT);
                    intent.addCategory(Intent.CATEGORY_OPENABLE);
                    intent.setType("image/*");
                    intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
                    activity.startActivityForResult(intent,REQUEST);
                }catch(Exception ignored){
                    pending=null;
                    result.error("picker","Seletor indisponível",null);
                }
            });
    }
    public boolean onActivityResult(int request,int code,Intent data){
        if(request!=REQUEST)return false;
        final MethodChannel.Result result=pending;
        if(result==null||destroyed)return true;
        if(code!=Activity.RESULT_OK||data==null||data.getData()==null){
            pending=null;result.success(null);return true;
        }
        Uri uri=data.getData();
        new Thread(()->{
            Map<String,Object> output=null;
            try{if(!destroyed)output=readPhoto(uri);}
            catch(Exception|OutOfMemoryError ignored){/* No original bytes/path or EXIF metadata in errors. */}
            final Map<String,Object> value=output;
            activity.runOnUiThread(()->{
                if(destroyed||pending!=result){wipe(value);return;}
                pending=null;
                if(value==null)result.error("invalid_image","Foto inválida ou acima do limite de memória/tamanho",null);
                else result.success(value);
            });
        },"miau-diary-photo").start();
        return true;
    }
    public void destroy(){
        destroyed=true;
        if(pending!=null){pending.error("cancelled","Seleção encerrada",null);pending=null;}
    }
    private static void wipe(Map<String,Object> data){
        if(data!=null)for(Object value:data.values())if(value instanceof byte[])Arrays.fill((byte[])value,(byte)0);
    }
    private byte[] readBounded(Uri uri)throws Exception{
        if(!"content".equals(uri.getScheme()))throw new IllegalArgumentException();
        // Fixed-size chunks avoid capacity doubling for large sources.
        List<byte[]> parts=new ArrayList<>();
        int total=0;
        try(InputStream input=activity.getContentResolver().openInputStream(uri)){
            if(input==null)throw new IllegalArgumentException();
            while(total<=DiaryPhotoPolicy.INPUT_LIMIT&&!destroyed){
                byte[] part=new byte[Math.min(65536,DiaryPhotoPolicy.INPUT_LIMIT-total+1)];
                int used=0,n;
                while(used<part.length&&(n=input.read(part,used,part.length-used))!=-1){
                    if(n==0)throw new IOException();
                    used+=n;
                }
                if(total+used>DiaryPhotoPolicy.INPUT_LIMIT)throw new IOException("Limite");
                if(used>0)parts.add(used==part.length?part:Arrays.copyOf(part,used));
                total+=used;
                if(used<part.length)break;
            }
            if(destroyed||total<1)throw new IOException();
            byte[] raw=new byte[total];int offset=0;
            for(byte[] part:parts){System.arraycopy(part,0,raw,offset,part.length);offset+=part.length;}
            return raw;
        }finally{for(byte[] part:parts)Arrays.fill(part,(byte)0);}
    }
    private Map<String,Object> readPhoto(Uri uri)throws Exception{
        byte[] raw=readBounded(uri);
        Bitmap decoded=null,photo=null,thumb=null;
        byte[] jpeg=null,png=null;
        boolean delivered=false;
        try{
            BitmapFactory.Options bounds=new BitmapFactory.Options();
            bounds.inJustDecodeBounds=true;
            BitmapFactory.decodeByteArray(raw,0,raw.length,bounds);
            if(!("image/jpeg".equals(bounds.outMimeType)||"image/png".equals(bounds.outMimeType)||"image/webp".equals(bounds.outMimeType)))
                throw new IllegalArgumentException();
            BitmapFactory.Options options=new BitmapFactory.Options();
            options.inPreferredConfig=Bitmap.Config.ARGB_8888;
            options.inScaled=false;
            options.inSampleSize=DiaryPhotoPolicy.sample(bounds.outWidth,bounds.outHeight);
            // AndroidX normalizes all eight orientation states; EXIF/GPS is never retained.
            ExifInterface exif=new ExifInterface(new ByteArrayInputStream(raw));
            boolean flipped=exif.isFlipped();int rotation=exif.getRotationDegrees();
            decoded=BitmapFactory.decodeByteArray(raw,0,raw.length,options);
            Arrays.fill(raw,(byte)0);
            raw=null;
            if(decoded==null||!DiaryPhotoPolicy.validDecoded(decoded.getWidth(),decoded.getHeight())||destroyed)
                throw new IllegalArgumentException();
            photo=transform(decoded,flipped,rotation,DiaryPhotoPolicy.MAX_EDGE);
            if(photo!=decoded){decoded.recycle();decoded=null;}
            for(int edge=DiaryPhotoPolicy.MAX_EDGE;jpeg==null;edge=(int)(edge*0.8)){
                if(destroyed||edge<768)throw new IOException();
                if(Math.max(photo.getWidth(),photo.getHeight())>edge){
                    Bitmap resized=transform(photo,false,0,edge);
                    if(resized!=photo){
                        if(photo==decoded)decoded=null;
                        photo.recycle();photo=resized;
                    }
                }
                for(int quality:new int[]{94,90,85,75}){
                    jpeg=encode(photo,Bitmap.CompressFormat.JPEG,quality,DiaryPhotoPolicy.OUTPUT_LIMIT);
                    if(jpeg!=null)break;
                }
            }
            thumb=transform(photo,false,0,DiaryPhotoPolicy.THUMB_EDGE);
            png=encode(thumb,Bitmap.CompressFormat.PNG,100,DiaryPhotoPolicy.THUMB_LIMIT);
            if(png==null){
                if(thumb!=photo)thumb.recycle();
                thumb=transform(photo,false,0,192);
                png=encode(thumb,Bitmap.CompressFormat.PNG,100,DiaryPhotoPolicy.THUMB_LIMIT);
            }
            if(png==null||destroyed)throw new IOException();
            Map<String,Object> result=new HashMap<>();
            result.put("photo",jpeg);result.put("thumbnail",png);
            delivered=true;
            return result;
        }finally{
            if(raw!=null)Arrays.fill(raw,(byte)0);
            if(thumb!=null&&thumb!=photo&&thumb!=decoded)thumb.recycle();
            if(photo!=null&&photo!=decoded)photo.recycle();
            if(decoded!=null)decoded.recycle();
            if(!delivered){if(jpeg!=null)Arrays.fill(jpeg,(byte)0);if(png!=null)Arrays.fill(png,(byte)0);}
        }
    }
    /** Apply EXIF then a no-upscale fit in a single bounded output allocation. */
    private static Bitmap transform(Bitmap src,boolean flipped,int rotation,int edge){
        float scale=(float)DiaryPhotoPolicy.fitScale(src.getWidth(),src.getHeight(),edge);
        if(!flipped&&rotation==0&&scale==1f&&!src.hasAlpha())return src;
        Matrix matrix=new Matrix();
        if(flipped)matrix.postScale(-1f,1f);
        if(rotation!=0)matrix.postRotate(rotation);
        if(scale!=1f)matrix.postScale(scale,scale);
        RectF rect=new RectF(0,0,src.getWidth(),src.getHeight());
        matrix.mapRect(rect);matrix.postTranslate(-rect.left,-rect.top);
        int width=Math.max(1,Math.min(edge,Math.round(rect.width())));
        int height=Math.max(1,Math.min(edge,Math.round(rect.height())));
        Bitmap bitmap=Bitmap.createBitmap(width,height,Bitmap.Config.ARGB_8888);
        try{
            bitmap.eraseColor(Color.WHITE);
            Canvas canvas=new Canvas(bitmap);
            canvas.drawBitmap(src,matrix,new Paint(Paint.ANTI_ALIAS_FLAG|Paint.FILTER_BITMAP_FLAG));
            bitmap.setHasAlpha(false);
            return bitmap;
        }catch(RuntimeException|Error failure){bitmap.recycle();throw failure;}
    }
    /** Strict bounded encoded output; retries lower quality or resolution. */
    private static byte[] encode(Bitmap bitmap,Bitmap.CompressFormat type,int quality,int limit){
        class Bounded extends OutputStream{
            final ByteArrayOutputStream bytes=new ByteArrayOutputStream();
            @Override public void write(int b)throws IOException{
                if(bytes.size()>=limit)throw new IOException();bytes.write(b);
            }
            @Override public void write(byte[] b,int offset,int length)throws IOException{
                if(length>limit-bytes.size())throw new IOException();bytes.write(b,offset,length);
            }
        }
        Bounded out=new Bounded();
        try{
            if(!bitmap.compress(type,quality,out)||out.bytes.size()==0)return null;
            return out.bytes.toByteArray();
        }catch(Exception ignored){return null;}
    }
}
