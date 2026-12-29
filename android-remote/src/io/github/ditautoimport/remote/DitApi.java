package io.github.ditautoimport.remote;

import android.os.Handler;
import android.os.Looper;

import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.NetworkInterface;
import java.net.SocketTimeoutException;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Enumeration;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicBoolean;

/**
 * Minimal HTTP JSON client for the DIT LAN remote service.
 * - All calls run on a single-thread executor (strict FIFO order for commands).
 * - POST commands NEVER auto-retry on network failure (prevents accidental double-toggle).
 * - Connection: close so the socket closes cleanly per response.
 */
public class DitApi {
    public interface StatusCallback {
        void onStatus(JSONObject json);

        void onError(String message, boolean authError);
    }

    public interface ScanCallback {
        void onCandidate(String baseUrl);

        void onDone(int testedCount, int foundCount);
    }

    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService serial = Executors.newSingleThreadExecutor();
    private final ExecutorService scanPool = Executors.newFixedThreadPool(32);
    private final AtomicBoolean scanning = new AtomicBoolean(false);

    public volatile String baseUrl = "";
    public volatile String pin = "";

    private static String readAll(InputStream in) throws Exception {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        byte[] buf = new byte[8192];
        int n;
        while ((n = in.read(buf)) != -1) {
            out.write(buf, 0, n);
        }
        return new String(out.toByteArray(), StandardCharsets.UTF_8);
    }

    private String execute(String method, String path, String body) throws Exception {
        String root = baseUrl;
        if (root.endsWith("/")) root = root.substring(0, root.length() - 1);
        HttpURLConnection conn = null;
        try {
            conn = (HttpURLConnection) new URL(root + path).openConnection();
            conn.setRequestMethod(method);
            conn.setConnectTimeout(1800);
            conn.setReadTimeout(2500);
            conn.setInstanceFollowRedirects(false);
            conn.setRequestProperty("Connection", "close");
            conn.setRequestProperty("X-DIT-Token", pin);
            conn.setRequestProperty("Accept", "application/json");
            if (body != null) {
                byte[] bytes = body.getBytes(StandardCharsets.UTF_8);
                conn.setDoOutput(true);
                conn.setRequestProperty("Content-Type", "application/json; charset=utf-8");
                conn.setFixedLengthStreamingMode(bytes.length);
                OutputStream os = conn.getOutputStream();
                os.write(bytes);
                os.close();
            }
            int code = conn.getResponseCode();
            String text = readAll(code >= 400 ? conn.getErrorStream() : conn.getInputStream());
            if (code == 401) throw new SecurityException("PIN 错误");
            if (code != 200) throw new Exception("HTTP " + code + " " + text);
            return text;
        } finally {
            if (conn != null) conn.disconnect();
        }
    }

    public void fetchStatus(final StatusCallback cb) {
        serial.execute(() -> {
            try {
                JSONObject json = new JSONObject(execute("GET", "/api/status", null));
                main.post(() -> cb.onStatus(json));
            } catch (final SecurityException e) {
                main.post(() -> cb.onError("PIN 不正确，请核对 Mac 菜单栏显示的 PIN", true));
            } catch (final Exception e) {
                main.post(() -> cb.onError(e.getMessage() == null ? "连接失败" : e.getMessage(), false));
            }
        });
    }

    public void sendCommand(JSONObject body, final StatusCallback cb) {
        final String payload = body.toString();
        serial.execute(() -> {
            try {
                JSONObject json = new JSONObject(execute("POST", "/api/command", payload));
                main.post(() -> cb.onStatus(json));
            } catch (final SecurityException e) {
                main.post(() -> cb.onError("PIN 不正确", true));
            } catch (final Exception e) {
                main.post(() -> cb.onError("指令未确认：" + (e.getMessage() == null ? "网络超时" : e.getMessage()), false));
            }
        });
    }

    public void pingUrlAsync(final String candidate, final StatusCallback cb) {
        scanPool.execute(() -> {
            HttpURLConnection conn = null;
            try {
                conn = (HttpURLConnection) new URL(candidate + "/api/ping").openConnection();
                conn.setConnectTimeout(600);
                conn.setReadTimeout(700);
                conn.setRequestProperty("Connection", "close");
                int code = conn.getResponseCode();
                if (code == 200) {
                    String s = readAll(conn.getInputStream());
                    JSONObject o = new JSONObject(s);
                    if (o.optBoolean("ok", false) && "DITAutoImport".equals(o.optString("app"))) {
                        main.post(() -> cb.onStatus(o));
                        return;
                    }
                }
                main.post(() -> cb.onError("不是 DIT 服务", false));
            } catch (Exception e) {
                main.post(() -> cb.onError("无响应", false));
            } finally {
                if (conn != null) conn.disconnect();
            }
        });
    }

    /** Scans local /24 subnets for a Mac running DIT remote service on port 47832. */
    public void scanSubnets(int port, final ScanCallback cb) {
        if (!scanning.compareAndSet(false, true)) return;
        Thread t = new Thread(() -> {
            List<String> prefixes = localSubnetPrefixes();
            List<String> allHosts = new ArrayList<>();
            Set<String> seen = new LinkedHashSet<>();
            for (String prefix : prefixes) {
                for (int i = 1; i <= 254; i++) {
                    String ip = prefix + "." + i;
                    if (seen.add(ip)) allHosts.add(ip);
                }
            }
            final int total = allHosts.size();
            final AtomicBoolean finished = new AtomicBoolean(false);
            final int[] foundCount = {0};
            final List<Thread> waitList = Collections.synchronizedList(new ArrayList<>());
            for (final String ip : allHosts) {
                Thread worker = new Thread(() -> {
                    HttpURLConnection conn = null;
                    try {
                        String candidate = "http://" + ip + ":" + port;
                        conn = (HttpURLConnection) new URL(candidate + "/api/ping").openConnection();
                        conn.setConnectTimeout(450);
                        conn.setReadTimeout(600);
                        conn.setRequestProperty("Connection", "close");
                        if (conn.getResponseCode() == 200) {
                            JSONObject o = new JSONObject(readAll(conn.getInputStream()));
                            if (o.optBoolean("ok", false) && "DITAutoImport".equals(o.optString("app"))) {
                                synchronized (foundCount) { foundCount[0]++; }
                                main.post(() -> cb.onCandidate(candidate));
                            }
                        }
                    } catch (Exception ignored) {
                    } finally {
                        if (conn != null) conn.disconnect();
                    }
                });
                worker.setDaemon(true);
                synchronized (waitList) { waitList.add(worker); }
                worker.start();
                if (waitList.size() >= 40) {
                    Thread first = waitList.remove(0);
                    try { first.join(1500); } catch (InterruptedException ignored) { }
                }
            }
            for (Thread w : waitList) {
                try { w.join(2000); } catch (InterruptedException ignored) { }
            }
            scanning.set(false);
            final int found = foundCount[0];
            main.post(() -> cb.onDone(total, found));
        });
        t.setDaemon(true);
        t.start();
    }

    private List<String> localSubnetPrefixes() {
        Set<String> prefixes = new LinkedHashSet<>();
        try {
            Enumeration<NetworkInterface> ifs = NetworkInterface.getNetworkInterfaces();
            if (ifs != null) {
                for (NetworkInterface ni : Collections.list(ifs)) {
                    if (!ni.isUp() || ni.isLoopback()) continue;
                    for (InetAddress addr : Collections.list(ni.getInetAddresses())) {
                        if (addr instanceof Inet4Address) {
                            String s = addr.getHostAddress();
                            if (s == null || s.startsWith("169.254.")) continue;
                            int lastDot = s.lastIndexOf('.');
                            if (lastDot > 0) prefixes.add(s.substring(0, lastDot));
                        }
                    }
                }
            }
        } catch (Exception ignored) { }
        if (prefixes.isEmpty()) prefixes.add("192.168.1");
        return new ArrayList<>(prefixes);
    }
}
