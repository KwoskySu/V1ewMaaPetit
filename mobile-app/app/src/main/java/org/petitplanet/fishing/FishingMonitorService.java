package org.petitplanet.fishing;

import android.Manifest;
import android.annotation.SuppressLint;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.IBinder;

import androidx.core.app.NotificationCompat;
import androidx.core.content.ContextCompat;

import org.json.JSONObject;

import java.util.HashMap;
import java.util.HashSet;
import java.util.Map;
import java.util.Set;

public final class FishingMonitorService extends Service implements StatusHub.Listener {
    static final String START = "fish.START", UPDATE = "fish.UPDATE", NEXT = "fish.NEXT", STOP = "fish.STOP";
    static final String CHANNEL = "fishing-live-v1";
    private static final String ALERTS = "fishing-alerts-v1";
    private static final int LIVE = 100;
    private final Map<String, JSONObject> previous = new HashMap<>();
    private final Set<String> unavailable = new HashSet<>();
    private KeyStoreFile vault;
    private NotificationManager manager;
    static boolean running;
    private String previousText = "";
    private int alertId = 200;

    @Override public IBinder onBind(Intent intent) { return null; }

    static void channels(Context context) {
        NotificationManager m = context.getSystemService(NotificationManager.class);
        NotificationChannel live = new NotificationChannel(CHANNEL, "渔获常驻监控", NotificationManager.IMPORTANCE_LOW);
        live.setShowBadge(false);
        live.setDescription("显示正在监控的空间、今日数量和最近上鱼");
        m.createNotificationChannel(live);
        m.createNotificationChannel(new NotificationChannel(ALERTS, "稀有鱼与断线提醒", NotificationManager.IMPORTANCE_HIGH));
    }

    static boolean permitted(Context context) {
        NotificationManager nm = context.getSystemService(NotificationManager.class);
        return (Build.VERSION.SDK_INT < 33 ||
                ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED)
                && nm.areNotificationsEnabled() && nm.getNotificationChannel(CHANNEL) != null
                && nm.getNotificationChannel(CHANNEL).getImportance() != NotificationManager.IMPORTANCE_NONE;
    }

    @Override public void onCreate() {
        super.onCreate();
        manager = getSystemService(NotificationManager.class);
        channels(this);
    }

    @Override public int onStartCommand(Intent intent, int flags, int startId) {
        String action = intent == null ? STOP : intent.getAction();
        if (STOP.equals(action) || !permitted(this)) {
            finishMonitoring();
            return START_NOT_STICKY;
        }
        try {
            if (vault == null) vault = KeyStoreFile.get(this);
            if (vault.selected() == null) {
                finishMonitoring();
                return START_NOT_STICKY;
            }
            if (NEXT.equals(action)) vault.cycle();
            if (UPDATE.equals(action)) previousText = "";
            if (!running) {
                Notification initial = build(vault.selected());
                if (Build.VERSION.SDK_INT >= 29) startForeground(LIVE, initial, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC);
                else startForeground(LIVE, initial);
                running = true;
                StatusHub.listen(vault, this);
            }
            StatusHub.announce();
            StatusHub.refresh();
        } catch (Exception error) {
            finishMonitoring();
        }
        return START_NOT_STICKY;
    }

    private PendingIntent action(String action, int code) {
        Intent intent = new Intent(this, FishingMonitorService.class).setAction(action);
        return PendingIntent.getService(this, code, intent, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
    }

    private PendingIntent open() {
        Intent intent = new Intent(this, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        return PendingIntent.getActivity(this, 10, intent, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
    }

    private static String compactName(String label) {
        return label.codePointCount(0, label.length()) <= 9 ? label : label.substring(0, label.offsetByCodePoints(0, 8)) + "…";
    }

    private Notification build(KeyStoreFile.Space active) {
        JSONObject d = StatusHub.status(active);
        String title = compactName(active.title()) + " · " + (d == null ? StatusHub.error(active) : DashboardApi.mode(d));
        String brief = d == null ? "等待同步，可点按立即刷新" : "今日 " + DashboardApi.count(d, "todayCatches")
                + " 尾  ·  " + DashboardApi.rate(d) + " 尾/时  ·  " + DashboardApi.fish(d);
        StringBuilder body = new StringBuilder(brief);
        if (d != null) {
            body.append("\n时长 ").append(DashboardApi.duration(d.optLong("durationSecs", 0)))
                .append("  ·  累计 ").append(DashboardApi.count(d, "totalCatches")).append(" 尾")
                .append("\n距上鱼 ").append(DashboardApi.duration(d.optLong("secondsSinceLastCatch", -1)))
                .append("  ·  第 ").append(DashboardApi.count(d, "lastCastNo")).append(" 竿")
                .append("\n直卖 ").append(DashboardApi.count(d, "estimatedIncomeDirect"))
                .append("  ·  鱼汤 ").append(DashboardApi.count(d, "estimatedIncomeSoup"));
        }
        int more = 0;
        for (KeyStoreFile.Space item : vault.list()) {
            if (item.id.equals(active.id)) continue;
            if (++more > 4) continue;
            JSONObject other = StatusHub.status(item);
            body.append("\n").append(compactName(item.title())).append(" · ");
            if (other == null) body.append(StatusHub.error(item));
            else body.append(DashboardApi.mode(other)).append(" · 今日 ")
                    .append(DashboardApi.count(other, "todayCatches")).append(" 尾");
        }
        if (more > 4) body.append("\n还有 ").append(more - 4).append(" 个空间，点按查看全部");
        previousText = title + "\n" + body;
        return new NotificationCompat.Builder(this, CHANNEL)
                .setSmallIcon(R.drawable.stat_notify_yunguo).setColor(0xffcf631f).setOngoing(true)
                .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
                .setOnlyAlertOnce(true).setSilent(true).setCategory(NotificationCompat.CATEGORY_STATUS)
                .setVisibility(NotificationCompat.VISIBILITY_PRIVATE).setShowWhen(false)
                .setContentIntent(open()).setContentTitle(title).setContentText(brief)
                .setStyle(new NotificationCompat.BigTextStyle().bigText(body))
                .addAction(R.drawable.stat_notify_yunguo, "立即刷新", action(UPDATE, 11))
                .addAction(R.drawable.stat_notify_yunguo, "切换秘钥", action(NEXT, 12))
                .addAction(R.drawable.stat_notify_yunguo, "停止监控", action(STOP, 13))
                .build();
    }

    @SuppressLint("MissingPermission")
    private void alert(String title, String text) {
        if (!permitted(this)) return;
        manager.notify(alertId++, new NotificationCompat.Builder(this, ALERTS)
                .setSmallIcon(R.drawable.stat_notify_yunguo).setColor(0xffd99326).setAutoCancel(true)
                .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                .setContentTitle(title).setContentText(text).setContentIntent(open()).build());
    }

    private void observe(KeyStoreFile.Space space) {
        JSONObject d = StatusHub.status(space);
        if (d == null) {
            if (!"正在连接".equals(StatusHub.error(space)) && unavailable.add(space.id)) {
                alert(space.title(), StatusHub.error(space));
            }
            return;
        }
        unavailable.remove(space.id);
        JSONObject old = previous.put(space.id, d);
        if (old == null || old == d) return;
        String stamp = d.optString("lastFishTime", "");
        if (!d.isNull("lastFishTime") && !stamp.isEmpty()
                && (!stamp.equals(old.optString("lastFishTime", "")) || d.optLong("lastCastNo") != old.optLong("lastCastNo"))
                && (d.optBoolean("lastFishRadiant") || "gold".equals(d.optString("lastFishRarity")))) {
            alert(space.title() + " · 稀有上鱼", DashboardApi.fish(d) + " · 第 " + d.optInt("lastCastNo") + " 竿");
        }
        if (old.optBoolean("online") && !d.optBoolean("online")) {
            alert(space.title() + " · 同步离线", "请检查 MaaPetit 和电脑采集状态。");
        } else if (!d.isNull("lastErrorId") && !d.optString("lastErrorId").equals(old.optString("lastErrorId"))) {
            alert(space.title() + " · 运行异常", "发现新的错误记录，请打开看板查看实时日志。");
        }
    }

    @Override @SuppressLint("MissingPermission")
    public void changed() {
        if (!running) return;
        KeyStoreFile.Space active = vault.selected();
        if (active == null || !permitted(this)) {
            finishMonitoring();
            return;
        }
        Set<String> ids = new HashSet<>();
        for (KeyStoreFile.Space item : vault.list()) {
            ids.add(item.id);
            observe(item);
        }
        previous.keySet().retainAll(ids);
        unavailable.retainAll(ids);
        String old = previousText;
        Notification current = build(active);
        if (!old.equals(previousText)) manager.notify(LIVE, current);
    }

    private void finishMonitoring() {
        running = false;
        StatusHub.unlisten(this);
        stopForeground(STOP_FOREGROUND_REMOVE);
        stopSelf();
    }

    @Override public void onTimeout(int startId, int type) {
        finishMonitoring();
        alert("渔获监控已暂停", "系统后台同步时限已到，请返回应用按需重新开启。");
    }

    @Override public void onDestroy() {
        running = false;
        StatusHub.unlisten(this);
        StatusHub.announce();
        super.onDestroy();
    }
}
