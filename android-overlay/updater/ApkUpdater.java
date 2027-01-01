package br.com.miau.viagens;

import android.content.Intent;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.Signature;
import android.net.Uri;
import android.os.Build;
import android.provider.Settings;
import androidx.core.content.FileProvider;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;
import org.json.JSONObject;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.*;
import java.util.concurrent.*;

final class ApkUpdater {
    private static final String FEED = "https://raw.githubusercontent.com/claralimasilva/miau-viagens/release-feed/version.json";
    private static final String APK_BASE = "https://github.com/claralimasilva/miau-viagens/releases/download/";
    private static final String CERT = "3548d0d19fa7e1061feb700281d8d96d8b2fc253d8fbfa65a84d2cdcf0c2834e";
    private static final String PACKAGE = "br.com.miau.viagens";
    private static final long MAX_APK = 300L * 1024 * 1024;
    private static final ExecutorService IO = Executors.newSingleThreadExecutor();
    private final MainActivity activity;
    private final MethodChannel channel;
    private static final java.util.concurrent.atomic.AtomicBoolean BUSY = new java.util.concurrent.atomic.AtomicBoolean(false);

    ApkUpdater(MainActivity activity, BinaryMessenger messenger) {
        this.activity = activity;
        channel = new MethodChannel(messenger, "br.com.miau.viagens/update");
        channel.setMethodCallHandler((call, result) -> {
            if ("installed".equals(call.method)) {
                try {
                    PackageInfo p = installed();
                    requirePermanentSigner(p);
                    Map<String,Object> values = new HashMap<>();
                    values.put("version", p.versionName); values.put("versionCode", code(p));
                    result.success(values);
                } catch (Exception e) { result.error("installed", "Versão indisponível", null); }
                return;
            }
            if (BUSY.get()) { result.error("busy", "Operação em andamento", null); return; }
            if ("check".equals(call.method)) {
                final boolean manual = Boolean.TRUE.equals(call.argument("manual"));
                if (!BUSY.compareAndSet(false, true)) { result.error("busy", "Operação em andamento", null); return; }
                IO.execute(() -> {
                    try {
                        android.content.SharedPreferences cache=activity.getSharedPreferences("viagens_update_cache",0);
                        PackageInfo current = installed();
                        requirePermanentSigner(current);
                        long installedCode=code(current), now=System.currentTimeMillis();
                        long stamp=cache.getLong("checked",0), elapsed=now-stamp;
                        boolean valid=!manual && cache.getLong("installed",-1)==installedCode && elapsed>=0 && elapsed<6*60*60*1000L;
                        String version=valid?cache.getString("version",null):null;
                        long releaseCode=valid?cache.getLong("code",-1):-1;
                        String releaseHash=valid?cache.getString("hash",null):null;
                        if (version==null || releaseHash==null || (releaseCode == 0
                            ? !releaseHash.isEmpty() : !releaseHash.matches("[a-f0-9]{64}")) || (releaseCode == 0 ? !version.isEmpty() :
                            !version.matches("[0-9]{1,10}\\.[0-9]{1,10}\\.[0-9]{1,10}")) ||
                            releaseCode<0 || releaseCode>2100000000L) {
                            Release release=manifest();
                            version=release.version; releaseCode=release.code; releaseHash=release.hash;
                            stamp=System.currentTimeMillis();
                            cache.edit().putLong("installed",installedCode).putLong("checked",stamp)
                                .putString("version",version).putString("hash",releaseHash)
                                .putLong("code",releaseCode).apply();
                        }
                        Map<String,Object> info = new HashMap<>();
                        info.put("version", version);
                        info.put("versionCode", releaseCode);
                        info.put("available", releaseCode > installedCode);
                        info.put("published", releaseCode > 0);
                        boolean downloaded = false;
                        if (releaseCode > installedCode) {
                            File candidate = cachedApk(releaseCode);
                            if (candidate.isFile()) {
                                try {
                                    verifyHash(releaseHash, candidate);
                                    verify(version, releaseCode, candidate);
                                    downloaded = true;
                                } catch (Exception invalid) { candidate.delete(); }
                            }
                        }
                        info.put("downloaded", downloaded);
                        info.put("checkedAt",stamp);
                        finish(result, info, null);
                    } catch (Exception e) { finish(result, null, "Não foi possível consultar a versão."); }
                });
            } else if ("download".equals(call.method) || "install".equals(call.method)) {
                final boolean installing = "install".equals(call.method);
                final Object requested = call.argument("versionCode");
                if (!(requested instanceof Integer) && !(requested instanceof Long)) {
                    result.error("invalid", "Versão inválida.", null);
                    return;
                }
                final long expected = ((Number) requested).longValue();
                if (expected < 1 || expected > 2100000000L) {
                    result.error("invalid", "Versão inválida.", null);
                    return;
                }
                if (installing && !canInstall()) {
                    try {
                        activity.startActivity(new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                            Uri.parse("package:" + activity.getPackageName())));
                        result.success("permission");
                    } catch (Exception e) {
                        result.error("permission", "Não foi possível abrir a permissão de instalação.", null);
                    }
                    return;
                }
                if (!BUSY.compareAndSet(false, true)) { result.error("busy", "Operação em andamento", null); return; }
                IO.execute(() -> {
                    File partial = null;
                    File candidate = null;
                    try {
                        Release release = manifest();
                        if (release.code != expected || release.code <= code(installed()))
                            throw new IOException("Manifest changed");
                        File dir = new File(activity.getCacheDir(), "updates");
                        if (!dir.exists() && !dir.mkdirs()) throw new IOException("Cache");
                        candidate = cachedApk(release.code);
                        if (!installing) {
                            // Keep downloaded APK for an explicit later installation. Clean only old app update files.
                            File[] old = dir.listFiles();
                            long expire = System.currentTimeMillis() - 24L * 60 * 60 * 1000;
                            if (old != null) for (File file : old) {
                                if (file.isFile() && !file.equals(candidate) &&
                                    file.getName().startsWith("viagens-") && file.lastModified() < expire) file.delete();
                            }
                            if (candidate.isFile()) {
                                try { verifyHash(release.hash, candidate); verify(release, candidate); }
                                catch (Exception invalid) {
                                    if (!candidate.delete()) throw new IOException("Invalid cached APK");
                                }
                            }
                            if (!candidate.isFile()) {
                                partial = File.createTempFile("viagens-" + release.code + "-partial-", ".apk", dir);
                                download(release, partial);
                                verify(release, partial);
                                if (!partial.renameTo(candidate)) throw new IOException("Cache write failed");
                                partial = null;
                            }
                            finish(result, "downloaded", null);
                            return;
                        }
                        // Cache presence is not enough: verify again immediately before handing it to Android.
                        verifyHash(release.hash, candidate);
                        verify(release, candidate);
                        final File verified = candidate;
                        activity.runOnUiThread(() -> {
                            try {
                                if (activity.isFinishing() || activity.isDestroyed() ||
                                    !activity.hasWindowFocus() || !canInstall())
                                    throw new IOException("Activity or permission unavailable");
                                Uri uri = FileProvider.getUriForFile(activity, activity.getPackageName() + ".updates", verified);
                                Intent intent = new Intent(Intent.ACTION_VIEW).setDataAndType(uri, "application/vnd.android.package-archive")
                                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
                                activity.startActivity(intent);
                                result.success("installer");
                            } catch (Exception e) {
                                if (!activity.isDestroyed()) {
                                    try { result.error("install", "Não foi possível abrir o instalador. O APK baixado foi mantido.", null); }
                                    catch (RuntimeException detached) { /* No Flutter engine to notify. */ }
                                }
                            } finally { BUSY.set(false); }
                        });
                    } catch (Exception e) {
                        if (partial != null) partial.delete();
                        if (installing && candidate != null) candidate.delete();
                        finish(result, null, "Não foi possível baixar ou verificar o APK. Nenhuma instalação foi iniciada.");
                    }
                });
            } else result.notImplemented();
        });
    }
    private boolean canInstall() {
        return Build.VERSION.SDK_INT < 26 || activity.getPackageManager().canRequestPackageInstalls();
    }
    private File cachedApk(long code) {
        return new File(new File(activity.getCacheDir(), "updates"), "viagens-" + code + ".apk");
    }
    private static void verifyHash(String expectedHash, File file) throws Exception {
        if (!file.isFile() || file.length() == 0 || file.length() > MAX_APK) throw new IOException("APK size");
        MessageDigest digest = MessageDigest.getInstance("SHA-256");
        long size = 0;
        try (InputStream in = new FileInputStream(file)) {
            byte[] bytes = new byte[65536]; int n;
            while ((n = in.read(bytes)) != -1) {
                size += n;
                if (size > MAX_APK) throw new IOException("APK size");
                digest.update(bytes, 0, n);
            }
        }
        if (size == 0 || size != file.length() || !expectedHash.equals(hex(digest.digest()))) throw new IOException("APK hash");
    }
    private void finish(MethodChannel.Result r, Object value, String error) {
        activity.runOnUiThread(() -> {
            BUSY.set(false);
            if (activity.isDestroyed()) return;
            try {
                if (error == null) r.success(value);
                else r.error("update", error, null);
            } catch (RuntimeException detached) { /* Old engine no longer receives results. */ }
        });
    }
    private PackageInfo installed() throws Exception {
        return activity.getPackageManager().getPackageInfo(activity.getPackageName(), signatureFlags());
    }
    private static void requirePermanentSigner(PackageInfo p) throws Exception {
        if (!PACKAGE.equals(p.packageName) || !signatures(p).equals(Collections.singleton(CERT)))
            throw new IOException("Unexpected installed identity");
    }
    private static int signatureFlags() {
        return Build.VERSION.SDK_INT >= 28 ? PackageManager.GET_SIGNING_CERTIFICATES : PackageManager.GET_SIGNATURES;
    }
    private static long code(PackageInfo p) {
        return Build.VERSION.SDK_INT >= 28 ? p.getLongVersionCode() : p.versionCode;
    }
    private static Set<String> signatures(PackageInfo p) throws Exception {
        Signature[] values = Build.VERSION.SDK_INT >= 28 && p.signingInfo != null
            ? p.signingInfo.getApkContentsSigners() : p.signatures;
        if (values == null || values.length == 0) throw new IOException("No certificates");
        Set<String> result = new HashSet<>();
        for (Signature s : values) result.add(hex(MessageDigest.getInstance("SHA-256").digest(s.toByteArray())));
        return result;
    }
    private static String hex(byte[] data) {
        StringBuilder b = new StringBuilder();
        for (byte v : data) b.append(String.format(Locale.ROOT, "%02x", v & 255));
        return b.toString();
    }
    private static final class Release {
        final String version, hash;
        final long code;
        Release(JSONObject j) throws Exception {
            if (j.getInt("schema") != 1 || !"miau-viagens".equals(j.getString("app")) ||
                !PACKAGE.equals(j.getString("packageName")) ||
                !CERT.equals(j.getString("signingCertificateSha256"))) throw new IOException("Wrong app or certificate");
            Object rawCode = j.get("versionCode");
            if (!(rawCode instanceof Integer) && !(rawCode instanceof Long)) throw new IOException("Invalid code");
            code = ((Number) rawCode).longValue();
            if ("not-published".equals(j.optString("status"))) {
                if (code != 0 || j.has("apkUrl") || j.has("sha256") || j.has("version"))
                    throw new IOException("Invalid unpublished marker");
                version = ""; hash = ""; return;
            }
            if (j.has("status")) throw new IOException("Unknown release status");
            version = j.getString("version");
            hash = j.getString("sha256");
            if (!version.matches("[0-9]{1,10}\\.[0-9]{1,10}\\.[0-9]{1,10}") || code < 1 || code > 2100000000L ||
                !hash.matches("[a-f0-9]{64}") ||
                !j.getString("commit").matches("[a-f0-9]{40}") ||
                !j.getString("apkUrl").equals(url())) throw new IOException("Invalid version");
        }
        String url() { return APK_BASE + "v" + version + "/miau-viagens.apk"; }
    }
    private static HttpURLConnection connect(String url) throws Exception {
        HttpURLConnection c = (HttpURLConnection)new URL(url).openConnection();
        c.setInstanceFollowRedirects(false); c.setConnectTimeout(8000); c.setReadTimeout(12000);
        c.setRequestProperty("Cache-Control", "no-cache"); c.setUseCaches(false);
        return c;
    }
    private Release manifest() throws Exception {
        HttpURLConnection c = connect(FEED);
        try {
            if (c.getResponseCode() != 200) throw new IOException("Feed");
            try (InputStream in = c.getInputStream(); ByteArrayOutputStream out = new ByteArrayOutputStream()) {
                byte[] buffer = new byte[2048]; int n;
                long start = System.nanoTime();
                while ((n = in.read(buffer)) != -1) {
                    if (out.size() + n > 16384 || System.nanoTime() - start > 20_000_000_000L)
                        throw new IOException("Feed size/time");
                    out.write(buffer, 0, n);
                }
                Release release = new Release(new JSONObject(out.toString(StandardCharsets.UTF_8.name())));
                requirePermanentSigner(installed());
                return release;
            }
        } finally { c.disconnect(); }
    }
    private static boolean allowed(URL u) {
        return "https".equals(u.getProtocol()) && u.getUserInfo() == null && u.getRef() == null &&
            (u.getPort() == -1 || u.getPort() == 443) &&
            (("github.com".equals(u.getHost()) && u.getPath().startsWith("/claralimasilva/miau-viagens/releases/download/")) ||
             "release-assets.githubusercontent.com".equals(u.getHost()) ||
             "objects.githubusercontent.com".equals(u.getHost()));
    }
    private void download(Release r, File file) throws Exception {
        URL url = new URL(r.url());
        for (int redirects = 0; redirects <= 4; redirects++) {
            if (!allowed(url)) throw new IOException("Unexpected host");
            HttpURLConnection c = connect(url.toString());
            try {
                int status = c.getResponseCode();
                if (status >= 300 && status < 400) {
                    String location = c.getHeaderField("Location");
                    if (location == null) throw new IOException("Redirect");
                    url = new URL(url, location);
                    continue;
                }
                long length = c.getContentLengthLong();
                if (status != 200 || length > MAX_APK) throw new IOException("Download");
                long size = 0, start = System.nanoTime();
                MessageDigest digest = MessageDigest.getInstance("SHA-256");
                try (InputStream in = c.getInputStream(); FileOutputStream out = new FileOutputStream(file)) {
                    byte[] bytes = new byte[65536]; int n; int last = -1;
                    while ((n = in.read(bytes)) != -1) {
                        size += n;
                        if (size > MAX_APK || System.nanoTime() - start > 300_000_000_000L)
                            throw new IOException("Download limit");
                        digest.update(bytes, 0, n); out.write(bytes, 0, n);
                        int percent = length > 0 ? (int)Math.min(100, size * 100 / length) : -1;
                        if (percent != last) {
                            last = percent;
                            final int value = percent;
                            activity.runOnUiThread(() -> {
                                if (!activity.isFinishing() && !activity.isDestroyed()) {
                                    try { channel.invokeMethod("progress", value); }
                                    catch (RuntimeException detached) { /* Old engine no longer receives progress. */ }
                                }
                            });
                        }
                    }
                    out.getFD().sync();
                }
                if (size == 0 || (length >= 0 && length != size) || !r.hash.equals(hex(digest.digest())))
                    throw new IOException("APK hash");
                return;
            } finally { c.disconnect(); }
        }
        throw new IOException("Too many redirects");
    }
    private void verify(Release r, File file) throws Exception {
        verify(r.version, r.code, file);
    }
    private void verify(String version, long versionCode, File file) throws Exception {
        PackageInfo installed = installed();
        PackageInfo apk = activity.getPackageManager().getPackageArchiveInfo(file.getPath(), signatureFlags());
        if (apk == null || !installed.packageName.equals(apk.packageName) ||
            !version.equals(apk.versionName) || code(apk) != versionCode || code(apk) <= code(installed) ||
            !PACKAGE.equals(apk.packageName) || !signatures(installed).equals(Collections.singleton(CERT)) ||
            !signatures(apk).equals(Collections.singleton(CERT))) {
            throw new IOException("APK identity");
        }
    }
}

