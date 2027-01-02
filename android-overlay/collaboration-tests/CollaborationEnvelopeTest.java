package br.com.miau.viagens;
import org.junit.Test;
import static org.junit.Assert.*;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import java.util.Arrays;

public class CollaborationEnvelopeTest {
    private static final String A="aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa";
    private static final String B="bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb";
    private static final String G="cccccccc-cccc-cccc-cccc-cccccccccccc";
    private static final String S="collab-cache:"+A+":"+G;
    @Test public void authenticatedScopeAndRandomNonce() throws Exception {
        KeyGenerator k=KeyGenerator.getInstance("AES");k.init(256);SecretKey key=k.generateKey();
        byte[] plain=new byte[]{9,1,2,3};
        byte[] first=CollaborationEnvelope.seal(key,S,plain);
        assertArrayEquals(plain,CollaborationEnvelope.open(key,S,first));
        assertEquals(plain.length+29,first.length);
        assertFalse(Arrays.equals(first,CollaborationEnvelope.seal(key,S,plain)));
        assertThrows(Exception.class,()->CollaborationEnvelope.open(key,"collab-cache:"+B+":"+G,first));
        assertThrows(Exception.class,()->CollaborationEnvelope.open(key,"collab-draft:"+A+":"+G,first));
        first[first.length-1]^=1;
        assertThrows(Exception.class,()->CollaborationEnvelope.open(key,S,first));
        assertThrows(Exception.class,()->CollaborationEnvelope.seal(key,S,new byte[256*1024+1]));
    }
}
