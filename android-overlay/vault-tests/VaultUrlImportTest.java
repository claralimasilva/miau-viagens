package br.com.miau.viagens;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.net.InetAddress;
import java.util.Arrays;

public final class VaultUrlImportTest {
    @org.junit.Test public void publicHttpsContract() throws Exception { main(new String[0]); }
    interface Action { void run() throws Exception; }

    private static void check(boolean value) {
        if (!value) throw new AssertionError();
    }

    private static void reject(Action action) throws Exception {
        try { action.run(); } catch (IOException expected) { return; }
        throw new AssertionError("Expected rejection");
    }

    public static void main(String[] args) throws Exception {
        for (String value : new String[] {
            "http://example.com/file.pdf", "file:///etc/passwd",
            "https://user:password@example.com/file.pdf",
            "https://example.com:8443/file.pdf", "https://example.com/file.pdf#x",
            "https://local", "https://foo.local/file.pdf", "https://foo.internal/test",
            "https://example.com/hello world.pdf"
        }) reject(() -> VaultUrlImport.checkedUrl(value));
        check(VaultUrlImport.checkedUrl("https://example.com/a.pdf?ticket=abc").isHttps());
        for (String value : new String[] {
            "0.0.0.0", "10.1.2.3", "100.64.1.1", "127.0.0.1",
            "169.254.169.254", "172.16.0.1", "192.168.1.1", "192.0.2.1",
            "198.18.0.1", "198.51.100.1", "203.0.113.1", "224.0.0.1",
            "::", "::1", "::ffff:127.0.0.1", "fc00::1", "fe80::1",
            "2001:db8::1", "2002::1", "3fff::1"
        }) check(!VaultUrlImport.publicAddress(InetAddress.getByName(value)));
        check(VaultUrlImport.publicAddress(InetAddress.getByName("8.8.8.8")));
        check(VaultUrlImport.publicAddress(InetAddress.getByName("2606:4700::1111")));
        byte[] pdf = "%PDF-1.7".getBytes(java.nio.charset.StandardCharsets.US_ASCII);
        check(VaultUrlImport.matchesContent(pdf, "application/pdf"));
        check(VaultUrlImport.matchesContent(pdf, "application/octet-stream"));
        check(!VaultUrlImport.matchesContent(pdf, "image/jpeg"));
        check(!VaultUrlImport.matchesContent("<html>".getBytes(), "application/pdf"));
        check(Arrays.equals(pdf, VaultUrlImport.boundedRead(new ByteArrayInputStream(pdf), -1, 20)));
        check(Arrays.equals(pdf, VaultUrlImport.boundedRead(new ByteArrayInputStream(pdf), pdf.length, pdf.length)));
        reject(() -> VaultUrlImport.boundedRead(new ByteArrayInputStream(pdf), -1, 3));
        reject(() -> VaultUrlImport.boundedRead(new ByteArrayInputStream(pdf), 3, 20));
        reject(() -> VaultUrlImport.boundedRead(new ByteArrayInputStream(pdf), 12, 20));
        reject(() -> VaultUrlImport.boundedRead(new ByteArrayInputStream(new byte[0]), -1, 20));
        System.out.println("VaultUrlImport synthetic contract passed.");
    }
}
