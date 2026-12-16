package org.petitplanet.fishing;

import android.app.Activity;
import android.app.Instrumentation;
import android.app.Notification;
import android.app.NotificationManager;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.provider.Settings;
import android.accessibilityservice.AccessibilityService;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.drawable.BitmapDrawable;
import android.view.ViewGroup;
import android.graphics.drawable.Icon;
import android.graphics.drawable.Drawable;
import android.content.pm.PackageManager;
import android.content.ComponentName;
import android.view.View;
import android.view.MotionEvent;
import android.view.InputDevice;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.TextView;

import java.io.File;
import java.io.FileOutputStream;
import android.os.Build;
import android.os.Bundle;
import android.os.SystemClock;
import android.service.notification.StatusBarNotification;
import org.json.JSONObject;
import org.json.JSONArray;
import java.util.HashMap;
import java.util.Map;

public final class PlatformTest extends Instrumentation {
    private Bundle args;
    private Context target;
    private String site;
    private NotificationManager manager;
    private void require(boolean ok, String message) {
        if(!ok)throw new AssertionError(message);
    }
    @Override public void onCreate(Bundle input) {
        super.onCreate(input);
        args=input;
        start();
    }
    private Notification note(String keyword,boolean live,boolean titleOnly) {
        long until=SystemClock.elapsedRealtime()+19000;
        while(SystemClock.elapsedRealtime()<until) {
            for(StatusBarNotification row:manager.getActiveNotifications()){
                if ((row.getId()==FishingMonitorService.LIVE)!=live)continue;
                Notification n=row.getNotification();
                String text=n.extras.getString(Notification.EXTRA_TITLE,"");
                if (!titleOnly)text+=" "+n.extras.getCharSequence(Notification.EXTRA_TEXT)+" "+n.extras.getCharSequence(Notification.EXTRA_BIG_TEXT);
                if(text.contains(keyword))return n;
            }
            SystemClock.sleep(150);
        }
        throw new AssertionError("notification field not observed: "+keyword);
    }
    private void sendEvent(String path) {
        Bundle update=new Bundle();
        update.putString("simulate",path);
        sendStatus(1,update);
        SystemClock.sleep(450);
    }

    // Test the actual icons returned to an Android host, including launcher
    // and service fallbacks used by phones with a vendor notification center.
    private void assertColorIcon(Drawable image, String slot) {
        require(image!=null,slot+" icon missing");
        Bitmap pixels=Bitmap.createBitmap(128,128,Bitmap.Config.ARGB_8888);
        image.setBounds(0,0,128,128);
        image.draw(new Canvas(pixels));
        int color=0,solid=0;
        for(int x=0;x<128;x+=2) for(int y=0;y<128;y+=2) {
            int pixel=pixels.getPixel(x,y);
            if(Color.alpha(pixel)<200)continue;
            solid++;
            if(Color.red(pixel)>180 && Color.red(pixel)-Color.blue(pixel)>60)color++;
        }
        pixels.recycle();
        require(solid>1100 && color>solid/4,slot+" did not use the color Yunguo icon");
    }
    private void verifyHostIcons() throws Exception {
        PackageManager pm=target.getPackageManager();
        String id=target.getPackageName();
        require(id.equals("org.v1ewmaapetit.community"),"wrong Android package");
        assertColorIcon(pm.getApplicationIcon(id),"application");
        assertColorIcon(pm.getActivityIcon(new ComponentName(target,MainActivity.class)),"launcher");
        assertColorIcon(pm.getServiceInfo(new ComponentName(target,FishingMonitorService.class),0).loadIcon(pm),"service");
        assertColorIcon(target.getDrawable(R.mipmap.ic_launcher),"legacy launcher");
        assertColorIcon(target.getDrawable(R.drawable.ic_launcher),"legacy foreground");
        require(target.getDrawable(R.drawable.ic_stat_yunguo)!=null,"legacy mask");
    }

    private void verifyArtwork(Notification n) {
        Icon badge=n.getSmallIcon();
        require(badge!=null,"missing left notification icon");
        require(n.getLargeIcon()==null,"unwanted right-hand icon");
        require(n.extras.get(Notification.EXTRA_LARGE_ICON)==null &&
                n.extras.get(Notification.EXTRA_LARGE_ICON_BIG)==null, "large icon extras still present");
        if (Build.VERSION.SDK_INT>=28) {
            require(badge.getType()==Icon.TYPE_RESOURCE && badge.getResId()==R.drawable.stat_notify_yunguo,
                    "wrong status icon");
        }
        require(badge.loadDrawable(target)!=null, "undecodable notification artwork");
    }

    private void checkFishBackings(ImageView lightFish, ImageView darkFish) {
        Bitmap first=((BitmapDrawable)lightFish.getDrawable()).getBitmap();
        Bitmap second=((BitmapDrawable)darkFish.getDrawable()).getBitmap();
        require(first.getWidth()==144 && second.getWidth()==144, "unexpected thumbnail size");
        require(Color.luminance(first.getPixel(72,13)) < .1, "pale species needs dark backing");
        require(Color.luminance(second.getPixel(72,13)) > .8, "dark species needs light backing");
        require(Color.alpha(first.getPixel(0,0))==0,"thumbnail lost transparency");
    }

    // Some notification centers recolor all TextViews independently of the app theme.
    // The host should own the whole surface behind text, including other accounts.
    private void checkReadable(View view) {
        if (view instanceof ImageView) return;
        require(view.getBackground()==null, "fixed background behind notification text");
        if(view instanceof ViewGroup){
            ViewGroup group=(ViewGroup)view;
            for(int i=0;i<group.getChildCount();i++) checkReadable(group.getChildAt(i));
        }
    }

    private void forceText(View view,int color) {
        if(view instanceof TextView) ((TextView)view).setTextColor(color);
        else if(view instanceof ViewGroup){
            ViewGroup group=(ViewGroup)view;
            for(int i=0;i<group.getChildCount();i++) forceText(group.getChildAt(i),color);
        }
    }

    private void renderForcedTheme(View view, String filename) throws Exception {
        int width=Math.round(216 * target.getResources().getDisplayMetrics().density);
        view.measure(View.MeasureSpec.makeMeasureSpec(width,View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(0,View.MeasureSpec.UNSPECIFIED));
        int h=view.getMeasuredHeight();
        view.layout(0,0,width,h);
        TextView brief=view.findViewById(R.id.notice_brief);
        require(brief.getLayout()!=null && brief.getLayout().getEllipsisCount(0)==0,"short summary clipped");
        Bitmap comparison=Bitmap.createBitmap((width+64)*2,h+64,Bitmap.Config.ARGB_8888);
        Canvas canvas=new Canvas(comparison);
        for(int i=0;i<2;i++){
            int ink=i==0 ? Color.WHITE : 0xff112435;
            int back=i==0 ? 0xff343841 : 0xfff5f6fb;
            int origin=i*(width+64);
            android.graphics.Paint paint=new android.graphics.Paint();
            paint.setColor(back);
            canvas.drawRect(origin,0,origin+width+64,h+64,paint);
            forceText(view,ink);
            canvas.save();
            canvas.translate(origin+32,32);
            view.draw(canvas);
            canvas.restore();
        }
        try(FileOutputStream out=new FileOutputStream(new File(target.getExternalCacheDir(),filename))){
            require(comparison.compress(Bitmap.CompressFormat.PNG,100,out),"notification comparison not saved");
        } finally {comparison.recycle();}
    }

    @SuppressWarnings("deprecation")
    private View verifyCard(Notification n) {
        View[] row=new View[1];
        Throwable[] error=new Throwable[1];
        runOnMainSync(()->{
            try {
                require(n.contentView!=null && n.bigContentView!=null, "missing card layouts");
                FrameLayout wrapper=new FrameLayout(target);
                View compact=n.contentView.apply(target,wrapper);
                TextView brief=compact.findViewById(R.id.notice_brief);
                require("本次2尾 · 7.3尾/时 · 黄脚立".contentEquals(brief.getText()),"wrong compact task summary");
                ImageView fish=compact.findViewById(R.id.notice_fish);
                require(fish!=null && fish.getDrawable()!=null && fish.getContentDescription().toString().contains("黄脚立"),
                        "fish thumbnail absent");
                require(fish.getDrawable().getIntrinsicWidth()<512,"sprite fell back to the mascot");
                View expanded=n.bigContentView.apply(target,wrapper);
                TextView position=expanded.findViewById(R.id.notice_position);
                require(position.getText().toString().equals("3/3"), "missing space index");
                require(((android.view.ViewGroup)expanded.findViewById(R.id.notice_spaces)).getChildCount()==2,
                        "missing second or third space");
                TextView label=expanded.findViewById(R.id.space_name);
                require(label.getText().toString().equals("海风渔场"),"second space missing");
                TextView count=expanded.findViewById(R.id.space_count);
                require("本次 12 尾".contentEquals(count.getText()),"second account task count missing");
                ViewGroup spaces=expanded.findViewById(R.id.notice_spaces);
                TextView idleRate=spaces.getChildAt(1).findViewById(R.id.space_rate);
                require("效率 76 尾/时".contentEquals(idleRate.getText()),"idle space used daily rate");
                ViewGroup metrics=expanded.findViewById(R.id.notice_metrics);
                require(metrics.getChildCount()==2,"expected exactly two rows of metrics");
                String[] labels={"运行状态","本次效率","最近上鱼","任务时长"};
                String[] values={"挂机中","7.3 尾/时","黄脚立","16分29秒"};
                for(int i=0;i<4;i++) {
                    View line=metrics.getChildAt(i/2);
                    TextView name=line.findViewById(i%2==0 ? R.id.metric_label_1 : R.id.metric_label_2);
                    TextView value=line.findViewById(i%2==0 ? R.id.metric_value_1 : R.id.metric_value_2);
                    require(labels[i].contentEquals(name.getText()),"wrong expanded metric label at "+i);
                    require(value.getText().toString().contains(values[i]),"wrong expanded value at "+i);
                }
                TextView summary=expanded.findViewById(R.id.notice_brief);
                require(summary.getText().toString().equals("本次任务 2 尾"),"wrong expanded task count");
                checkFishBackings(fish, expanded.findViewById(R.id.space_fish));
                checkReadable(compact);
                checkReadable(expanded);
                if("yes".equals(args.getString("preview"))) {
                    renderForcedTheme(compact,"compact-contrast-qa.png");
                    renderForcedTheme(expanded,"contrast-qa.png");
                }
                row[0]=expanded.findViewById(R.id.space_row);
                require(row[0].isClickable(),"row is not selectable");
            } catch(Throwable e) { error[0]=e; }
        });
        if(error[0]!=null)throw new AssertionError("RemoteViews: "+error[0]);
        return row[0];
    }

    private void saveShade(String filename) throws Exception {
        Bitmap image=getUiAutomation().takeScreenshot();
        require(image!=null, "no shade screenshot");
        try(FileOutputStream file=new FileOutputStream(new File(target.getExternalCacheDir(),filename))) {
            require(image.compress(Bitmap.CompressFormat.PNG,100,file), "unable to save shade screenshot");
        } finally { image.recycle(); }
    }

    // The dedicated Pixel 5 AVD renders a private notification without exposing
    // its children to accessibility. Only the optional shade screenshots need
    // this tap. Content is asserted on the actual RemoteViews in verifyCard.
    private void tapChevron() {
        float density=target.getResources().getDisplayMetrics().density;
        float x=target.getResources().getDisplayMetrics().widthPixels-44*density;
        float y=296*density;
        long down=SystemClock.uptimeMillis();
        for(int action:new int[]{MotionEvent.ACTION_DOWN,MotionEvent.ACTION_UP}) {
            MotionEvent event=MotionEvent.obtain(down,SystemClock.uptimeMillis(),action,x,y,0);
            event.setSource(InputDevice.SOURCE_TOUCHSCREEN);
            try {require(getUiAutomation().injectInputEvent(event,true),"notification tap failed");}
            finally {event.recycle();}
            SystemClock.sleep(55);
        }
    }

    private void previewNotification() throws Exception {
        if (!"yes".equals(args.getString("preview"))) return;
        require(getUiAutomation().performGlobalAction(AccessibilityService.GLOBAL_ACTION_NOTIFICATIONS),
                "unable to show notification shade");
        try {
            getUiAutomation().waitForIdle(450,6000);
            SystemClock.sleep(2600);
            saveShade("notice-qa.png");
            tapChevron();
            getUiAutomation().waitForIdle(450,6000);
            SystemClock.sleep(550);
            saveShade("compact-qa.png");
        } finally {
            getUiAutomation().performGlobalAction(AccessibilityService.GLOBAL_ACTION_BACK);
        }
    }

    private void seed(boolean previousPreset) throws Exception {
        Vault vault=new Vault(target);
        JSONObject old=new JSONObject(vault.read());
        {
            require(!old.has("spaces"),"unexpected data in the independent app");
            JSONArray profiles=new JSONArray();
            for(String id:new String[]{"a","c","b"}) {
                String name=id.equals("a")?"海风渔场":id.equals("b")?"星海小屋":"晴空草甸";
                profiles.put(new JSONObject().put("id",id).put("keyId",args.getString(id+"Id"))
                    .put("token",args.getString(id)).put("site",site).put("label",name).put("canView",true));
            }
            old.put("spaces",profiles).put("active","b");
        }
        require(old.getJSONArray("spaces").length()==3,"missing test accounts");
        // Seed a verified session only in the isolated instrumentation APK.
        // No real server or device credentials are read by this fixture.
        for (int i=0;i<3;i++) {
            JSONObject saved=old.getJSONArray("spaces").getJSONObject(i);
            require(!saved.has("clientToken"),"legacy record unexpectedly authenticated");
            String id=new String[]{"a","c","b"}[i];
            require(saved.getString("keyId").equals(args.getString(id+"Id")),"wrong space after upgrade");
            saved.put("clientToken",args.getString(id+"Session"));
        }
        JSONObject preferences=new JSONObject().put("multi",true).put("interval",60);
        if(previousPreset) {
            preferences.put("compact",new JSONArray("[\"task\",\"taskRate\",\"fish\"]"))
                .put("detailsVersion",3)
                .put("details",new JSONArray("[\"state\",\"taskRate\",\"fish\",\"duration\"]"));
        }
        vault.write(old.put("notice",preferences).toString());
    }

    private void verifyPowerTargets(MainActivity activity) {
        for (boolean list : new boolean[]{false,true}) {
            IntentFilter filter=new IntentFilter(list?Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS:
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS);
            if(!list)filter.addDataScheme("package");
            // Intercept the two public Settings intents. Never modify a system power setting.
            ActivityMonitor checker=addMonitor(filter, new ActivityResult(Activity.RESULT_CANCELED,null),true);
            try {
                runOnMainSync(()->require(activity.batterySettings(list),"unavailable settings link"));
                require(checker.getHits()==1,"unexpected battery settings destination");
            } finally {removeMonitor(checker);}
        }
        Bundle verified=new Bundle();
        verified.putString("powerDestinations","PASS app details and optimization list");
        sendStatus(1,verified);
    }

    private void exercise() throws Exception {
        verifyHostIcons();
        if ("fresh".equals(args.getString("phase"))) seed(false);
        Vault vault=new Vault(target);
        JSONObject old=new JSONObject(vault.read());
        require(old.getJSONArray("spaces").length()==3, "lost saved spaces");
        if ("upgrade".equals(args.getString("phase"))) {
            require(old.getJSONObject("notice").getJSONArray("details").length()==4, "old preset fixture missing");
            require(target.getSharedPreferences("monitor",Context.MODE_PRIVATE).getBoolean("onOpen",false),"opt-in lost on upgrade");
            require("b".equals(old.getString("active")),"account selection lost on upgrade");
        }
        Activity screen=startActivitySync(new Intent(target,MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
        PlanetApp app=(PlanetApp)screen.getApplication();
        manager=target.getSystemService(NotificationManager.class);
        long deadline=SystemClock.elapsedRealtime()+16000;
        boolean[] rendered=new boolean[1];
        while(!rendered[0]&&SystemClock.elapsedRealtime()<deadline) {
            runOnMainSync(()->rendered[0]=app.engine().getRenderer().isDisplayingFlutterUi());
            SystemClock.sleep(100);
        }
        require(rendered[0],"Flutter frame missing");
        verifyPowerTargets((MainActivity)screen);
        SystemClock.sleep(1600);
        runOnMainSync(()->{
            // An in-place update has already restarted the monitor. Do not overwrite
            // the actual card with the "connecting" fixture used for fresh installs.
            if (app.monitor!=null || "upgrade".equals(args.getString("phase"))) return;
            Map<String,String> pending=new HashMap<>();
            pending.put("title","V1ewMaaPetit");
            pending.put("brief","正在连接");
            pending.put("body","正在连接");
            app.latest=pending;
            screen.startForegroundService(new Intent(target,FishingMonitorService.class).setAction(FishingMonitorService.START));
        });
        Notification n=note("本次任务 2 尾",true,false);
        verifyArtwork(n);
        String brief=n.extras.getCharSequence(Notification.EXTRA_TEXT).toString();
        require(brief.startsWith("本次任务 2 尾")&&brief.contains("7.3 尾/时")&&brief.contains("黄脚立"),"compact custom layout");
        String body=n.extras.getCharSequence(Notification.EXTRA_BIG_TEXT).toString();
        require(!body.contains("鱼汤")&&!body.contains("410 竿")&&!body.contains("直卖")&&
                !body.contains("今日")&&!body.contains("282 尾")&&body.contains("本次任务 2 尾")&&
                body.contains("挂机中")&&body.contains("黄脚立")&&body.contains("7.3 尾/时")&&body.contains("时长"),
                "expanded defaults not updated (synthetic fixture): "+
                    body.replace('\n',' ').substring(0,Math.min(200,body.length())));
        n=note("本次 12 尾",true,false);
        View row=verifyCard(n);
        require(n.actions.length==3&&(n.flags&Notification.FLAG_ONGOING_EVENT)!=0,"actions unavailable");
        runOnMainSync(screen::finish);
        SystemClock.sleep(3000);
        previewNotification();
        sendEvent("sleep");
        SystemClock.sleep(850);
        require(!target.getSystemService(android.os.PowerManager.class).isInteractive(),"display on before background test");
        long start=SystemClock.elapsedRealtime();
        sendEvent("background");
        note("本次 14 尾",true,false);
        note("本次 43 尾",true,false);
        n=note("本次任务 3 尾",true,false);
        long latency=SystemClock.elapsedRealtime()-start;
        String all=n.extras.getCharSequence(Notification.EXTRA_BIG_TEXT).toString();
        require(all.contains("本次 14 尾")&&all.contains("本次 43 尾")&&all.contains("86 尾/时"),
                "other profiles did not update in the background");
        require(n.extras.getString(Notification.EXTRA_TITLE,"").contains("星海小屋"),"active account switched unexpectedly");
        require(n.when>0 && Boolean.TRUE.equals(app.latest.get("activeSync")),"no active sync timestamp");
        require(target.getSharedPreferences("monitor",Context.MODE_PRIVATE).getBoolean("onOpen",false),
                "monitor preference was not remembered");
        require(latency<3500,"passive update took "+latency+" ms");
        Bundle stats=new Bundle();
        stats.putLong("screenOffMultiAccountMs",latency);
        sendStatus(1,stats);
        sendEvent("wake");
        SystemClock.sleep(750);
        sendEvent("quiet");
        n.actions[0].actionIntent.send();
        note("本次 15 尾",true,false);
        sendEvent("blip");
        sendEvent("recover");
        note("本次 16 尾",true,false);
        for(StatusBarNotification notification:manager.getActiveNotifications()){
            require(notification.getId()==FishingMonitorService.LIVE,"a brief probe failure produced an alert");
        }
        runOnMainSync(row::performClick);
        note("海风渔场",true,true);
        n.actions[1].actionIntent.send();
        note("晴空草甸",true,true);
        n.actions[1].actionIntent.send();
        note("星海小屋",true,true);
        n.actions[1].actionIntent.send();
        note("海风渔场",true,true);
        require(new JSONObject(vault.read()).getString("active").equals(old.getJSONArray("spaces").getJSONObject(0).getString("id")),"selection not persisted");
        sendEvent("complete");
        verifyArtwork(note("钓鱼任务已完成",false,false));
        note("待机中",true,true);
        sendEvent("new-run");
        note("挂机中",true,true);
        sendEvent("manual-stop");
        verifyArtwork(note("手动停止",false,false));
        note("待机中",true,true);
        int finishes=0;
        for(StatusBarNotification notification:manager.getActiveNotifications()){
            String title=notification.getNotification().extras.getString(Notification.EXTRA_TITLE,"");
            if(title.startsWith("钓鱼任务已"))finishes++;
        }
        require(finishes==2,"each completed or stopped task must alert once");
        Bundle endCheck=new Bundle();
        endCheck.putString("taskNotifications","PASS completed, idle, next run and manual stop");
        sendStatus(1,endCheck);
        sendEvent("next");
        verifyArtwork(note("稀有上鱼",false,false));
        sendEvent("offline");
        SystemClock.sleep(1550);
        sendEvent("offline");
        verifyArtwork(note("同步离线",false,false));
        n.actions[2].actionIntent.send();
        SystemClock.sleep(1200);
        runOnMainSync(()->require(app.monitor==null,"stop failed"));
        require(!target.getSharedPreferences("monitor",Context.MODE_PRIVATE).getBoolean("onOpen",true),
                "explicitly stopped monitor would restart");
        manager.cancelAll();
    }
    @Override public void onStart() {
        Bundle result=new Bundle();
        int rc=Activity.RESULT_CANCELED;
        try{
            require(Build.HARDWARE.equals("ranchu"),"emulator required");
            target=getTargetContext();
            site="http://127.0.0.1:"+Integer.parseInt(args.getString("port"))+"/fishing";
            if ("seed".equals(args.getString("phase"))) {
                seed(true);
                // Old 2.1.x saved this bit after a successful foreground start.
                require(target.getSharedPreferences("monitor",Context.MODE_PRIVATE)
                    .edit().putBoolean("onOpen",true).commit(),"cannot seed monitor state");
            } else if ("reinstall".equals(args.getString("phase"))) {
                require(!target.getSharedPreferences("monitor",Context.MODE_PRIVATE)
                    .getBoolean("onOpen",true),"disabled monitor resumed after replacement");
                verifyHostIcons();
                require(new JSONObject(new Vault(target).read()).getJSONArray("spaces").length()==3, "reinstall lost local profiles");
            } else exercise();
            result.putString("status","PASS "+args.getString("phase"));
            rc=Activity.RESULT_OK;
        } catch(Throwable e){
            result.putString("error",e instanceof AssertionError?e.getMessage():e.getClass().getName()+" at "+e.getStackTrace()[0]);
        }
        finish(rc,result);
    }
}
