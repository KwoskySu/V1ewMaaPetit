package org.petitplanet.fishing;

import android.net.Uri;

import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.Proxy;
import java.net.URI;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.Locale;

import javax.net.ssl.HttpsURLConnection;

final class DashboardApi {
    static final String DEFAULT = "https://fish.example.invalid";

    static final class Failure extends IOException {
        Failure(String message) { super(message); }
    }

    static String normalize(String input) throws Failure {
        try {
            URI u = new URI(input.trim().replaceAll("/+$", ""));
            if (!"https".equalsIgnoreCase(u.getScheme()) || u.getHost() == null || u.getRawUserInfo() != null
                    || u.getRawQuery() != null || u.getRawFragment() != null || u.getPort() > 65535 || u.getPort() == 0)
                throw new IllegalArgumentException();
            if (u.getPath().isEmpty())
                return u.toASCIIString() + "/fishing";
            return u.toASCIIString();
        } catch (Exception ex) {
            throw new Failure("请填写有效的 HTTPS 看板地址");
        }
    }

    static JSONObject send(String site, String secret, String path, boolean post) throws Exception {
        try {
            return exchange(site, secret, path, post);
        } catch (java.net.SocketTimeoutException | java.net.ConnectException | java.io.EOFException first) {
            // Only reissue a read. Never replay login, verification or one-use tickets.
            if (post) throw first;
            return exchange(site, secret, path, false);
        }
    }

    private static JSONObject exchange(String site, String secret, String path, boolean post) throws Exception {
        URL url = new URL(normalize(site) + "/api/" + path);
        HttpsURLConnection c = (HttpsURLConnection) url.openConnection(Proxy.NO_PROXY);
        try {
            c.setUseCaches(false);
            c.setInstanceFollowRedirects(false);
            c.setRequestMethod(post ? "POST" : "GET");
            c.setConnectTimeout(4500);
            c.setReadTimeout(6000);
            c.setRequestProperty("Accept", "application/json");
            c.setRequestProperty("Authorization", "Bearer " + secret);
            if (post) {
                c.setDoOutput(true);
                c.setRequestProperty("Content-Type", "application/json");
                c.setFixedLengthStreamingMode(2);
                try (java.io.OutputStream out = c.getOutputStream()) {
                    out.write(new byte[] {123, 125});
                }
            }
            int code = c.getResponseCode();
            if (code == 401 || code == 403) throw new Failure("秘钥已失效或没有查看权限");
            if (code == 429) throw new Failure("尝试过于频繁，请稍后重试");
            if (code != 200) throw new Failure("服务器返回 " + code);
            try (InputStream in = c.getInputStream(); ByteArrayOutputStream out = new ByteArrayOutputStream()) {
                byte[] bytes = new byte[4096];
                int n;
                while ((n = in.read(bytes)) != -1) {
                    if (out.size() + n > 131072) throw new IOException();
                    out.write(bytes, 0, n);
                }
                return new JSONObject(new String(out.toByteArray(), StandardCharsets.UTF_8));
            }
        } finally {
            c.disconnect();
        }
    }

    static JSONObject verify(String site, String token) throws Exception {
        if (!token.matches("[!-~]{1,256}")) throw new Failure("请检查秘钥格式");
        JSONObject info = send(site, token, "auth/verify", true);
        if (!info.optBoolean("valid") || !info.optBoolean("canView")) throw new Failure("需要允许查看的秘钥");
        return info;
    }

    static Uri link(KeyStoreFile.Space s) throws Exception {
        String ticket = send(s.site, s.token, "auth/web-ticket", true).getString("ticket");
        return Uri.parse(s.site + "/connect#ticket=" + Uri.encode(ticket));
    }

    static String mode(JSONObject data) {
        if (!data.optBoolean("online")) return "离线";
        if (!data.optBoolean("running")) return "在线待机";
        switch (data.optString("mode")) {
            case "fixed": return "定点钓鱼";
            case "coastal": return "海岸巡逻";
            case "bazaar":
            case "bazaar_bridge": return "星空街市";
            case "assist": return "常驻辅助";
            default: return "挂机中";
        }
    }

    static String count(JSONObject d, String field) {
        return d.isNull(field) ? "—" : String.format(Locale.CHINA, "%,d", d.optLong(field));
    }

    static String rate(JSONObject d) {
        return d.isNull("catchesPerHour") ? "—" :
                String.format(Locale.CHINA, "%.1f", d.optDouble("catchesPerHour"));
    }

    static String fish(JSONObject d) {
        if (d.isNull("lastFish") || d.optString("lastFish").isEmpty()) return "暂无上鱼";
        return (d.optBoolean("lastFishRadiant") ? "焕彩 · " :
                "gold".equals(d.optString("lastFishRarity")) ? "金 · " :
                "purple".equals(d.optString("lastFishRarity")) ? "紫 · " : "") + d.optString("lastFish");
    }

    static String duration(long seconds) {
        if (seconds < 0) return "—";
        if (seconds < 60) return seconds + " 秒";
        if (seconds < 3600) return (seconds / 60) + " 分 " + (seconds % 60) + " 秒";
        return seconds / 3600 + " 小时 " + (seconds / 60 % 60) + " 分";
    }
}
