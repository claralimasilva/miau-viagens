package br.com.miau.viagens;

import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import javax.crypto.Cipher;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

/** Independent AES-GCM envelopes, with record and trip identity authenticated. */
public final class DiaryEnvelope {
    static final int OVERHEAD = 29;
    private static final int NONCE = 12;
    private static final int MAX_PHOTO = 6 * 1024 * 1024;
    private static final int MAX_SMALL = 256 * 1024;

    static int limit(String scope) {
        if (scope == null || !scope.matches(
            "(diary-entry|diary-draft):[1-9][0-9]{0,18}:[a-f0-9]{32}|diary-draft:[1-9][0-9]{0,18}:new|(diary-photo|diary-thumb):[1-9][0-9]{0,18}:[a-f0-9]{32}:[a-f0-9]{32}")) {
            throw new IllegalArgumentException("Invalid scope");
        }
        return scope.startsWith("diary-photo:") ? MAX_PHOTO : MAX_SMALL;
    }

    private static byte[] aad(String scope) {
        return ("miau-viagens-diary-v1:" + scope).getBytes(StandardCharsets.UTF_8);
    }

    static byte[] seal(SecretKey key, String scope, byte[] plain) throws Exception {
        if (plain == null || plain.length < 1 || plain.length > limit(scope)) {
            throw new IllegalArgumentException("Invalid content");
        }
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        // AndroidKeyStore supplies a fresh random IV; caller-provided IVs are forbidden.
        cipher.init(Cipher.ENCRYPT_MODE, key);
        byte[] nonce = cipher.getIV();
        if (nonce == null || nonce.length != NONCE) throw new IllegalStateException();
        cipher.updateAAD(aad(scope));
        byte[] encrypted = cipher.doFinal(plain);
        byte[] result = new byte[1 + nonce.length + encrypted.length];
        result[0] = 1;
        System.arraycopy(nonce, 0, result, 1, nonce.length);
        System.arraycopy(encrypted, 0, result, 1 + nonce.length, encrypted.length);
        return result;
    }

    static byte[] open(SecretKey key, String scope, byte[] envelope) throws Exception {
        if (envelope == null || envelope.length <= OVERHEAD ||
            envelope.length > limit(scope) + OVERHEAD || envelope[0] != 1) {
            throw new IllegalArgumentException("Invalid envelope");
        }
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.DECRYPT_MODE, key,
            new GCMParameterSpec(128, Arrays.copyOfRange(envelope, 1, 1 + NONCE)));
        cipher.updateAAD(aad(scope));
        return cipher.doFinal(envelope, 1 + NONCE, envelope.length - 1 - NONCE);
    }

    private DiaryEnvelope() {}
}
