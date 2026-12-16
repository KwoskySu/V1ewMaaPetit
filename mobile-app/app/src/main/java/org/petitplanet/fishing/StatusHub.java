package org.petitplanet.fishing;

import android.os.Handler;
import android.os.Looper;
import org.json.JSONObject;

import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** The visible activity and foreground service share polling, results and server backoff. */
final class StatusHub {
    interface Listener { void changed(); }
    private static final Handler main = new Handler(Looper.getMainLooper());
    static final ExecutorService workers = Executors.newFixedThreadPool(4);
    private static final Set<Listener> listeners = new HashSet<>();
    private static final Map<String, JSONObject> data = new HashMap<>();
    private static final Map<String, String> errors = new HashMap<>();
    private static final Set<String> pending = new HashSet<>();
    private static KeyStoreFile vault;

    static JSONObject status(KeyStoreFile.Space s) { return s == null ? null : data.get(s.id); }
    static String error(KeyStoreFile.Space s) { return errors.getOrDefault(s.id, "正在连接"); }

    static void listen(KeyStoreFile file, Listener who) {
        vault = file;
        if (listeners.add(who) && listeners.size() == 1) refresh();
        who.changed();
    }

    static void unlisten(Listener who) {
        listeners.remove(who);
        if (listeners.isEmpty()) main.removeCallbacks(poll);
    }

    static void announce() {
        for (Listener who : new HashSet<>(listeners)) who.changed();
    }

    static void refresh() {
        main.removeCallbacks(poll);
        if (!listeners.isEmpty()) poll.run();
    }

    private static final Runnable poll = new Runnable() {
        @Override public void run() {
            if (listeners.isEmpty()) return;
            List<KeyStoreFile.Space> list = vault.list();
            Set<String> current = new HashSet<>();
            for (KeyStoreFile.Space item : list) {
                current.add(item.id);
                if (!pending.add(item.id)) continue;
                workers.execute(() -> {
                    try {
                        JSONObject result = DashboardApi.send(item.site, item.token, "v1/status", false);
                        if (!item.keyId.equals(result.getString("keyId"))) throw new DashboardApi.Failure("空间已变化，请重新验证");
                        main.post(() -> complete(item, result, null));
                    } catch (Exception ex) {
                        String reason = ex instanceof DashboardApi.Failure ? ex.getMessage() : "连接中断";
                        main.post(() -> complete(item, null, reason));
                    }
                });
            }
            data.keySet().retainAll(current);
            errors.keySet().retainAll(current);
            if (!current.isEmpty()) main.postDelayed(this, 10000);
        }
    };

    private static void complete(KeyStoreFile.Space s, JSONObject result, String error) {
        pending.remove(s.id);
        for (KeyStoreFile.Space row : vault.list()) {
            if (!row.id.equals(s.id)) continue;
            if (result == null) {
                data.remove(s.id);
                errors.put(s.id, error);
            } else {
                data.put(s.id, result);
                errors.remove(s.id);
            }
            announce();
            return;
        }
    }
}
