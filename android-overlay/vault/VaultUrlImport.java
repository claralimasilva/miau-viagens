package br.com.miau.viagens;

import java.io.IOException;
import java.io.InputStream;
import java.net.InetAddress;
import java.net.Proxy;
import java.net.UnknownHostException;
import java.util.List;
import java.util.concurrent.TimeUnit;
import okhttp3.Authenticator;
import okhttp3.CookieJar;
import okhttp3.Dns;
import okhttp3.HttpUrl;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.Response;
import okhttp3.ResponseBody;

/** Explicit direct-file import. No credentials, redirects, proxy or persistent plaintext. */
final class VaultUrlImport {
    private static final int HARD_MAX = 8 * 1024 * 1024;
    private static final int MAX_URL = 4096;

    private static final byte[] PDF = {'%', 'P', 'D', 'F', '-'};
    private static final byte[] JPEG = {(byte) 0xff, (byte) 0xd8, (byte) 0xff};
    private static final byte[] PNG = {
        (byte) 0x89, 'P', 'N', 'G', 13, 10, 26, 10
    };

    private VaultUrlImport() {}

    static HttpUrl checkedUrl(String value) throws IOException {
        if (value == null || value.length() > MAX_URL || !value.startsWith("https://") || value.matches("(?s).*[\\x00-\\x20\\x7f].*")) {
            throw new IOException("Use um link HTTPS direto.");
        }
        final HttpUrl url = HttpUrl.parse(value);
        // Restrict to the default HTTPS port, reject userinfo, fragments and single-label hosts.
        if (url == null || !url.isHttps() || url.port() != 443 ||
                !url.username().isEmpty() || !url.password().isEmpty() || url.fragment() != null ||
                (!url.host().contains(".") && !url.host().contains(":")) ||
                url.host().endsWith(".local") || url.host().endsWith(".localhost") ||
                url.host().endsWith(".internal")) {
            throw new IOException("Use um link HTTPS público direto.");
        }
        return url;
    }

    static boolean publicAddress(InetAddress address) {
        if (address.isAnyLocalAddress() || address.isLoopbackAddress() ||
                address.isLinkLocalAddress() || address.isSiteLocalAddress() ||
                address.isMulticastAddress()) return false;
        final byte[] b = address.getAddress();
        final int a = b[0] & 255, c = b[1] & 255;
        if (b.length == 4) {
            final int d = b[2] & 255;
            // Exclude non-global IPv4 (including shared address space, test networks
            // and the reserved IANA ranges). Conservative denial is intentional.
            return a != 0 && a != 10 && a != 127 && a < 224 &&
                !(a == 100 && c >= 64 && c <= 127) &&
                !(a == 169 && c == 254) &&
                !(a == 172 && c >= 16 && c <= 31) &&
                !(a == 192 && (c == 168 || (c == 0 && (d == 0 || d == 2)) ||
                    (c == 88 && d == 99))) &&
                !(a == 198 && (c == 18 || c == 19 || (c == 51 && d == 100))) &&
                !(a == 203 && c == 0 && d == 113);
        }
        // Accept global-unicast IPv6 only. Exclude protocol assignments, docs,
        // 6to4 and other IPv4-embedding mechanisms and benchmarking space.
        if (b.length != 16 || (a & 0xe0) != 0x20) return false;
        final int third = b[2] & 255, fourth = b[3] & 255;
        return !(a == 0x20 && c == 0x01 && (third < 2 ||
                (third == 0x0d && fourth == 0xb8))) &&
            !(a == 0x20 && c == 0x02) &&
            !(a == 0x3f && c == 0xff);
    }

    private static List<InetAddress> lookup(String host) throws UnknownHostException {
        final List<InetAddress> addresses = Dns.SYSTEM.lookup(host);
        if (addresses.isEmpty()) throw new UnknownHostException("Destino indisponível.");
        for (InetAddress address : addresses)
            if (!publicAddress(address)) throw new UnknownHostException("Destino não público.");
        return addresses;
    }

    // A separate client for the private flow excludes app auth, cookies and caches.
    private static final OkHttpClient CLIENT = new OkHttpClient.Builder()
        .dns(VaultUrlImport::lookup)
        .proxy(Proxy.NO_PROXY)
        .authenticator(Authenticator.NONE)
        .proxyAuthenticator(Authenticator.NONE)
        .cookieJar(CookieJar.NO_COOKIES)
        .followRedirects(false)
        .followSslRedirects(false)
        .retryOnConnectionFailure(false)
        .connectTimeout(10, TimeUnit.SECONDS)
        .readTimeout(15, TimeUnit.SECONDS)
        .callTimeout(45, TimeUnit.SECONDS)
        .build();

    static byte[] download(String input, int maxBytes) throws IOException {
        if (maxBytes <= 0 || maxBytes > HARD_MAX) throw new IOException("Limite inválido.");
        final HttpUrl url = checkedUrl(input);
        // Numeric hosts may bypass DNS in some client versions, so explicitly
        // enforce the same public-address check before requesting them.
        if (url.host().contains(":") || url.host().matches("[0-9.]+"))
            lookup(url.host());
        final Request request = new Request.Builder().url(url).get()
            .header("Accept", "application/pdf, image/jpeg, image/png, application/octet-stream")
            .header("Accept-Encoding", "identity")
            .build();
        try (Response response = CLIENT.newCall(request).execute()) {
            // Refuse all redirects. The user must supply a direct HTTPS file URL.
            if (response.code() != 200) throw new IOException("O link não retornou um arquivo direto.");
            final String encoding = response.header("Content-Encoding");
            if (encoding != null && !"identity".equalsIgnoreCase(encoding))
                throw new IOException("Codificação de arquivo não suportada.");
            final ResponseBody body = response.body();
            if (body == null) throw new IOException("Arquivo indisponível.");
            final String value = body.contentType() == null ? "" :
                body.contentType().type() + "/" + body.contentType().subtype();
            if (!"application/pdf".equalsIgnoreCase(value) &&
                    !"image/jpeg".equalsIgnoreCase(value) &&
                    !"image/png".equalsIgnoreCase(value) &&
                    !"application/octet-stream".equalsIgnoreCase(value))
                throw new IOException("Formato de arquivo não suportado.");
            final byte[] bytes = boundedRead(body.byteStream(), body.contentLength(), maxBytes);
            if (!matchesContent(bytes, value)) {
                java.util.Arrays.fill(bytes, (byte) 0);
                throw new IOException("Conteúdo incompatível com PDF, JPEG ou PNG.");
            }
            return bytes;
        }
    }

    static byte[] boundedRead(InputStream stream, long size, int maxBytes) throws IOException {
        if (maxBytes <= 0 || maxBytes > HARD_MAX || size == 0 || size > maxBytes)
            throw new IOException("Arquivo vazio ou maior que o limite.");
        final byte[] bytes = new byte[size > 0 ? (int) size : maxBytes];
        int count = 0;
        try {
            while (count < bytes.length) {
                final int n = stream.read(bytes, count, Math.min(8192, bytes.length - count));
                if (n == -1) break;
                if (n == 0) throw new IOException("Arquivo incompleto.");
                count += n;
            }
            if (count == bytes.length && stream.read() != -1)
                throw new IOException("Arquivo maior que o limite ou incompleto.");
            if (count == 0 || (size >= 0 && size != count))
                throw new IOException("Arquivo vazio ou incompleto.");
            return java.util.Arrays.copyOf(bytes, count);
        } finally {
            java.util.Arrays.fill(bytes, (byte) 0);
        }
    }

    private static boolean begins(byte[] bytes, byte[] prefix) {
        if (bytes.length < prefix.length) return false;
        for (int i = 0; i < prefix.length; i++)
            if (bytes[i] != prefix[i]) return false;
        return true;
    }

    static boolean matchesContent(byte[] bytes, String mime) {
        return (begins(bytes, PDF) && ("application/pdf".equalsIgnoreCase(mime) ||
                "application/octet-stream".equalsIgnoreCase(mime))) ||
            (begins(bytes, JPEG) && ("image/jpeg".equalsIgnoreCase(mime) ||
                "application/octet-stream".equalsIgnoreCase(mime))) ||
            (begins(bytes, PNG) && ("image/png".equalsIgnoreCase(mime) ||
                "application/octet-stream".equalsIgnoreCase(mime)));
    }
}
