package br.com.miau.viagens;

import java.nio.ByteBuffer;
import java.security.SecureRandom;
import java.util.Arrays;
import javax.crypto.Cipher;
import javax.crypto.SecretKeyFactory;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.PBEKeySpec;
import javax.crypto.spec.SecretKeySpec;

final class PortableBackupCipher {
    static final int LIMIT=16*1024*1024;
    static final int HEADER=32;
    static final int MAX=LIMIT+HEADER+16;
    private static final byte[] MAGIC={'M','V','B',1};
    private static final int ROUNDS=600000;

    private static byte[] derive(char[] password, byte[] salt) throws Exception {
        PBEKeySpec spec=new PBEKeySpec(password,salt,ROUNDS,256);
        try { return SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec).getEncoded(); }
        finally { spec.clearPassword(); }
    }
    private static byte[] crypt(int mode, byte[] input, byte[] header, char[] password) throws Exception {
        if(password.length<12 || password.length>256)throw new IllegalArgumentException("password");
        byte[] key=derive(password,Arrays.copyOfRange(header,4,20));
        try {
            Cipher cipher=Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(mode,new SecretKeySpec(key,"AES"),new GCMParameterSpec(128,Arrays.copyOfRange(header,20,32)));
            cipher.updateAAD(header);
            return cipher.doFinal(input);
        } finally { Arrays.fill(key,(byte)0); }
    }
    static byte[] encrypt(byte[] data,char[] password) throws Exception {
        if(data.length==0||data.length>LIMIT)throw new IllegalArgumentException("size");
        byte[] header=new byte[HEADER];
        new SecureRandom().nextBytes(header);
        System.arraycopy(MAGIC,0,header,0,MAGIC.length);
        byte[] ciphertext=crypt(Cipher.ENCRYPT_MODE,data,header,password);
        return ByteBuffer.allocate(header.length+ciphertext.length).put(header).put(ciphertext).array();
    }
    static byte[] decrypt(byte[] archive,char[] password) throws Exception {
        if(archive.length<=HEADER+16||archive.length>MAX||!Arrays.equals(MAGIC,Arrays.copyOf(archive,4)))throw new IllegalArgumentException("format");
        byte[] header=Arrays.copyOf(archive,HEADER);
        return crypt(Cipher.DECRYPT_MODE,Arrays.copyOfRange(archive,HEADER,archive.length),header,password);
    }
}
