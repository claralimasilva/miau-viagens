package br.com.miau.viagens;

import org.junit.Test;
import static org.junit.Assert.*;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;

public class DiaryEnvelopeTest {
    private static final String ID = "0123456789abcdef0123456789abcdef";
    private static final String SCOPE = "diary-entry:1:" + ID;
    private static SecretKey key() throws Exception {
        KeyGenerator generator = KeyGenerator.getInstance("AES");
        generator.init(256);
        return generator.generateKey();
    }

    @Test public void freshNonceAndAuthenticatedRoundTrip() throws Exception {
        SecretKey secret = key();
        byte[] text = "Memória: coração e café".getBytes(StandardCharsets.UTF_8);
        byte[] first = DiaryEnvelope.seal(secret, SCOPE, text);
        byte[] second = DiaryEnvelope.seal(secret, SCOPE, text);
        assertEquals(text.length + DiaryEnvelope.OVERHEAD, first.length);
        assertFalse(Arrays.equals(first, second));
        assertArrayEquals(text, DiaryEnvelope.open(secret, SCOPE, first));
        assertArrayEquals(text, DiaryEnvelope.open(secret, SCOPE, second));
    }

    @Test public void wrongScopeWrongKeyAndTamperRejected() throws Exception {
        SecretKey secret = key();
        byte[] encoded = DiaryEnvelope.seal(secret, SCOPE, new byte[] {1,2,3});
        assertThrows(Exception.class, () -> DiaryEnvelope.open(secret, "diary-entry:2:" + ID, encoded));
        assertThrows(Exception.class, () -> DiaryEnvelope.open(key(), SCOPE, encoded));
        byte[] corrupted = encoded.clone();
        corrupted[corrupted.length-1] ^= 1;
        assertThrows(Exception.class, () -> DiaryEnvelope.open(secret, SCOPE, corrupted));
        assertThrows(Exception.class, () -> DiaryEnvelope.open(secret, "diary-draft:1:" + ID, encoded));
        assertThrows(Exception.class, () -> DiaryEnvelope.seal(secret, "diary-draft:1:no", new byte[]{1}));
    }

    @Test public void largePhotosAllowedButNotUnbounded() throws Exception {
        SecretKey secret = key();
        String scope = "diary-photo:1:" + ID + ":" + ID;
        byte[] image = new byte[6*1024*1024];
        assertArrayEquals(image, DiaryEnvelope.open(secret, scope, DiaryEnvelope.seal(secret, scope, image)));
        assertThrows(Exception.class, () -> DiaryEnvelope.seal(secret, scope, new byte[image.length+1]));
    }
}
