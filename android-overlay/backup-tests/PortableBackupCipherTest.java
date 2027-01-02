package br.com.miau.viagens;
import org.junit.Test;
import static org.junit.Assert.*;
public class PortableBackupCipherTest {
 @Test public void roundTripAndTampering()throws Exception{
   byte[] data={1,2,3,4};char[] password="correct horse battery".toCharArray();
   byte[] first=PortableBackupCipher.encrypt(data,password);
   byte[] second=PortableBackupCipher.encrypt(data,password);
   assertFalse(java.util.Arrays.equals(first,second));
   assertArrayEquals(data,PortableBackupCipher.decrypt(first,password));
   first[first.length-1]^=1;
   try{PortableBackupCipher.decrypt(first,password);fail();}catch(javax.crypto.AEADBadTagException expected){}
 }
 @Test public void wrongPasswordAndBounds()throws Exception{
   byte[] archive=PortableBackupCipher.encrypt(new byte[]{1},"correct horse battery".toCharArray());
   try{PortableBackupCipher.decrypt(archive,"another long password".toCharArray());fail();}catch(javax.crypto.AEADBadTagException expected){}
   try{PortableBackupCipher.encrypt(new byte[PortableBackupCipher.LIMIT+1],"correct horse battery".toCharArray());fail();}catch(IllegalArgumentException expected){}
 }
}
