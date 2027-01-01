package br.com.miau.viagens;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.Color;

import com.google.zxing.BarcodeFormat;
import com.google.zxing.EncodeHintType;
import com.google.zxing.integration.android.IntentIntegrator;
import com.google.zxing.integration.android.IntentResult;
import com.google.zxing.qrcode.QRCodeWriter;
import com.google.zxing.qrcode.decoder.ErrorCorrectionLevel;
import com.google.zxing.common.BitMatrix;

import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.EnumMap;
import java.util.Map;

/** Local QR operations. No URL opening, logging, or image files. */
public final class VaultQr {
    public static final int SCAN_REQUEST = 7333;
    public static final int MAX_TEXT_BYTES = 1024;
    private static final int SIZE = 512;

    private VaultQr() { }

    static String validatedText(String value) {
        if (value == null || value.isEmpty() || value.length() > MAX_TEXT_BYTES ||
                value.getBytes(StandardCharsets.UTF_8).length > MAX_TEXT_BYTES) {
            throw new IllegalArgumentException("Conteúdo QR inválido ou muito longo");
        }
        // Java's UTF-8 encoder silently replaces unpaired surrogates.
        // Reject them instead of producing a different code from the input.
        for (int i = 0; i < value.length(); i++) {
            char ch = value.charAt(i);
            if (Character.isHighSurrogate(ch)) {
                if (++i >= value.length() || !Character.isLowSurrogate(value.charAt(i))) {
                    throw new IllegalArgumentException("Conteúdo QR inválido");
                }
            } else if (Character.isLowSurrogate(ch)) {
                throw new IllegalArgumentException("Conteúdo QR inválido");
            }
        }
        return value;
    }

    static BitMatrix encode(String value) throws Exception {
        String text = validatedText(value);
        Map<EncodeHintType, Object> hints = new EnumMap<>(EncodeHintType.class);
        hints.put(EncodeHintType.CHARACTER_SET, StandardCharsets.UTF_8.name());
        hints.put(EncodeHintType.ERROR_CORRECTION, ErrorCorrectionLevel.M);
        hints.put(EncodeHintType.MARGIN, 4);
        return new QRCodeWriter().encode(text, BarcodeFormat.QR_CODE, SIZE, SIZE, hints);
    }

    /** Generates a standard QR with a four-module quiet zone; never writes to storage. */
    public static byte[] generate(String value) throws Exception {
        BitMatrix matrix = encode(value);
        Bitmap bitmap = Bitmap.createBitmap(SIZE, SIZE, Bitmap.Config.ARGB_8888);
        int[] row = new int[SIZE];
        try (ByteArrayOutputStream output = new ByteArrayOutputStream()) {
            for (int y = 0; y < SIZE; y++) {
                for (int x = 0; x < SIZE; x++) row[x] = matrix.get(x, y) ? Color.BLACK : Color.WHITE;
                bitmap.setPixels(row, 0, SIZE, 0, y, SIZE, 1);
            }
            if (!bitmap.compress(Bitmap.CompressFormat.PNG, 100, output)) {
                throw new IllegalStateException("Não foi possível criar QR");
            }
            return output.toByteArray();
        } finally {
            java.util.Arrays.fill(row, 0);
            bitmap.eraseColor(Color.TRANSPARENT);
            bitmap.recycle();
            matrix.clear();
        }
    }

    /** Launch only from an explicit user action, after locking the parent vault. */
    public static void startScan(Activity activity) {
        new IntentIntegrator(activity)
                .setRequestCode(SCAN_REQUEST)
                .setDesiredBarcodeFormats(IntentIntegrator.QR_CODE)
                .setCaptureActivity(VaultQrCaptureActivity.class)
                .setOrientationLocked(false)
                .setPrompt("Aponte a câmera para um código QR")
                .setBeepEnabled(false)
                .setBarcodeImageEnabled(false)
                .initiateScan();
    }

    /** Treat a cancelled or denied camera session as no result; return text only. */
    public static String readScanResult(int request, int resultCode, Intent data) {
        if (request != SCAN_REQUEST || resultCode != Activity.RESULT_OK || data == null) {
            return null;
        }
        IntentResult result = IntentIntegrator.parseActivityResult(resultCode, data);
        if (result == null || result.getContents() == null) return null;
        if (!IntentIntegrator.QR_CODE.equals(result.getFormatName())) {
            throw new IllegalArgumentException("Código não suportado");
        }
        return validatedText(result.getContents());
    }
}
