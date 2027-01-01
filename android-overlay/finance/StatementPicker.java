package br.com.miau.viagens;

import android.app.Activity;
import android.content.Intent;
import android.net.Uri;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;

/** Explicit SAF selection; no storage permission, external upload or persisted URI. */
public final class StatementPicker {
    private static final int REQUEST = 7320;
    private static final int LIMIT = 2 * 1024 * 1024;
    private final Activity activity;
    private MethodChannel.Result pending;

    public StatementPicker(Activity activity, BinaryMessenger messenger) {
        this.activity = activity;
        new MethodChannel(messenger, "br.com.miau.viagens/statements")
            .setMethodCallHandler((call, result) -> {
                if (!"pickStatement".equals(call.method)) {
                    result.notImplemented();
                    return;
                }
                if (pending != null) {
                    result.error("busy", "Seletor em uso", null);
                    return;
                }
                pending = result;
                try {
                    Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT);
                    intent.addCategory(Intent.CATEGORY_OPENABLE);
                    intent.setType("*/*");
                    intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
                    activity.startActivityForResult(intent, REQUEST);
                } catch (Exception e) {
                    pending = null;
                    result.error("picker", "Seletor indisponível", null);
                }
            });
    }

    public boolean onActivityResult(int request, int resultCode, Intent data) {
        if (request != REQUEST) return false;
        final MethodChannel.Result result = pending;
        if (result == null) return true;
        if (resultCode != Activity.RESULT_OK || data == null || data.getData() == null) {
            pending = null;
            result.success(null);
            return true;
        }
        final Uri uri = data.getData();
        new Thread(() -> {
            byte[] output = null;
            try {
                if (!"content".equals(uri.getScheme())) throw new IllegalArgumentException();
                try (InputStream input = activity.getContentResolver().openInputStream(uri);
                     ByteArrayOutputStream buffer = new ByteArrayOutputStream()) {
                    if (input == null) throw new IllegalArgumentException();
                    byte[] chunk = new byte[8192];
                    int n;
                    while ((n = input.read(chunk)) != -1) {
                        if (buffer.size() + n > LIMIT) throw new IllegalArgumentException();
                        buffer.write(chunk, 0, n);
                    }
                    output = buffer.toByteArray();
                }
            } catch (Exception ignored) {
                // Do not log paths, balances or transaction data.
            }
            final byte[] bytes = output;
            activity.runOnUiThread(() -> {
                pending = null;
                if (bytes == null || bytes.length == 0) {
                    result.error("file", "Arquivo inválido ou acima de 2 MiB", null);
                } else {
                    result.success(bytes);
                }
            });
        }, "miau-statement-import").start();
        return true;
    }
}
