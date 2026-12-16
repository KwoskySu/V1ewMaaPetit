package org.petitplanet.fishing;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/** Only a replacement of this application, and only the user's existing opt-in. */
public final class MonitorUpgradeReceiver extends BroadcastReceiver {
    @Override public void onReceive(Context context, Intent intent) {
        if (intent == null || !Intent.ACTION_MY_PACKAGE_REPLACED.equals(intent.getAction())) return;
        PlanetApp app=(PlanetApp)context.getApplicationContext();
        if (app.monitor!=null || !app.mayResumeInBackground() || !FishingMonitorService.permitted(app)) return;
        try {
            app.startForegroundService(new Intent(app,FishingMonitorService.class)
                    .setAction(FishingMonitorService.RESTORE));
        } catch (RuntimeException blocked) {
            // Keep the preference. A visible Activity can resume it on the next launch.
            app.waitForForeground();
        }
    }
}
