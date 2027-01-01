package br.com.miau.viagens;

import com.google.zxing.BinaryBitmap;
import com.google.zxing.RGBLuminanceSource;
import com.google.zxing.common.HybridBinarizer;
import com.google.zxing.common.BitMatrix;
import com.google.zxing.qrcode.QRCodeReader;
import org.junit.Test;
import static org.junit.Assert.*;

public final class VaultQrTest {
    @Test public void roundTripUnicodeAndUrlAsText() throws Exception {
        for (String text : new String[]{"Reserva nº 42 🐾", "https://example.invalid/bilhete?a=1", "x".repeat(1024)}) {
            BitMatrix matrix = VaultQr.encode(text);
            int w = matrix.getWidth(), h = matrix.getHeight();
            int[] pixels = new int[w*h];
            for (int y=0; y<h; y++) for (int x=0; x<w; x++) pixels[y*w+x] = matrix.get(x,y) ? 0xff000000 : 0xffffffff;
            assertEquals(text, new QRCodeReader().decode(new BinaryBitmap(new HybridBinarizer(new RGBLuminanceSource(w,h,pixels)))).getText());
        }
    }
    @Test public void boundsAndUnicode() {
        assertEquals("é".repeat(512), VaultQr.validatedText("é".repeat(512)));
        for (String text : new String[]{null, "", "x".repeat(1025), "é".repeat(513), "\uD800"}) {
            try { VaultQr.validatedText(text); fail("expected rejection"); } catch (IllegalArgumentException expected) { }
        }
    }
}
