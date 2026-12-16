package org.petitplanet.fishing;

import android.Manifest;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.provider.Settings;
import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;
import java.util.Map;

public final class MainActivity extends FlutterActivity {
    private static final int ASK = 640;
    private MethodChannel.Result pending;
    private Map<?, ?> initial;

    private PlanetApp app() { return (PlanetApp) getApplication(); }

    @Override protected void onCreate(Bundle state) {
        app().screen = this;
        super.onCreate(state);
    }
    @Override public FlutterEngine provideFlutterEngine(Context context) {
        return app().engine();
    }
    @Override public boolean shouldDestroyEngineWithHost() { return false; }
    @Override protected void onDestroy() {
        if (pending != null) { pending.success(false); pending = null; }
        if (app().screen == this) app().screen = null;
        super.onDestroy();
        if (!isChangingConfigurations()) app().releaseIfIdle();
    }
    void startMonitor(Map<?, ?> note, MethodChannel.Result reply) {
        if (pending != null) { reply.success(false); return; }
        if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)
                != PackageManager.PERMISSION_GRANTED) {
            initial = note;
            pending = reply;
            requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS}, ASK);
            return;
        }
        begin(note, reply);
    }
    private void begin(Map<?, ?> note, MethodChannel.Result result) {
        if (!FishingMonitorService.permitted(this)) { result.success(false); return; }
        // A package replacement can start the service while the Activity is resuming.
        // A duplicate request must never replace its up-to-date card with placeholders.
        if (app().monitor != null) { result.success(true); return; }
        try {
            app().latest = note;
            startForegroundService(new Intent(this, FishingMonitorService.class)
                    .setAction(FishingMonitorService.START));
            result.success(true);
        } catch (RuntimeException e) { result.success(false); }
    }
    @Override public void onRequestPermissionsResult(int requestCode, String[] permissions, int[] results) {
        super.onRequestPermissionsResult(requestCode, permissions, results);
        if (requestCode == ASK && pending != null) {
            MethodChannel.Result reply = pending;
            pending = null;
            begin(initial, reply);
            initial = null;
        }
    }
    void notificationSettings() {
        startActivity(new Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, getPackageName()));
    }
    boolean batterySettings(boolean optimizationList) {
        Intent appInfo=new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.fromParts("package",getPackageName(),null));
        Intent list=new Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS);
        Intent[] routes=optimizationList?new Intent[]{list,appInfo}:new Intent[]{appInfo,list};
        for(Intent target:routes){
            try {startActivity(target);return true;}
            catch(android.content.ActivityNotFoundException | SecurityException ignored) { /* device-specific settings */ }
        }
        return false;
    }
    void openLink(String text) {
        Uri u = Uri.parse(text);
        if (!"https".equals(u.getScheme()) || u.getUserInfo()!=null) throw new SecurityException("HTTPS only");
        startActivity(new Intent(Intent.ACTION_VIEW, u));
    }
}
