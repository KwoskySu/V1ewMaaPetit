package org.petitplanet.fishing;

import android.app.Notification;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.BitmapRegionDecoder;
import android.graphics.Rect;
import android.os.Bundle;
import android.util.LruCache;
import android.view.View;
import android.widget.RemoteViews;

import java.io.IOException;
import java.io.InputStream;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import io.flutter.FlutterInjector;

/** A small native RemoteViews hierarchy, also usable while the Activity is detached. */
final class NotificationCard {
    private final Context context;
    private final String packageName;
    private final LruCache<Integer, Bitmap> fish = new LruCache<>(12);
    private BitmapRegionDecoder atlas;
    private boolean unavailable;

    NotificationCard(Context context) {
        this.context = context;
        packageName = context.getPackageName();
    }

    private static String text(Map<?, ?> data, String key) {
        Object value = data.get(key);
        return value instanceof String ? (String) value : "";
    }

    private static List<?> items(Map<?, ?> data, String key) {
        Object value = data.get(key);
        return value instanceof List<?> ? (List<?>) value : Collections.emptyList();
    }

    // Read only the tile associated with this species. The full sheet stays in
    // Flutter's asset bundle and no frame-sized bitmaps are sent to System UI.
    @SuppressWarnings("deprecation")
    private Bitmap species(int index, String quality) {
        if (index < 0 || index >= 144 || unavailable) return null;
        int cacheKey = index * 4 + FishBadge.tier(quality);
        Bitmap hit = fish.get(cacheKey);
        if (hit != null) return hit;
        try {
            if (atlas == null) {
                String key = FlutterInjector.instance().flutterLoader()
                    .getLookupKeyForAsset("assets/field-guide.webp");
                try (InputStream stream = context.getAssets().open(key)) {
                    atlas = BitmapRegionDecoder.newInstance(stream, false);
                }
            }
            if (atlas == null) { unavailable = true; return null; }
            int x = index % 12, y = index / 12;
            int w = atlas.getWidth(), h = atlas.getHeight();
            Bitmap tile = atlas.decodeRegion(new Rect(x*w/12, y*h/12, (x+1)*w/12, (y+1)*h/12), null);
            if (tile == null) return null;
            try {
                Bitmap badge = FishBadge.draw(tile, quality);
                if (badge != null) fish.put(cacheKey, badge);
                return badge;
            } finally {
                tile.recycle();
            }
        } catch (IOException | RuntimeException ex) {
            unavailable = true;
            return null;
        }
    }

    private void image(RemoteViews view, int id, Map<?, ?> data) {
        Object index = data.get("fishIndex");
        Bitmap tile = index instanceof Number ? species(((Number) index).intValue(), text(data, "quality")) : null;
        if (tile == null) {
            view.setImageViewResource(id, R.mipmap.ic_launcher);
        } else {
            view.setImageViewBitmap(id, tile);
        }
        String label = text(data, "fishCaption");
        view.setContentDescription(id, label.isEmpty() ? "云果" : "最近上鱼 " + label);
    }

    // Keep the state text readable even when the phone overrides all text
    // colors. Only a separate, decorative dot carries the state color.
    private static void state(RemoteViews view, int label, int dot, String status) {
        int color;
        switch (status) {
            case "挂机中": color = 0xff11ac81; break;
            case "待机中": color = 0xff369bd5; break;
            case "离线": case "重连中": case "待确认": case "同步延迟": color = 0xffed805a; break;
            default: color = 0xff8997a6;
        }
        view.setTextViewText(label, status);
        view.setViewVisibility(dot, status.isEmpty() ? View.GONE : View.VISIBLE);
        view.setInt(dot, "setColorFilter", color);
    }

    private RemoteViews header(Map<?, ?> data, boolean expanded) {
        RemoteViews view = new RemoteViews(packageName,
                expanded ? R.layout.notice_expanded : R.layout.notice_header);
        image(view, R.id.notice_fish, data);
        String label = text(data, "heading"), status = text(data, "state");
        view.setTextViewText(R.id.notice_name, label.isEmpty() ? text(data,"title") : label);
        state(view, R.id.notice_state, R.id.notice_dot, status);
        if (expanded && Boolean.FALSE.equals(data.get("showExpandedState"))) {
            view.setViewVisibility(R.id.notice_state, View.GONE);
        } else {
            view.setViewVisibility(R.id.notice_state, View.VISIBLE);
        }
        String position = text(data, "position");
        view.setViewVisibility(R.id.notice_position, position.isEmpty() ? View.GONE : View.VISIBLE);
        view.setTextViewText(R.id.notice_position, position);
        String line = expanded && data.containsKey("expandedLine")
                ? text(data, "expandedLine") : text(data, "cardLine");
        if (line.isEmpty() && (!expanded || !data.containsKey("expandedLine"))) line = text(data, "brief");
        view.setViewVisibility(R.id.notice_brief, line.isEmpty() ? View.GONE : View.VISIBLE);
        view.setTextViewText(R.id.notice_brief, line);
        return view;
    }

    private void metric(RemoteViews row, Object source, int labelId, int valueId) {
        if (!(source instanceof Map<?, ?>)) return;
        Map<?, ?> item = (Map<?, ?>) source;
        row.setTextViewText(labelId, text(item,"label"));
        row.setTextViewText(valueId, text(item,"value"));
    }

    private RemoteViews space(Map<?, ?> entry) {
        RemoteViews row = new RemoteViews(packageName, R.layout.notice_space);
        image(row, R.id.space_fish, entry);
        String state = text(entry, "state");
        row.setTextViewText(R.id.space_name, text(entry, "name"));
        state(row, R.id.space_state, R.id.space_dot, state);
        row.setTextViewText(R.id.space_count, "本次 " + text(entry, "task"));
        row.setTextViewText(R.id.space_rate, "效率 " + text(entry, "taskRate"));
        // The handle is random, short-lived, and unrelated to the secret or server key ID.
        String handle = text(entry, "handle");
        if (!handle.isEmpty()) {
            Intent pick = new Intent(context, FishingMonitorService.class)
                .setAction(FishingMonitorService.PICK + handle);
            row.setOnClickPendingIntent(R.id.space_row, PendingIntent.getService(context, 14, pick,
                PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT));
        }
        return row;
    }

    private RemoteViews expanded(Map<?, ?> data) {
        RemoteViews view = header(data, true);
        List<?> details = items(data, "details");
        view.removeAllViews(R.id.notice_metrics);
        view.setViewVisibility(R.id.notice_metrics, details.isEmpty() ? View.GONE : View.VISIBLE);
        for (int i=0; i<Math.min(8, details.size()); i+=2) {
            RemoteViews row = new RemoteViews(packageName, R.layout.notice_metrics);
            metric(row, details.get(i), R.id.metric_label_1, R.id.metric_value_1);
            if (i+1<details.size()) {
                metric(row, details.get(i+1), R.id.metric_label_2, R.id.metric_value_2);
            }
            view.addView(R.id.notice_metrics, row);
        }
        view.removeAllViews(R.id.notice_spaces);
        List<?> spaces = items(data, "spaces");
        for (int i=0; i<Math.min(2, spaces.size()); i++) {
            Object entry = spaces.get(i);
            if (entry instanceof Map<?, ?>) view.addView(R.id.notice_spaces, space((Map<?, ?>) entry));
        }
        return view;
    }

    void bind(Notification.Builder card, Map<?, ?> data) {
        String body = text(data,"body");
        Bundle accessible = new Bundle();
        accessible.putCharSequence(Notification.EXTRA_BIG_TEXT, body);
        card.addExtras(accessible)
            .setStyle(new Notification.DecoratedCustomViewStyle())
            .setCustomContentView(header(data, false))
            .setCustomBigContentView(expanded(data));
    }

    void release() {
        if (atlas != null) atlas.recycle();
        atlas = null;
        fish.evictAll();
    }
}
