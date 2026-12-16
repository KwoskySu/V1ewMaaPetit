package org.petitplanet.fishing;

import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Rect;
import android.graphics.RectF;

/**
 * Small notification artwork. Species keep their original colors, with the
 * opposite lightness chosen for the backing and a separate quality ring.
 */
final class FishBadge {
    private static final int SIZE = 144;
    private static final int NIGHT = 0xff122743;
    private static final int PAPER = 0xfffffaeb;
    private static final int[] RIM = {0xff62c5f6, 0xffb895ff, 0xffffbf42, 0xffff83b5};
    private static final double DARK_L = Color.luminance(NIGHT);
    private static final double LIGHT_L = Color.luminance(PAPER);

    private FishBadge() {}

    static int tier(String quality) {
        switch (quality) {
            case "purple": return 1;
            case "gold": return 2;
            case "radiant": return 3;
            default: return 0;
        }
    }

    static int backing(double luminance) {
        double onDark = (luminance + .05) / (DARK_L + .05);
        double onLight = (LIGHT_L + .05) / (luminance + .05);
        return onDark > onLight ? NIGHT : PAPER;
    }

    static Bitmap draw(Bitmap tile, String quality) {
        int width = tile.getWidth(), height = tile.getHeight();
        int[] pixels = new int[width * height];
        tile.getPixels(pixels, 0, width, 0, 0, width, height);
        int x0 = width, x1 = -1, y0 = height, y1 = -1;
        double light = 0, weight = 0;
        for (int y = 0; y < height; y++) {
            for (int x = 0; x < width; x++) {
                int pixel = pixels[y * width + x];
                int alpha = Color.alpha(pixel);
                if (alpha < 36) continue;
                x0 = Math.min(x, x0); x1 = Math.max(x, x1);
                y0 = Math.min(y, y0); y1 = Math.max(y, y1);
                // Skip transparent padding and give fine translucent fins less
                // influence than the opaque body.
                light += alpha * Color.luminance(pixel);
                weight += alpha;
            }
        }
        if (weight == 0) return null;
        int bg = backing(light / weight);
        Bitmap result = Bitmap.createBitmap(SIZE, SIZE, Bitmap.Config.ARGB_8888);
        result.setDensity(Bitmap.DENSITY_NONE);
        Canvas canvas = new Canvas(result);
        Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);
        final float center = SIZE / 2f;
        paint.setColor(0xff163654);
        canvas.drawCircle(center, center, center - 1, paint);
        paint.setColor(RIM[tier(quality)]);
        canvas.drawCircle(center, center, center - 3, paint);
        paint.setColor(bg);
        canvas.drawCircle(center, center, center - 8, paint);

        Rect source = new Rect(Math.max(0, x0 - 1), Math.max(0, y0 - 1),
                Math.min(width, x1 + 2), Math.min(height, y1 + 2));
        float scale = (SIZE - 24f) / Math.max(source.width(), source.height());
        float dx = source.width() * scale / 2f, dy = source.height() * scale / 2f;
        RectF dst = new RectF(center - dx, center - dy, center + dx, center + dy);
        canvas.drawBitmap(tile, source, dst, paint);
        return result;
    }
}
