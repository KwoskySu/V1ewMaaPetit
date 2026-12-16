package org.petitplanet.fishing;

import android.app.Application;
import android.app.ActivityManager;
import android.content.Intent;
import android.content.SharedPreferences;
import android.os.Build;
import android.os.PowerManager;
import android.os.Handler;
import android.os.Looper;

import java.util.Collections;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.embedding.engine.dart.DartExecutor;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/** One Dart isolate owns both foreground and ongoing notification state. */
public final class PlanetApp extends Application {
    private FlutterEngine flutter;
    private MethodChannel events;
    private Vault vault;
    private final ExecutorService storage = Executors.newSingleThreadExecutor();
    private final Handler main = new Handler(Looper.getMainLooper());
    MainActivity screen;
    FishingMonitorService monitor;
    Map<?, ?> latest = Collections.emptyMap();

    @Override public void onCreate() {
        super.onCreate();
        vault = new Vault(this);
        FishingMonitorService.channels(this);
    }
    FlutterEngine engine() {
        if (flutter == null) {
            flutter = new FlutterEngine(this);
            events = new MethodChannel(flutter.getDartExecutor().getBinaryMessenger(), "petit/host");
            events.setMethodCallHandler(this::handle);
            flutter.getDartExecutor().executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault());
        }
        return flutter;
    }
    void releaseIfIdle() {
        main.postDelayed(() -> {
            if (screen==null && monitor==null && flutter!=null) {
                events.setMethodCallHandler(null);
                events = null;
                flutter.destroy();
                flutter = null;
                latest = Collections.emptyMap();
            }
        }, 2500);
    }
    void event(String name) {
        if (events != null) events.invokeMethod("event", name);
    }
    private SharedPreferences preferences(){return getSharedPreferences("monitor", MODE_PRIVATE);}
    boolean wanted() {return preferences().getBoolean("onOpen",false);}
    boolean mayResumeInBackground() {return wanted() && !preferences().getBoolean("waitForForeground",false);}
    void waitForForeground() {
        preferences().edit().putBoolean("waitForForeground",true).apply();
    }
    void rememberMonitor(boolean enabled) {
        // Reuse the opt-in from 2.1.x. Automatic pauses must not revoke it.
        preferences().edit().putBoolean("onOpen",enabled).putBoolean("waitForForeground",false).apply();
    }
    private Map<String,Boolean> backgroundPolicy() {
        Map<String,Boolean> details=new HashMap<>();
        details.put("ignoring",getSystemService(PowerManager.class).isIgnoringBatteryOptimizations(getPackageName()));
        details.put("restricted",Build.VERSION.SDK_INT>=28 && getSystemService(ActivityManager.class).isBackgroundRestricted());
        details.put("notifications",FishingMonitorService.permitted(this));
        details.put("wanted",wanted());
        details.put("seen",preferences().getBoolean("powerGuideSeen",false));
        return details;
    }
    private void handle(MethodCall call, MethodChannel.Result result) {
        try {
            switch (call.method) {
                case "load":
                case "save":
                    storage.execute(() -> {
                        try {
                            if (call.method.equals("save")) vault.write((String) call.arguments);
                            String data=call.method.equals("load") ? vault.read() : null;
                            main.post(() -> result.success(data));
                        } catch (Exception ex) {
                            main.post(() -> result.error("vault","无法访问加密配置",null));
                        }
                    });
                    return;
                case "open":
                    screen.openLink((String)call.arguments);
                    break;
                case "updateFolder":
                    result.success(UpdateFiles.folder(this).getAbsolutePath());
                    return;
                case "installUpdate":
                    storage.execute(()->{
                        try{
                            java.io.File packageFile=UpdateFiles.checked(this,(String)call.arguments);
                            main.post(()->{
                                try{
                                    if(screen==null || screen.isFinishing() || !screen.hasWindowFocus()){
                                        result.error("inactive","请返回应用后再安装",null);return;
                                    }
                                    result.success(UpdateFiles.present(screen,packageFile));
                                }catch(RuntimeException unavailable){
                                    result.error("installer","无法打开系统安装器",null);
                                }
                            });
                        }catch(Exception invalid){
                            main.post(()->result.error("package","安装包或签名校验未通过",null));
                        }
                    });
                    return;
                case "isMonitoring":
                    result.success(monitor != null);
                    return;
                case "resumeMonitor":
                    result.success(screen!=null && monitor==null && wanted() &&
                        FishingMonitorService.permitted(this));
                    return;
                case "backgroundPolicy":
                    result.success(backgroundPolicy());
                    return;
                case "dismissPowerGuide":
                    preferences().edit().putBoolean("powerGuideSeen",true).apply();
                    break;
                case "batterySettings":
                    result.success(screen!=null && screen.batterySettings(Boolean.TRUE.equals(call.arguments)));
                    return;
                case "background":
                    result.success(screen==null);
                    return;
                case "startMonitor":
                    screen.startMonitor((Map<?,?>) call.arguments, result);
                    return;
                case "notificationSettings":
                    screen.notificationSettings();
                    break;
                case "stopMonitor":
                    rememberMonitor(false);
                    stopService(new Intent(this, FishingMonitorService.class));
                    result.success(true);
                    return;
                case "suspendMonitor":
                    waitForForeground();
                    stopService(new Intent(this, FishingMonitorService.class));
                    result.success(true);
                    return;
                case "updateNotice":
                    latest = (Map<?,?>)call.arguments;
                    if (monitor != null) monitor.update();
                    break;
                case "alert":
                    if (monitor != null) monitor.alert(call.argument("title"),call.argument("text"),(Map<?,?>)call.arguments);
                    break;
                default:
                    result.notImplemented();
                    return;
            }
            result.success(null);
        } catch (Exception e) { result.error("platform","系统操作未完成",null); }
    }
}
