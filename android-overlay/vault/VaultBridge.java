package br.com.miau.viagens;

import android.app.Activity;
import android.app.KeyguardManager;
import android.content.Context;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Color;
import android.graphics.Matrix;
import android.graphics.pdf.PdfRenderer;
import android.graphics.pdf.LoadParams;
import android.hardware.biometrics.BiometricPrompt;
import android.net.Uri;
import android.os.Build;
import android.os.CancellationSignal;
import android.os.ParcelFileDescriptor;
import android.os.SystemClock;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.system.Os;
import android.system.OsConstants;
import android.view.WindowManager;

import java.io.ByteArrayOutputStream;
import java.io.ByteArrayInputStream;
import androidx.exifinterface.media.ExifInterface;
import java.io.File;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;

/** Encrypted envelopes are the only vault contents stored in SQLite. */
public final class VaultBridge {
    private static final String ALIAS = "miau_viagens_vault_aes_gcm_v1";
    private static final int AUTH = 7331;
    private static final int PICK = 7332;
    private static final int MAX = 8 * 1024 * 1024;
    private static final int OVERHEAD = 29;
    private static final long SESSION = 210_000L;
    private final Activity activity;
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private MethodChannel.Result authPending;
    private MethodChannel.Result pickPending;
    private MethodChannel.Result scanPending;
    private CancellationSignal cancellation;
    private volatile boolean secure = false;
    private volatile long deadline = 0;
    private volatile long generation = 0;

    public VaultBridge(Activity activity, BinaryMessenger messenger) {
        this.activity = activity;
        new MethodChannel(messenger, "br.com.miau.viagens/vault")
            .setMethodCallHandler((call, result) -> {
                try {
                    switch (call.method) {
                        case "secure":
                            if (Boolean.TRUE.equals(call.arguments)) {
                                secure = true;
                                activity.getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
                            } else {
                                lock();
                                secure = false;
                                activity.getWindow().clearFlags(WindowManager.LayoutParams.FLAG_SECURE);
                            }
                            result.success(null);
                            break;
                        case "unlock":
                            unlock(Boolean.TRUE.equals(call.arguments), result);
                            break;
                        case "lock":
                            lock();
                            result.success(null);
                            break;
                        case "pick":
                            pick(result);
                            break;
                        case "scanQr":
                            scanQr(result);
                            break;
                        case "generateQr":
                        case "importUrl":
                            prepareAttachment(call.method, call.argument("text"), call.argument("maxBytes"), result);
                            break;
                        case "seal":
                        case "open":
                        case "preview":
                            if (!authorized()) {
                                result.error("locked", "Cofre bloqueado", null);
                                return;
                            }
                            final String scope = call.argument("scope");
                            final byte[] bytes = call.argument("bytes");
                            final Integer page = call.argument("page");
                            final String password = call.argument("password");
                            if (scope == null || !scope.matches("(reservation|attachment):[1-9][0-9]{0,18}:[a-f0-9]{32}(:[a-f0-9]{32})?") ||
                                bytes == null || bytes.length == 0 || bytes.length > MAX + OVERHEAD) {
                                result.error("invalid", "Conteúdo inválido", null);
                                return;
                            }
                            final long token = generation;
                            final String operation = call.method;
                            worker.execute(() -> {
                                Object output = null;
                                String errorCode = "vault";
                                try {
                                    if (authorized() && token == generation) {
                                        if ("seal".equals(operation)) {
                                            int limit = scope.startsWith("reservation:") ? 32768 : MAX;
                                            if (bytes.length > limit) throw new IllegalArgumentException();
                                            output = seal(scope, bytes);
                                        } else if ("open".equals(operation)) {
                                            if (!scope.startsWith("reservation:") || bytes.length > 32768 + OVERHEAD) {
                                                throw new IllegalArgumentException();
                                            }
                                            output = open(scope, bytes);
                                        } else {
                                            if (!scope.startsWith("attachment:") || page == null || page < 0) {
                                                throw new IllegalArgumentException();
                                            }
                                            byte[] plain = open(scope, bytes);
                                            try {
                                                output = render(plain, page, password);
                                            } finally {
                                                Arrays.fill(plain, (byte) 0);
                                            }
                                        }
                                    }
                                } catch (PdfPasswordException required) {
                                    errorCode = required.code;
                                } catch (Exception | OutOfMemoryError ignored) {
                                    // Never log decrypted content, ciphertext, paths or key details.
                                } finally {
                                    Arrays.fill(bytes, (byte) 0);
                                }
                                final Object value = output;
                                final String failure = errorCode;
                                activity.runOnUiThread(() -> {
                                    if (value == null || token != generation || !authorized()) {
                                        if (value instanceof byte[]) Arrays.fill((byte[]) value, (byte) 0);
                                        if (value instanceof Map) {
                                            Object image = ((Map<?, ?>) value).get("image");
                                            if (image instanceof byte[]) Arrays.fill((byte[]) image, (byte) 0);
                                        }
                                        result.error(token == generation && authorized() ? failure : "locked", "Não foi possível abrir o conteúdo protegido", null);
                                    } else {
                                        result.success(value);
                                    }
                                });
                            });
                            break;
                        default:
                            result.notImplemented();
                    }
                } catch (Exception ignored) {
                    result.error("vault", "Operação indisponível", null);
                }
            });
    }

    private boolean authorized() {
        return secure && SystemClock.elapsedRealtime() < deadline;
    }

    public void lock() {
        generation++;
        deadline = 0;
        if (cancellation != null) {
            cancellation.cancel();
            cancellation = null;
        }
    }

    public void onStop() {
        // Credential activity may cover this activity during authentication.
        // All other stops invalidate the native session.
        if (authPending == null) lock();
    }

    public void destroy() {
        lock();
        worker.shutdownNow();
    }

    private SecretKey key(boolean create) throws Exception {
        KeyStore store = KeyStore.getInstance("AndroidKeyStore");
        store.load(null);
        if (!store.containsAlias(ALIAS)) {
            if (!create) throw new IllegalStateException("Vault key unavailable");
            KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
            KeyGenParameterSpec.Builder spec = new KeyGenParameterSpec.Builder(ALIAS,
                    KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .setRandomizedEncryptionRequired(true)
                .setUserAuthenticationRequired(true);
            if (Build.VERSION.SDK_INT >= 30) {
                spec.setUserAuthenticationParameters(240,
                    KeyProperties.AUTH_BIOMETRIC_STRONG | KeyProperties.AUTH_DEVICE_CREDENTIAL);
            } else {
                spec.setUserAuthenticationValidityDurationSeconds(240);
            }
            generator.init(spec.build());
            generator.generateKey();
        }
        return (SecretKey) store.getKey(ALIAS, null);
    }

    private void unlock(boolean hasRecords, MethodChannel.Result result) {
        if (!secure || authPending != null || pickPending != null || scanPending != null) {
            result.success(false);
            return;
        }
        KeyguardManager manager = (KeyguardManager) activity.getSystemService(Context.KEYGUARD_SERVICE);
        if (manager == null || !manager.isDeviceSecure()) {
            result.error("no_credential", "Configure um PIN, padrão ou senha no Android", null);
            return;
        }
        lock();
        authPending = result;
        try {
            // Generate before authentication, never rotate an existing key after errors.
            key(!hasRecords);
            if (Build.VERSION.SDK_INT >= 30) {
                cancellation = new CancellationSignal();
                BiometricPrompt prompt = new BiometricPrompt.Builder(activity)
                    .setTitle("Desbloquear reservas e documentos")
                    .setSubtitle("Use a biometria ou o bloqueio de tela do Android")
                    .setAllowedAuthenticators(15 | 32768)
                    .build();
                prompt.authenticate(cancellation, activity.getMainExecutor(),
                    new BiometricPrompt.AuthenticationCallback() {
                        @Override public void onAuthenticationSucceeded(BiometricPrompt.AuthenticationResult value) {
                            finishAuth(true);
                        }
                        @Override public void onAuthenticationError(int code, CharSequence message) {
                            finishAuth(false);
                        }
                    });
            } else {
                Intent intent = manager.createConfirmDeviceCredentialIntent(
                    "Desbloquear reservas e documentos", "Confirme seu bloqueio de tela");
                if (intent == null) finishAuth(false);
                else activity.startActivityForResult(intent, AUTH);
            }
        } catch (Exception ignored) {
            finishAuth(false);
        }
    }

    private void finishAuth(boolean success) {
        MethodChannel.Result result = authPending;
        authPending = null;
        cancellation = null;
        if (result == null) return;
        if (success && secure) {
            try {
                // Confirm that the platform authentication actually permits key use.
                Cipher probe = Cipher.getInstance("AES/GCM/NoPadding");
                probe.init(Cipher.ENCRYPT_MODE, key(false));
                deadline = SystemClock.elapsedRealtime() + SESSION;
                result.success(true);
                return;
            } catch (Exception ignored) {
                // Invalidated/unavailable key: fail closed, never reset stored data.
            }
        }
        deadline = 0;
        result.success(false);
    }

    private byte[] seal(String scope, byte[] plain) throws Exception {
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.ENCRYPT_MODE, key(false));
        cipher.updateAAD(scope.getBytes(StandardCharsets.UTF_8));
        byte[] iv = cipher.getIV();
        if (iv.length != 12) throw new IllegalStateException();
        byte[] encrypted = cipher.doFinal(plain);
        byte[] out = new byte[1 + iv.length + encrypted.length];
        out[0] = 1;
        System.arraycopy(iv, 0, out, 1, iv.length);
        System.arraycopy(encrypted, 0, out, 13, encrypted.length);
        return out;
    }

    private byte[] open(String scope, byte[] envelope) throws Exception {
        if (envelope.length <= OVERHEAD || envelope[0] != 1) throw new IllegalArgumentException();
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.DECRYPT_MODE, key(false), new GCMParameterSpec(128, envelope, 1, 12));
        cipher.updateAAD(scope.getBytes(StandardCharsets.UTF_8));
        return cipher.doFinal(envelope, 13, envelope.length - 13);
    }

    private void pick(MethodChannel.Result result) {
        if (!secure || pickPending != null || authPending != null || scanPending != null) {
            result.error("busy", "Seletor indisponível", null);
            return;
        }
        lock();
        pickPending = result;
        try {
            Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT);
            intent.addCategory(Intent.CATEGORY_OPENABLE);
            intent.setType("*/*");
            intent.putExtra(Intent.EXTRA_MIME_TYPES, new String[]{"application/pdf", "image/jpeg", "image/png"});
            intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
            activity.startActivityForResult(intent, PICK);
        } catch (Exception ignored) {
            pickPending = null;
            result.error("picker", "Seletor indisponível", null);
        }
    }

    public boolean onActivityResult(int request, int resultCode, Intent data) {
        if (request == AUTH) {
            finishAuth(resultCode == Activity.RESULT_OK);
            return true;
        }
        if (request == VaultQr.SCAN_REQUEST) {
            final MethodChannel.Result result = scanPending;
            scanPending = null;
            if (result != null) {
                try {
                    result.success(secure ? VaultQr.readScanResult(request, resultCode, data) : null);
                } catch (Exception ignored) {
                    result.error("qr", "QR inválido ou muito longo", null);
                }
            }
            return true;
        }
        if (request != PICK) return false;
        final MethodChannel.Result result = pickPending;
        if (result == null) return true;
        if (resultCode != Activity.RESULT_OK || data == null || data.getData() == null) {
            pickPending = null;
            result.success(null);
            return true;
        }
        final Uri uri = data.getData();
        worker.execute(() -> {
            byte[] packed = null;
            try {
                if (!"content".equals(uri.getScheme())) throw new IllegalArgumentException();
                try (InputStream input = activity.getContentResolver().openInputStream(uri);
                     ByteArrayOutputStream buffer = new ByteArrayOutputStream()) {
                    if (input == null) throw new IllegalArgumentException();
                    byte[] chunk = new byte[8192];
                    int n;
                    while ((n = input.read(chunk)) != -1) {
                        if (buffer.size() + n > MAX - 1) throw new IllegalArgumentException();
                        buffer.write(chunk, 0, n);
                    }
                    packed = packAndValidate(buffer.toByteArray(), MAX);
                }
            } catch (Exception | OutOfMemoryError ignored) {
                if (packed != null) Arrays.fill(packed, (byte) 0);
                packed = null;
            }
            final byte[] value = packed;
            activity.runOnUiThread(() -> {
                pickPending = null;
                if (value == null || !secure) {
                    if (value != null) Arrays.fill(value, (byte) 0);
                    result.error("file", "Arquivo inválido ou acima do limite", null);
                } else result.success(value);
            });
        });
        return true;
    }

    private void scanQr(MethodChannel.Result result) {
        if (!secure || scanPending != null || pickPending != null || authPending != null) {
            result.error("busy", "Leitor QR indisponível", null);
            return;
        }
        lock();
        scanPending = result;
        try {
            VaultQr.startScan(activity);
        } catch (Exception ignored) {
            scanPending = null;
            result.error("qr", "Câmera indisponível", null);
        }
    }

    private void prepareAttachment(String operation, String text, Integer maxBytes, MethodChannel.Result result) {
        if (!authorized() || text == null || maxBytes == null || maxBytes < 9 || maxBytes > MAX) {
            result.error("invalid", "Cofre bloqueado ou espaço insuficiente", null);
            return;
        }
        final long token = generation;
        worker.execute(() -> {
            byte[] packed = null;
            try {
                if (authorized() && token == generation) {
                    byte[] raw = "generateQr".equals(operation)
                        ? VaultQr.generate(text) : VaultUrlImport.download(text, maxBytes - 1);
                    packed = packAndValidate(raw, maxBytes);
                }
            } catch (Exception | OutOfMemoryError ignored) {
                // No sensitive content or URL in logs.
            }
            final byte[] value = packed;
            activity.runOnUiThread(() -> {
                if (value == null || !authorized() || token != generation) {
                    if (value != null) Arrays.fill(value, (byte) 0);
                    result.error("file", "Arquivo, link ou QR inválido, ou sessão expirada", null);
                } else result.success(value);
            });
        });
    }

    private byte[] packAndValidate(byte[] raw, int maximum) throws Exception {
        byte[] packed = null;
        boolean success = false;
        try {
            if (raw.length < 8 || raw.length + 1 > maximum) throw new IllegalArgumentException();
            packed = new byte[raw.length + 1];
            packed[0] = detect(raw);
            System.arraycopy(raw, 0, packed, 1, raw.length);
            try {
                Map<String, Object> validation = render(packed, 0);
                Arrays.fill((byte[]) validation.get("image"), (byte) 0);
            } catch (PdfPasswordException protectedPdf) {
                // Retain the original encrypted PDF; ask for its password only when viewing.
                if (packed[0] != 1 || !(
                    "pdf_password_required".equals(protectedPdf.code) ||
                    "pdf_password_unsupported".equals(protectedPdf.code))) throw protectedPdf;
            }
            success = true;
            return packed;
        } finally {
            Arrays.fill(raw, (byte) 0);
            if (!success && packed != null) Arrays.fill(packed, (byte) 0);
        }
    }

    private static byte detect(byte[] bytes) {
        if (bytes.length < 8) throw new IllegalArgumentException();
        if (bytes[0] == '%' && bytes[1] == 'P' && bytes[2] == 'D' && bytes[3] == 'F' && bytes[4] == '-') return 1;
        if ((bytes[0] & 255) == 255 && (bytes[1] & 255) == 216 && (bytes[2] & 255) == 255) return 2;
        if (Arrays.equals(Arrays.copyOf(bytes, 8), new byte[]{(byte)137,80,78,71,13,10,26,10})) return 3;
        throw new IllegalArgumentException();
    }

    /** Only platform PDF password/security failures use these codes. Never expose the exception text. */
    private static final class PdfPasswordException extends Exception {
        final String code;
        PdfPasswordException(String code) { this.code = code; }
    }

    // Isolate newer Android references so the legacy renderer works on older devices.
    @android.annotation.TargetApi(35)
    private static final class Api35Pdf {
        static PdfRenderer open(ParcelFileDescriptor fd, String password) throws java.io.IOException {
            LoadParams.Builder params = new LoadParams.Builder();
            if (password != null) params.setPassword(password);
            return new PdfRenderer(fd, params.build());
        }
    }

    private static PdfRenderer openPdf(ParcelFileDescriptor fd, String password) throws Exception {
        try {
            if (Build.VERSION.SDK_INT >= 35) return Api35Pdf.open(fd, password);
            if (password != null) throw new PdfPasswordException("pdf_password_unsupported");
            return new PdfRenderer(fd);
        } catch (SecurityException ignored) {
            // Android cannot distinguish a wrong password from an unsupported security scheme.
            throw new PdfPasswordException(Build.VERSION.SDK_INT < 35
                ? "pdf_password_unsupported"
                : password == null ? "pdf_password_required" : "pdf_password_rejected");
        }
    }

    private Map<String, Object> render(byte[] packed, int pageIndex) throws Exception {
        return render(packed, pageIndex, null);
    }

    private Map<String, Object> render(byte[] packed, int pageIndex, String password) throws Exception {
        if (packed.length < 9 || packed.length > MAX || pageIndex < 0 ||
            (password != null && (packed[0] != 1 || password.length() > 1024))) throw new IllegalArgumentException();
        Bitmap bitmap = null;
        int pages = 1;
        try {
            if (packed[0] == 1) {
                // Create an empty private file, open then unlink BEFORE writing plaintext.
                // PdfRenderer receives an anonymous seekable descriptor; no named PDF remains.
                File temp = File.createTempFile("vault-empty-", ".tmp", activity.getCacheDir());
                ParcelFileDescriptor fd = ParcelFileDescriptor.open(temp, ParcelFileDescriptor.MODE_READ_WRITE);
                if (!temp.delete()) { fd.close(); temp.delete(); throw new IllegalStateException(); }
                try {
                    int written = 1;
                    while (written < packed.length) {
                        int count = Os.write(fd.getFileDescriptor(), packed, written, packed.length - written);
                        if (count <= 0) throw new IllegalStateException();
                        written += count;
                    }
                    Os.lseek(fd.getFileDescriptor(), 0, OsConstants.SEEK_SET);
                    try (PdfRenderer renderer = openPdf(fd, password)) {
                        fd = null; // Renderer owns the descriptor.
                        pages = renderer.getPageCount();
                        if (pages < 1 || pages > 1000 || pageIndex >= pages) throw new IllegalArgumentException();
                        try (PdfRenderer.Page page = renderer.openPage(pageIndex)) {
                            int w = page.getWidth(), h = page.getHeight();
                            if (w <= 0 || h <= 0) throw new IllegalArgumentException();
                            double scale = Math.min(1440.0 / Math.max(w, h), 3.0);
                            bitmap = Bitmap.createBitmap(Math.max(1,(int)(w*scale)), Math.max(1,(int)(h*scale)), Bitmap.Config.ARGB_8888);
                            bitmap.eraseColor(Color.WHITE);
                            Matrix matrix = new Matrix();
                            matrix.setScale((float)scale, (float)scale);
                            page.render(bitmap, null, matrix, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY);
                        }
                    }
                } finally { if (fd != null) fd.close(); }
            } else if (packed[0] == 2 || packed[0] == 3) {
                if (pageIndex != 0) throw new IllegalArgumentException();
                BitmapFactory.Options bounds = new BitmapFactory.Options();
                bounds.inJustDecodeBounds = true;
                BitmapFactory.decodeByteArray(packed, 1, packed.length - 1, bounds);
                if (bounds.outWidth <= 0 || bounds.outHeight <= 0 ||
                    (long)bounds.outWidth * bounds.outHeight > 50_000_000L ||
                    !(packed[0] == 2 ? "image/jpeg".equals(bounds.outMimeType) : "image/png".equals(bounds.outMimeType))) throw new IllegalArgumentException();
                BitmapFactory.Options opts = new BitmapFactory.Options();
                opts.inSampleSize = 1;
                while (Math.max(bounds.outWidth, bounds.outHeight) / opts.inSampleSize > 1800) opts.inSampleSize *= 2;
                bitmap = BitmapFactory.decodeByteArray(packed, 1, packed.length - 1, opts);
                if (bitmap == null) throw new IllegalArgumentException();
                {
                    // The orientation is applied to the bounded preview, not to the saved original.
                    // AndroidX defines flip-first-then-rotate for all eight EXIF orientations.
                    ExifInterface exif = new ExifInterface(new ByteArrayInputStream(packed, 1, packed.length - 1));
                    Matrix matrix = new Matrix();
                    if (exif.isFlipped()) matrix.postScale(-1f, 1f);
                    if (exif.getRotationDegrees() != 0) matrix.postRotate(exif.getRotationDegrees());
                    if (!matrix.isIdentity()) {
                        Bitmap oriented = Bitmap.createBitmap(bitmap, 0, 0, bitmap.getWidth(), bitmap.getHeight(), matrix, true);
                        if (oriented != bitmap) {
                            bitmap.recycle();
                            bitmap = oriented;
                        }
                    }
                }
            } else throw new IllegalArgumentException();
            try (ByteArrayOutputStream out = new ByteArrayOutputStream()) {
                if (!bitmap.compress(Bitmap.CompressFormat.PNG, 100, out) || out.size() > MAX) throw new IllegalArgumentException();
                Map<String,Object> result = new HashMap<>();
                result.put("image", out.toByteArray());
                result.put("pages", pages);
                return result;
            }
        } finally { if (bitmap != null) bitmap.recycle(); }
    }
}
