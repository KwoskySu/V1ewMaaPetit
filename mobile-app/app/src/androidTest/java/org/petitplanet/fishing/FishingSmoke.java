package org.petitplanet.fishing;

import android.app.Activity;
import android.app.Instrumentation;
import android.app.Notification;
import android.app.NotificationManager;
import android.content.Context;
import android.content.Intent;
import android.os.Build;
import android.os.Bundle;
import android.os.SystemClock;
import android.service.notification.StatusBarNotification;
import android.util.Base64;
import org.json.JSONObject;
import java.io.ByteArrayInputStream;
import java.security.KeyStore;
import java.security.cert.CertificateFactory;
import javax.net.ssl.HttpsURLConnection;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLSocketFactory;
import javax.net.ssl.TrustManagerFactory;

/** A separate instrumentation APK, restricted to an empty, disposable emulator. */
public final class FishingSmoke extends Instrumentation {
    private Bundle config;
    private NotificationManager manager;

    @Override public void onCreate(Bundle args) {
        super.onCreate(args);
        config = args;
        start();
    }

    private void check(boolean valid, String detail) {
        if (!valid) throw new AssertionError(detail);
    }

    private Notification waitFor(String part, boolean main) {
        long until = SystemClock.elapsedRealtime() + 18000;
        while (SystemClock.elapsedRealtime() < until) {
            for (StatusBarNotification entry : manager.getActiveNotifications()) {
                if (main != (entry.getId() == 100)) continue;
                Notification note = entry.getNotification();
                String content = note.extras.getCharSequence(Notification.EXTRA_TITLE) + " " +
                        note.extras.getCharSequence(Notification.EXTRA_TEXT) + " " +
                        note.extras.getCharSequence(Notification.EXTRA_BIG_TEXT);
                if (part.startsWith("Test-") ? note.extras.getString(Notification.EXTRA_TITLE, "").contains(part)
                        : content.contains(part)) return note;
            }
            SystemClock.sleep(150);
        }
        throw new AssertionError("Missing notification field: " + part);
    }

    @Override public void onStart() {
        Bundle report = new Bundle();
        SSLSocketFactory original = HttpsURLConnection.getDefaultSSLSocketFactory();
        java.net.ProxySelector originalSelector = java.net.ProxySelector.getDefault();
        int result = Activity.RESULT_CANCELED;
        try {
            Context target = getTargetContext();
            check("ranchu".equals(Build.HARDWARE) || Build.MODEL.contains("sdk_gphone"), "Emulator required");
            // Process-only test sentinel. System proxy settings are never touched.
            java.net.ProxySelector.setDefault(new java.net.ProxySelector() {
                @Override public java.util.List<java.net.Proxy> select(java.net.URI uri) {
                    return java.util.Collections.singletonList(new java.net.Proxy(java.net.Proxy.Type.HTTP,
                            new java.net.InetSocketAddress("127.0.0.1", 1)));
                }
                @Override public void connectFailed(java.net.URI uri, java.net.SocketAddress addr, java.io.IOException ex) { }
            });
            check(DashboardApi.normalize(DashboardApi.DEFAULT).equals("https://fish.example.invalid/fishing"),
                    "Unexpected base address");
            if ("yes".equals(config.getString("checkPublic"))) {
                long start = SystemClock.elapsedRealtime();
                JSONObject files = DashboardApi.send(DashboardApi.DEFAULT, "", "downloads", false);
                check(files.has("android") && files.has("windows"), "Public API incomplete");
                report.putLong("publicMs", SystemClock.elapsedRealtime() - start);
            }
            String site = "https://127.0.0.1:" + Integer.parseInt(config.getString("port")) + "/fishing";
            byte[] cert = Base64.decode(config.getString("certificate"), Base64.URL_SAFE);
            KeyStore pinned = KeyStore.getInstance(KeyStore.getDefaultType());
            pinned.load(null);
            pinned.setCertificateEntry("isolated", CertificateFactory.getInstance("X.509")
                    .generateCertificate(new ByteArrayInputStream(cert)));
            TrustManagerFactory verifier = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm());
            verifier.init(pinned);
            SSLContext tls = SSLContext.getInstance("TLS");
            tls.init(null, verifier.getTrustManagers(), null);
            HttpsURLConnection.setDefaultSSLSocketFactory(tls.getSocketFactory());
            KeyStoreFile vault = KeyStoreFile.get(target);
            check(vault.list().isEmpty(), "An empty test profile is required");
            manager = target.getSystemService(NotificationManager.class);
            for (String key : new String[]{"a", "b"}) {
                String token = config.getString(key);
                JSONObject info = DashboardApi.verify(site, token);
                vault.save(null, site, token, info.getString("keyId"), info.getString("label"), "");
                check(!target.getSharedPreferences("secured_spaces", Context.MODE_PRIVATE)
                        .getString("payload","").contains(token), "Secret in clear");
            }
            check(vault.list().size() == 2, "Missing profile");
            String link = DashboardApi.link(vault.selected()).toString();
            check(link.contains("#ticket=") && !link.contains(vault.selected().token), "Wrong browser credential");
            Activity screen = startActivitySync(new Intent(target, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            waitForIdleSync();
            check(FishingMonitorService.permitted(target), "No notification permission");
            runOnMainSync(() -> screen.startForegroundService(
                    new Intent(target, FishingMonitorService.class).setAction(FishingMonitorService.START)));
            Notification note = waitFor("24 尾", true);
            check(note.actions != null && note.actions.length == 3, "Missing actions");
            check((note.flags & Notification.FLAG_ONGOING_EVENT) != 0, "Not ongoing");
            waitFor("12 尾", true);
            waitFor("金球鲀", true);
            waitFor("鱼汤", true);
            note.actions[1].actionIntent.send();
            waitFor("Test-A", true);
            check(vault.selected().label.equals("Test-A"), "Switch failed");
            DashboardApi.send(site, config.getString("a"), "test/next", true);
            note.actions[0].actionIntent.send();
            waitFor("稀有上鱼", false);
            DashboardApi.send(site, config.getString("a"), "test/offline", true);
            note.actions[0].actionIntent.send();
            waitFor("同步离线", false);
            note.actions[2].actionIntent.send();
            long end = SystemClock.elapsedRealtime() + 4000;
            while (FishingMonitorService.running && SystemClock.elapsedRealtime() < end) SystemClock.sleep(100);
            check(!FishingMonitorService.running, "Service still running");
            runOnMainSync(screen::finish);
            for (KeyStoreFile.Space item : vault.list()) vault.remove(item);
            manager.cancelAll();
            report.putString("result", "PASS: direct despite unusable test proxy, TLS, two encrypted profiles, dashboard ticket, activity, live notification, switch, refresh, rare and offline alerts, stop");
            result = Activity.RESULT_OK;
        } catch (Throwable ex) {
            report.putString("failure", ex instanceof AssertionError ? ex.getMessage() :
                    ex.getClass().getSimpleName() + " at " + ex.getStackTrace()[0]);
        } finally {
            java.net.ProxySelector.setDefault(originalSelector);
            HttpsURLConnection.setDefaultSSLSocketFactory(original);
            finish(result, report);
        }
    }
}
