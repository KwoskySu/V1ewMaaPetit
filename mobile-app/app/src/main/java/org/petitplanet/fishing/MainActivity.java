package org.petitplanet.fishing;

import android.Manifest;
import android.app.Activity;
import android.app.AlertDialog;
import android.content.Intent;
import android.content.res.Configuration;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.provider.Settings;
import android.text.InputFilter;
import android.text.InputType;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.inputmethod.EditorInfo;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;

import androidx.core.content.ContextCompat;
import androidx.core.graphics.Insets;
import androidx.core.view.ViewCompat;
import androidx.core.view.WindowCompat;
import androidx.core.view.WindowInsetsCompat;

import org.json.JSONObject;

import java.util.List;

public final class MainActivity extends Activity implements StatusHub.Listener {
    private static final int PERMISSION = 42;
    private static final int MATCH = ViewGroup.LayoutParams.MATCH_PARENT;
    private static final int WRAP = ViewGroup.LayoutParams.WRAP_CONTENT;
    private KeyStoreFile vault;
    private LinearLayout page, details, rows;
    private Button monitor;
    private TextView caption;
    private int canvas, surface, ink, muted, tint, primary, border;
    private boolean dark;

    private int dp(int n) { return Math.round(n * getResources().getDisplayMetrics().density); }

    private LinearLayout group(boolean horizontal) {
        LinearLayout box = new LinearLayout(this);
        box.setOrientation(horizontal ? LinearLayout.HORIZONTAL : LinearLayout.VERTICAL);
        if (horizontal) box.setGravity(Gravity.CENTER_VERTICAL);
        return box;
    }

    private GradientDrawable shape(int color, int stroke, int radius) {
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(color);
        bg.setCornerRadius(dp(radius));
        if (stroke != 0) bg.setStroke(dp(1), stroke);
        return bg;
    }

    private void add(LinearLayout box, View item, int top) {
        LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(MATCH, WRAP);
        p.topMargin = dp(top);
        box.addView(item, p);
    }

    private void weight(LinearLayout box, View item, float factor, int left) {
        LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(0, WRAP, factor);
        p.leftMargin = dp(left);
        box.addView(item, p);
    }

    private TextView text(String value, int size, int color, boolean bold) {
        TextView v = new TextView(this);
        v.setText(value);
        v.setTextSize(size);
        v.setTextColor(color);
        v.setIncludeFontPadding(false);
        v.setLineSpacing(dp(3), 1);
        if (bold) v.setTypeface(Typeface.DEFAULT_BOLD);
        return v;
    }

    private Button button(String value, boolean accent, View.OnClickListener action) {
        Button b = new Button(this);
        b.setAllCaps(false);
        b.setText(value);
        b.setTextSize(14);
        b.setTypeface(Typeface.DEFAULT_BOLD);
        b.setMinWidth(0);
        b.setMinimumWidth(0);
        b.setMinimumHeight(dp(46));
        b.setPadding(dp(10), dp(8), dp(10), dp(8));
        b.setTextColor(accent ? (dark ? 0xff131d3b : 0xfffffdf7) : ink);
        b.setBackground(shape(accent ? primary : surface, accent ? 0 : border, 30));
        b.setOnClickListener(action);
        return b;
    }

    private void message(String value) { Toast.makeText(this, value, Toast.LENGTH_LONG).show(); }

    @Override protected void onCreate(Bundle saved) {
        super.onCreate(saved);
        dark = (getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK)
                == Configuration.UI_MODE_NIGHT_YES;
        canvas = dark ? 0xff0f1730 : 0xfff6f2e7;
        surface = dark ? 0xff172242 : 0xfffffdf7;
        ink = dark ? 0xfff6f1e3 : 0xff1b3446;
        muted = dark ? 0xffa7bbdf : 0xff526d7d;
        tint = dark ? 0xff23335d : 0xffe4f1f3;
        primary = dark ? 0xfff4c759 : 0xff1b6585;
        border = dark ? 0xff374c77 : 0xffdcd4c2;
        try {
            vault = KeyStoreFile.get(this);
        } catch (Exception e) {
            new AlertDialog.Builder(this).setTitle("无法解密本机秘钥")
                    .setMessage("已保留原加密数据。请检查系统密钥库及设备解锁状态。")
                    .setPositiveButton("关闭", (d, i) -> finish()).setCancelable(false).show();
            return;
        }
        FishingMonitorService.channels(this);
        ScrollView scroll = new ScrollView(this);
        scroll.setFillViewport(true);
        scroll.setBackgroundColor(canvas);
        WindowCompat.setDecorFitsSystemWindows(getWindow(), false);
        ViewCompat.setOnApplyWindowInsetsListener(scroll, (v, insets) -> {
            Insets bars = insets.getInsets(WindowInsetsCompat.Type.systemBars() | WindowInsetsCompat.Type.displayCutout());
            v.setPadding(bars.left, bars.top, bars.right, bars.bottom);
            return insets;
        });
        page = group(false);
        page.setPadding(dp(18), dp(22), dp(18), dp(24));
        scroll.addView(page, MATCH, WRAP);
        setContentView(scroll);
        WindowCompat.getInsetsController(getWindow(), scroll).setAppearanceLightStatusBars(!dark);
        WindowCompat.getInsetsController(getWindow(), scroll).setAppearanceLightNavigationBars(!dark);
        add(page, text("✦  PETIT PLANET    /    星布谷地", 12, primary, true), 0);
        LinearLayout title = group(true);
        weight(title, text("渔获助手", 28, ink, true), 1, 0);
        title.addView(button("＋ 秘钥", false, v -> edit(null)));
        add(page, title, 7);
        caption = text("", 13, muted, false);
        add(page, caption, 6);
        LinearLayout actions = group(true);
        monitor = button("开启通知栏监控", true, v -> toggle());
        weight(actions, monitor, 1.65f, 0);
        weight(actions, button("刷新", false, v -> StatusHub.refresh()), 1, 9);
        add(page, actions, 16);
        details = group(false);
        add(page, details, 16);
        add(page, text("✦  全部空间", 17, ink, true), 20);
        rows = group(false);
        add(page, rows, 3);
        add(page, text("打开页面或开启监控时，每 10 秒更新。系统可能限制长时间后台同步。", 12, muted, false), 16);
    }

    @Override protected void onStart() {
        super.onStart();
        if (vault != null) StatusHub.listen(vault, this);
    }

    @Override protected void onStop() {
        StatusHub.unlisten(this);
        super.onStop();
    }

    private LinearLayout metric(String label, String value) {
        LinearLayout box = group(false);
        add(box, text(label, 12, muted, false), 0);
        add(box, text(value, 19, ink, true), 4);
        return box;
    }

    private void pair(String name, String value, String second, String other) {
        LinearLayout box = group(true);
        weight(box, metric(name, value), 1, 0);
        weight(box, metric(second, other), 1, 7);
        add(details, box, 13);
    }

    @Override public void changed() {
        List<KeyStoreFile.Space> list = vault.list();
        KeyStoreFile.Space active = vault.selected();
        int online = 0;
        for (KeyStoreFile.Space s : list) {
            JSONObject d = StatusHub.status(s);
            if (d != null && d.optBoolean("online")) online++;
        }
        caption.setText(list.isEmpty() ? "添加允许查看的秘钥，开始记录星海渔获。" :
                list.size() + " 个空间 · " + online + " 个在线  /  " + (FishingMonitorService.running ? "监控中" : "前台查看"));
        monitor.setText(FishingMonitorService.running ? "停止监控" : "开启通知栏监控");
        details.removeAllViews();
        rows.removeAllViews();
        details.setBackground(shape(surface, border, 22));
        details.setPadding(dp(17), dp(17), dp(17), dp(17));
        if (active == null) {
            add(details, text("还没有绑定空间", 21, ink, true), 2);
            add(details, text("输入看板地址与秘钥。秘钥只在本机加密保存，手机无需登录 MaaPetit。", 14, muted, false), 10);
            add(details, button("添加第一个秘钥", true, v -> edit(null)), 16);
            return;
        }
        JSONObject d = StatusHub.status(active);
        add(details, text(active.title(), 22, ink, true), 0);
        add(details, text(Uri.parse(active.site).getHost() + "   ·   " + (d == null ? StatusHub.error(active)
                : DashboardApi.mode(d) + (d.optBoolean("running") ? " · 挂机中" : "")), 13, primary, true), 5);
        if (d != null) {
            pair("今日上鱼", DashboardApi.count(d, "todayCatches") + " 尾", "累计上鱼", DashboardApi.count(d, "totalCatches") + " 尾");
            pair("每小时平均", DashboardApi.rate(d) + " 尾", "本次时长", DashboardApi.duration(d.optLong("durationSecs", 0)));
            TextView fish = text(DashboardApi.fish(d) + "   ·   距上次 " +
                    DashboardApi.duration(d.optLong("secondsSinceLastCatch", -1)), 14, primary, true);
            fish.setPadding(dp(12), dp(12), dp(12), dp(12));
            fish.setBackground(shape(tint, 0, 14));
            add(details, fish, 14);
            if (!d.isNull("lastCastNo")) add(details, text("最近上鱼 · 第 " + DashboardApi.count(d, "lastCastNo") + " 竿", 12, muted, false), 6);
            pair("今日直卖 · 碎钱", DashboardApi.count(d, "estimatedIncomeDirect"),
                    "今日鱼汤 · 碎钱", DashboardApi.count(d, "estimatedIncomeSoup"));
        }
        LinearLayout tools = group(true);
        weight(tools, button("打开看板 ↗", false, v -> open(active)), 1.5f, 0);
        weight(tools, button("管理", false, v -> manage(active)), 1, 8);
        add(details, tools, 15);
        for (KeyStoreFile.Space s : list) {
            JSONObject state = StatusHub.status(s);
            boolean selected = s.id.equals(active.id);
            LinearLayout row = group(false);
            row.setPadding(dp(14), dp(12), dp(14), dp(12));
            row.setBackground(shape(selected ? tint : surface, selected ? primary : border, 17));
            add(row, text((selected ? "✦  " : "") + s.title() + "  ·  " + (state == null ?
                    StatusHub.error(s) : DashboardApi.mode(state)), 15, selected ? primary : ink, true), 0);
            if (state != null) add(row, text("今日 " + DashboardApi.count(state, "todayCatches")
                    + " 尾   ·   " + DashboardApi.rate(state) + " 尾/时   ·   " + DashboardApi.fish(state), 13, muted, false), 4);
            row.setOnClickListener(v -> {
                try {
                    vault.select(s);
                    StatusHub.announce();
                } catch (Exception error) { message("无法保存选择。"); }
            });
            row.setOnLongClickListener(v -> { manage(s); return true; });
            row.setFocusable(true);
            add(rows, row, 9);
        }
    }

    private void open(KeyStoreFile.Space item) {
        StatusHub.workers.execute(() -> {
            try {
                Uri uri = DashboardApi.link(item);
                runOnUiThread(() -> {
                    if (!isFinishing() && !isDestroyed() && vault.list().contains(item)) {
                        try { startActivity(new Intent(Intent.ACTION_VIEW, uri)); }
                        catch (Exception ignored) { message("找不到可用的浏览器。"); }
                    }
                });
            } catch (Exception e) { runOnUiThread(() -> message("打开失败，请检查网络和查看权限。")); }
        });
    }

    private EditText input(String hint, String value, boolean secret) {
        EditText field = new EditText(this);
        field.setSingleLine(true);
        field.setTextSize(15);
        field.setHint(hint);
        field.setFilters(new InputFilter[] { new InputFilter.LengthFilter(secret ? 256 : 512) });
        field.setSaveEnabled(false);
        field.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO);
        if (secret) {
            field.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD);
            field.setImeOptions(EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING | EditorInfo.IME_ACTION_DONE);
        }
        field.setText(value);
        return field;
    }

    private void edit(KeyStoreFile.Space old) {
        LinearLayout box = group(false);
        box.setPadding(dp(20), dp(8), dp(20), 0);
        EditText addr = input("HTTPS 看板地址", old == null ? DashboardApi.DEFAULT : old.site, false);
        EditText alias = input("本机备注（可选）", old == null ? "" : old.alias, false);
        EditText token = input(old == null ? "秘钥" : "地址不变可留空，验证已保存的秘钥", "", true);
        alias.setFilters(new InputFilter[]{new InputFilter.LengthFilter(48)});
        add(box, addr, 6);
        add(box, alias, 6);
        add(box, token, 6);
        ScrollView scroller = new ScrollView(this);
        scroller.addView(box);
        AlertDialog dialog = new AlertDialog.Builder(this).setTitle(old == null ? "添加查看秘钥" : "验证与编辑")
                .setView(scroller).setNegativeButton("取消", null).setPositiveButton("验证并保存", null).create();
        dialog.show();
        Button save = dialog.getButton(AlertDialog.BUTTON_POSITIVE);
        save.setOnClickListener(v -> {
            final String site;
            try { site = DashboardApi.normalize(addr.getText().toString()); }
            catch (Exception error) { addr.setError("请检查 HTTPS 看板地址"); return; }
            String entered = token.getText().toString().trim();
            boolean unchanged = old != null && old.site.equals(site);
            if (entered.isEmpty() && !unchanged) {
                token.setError("请为这个服务器输入秘钥");
                return;
            }
            final String secret = entered.isEmpty() ? old.token : entered;
            final String remark = alias.getText().toString().trim();
            save.setEnabled(false);
            save.setText("验证中…");
            StatusHub.workers.execute(() -> {
                try {
                    JSONObject info = DashboardApi.verify(site, secret);
                    runOnUiThread(() -> {
                        if (!dialog.isShowing() || isFinishing() || isDestroyed()) return;
                        try {
                            vault.save(old, site, secret, info.getString("keyId"), info.getString("label"), remark);
                            token.setText("");
                            dialog.dismiss();
                            StatusHub.announce();
                            StatusHub.refresh();
                        } catch (Exception e) { save.setEnabled(true); save.setText("重试"); message("安全存储写入失败。"); }
                    });
                } catch (Exception ex) {
                    runOnUiThread(() -> {
                        if (!dialog.isShowing() || isDestroyed()) return;
                        save.setEnabled(true);
                        save.setText("验证并保存");
                        token.setError(ex instanceof DashboardApi.Failure ? ex.getMessage() : "网络请求失败，请检查服务器地址。");
                    });
                }
            });
        });
    }

    private void manage(KeyStoreFile.Space item) {
        new AlertDialog.Builder(this).setTitle(item.title())
                .setItems(new String[]{"修改本地备注", "验证秘钥 / 更换地址", "从手机移除"}, (dlg, which) -> {
                    if (which == 1) { edit(item); return; }
                    if (which == 2) {
                        new AlertDialog.Builder(this).setTitle("从本机移除？")
                                .setMessage("不会删除服务器上的历史记录。")
                                .setNegativeButton("取消", null).setPositiveButton("移除", (confirm, id) -> {
                                    try { vault.remove(item); StatusHub.announce(); StatusHub.refresh(); }
                                    catch (Exception error) { message("移除失败。"); }
                                }).show();
                        return;
                    }
                    EditText field = input("本地备注", item.alias, false);
                    field.setFilters(new InputFilter[]{new InputFilter.LengthFilter(48)});
                    new AlertDialog.Builder(this).setTitle("修改备注").setView(field).setNegativeButton("取消", null)
                            .setPositiveButton("保存", (d, id) -> {
                                try { vault.rename(item, field.getText().toString().trim()); StatusHub.announce(); }
                                catch (Exception error) { message("保存失败。"); }
                            }).show();
                }).show();
    }

    private void toggle() {
        if (FishingMonitorService.running) {
            stopService(new Intent(this, FishingMonitorService.class));
            return;
        }
        if (vault.selected() == null) { edit(null); return; }
        if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)
                != android.content.pm.PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS}, PERMISSION);
            return;
        }
        startMonitor();
    }

    private void startMonitor() {
        if (!FishingMonitorService.permitted(this)) {
            new AlertDialog.Builder(this).setTitle("请开启通知权限")
                    .setMessage("要显示监控卡片，需要允许通知并启用“渔获常驻监控”通知类别。")
                    .setNegativeButton("暂不开启", null)
                    .setPositiveButton("打开通知设置", (d, i) -> startActivity(new Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                            .putExtra(Settings.EXTRA_APP_PACKAGE, getPackageName()))).show();
            return;
        }
        try {
            ContextCompat.startForegroundService(this, new Intent(this, FishingMonitorService.class)
                    .setAction(FishingMonitorService.START));
        } catch (RuntimeException e) {
            message("系统暂不允许启动监控，请回到前台重试。");
        }
    }

    @Override public void onRequestPermissionsResult(int requestCode, String[] permissions, int[] results) {
        super.onRequestPermissionsResult(requestCode, permissions, results);
        if (requestCode == PERMISSION && results.length > 0) startMonitor();
    }
}
