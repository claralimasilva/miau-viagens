package br.com.miau.viagens;

import android.app.Activity;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import java.security.KeyStore;
import java.util.Arrays;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;

/** The non-exportable device key enables local diary access and draft autosave.
 * The separate biometric vault remains unchanged. */
public final class DiaryCipherBridge {
    private static final String ALIAS = "miau_viagens_diary_aes_gcm_v1";
    private static final Object KEY_LOCK = new Object();
    private final MethodChannel channel;
    private final ExecutorService worker = Executors.newSingleThreadExecutor();

    private SecretKey key(boolean create) throws Exception {
        synchronized (KEY_LOCK) {
        KeyStore store = KeyStore.getInstance("AndroidKeyStore");
        store.load(null);
        if (!store.containsAlias(ALIAS)) {
            if (!create) throw new IllegalStateException("Diary key unavailable");
            KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
            generator.init(new KeyGenParameterSpec.Builder(ALIAS,
                KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setKeySize(256).setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setRandomizedEncryptionRequired(true).build());
            generator.generateKey();
        }
        SecretKey key = (SecretKey) store.getKey(ALIAS, null);
        if (key == null) throw new IllegalStateException();
        return key;
        }
    }

    public DiaryCipherBridge(Activity activity, BinaryMessenger messenger) {
        channel = new MethodChannel(messenger, "br.com.miau.viagens/diary-cipher");
        channel.setMethodCallHandler((call, result) -> {
            try {
                final String operation = call.method;
                if ("ensureKey".equals(operation)) {
                    final boolean existing = Boolean.TRUE.equals(call.arguments);
                    worker.execute(() -> {
                        try {
                            key(!existing);
                            activity.runOnUiThread(() -> result.success(null));
                        } catch (Exception | OutOfMemoryError ignored) {
                            activity.runOnUiThread(() -> result.error("diary-key", "Chave do diário indisponível", null));
                        }
                    });
                    return;
                }
                if (!"seal".equals(operation) && !"open".equals(operation)) {
                    result.notImplemented();
                    return;
                }
                final String scope = call.argument("scope");
                final byte[] bytes = call.argument("bytes");
                worker.execute(() -> {
                    try {
                        byte[] value = "seal".equals(operation)
                            ? DiaryEnvelope.seal(key(false), scope, bytes)
                            : DiaryEnvelope.open(key(false), scope, bytes);
                        activity.runOnUiThread(() -> result.success(value));
                    } catch (Exception | OutOfMemoryError ignored) {
                        activity.runOnUiThread(() -> result.error("diary-cipher", "Conteúdo do diário indisponível", null));
                    } finally {
                        if (bytes != null) Arrays.fill(bytes, (byte) 0);
                    }
                });
            } catch (RuntimeException ignored) {
                result.error("diary-cipher", "Operação do diário indisponível", null);
            }
        });
    }

    public void destroy() { channel.setMethodCallHandler(null); worker.shutdown(); }
}
