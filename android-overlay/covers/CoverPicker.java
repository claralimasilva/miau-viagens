package br.com.miau.viagens;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Matrix;
import androidx.exifinterface.media.ExifInterface;
import java.io.ByteArrayInputStream;
import android.net.Uri;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;

/** Explicit Android document picker, no broad storage permission or URI persistence. */
public final class CoverPicker {
    private static final int REQUEST = 7319;
    private static final int INPUT_LIMIT = 12 * 1024 * 1024;
    private static final int OUTPUT_LIMIT = 1024 * 1024;
    private final Activity activity;
    private MethodChannel.Result pending;

    public CoverPicker(Activity activity, BinaryMessenger messenger) {
        this.activity = activity;
        new MethodChannel(messenger, "br.com.miau.viagens/covers")
            .setMethodCallHandler((call, result) -> {
                if (!"pickCover".equals(call.method)) {
                    result.notImplemented();
                    return;
                }
                if (pending != null) {
                    result.error("busy", "Escolha já aberta", null);
                    return;
                }
                pending = result;
                try {
                    Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT);
                    intent.addCategory(Intent.CATEGORY_OPENABLE);
                    intent.setType("image/*");
                    intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
                    activity.startActivityForResult(intent, REQUEST);
                } catch (Exception e) {
                    pending = null;
                    result.error("picker", "Seletor indisponível", null);
                }
            });
    }

    public boolean onActivityResult(int request, int resultCode, Intent data) {
        if (request != REQUEST) return false;
        final MethodChannel.Result result = pending;
        if (result == null) return true;
        if (resultCode != Activity.RESULT_OK || data == null || data.getData() == null) {
            pending = null;
            result.success(null);
            return true;
        }
        final Uri uri = data.getData();
        new Thread(() -> {
            byte[] output = null;
            try {
                output = readCover(uri);
            } catch (Exception | OutOfMemoryError ignored) {
                // Never return original bytes or provider paths on failure.
            }
            final byte[] bytes = output;
            activity.runOnUiThread(() -> {
                pending = null;
                if (bytes == null) {
                    result.error("invalid_image", "Imagem inválida ou grande demais", null);
                } else {
                    result.success(bytes);
                }
            });
        }, "miau-cover-import").start();
        return true;
    }

    private byte[] readCover(Uri uri) throws Exception {
        if (!"content".equals(uri.getScheme())) throw new IllegalArgumentException();
        byte[] raw;
        try (InputStream input = activity.getContentResolver().openInputStream(uri);
             ByteArrayOutputStream buffer = new ByteArrayOutputStream()) {
            if (input == null) throw new IllegalArgumentException();
            byte[] chunk = new byte[8192];
            int n;
            while ((n = input.read(chunk)) != -1) {
                if (buffer.size() + n > INPUT_LIMIT) throw new IllegalArgumentException();
                buffer.write(chunk, 0, n);
            }
            raw = buffer.toByteArray();
        }
        BitmapFactory.Options bounds = new BitmapFactory.Options();
        bounds.inJustDecodeBounds = true;
        BitmapFactory.decodeByteArray(raw, 0, raw.length, bounds);
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0 ||
            !("image/jpeg".equals(bounds.outMimeType) ||
              "image/png".equals(bounds.outMimeType) ||
              "image/webp".equals(bounds.outMimeType))) throw new IllegalArgumentException();
        BitmapFactory.Options options = new BitmapFactory.Options();
        options.inSampleSize = 1;
        while (Math.max(bounds.outWidth, bounds.outHeight) / options.inSampleSize > 1024) {
            options.inSampleSize *= 2;
        }
        Bitmap bitmap = BitmapFactory.decodeByteArray(raw, 0, raw.length, options);
        if (bitmap == null) throw new IllegalArgumentException();
        Bitmap oriented = bitmap;
        try (ByteArrayOutputStream compressed = new ByteArrayOutputStream()) {
            ExifInterface exif = new ExifInterface(new ByteArrayInputStream(raw));
            Matrix matrix = new Matrix();
            if (exif.isFlipped()) matrix.postScale(-1f, 1f);
            if (exif.getRotationDegrees() != 0) matrix.postRotate(exif.getRotationDegrees());
            if (!matrix.isIdentity()) oriented = Bitmap.createBitmap(bitmap,0,0,bitmap.getWidth(),bitmap.getHeight(),matrix,true);
            // Re-encode orientation into pixels without retaining location or original metadata.
            if (!oriented.compress(Bitmap.CompressFormat.JPEG, 82, compressed) ||
                compressed.size() == 0 || compressed.size() > OUTPUT_LIMIT) {
                throw new IllegalArgumentException();
            }
            return compressed.toByteArray();
        } finally {
            if (oriented != bitmap) oriented.recycle();
            bitmap.recycle();
        }
    }
}
