package br.com.miau.viagens;

import android.content.Context;
import android.os.Handler;
import android.os.Looper;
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

/** The non-exportable device key protects the account-scoped cache and queue.
 * The separate biometric vault remains unchanged. */
public final class CollaborationCipherBridge {
    private static final String ALIAS = "miau_viagens_collab_aes_gcm_v1";
    private static final Object KEY_LOCK = new Object();
    private final MethodChannel channel;
    private final ExecutorService worker = Executors.newSingleThreadExecutor();

    private SecretKey key(boolean create) throws Exception {
        synchronized (KEY_LOCK) {
        KeyStore store = KeyStore.getInstance("AndroidKeyStore");
        store.load(null);
        if (!store.containsAlias(ALIAS)) {
            if (!create) throw new IllegalStateException("Collaboration key unavailable");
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

    public CollaborationCipherBridge(Context context, BinaryMessenger messenger) {
        final Handler main = new Handler(Looper.getMainLooper());
        channel = new MethodChannel(messenger, "br.com.miau.viagens/collab-cipher");
        channel.setMethodCallHandler((call, result) -> {
            try {
                final String operation = call.method;
                if ("ensureKey".equals(operation)) {
                    final boolean existing = Boolean.TRUE.equals(call.arguments);
                    worker.execute(() -> {
                        try {
                            key(!existing);
                            main.post(() -> result.success(null));
                        } catch (Exception | OutOfMemoryError ignored) {
                            main.post(() -> result.error("collab-key", "Chave do espaço compartilhado indisponível", null));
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
                            ? CollaborationEnvelope.seal(key(false), scope, bytes)
                            : CollaborationEnvelope.open(key(false), scope, bytes);
                        main.post(() -> result.success(value));
                    } catch (Exception | OutOfMemoryError ignored) {
                        main.post(() -> result.error("collab-cipher", "Conteúdo compartilhado indisponível", null));
                    } finally {
                        if (bytes != null) Arrays.fill(bytes, (byte) 0);
                    }
                });
            } catch (RuntimeException ignored) {
                result.error("collab-cipher", "Operação compartilhada indisponível", null);
            }
        });
    }

    public void destroy() { channel.setMethodCallHandler(null); worker.shutdown(); }
}
