package org.petitplanet.fishing;

import android.Manifest;
import android.annotation.SuppressLint;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.PackageManager;
import android.content.pm.ServiceInfo;
import android.graphics.drawable.Icon;
import android.net.ConnectivityManager;
import android.net.Network;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.PowerManager;
import java.util.HashMap;
import java.util.Map;

public final class FishingMonitorService extends Service {
    static final String START="fish.START", UPDATE="fish.UPDATE", NEXT="fish.NEXT", STOP="fish.STOP";
    static final String PICK="fish.SELECT.", RESTORE="fish.PACKAGE_REPLACED";
    static final String CHANNEL="fishing-live-v1", ALERTS="fishing-alerts-v1";
    // Use a new notification identity without discarding the user's channel preferences.
    static final int LIVE=0x595501;
    private static final int PREVIOUS_LIVE=100;
    private int sequence=0x595600;
    private PlanetApp app;
    private NotificationManager manager;
    private NotificationCard layout;
    private boolean started;
    private PowerManager.WakeLock transfer;
    private long lastLive;

    // Only cover active, user-enabled, real-time monitoring while the display
    // is off. With no fresh syncs this lease expires on its own. Never light
    // the screen or restart a service after Android's dataSync timeout.
    private void syncPower(){
        boolean active=started && Boolean.TRUE.equals(app.latest.get("realtime")) &&
            Boolean.TRUE.equals(app.latest.get("activeSync")) &&
            !getSystemService(PowerManager.class).isInteractive() &&
            android.os.SystemClock.elapsedRealtime()-lastLive<35000;
        if(transfer==null)return;
        if(active)transfer.acquire(45000L);
        else if(transfer.isHeld())transfer.release();
    }
    private final Handler main=new Handler(Looper.getMainLooper());
    private final Runnable refresh=()->{
        if(started && app.monitor==this)app.event("networkChanged");
    };
    private void refreshSoon(){
        main.removeCallbacks(refresh);
        main.postDelayed(refresh,150);
    }
    private final ConnectivityManager.NetworkCallback network=new ConnectivityManager.NetworkCallback(){
        @Override public void onAvailable(Network n){refreshSoon();}
        @Override public void onLost(Network n){refreshSoon();}
    };
    private final BroadcastReceiver wake=new BroadcastReceiver(){
        @Override public void onReceive(Context context, Intent intent){
            syncPower();
            if(Intent.ACTION_SCREEN_OFF.equals(intent.getAction()))return;
            if(!getSystemService(PowerManager.class).isDeviceIdleMode())refreshSoon();
        }
    };
    private boolean listening, watchingPower;
    private void listen(){
        try{
            getSystemService(ConnectivityManager.class).registerDefaultNetworkCallback(network,main);
            listening=true;
        }catch(RuntimeException ignored){ /* The Dart connection retries independently. */ }
        IntentFilter filter=new IntentFilter(Intent.ACTION_SCREEN_ON);
        filter.addAction(Intent.ACTION_SCREEN_OFF);
        filter.addAction(PowerManager.ACTION_DEVICE_IDLE_MODE_CHANGED);
        try{
            if(Build.VERSION.SDK_INT>=33)registerReceiver(wake,filter,Context.RECEIVER_NOT_EXPORTED);
            else registerReceiver(wake,filter);
            watchingPower=true;
        }catch(RuntimeException ignored){ /* Optional wake-up hint. */ }
    }
    @Override public IBinder onBind(Intent intent) { return null; }

    static void channels(Context c) {
        NotificationManager nm=c.getSystemService(NotificationManager.class);
        // Discard only a retired monitor card left behind by an in-place upgrade.
        nm.cancel(PREVIOUS_LIVE);
        NotificationChannel live=new NotificationChannel(CHANNEL,"渔获常驻监控",NotificationManager.IMPORTANCE_LOW);
        live.setShowBadge(false);
        live.setDescription("在通知栏显示已选择的实时渔获指标");
        nm.createNotificationChannel(live);
        nm.createNotificationChannel(new NotificationChannel(ALERTS,"钓鱼任务、稀有鱼与断线提醒",NotificationManager.IMPORTANCE_HIGH));
    }
    static boolean permitted(Context c) {
        NotificationManager nm=c.getSystemService(NotificationManager.class);
        return (Build.VERSION.SDK_INT<33 || c.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)==PackageManager.PERMISSION_GRANTED)
            && nm.areNotificationsEnabled() && nm.getNotificationChannel(CHANNEL)!=null
            && nm.getNotificationChannel(CHANNEL).getImportance()!=NotificationManager.IMPORTANCE_NONE;
    }
    @Override public void onCreate() {
        super.onCreate();
        app=(PlanetApp)getApplication();
        manager=getSystemService(NotificationManager.class);
        layout=new NotificationCard(this);
        transfer=getSystemService(PowerManager.class).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK,
                "V1ewMaaPetit:FishingMonitorService");
        transfer.setReferenceCounted(false);
    }
    @Override public int onStartCommand(Intent intent,int flags,int id) {
        boolean restoring=intent==null || RESTORE.equals(intent.getAction());
        String op=intent==null?START:intent.getAction();
        if(STOP.equals(op))app.rememberMonitor(false);
        if(op==null || STOP.equals(op) || (restoring && !app.mayResumeInBackground()) ||
                (!started && !START.equals(op) && !restoring) || !permitted(this)) {
            finishMonitoring();
            return START_NOT_STICKY;
        }
        try {
            if(!started){
                if(restoring || app.latest.isEmpty()){
                    Map<String,String> loading=new HashMap<>();
                    loading.put("title","V1ewMaaPetit");
                    loading.put("brief","正在恢复各账号监听");
                    loading.put("body","正在恢复各账号监听");
                    app.latest=loading;
                }
                if(Build.VERSION.SDK_INT>=29) startForeground(LIVE,build(),ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC);
                else startForeground(LIVE,build());
                started=true;
                app.monitor=this;
                app.rememberMonitor(true);
                listen();
                // The upgrade receiver has no Activity. Start the Dart isolate
                // after the loading notification and restore profiles locally.
                if(restoring || app.screen==null)app.engine();
                app.event("started");
            }
            if(UPDATE.equals(op)) app.event("refresh");
            else if(NEXT.equals(op)) app.event("next");
            else if(op.startsWith(PICK)) app.event("space:"+op.substring(PICK.length()));
            else update();
        }catch(RuntimeException ex){
            if(restoring)app.waitForForeground();
            finishMonitoring();return START_NOT_STICKY;
        }
        return START_STICKY;
    }

    private PendingIntent command(String op,int code) {
        return PendingIntent.getService(this,code,new Intent(this,FishingMonitorService.class).setAction(op),
                PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
    }
    private PendingIntent open() {
        Intent i=new Intent(this,MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP|Intent.FLAG_ACTIVITY_CLEAR_TOP);
        return PendingIntent.getActivity(this,10,i,PendingIntent.FLAG_IMMUTABLE|PendingIntent.FLAG_UPDATE_CURRENT);
    }
    private Notification.Builder base(String channel) {
        return new Notification.Builder(this,channel)
            .setSmallIcon(R.drawable.stat_notify_yunguo)
            .setVisibility(Notification.VISIBILITY_PRIVATE).setColor(0xffcf631f).setContentIntent(open());
    }
    private Notification.Action action(String label,String op,int code){
        return new Notification.Action.Builder(Icon.createWithResource(this,R.drawable.stat_notify_yunguo),
                label,command(op,code)).build();
    }
    private Notification build() {
        Map<?,?> data=app.latest;
        Notification.Builder card=base(CHANNEL)
            .setOngoing(true).setOnlyAlertOnce(true).setCategory(Notification.CATEGORY_STATUS).setShowWhen(false)
            .setContentTitle((String)data.get("title")).setContentText((String)data.get("brief"))
            .addAction(action("立即刷新",UPDATE,11))
            .addAction(action("切换秘钥",NEXT,12))
            .addAction(action("停止监控",STOP,13));
        Object stamp=data.get("syncedAt");
        if(stamp instanceof Number && ((Number)stamp).longValue()>0){
            card.setWhen(((Number)stamp).longValue()).setShowWhen(true);
        }
        layout.bind(card,data);
        if(Build.VERSION.SDK_INT>=31)card.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE);
        return card.build();
    }
    @SuppressLint("MissingPermission")
    void update(){
        if(!permitted(this)){finishMonitoring();return;}
        if(Boolean.TRUE.equals(app.latest.get("activeSync")))lastLive=android.os.SystemClock.elapsedRealtime();
        syncPower();
        manager.notify(LIVE, build());
    }
    @SuppressLint("MissingPermission")
    void alert(String title,String text){
        alert(title,text,null);
    }
    @SuppressLint("MissingPermission")
    void alert(String title,String text,Map<?,?> art){
        if (!permitted(this)) return;
        Notification.Builder card=base(ALERTS).setAutoCancel(true)
                .setContentTitle(title).setContentText(text);
        if (art!=null && art.containsKey("fishIndex")) {
            Map<Object,Object> details=new java.util.HashMap<>(art);
            details.put("brief",text);
            details.put("body",text);
            layout.bind(card,details);
        } else {
            card.setStyle(new Notification.BigTextStyle().bigText(text));
        }
        manager.notify(sequence++,card.build());
    }
    private void finishMonitoring(){
        started=false;
        syncPower();
        stopForeground(STOP_FOREGROUND_REMOVE);
        stopSelf();
    }
    @Override public void onTimeout(int id,int type){
        app.waitForForeground();
        finishMonitoring();
        alert("渔获监控已暂停","系统后台同步时限已到，打开应用可恢复已开启的监控。");
    }
    @Override public void onDestroy(){
        started=false;
        syncPower();
        main.removeCallbacks(refresh);
        if(listening)getSystemService(ConnectivityManager.class).unregisterNetworkCallback(network);
        if(watchingPower)unregisterReceiver(wake);
        layout.release();
        app.monitor=null;
        app.event("stopped");
        app.releaseIfIdle();
        super.onDestroy();
    }
}
