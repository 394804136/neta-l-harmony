package com.netal.key;

import android.Manifest;
import android.app.Activity;
import android.content.pm.PackageManager;
import android.graphics.Color;
import android.graphics.Typeface;
import android.content.res.ColorStateList;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.text.InputType;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.EditText;
import android.widget.HorizontalScrollView;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.Switch;
import android.widget.TextView;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.File;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * 哪吒 L 车钥匙（安卓版）
 *
 * 界面按鸿蒙版 pages/Index.ets 逐卡片复刻：
 *   顶部：连接胶囊 + 账号/版本行
 *   车控：最近指令 → 远程车控（云端开关+分组+指令网格）→ 自动解锁与保活 → 蓝牙状态与设备列表 → 最近日志
 *   车况：当前位置 → 胎压 → 车辆状态（电量/总里程/车速）→ 续航/充电 → 底部提示
 *   钥匙：账号 → 数字钥匙 → 身份备份/恢复 → 应用更新
 *   调试：运行日志
 * 设计令牌取自鸿蒙 core/Theme.ets。
 */
public class MainActivity extends Activity implements BleSession.Listener {

    private static final int BRAND = Color.parseColor("#0A59F7");
    private static final int BRAND_LIGHT = Color.parseColor("#EAF0FE");
    private static final int BG = Color.parseColor("#F1F3F5");
    private static final int CARD = Color.parseColor("#FFFFFF");
    private static final int T1 = Color.parseColor("#182431");
    private static final int T2 = Color.parseColor("#66727F");
    private static final int T3 = Color.parseColor("#99A0A8");
    private static final int LINE = Color.parseColor("#F0F2F5");
    private static final int FILL = Color.parseColor("#F5F6F8");
    private static final int OK = Color.parseColor("#0AA06E");
    private static final int WARN = Color.parseColor("#ED6F21");
    private static final int DANGER = Color.parseColor("#E84026");

    private static final String VIN_DEFAULT = "EXAMPLEVIN0000000";

    private final ExecutorService pool = Executors.newSingleThreadExecutor();
    private final Handler ui = new Handler(Looper.getMainLooper());

    private String token = "", userName = "", vin = VIN_DEFAULT;
    /** 车型档案：决定用哪套界面（登录识别 → L/S/通用） */
    private CarProfile profile = CarProfile.GENERIC;
    private DevKey devKey;
    private KeyDer key;
    private BleSession ble;
    private final StringBuilder logBuf = new StringBuilder();

    // 开关状态
    /** 判定阈值：[0]建连 [1]保持 [2]拍数 [3]平滑样本 [4]界面解锁 [5]界面闭锁 */
    private final int[] th = new int[]{-95, -95, 4, 3, -72, -82};
    private final TextView[] thViews = new TextView[6];
    private TextView tvPreset;
    /** 预设：[建连, 保持, 拍数]，对应 近/中/远 */
    private static final int[][] PRESETS = {{-78, -85, 3}, {-88, -95, 4}, {-100, -105, 6}};
    private static final String[] PRESET_NAMES = {"近", "中", "远"};
    private boolean cloudCmdOn = true, autoUnlock = true, cloudFallback = true,
            nearReconnect = false, keepAlive = true;

    // 顶部
    private TextView tvPill, tvSub, tvTitle;
    // 页面容器
    private View[] pages;
    private TextView[] tabLabels;
    private View[] tabBars;
    // 车控
    private TextView tvLastCmd, tvBleState, tvTarget, tvCmdFooter, tvRecentLog, tvNearFooter;
    private LinearLayout llDevices, llCmdGrid, llGroups, llNearGrid;
    private android.view.View llCloudGroupScroll;
    private String cmdGroup = "";
    private final Map<String, List<CloudCmds.Cmd>> groups = new LinkedHashMap<>();
    /** 常用云端按键：int[]{opr, 尺寸(0=小 1=中 2=大)} */
    private final List<int[]> fav = new ArrayList<>();
    private boolean favEdit = false;
    // ── 云控单步测试页（独立页面 + 独立日志）──
    private View ctRoot;
    private TextView ctLogView;
    private TextView ctLastView;
    private TextView ctNote;
    private TextView ctVinView;
    private final StringBuilder ctBuf = new StringBuilder();
    private int ctLastOpr = 0;
    private LinearLayout llFavBox;
    // 我的车辆
    private LinearLayout llVehicles;
    private TextView tvVehicleHint;
    // 车况
    private TextView tvAddr, tvCloudPos, tvTireFL, tvTireFR, tvTireRL, tvTireRR,
            tvDataAt, tvSoc, tvMileage, tvSpeed, tvRange, tvBleCarInfo;
    // 钥匙
    private EditText etPhone, etCode, etBkName, etBkPass, etBkLabel;
    private TextView tvAccount, tvOnline, tvKeyValid, tvKeyInfo, tvBkMsg, tvUpdateInfo, tvBkVerified, tvKeyBackup;
    private LinearLayout bkLockedPanel, bkUnlockedPanel, bkAccountRow;
    private TextView bkAccountTv;
    /** 「新建 / 覆盖备份」按钮：未登录时置灰 */
    private Button btnBkNew, btnBkAdmin;
    /** 管理员面板当前弹窗（刷新时要先关掉旧的） */
    private android.app.AlertDialog acctDlg;
    private boolean bkUnlocked = false;
    private LinearLayout llBkList;
    // 调试
    private TextView tvLog;
    // 更新
    private Updater.Info updInfo;
    private TextView tvUpdateNotes;
    // 自动解锁引擎
    private AutoUnlock auto;
    private TextView tvAutoState;
    // ── 从鸿蒙端同步过来的状态量（2026-10-28） ──
    /** 车况页"尾门"一行 */
    private TextView tvTrunk;
    /** 云端锁态与本地不一致的连续次数（云端有 10~30 秒延迟，连续 2 轮才采纳） */
    private int cloudLockDisagree = 0;
    /** 云端四门锁原值签名，只在变化时打日志（否则每秒一条把日志淹了） */
    private String lastLockSig = "";
    /** lockStatus / doorCoverStatus 对象原文，变化时才打 */
    private String lockObjRaw = "";
    private String trunkObjRaw = "";
    /** 云端车况最近一次成功落地的时间戳（判断"能不能走云端"） */
    private long vehAtMs = 0;
    /** 顶栏胶囊当前显示的锁态（1=已解锁），用于和云端真值比对 */
    private boolean lastPillOpen = false;
    /** 尾门状态（云端 carBoarStatus / doorCoverStatus 驱动） */
    private boolean trunkOpen = false;
    /** 最近一次车况文字（供桌面部件显示） */
    private String cardStatusText = "";
    /** 握手应答摘要：验签通过 · 执行态 · 白名单 vN · 钥匙 vN */
    private String ackSummary = "";
    private TextView tvKeyAck, tvParkSpot;
    /** 调试页设备列表：MAC → 副标题（同一地址原地刷新 RSSI，不重复加行） */
    private final java.util.HashMap<String, TextView> devRows = new java.util.HashMap<>();
    /** 卡片 dBm 实时刷新用的节流状态（变化≥3dB 且距上次≥15 秒才推） */
    private int lastCardRssi = 0;
    private long lastRssiPushAt = 0;
    /** 车况数据时间（HH:MM:SS），部件显示「数据 HH:MM:SS」 */
    private String dataAtText = "";

    @Override protected void onCreate(Bundle b) {
        super.onCreate(b);
        Crash.install(this);
        Store.init(this);
        // ★【2026-10-28 23:2x】用户要求：只要不卸载 App、没点「退出备份登录」，就一直保持在线。
        // 所以备份登录态要持久化（bkLogged=1 + bkAccount），启动时自动恢复解锁状态。
        // 上次崩溃的堆栈塞进调试日志（上传日志就能看到），并清掉文件
        String prevCrash = Crash.takePrevious(this);
        if (!prevCrash.isEmpty()) {
            log("[crash] 上次崩溃 ----");
            for (String line : prevCrash.split("\n")) log("[crash] " + line);
            log("[crash] ---- 结束");
        }
        // prefs 里的身份/钥匙如果空着（被清过或没落盘），用本地明文副本回灌
        if (IdentityVault.restoreIfMissing(this)) {
            log("[boot] prefs 里身份/钥匙为空 → 已用本地身份副本回灌");
        }
        token = Store.str("token", "");
        userName = Store.str("userName", "");
        // ★同步鸿蒙端：token 为空但还有 refresh_token → 开机就静默续期。
        // 否则所有云端调用都会被 `if (token.isEmpty()) return` 跳过，永远卡在"未登录"，
        // 连"过期才续期"的逻辑也永远触发不到。
        if (token.isEmpty() && !Store.str("refreshToken", "").isEmpty()) {
            renewTokenAsync();
        }
        vin = Store.str("vin", VIN_DEFAULT);
        profile = CarProfile.current();
        shareOpen = "1".equals(Store.str("shareOpen", ""));
        log("[车型] 界面档案 = " + profile.id + "（" + profile.title + "）"
                + " · 油箱判定=" + (CarProfile.hasFuel() ? "有（混动/增程）" : "无（纯电）"));
        cloudCmdOn = !"0".equals(Store.str("cloudCmdOn", "1"));
        autoUnlock = !"0".equals(Store.str("autoUnlock", "1"));
        loadThresholds();
        cloudFallback = !"0".equals(Store.str("cloudFallback2", "1"));
        nearReconnect = "1".equals(Store.str("nearReconnect", "0"));
        // 启动时把身份/登录态指纹打进调试页：以后"恢复完重启就没了"能一眼看出是没落盘还是被清
        log("[boot] 身份: serial=" + (Store.str("serialNo", "").isEmpty() ? "无" : Store.str("serialNo", ""))
                + " token=" + Store.str("token", "").length() + "字符"
                + " refresh=" + Store.str("refreshToken", "").length() + "字符"
                + " 账号=" + (Store.str("phone", "").isEmpty() ? "未登录" : Store.str("phone", ""))
                + " 私钥=" + (Store.str("devicePriDer", "").length() > 0 ? "有" : "无")
                + " 钥匙=" + (Store.str("keyData", "").isEmpty() ? "无" : "有")
                + " · " + IdentityVault.summary(this));
        devKey = DevKey.load(Store.str("devicePriDer", ""), Store.str("devicePubDer", ""));
        if (devKey == null) {
            log(Store.str("devicePriDer", "").isEmpty()
                    ? "[key] 本机还没有设备密钥（首次会生成）"
                    : "✗ 设备私钥解析失败（devicePriDer " + Store.str("devicePriDer", "").length() + " 字符）: "
                      + DevKey.lastNote);
        } else {
            log("[key] 设备密钥就绪（" + DevKey.lastNote + "）· 公钥 " + Store.str("devicePubDer", "").length() + " 字符");
        }
        String kr = Store.str("keyData", "");
        if (!kr.isEmpty()) {
            try {
                key = KeyDer.parseB64(kr);
            } catch (Exception e) {
                log("✗ 钥匙原文解析失败（keyData " + kr.length() + " 字符）: " + e);
            }
        }
        for (CloudCmds.Cmd c : CloudCmds.ALL) {
            List<CloudCmds.Cmd> l = groups.get(c.group);
            if (l == null) { l = new ArrayList<>(); groups.put(c.group, l); }
            l.add(c);
        }
        loadFav();
        if (!groups.isEmpty()) cmdGroup = "常用";

        // 恢复备份区的登录态（只要没卸载、没点退出，就一直在线）
        ui.postDelayed(this::restoreBkLogin, 800);

        ble = new BleSession(this, this);
        syncBleIdentity();
        auto = new AutoUnlock(ble, new AutoUnlock.Cb() {
            @Override public void onLog(String tag, String msg) {
                MainActivity.this.log("[" + tag + "] " + msg);
            }
            @Override public void onState(String st, String msg) {
                MainActivity.this.runOnUiThread(() -> {
                    if (tvAutoState != null) tvAutoState.setText(msg);
                    if (tvBleState != null) tvBleState.setText(msg);
                });
                Store.setStr("bleConnected", (msg != null && msg.contains("已连接")) ? "1" : "0");
                boolean on = msg != null && msg.contains("已连接");
                if (on) {
                    // 连上就带当前 dBm（没有读数就只写"已连接"）
                    cardStatusText = lastCardRssi != 0 ? ("已连接 " + lastCardRssi + "dBm") : "已连接";
                    lastRssiPushAt = System.currentTimeMillis();
                } else {
                    // 断开：不再挂着旧 dBm，改成离线 + 最后数据时间
                    lastCardRssi = 0;
                    cardStatusText = dataAtText.isEmpty() ? "未连接" : ("离线 · 最后 " + dataAtText);
                }
                syncWidgetState();
            }
            @Override public void onZone(int lockState, String detail) {
                MainActivity.this.onAutoZone(lockState, detail);
            }
            @Override public void cloudUnlock() {
                MainActivity.this.doCloudCmd(CloudCmds.byId(1));
            }
        });
        buildUi();

        // 【2026-10-27】打开 App 到主页 4 秒后自动检查更新；有新版本直接在主页弹窗
        ui.postDelayed(() -> checkUpdate(false), 4000);
        refreshHeader();
        refreshKeyInfo();
        log("哪吒 L 车钥匙（安卓版 " + Version.NAME + "）启动 · deviceId=" + Store.deviceId());
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            List<String> need = new ArrayList<>();
            if (Build.VERSION.SDK_INT >= 31) {
                // Android 12+：蓝牙扫描/连接是"附近设备"权限，不申请会扫不到车
                if (checkSelfPermission("android.permission.BLUETOOTH_SCAN") != PackageManager.PERMISSION_GRANTED)
                    need.add("android.permission.BLUETOOTH_SCAN");
                if (checkSelfPermission("android.permission.BLUETOOTH_CONNECT") != PackageManager.PERMISSION_GRANTED)
                    need.add("android.permission.BLUETOOTH_CONNECT");
            } else {
                // Android 11 及以下：扫 BLE 需要定位权限
                if (checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED)
                    need.add(Manifest.permission.ACCESS_FINE_LOCATION);
            }
            if (checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED
                    && !need.contains(Manifest.permission.ACCESS_FINE_LOCATION))
                need.add(Manifest.permission.ACCESS_FINE_LOCATION);
            if (checkSelfPermission(Manifest.permission.READ_PHONE_STATE) != PackageManager.PERMISSION_GRANTED)
                need.add(Manifest.permission.READ_PHONE_STATE);
            if (Build.VERSION.SDK_INT >= 33
                    && checkSelfPermission("android.permission.POST_NOTIFICATIONS") != PackageManager.PERMISSION_GRANTED)
                need.add("android.permission.POST_NOTIFICATIONS");
            if (!need.isEmpty()) requestPermissions(need.toArray(new String[0]), 1);
        }
        log("[cfg] 机型 " + Build.MANUFACTURER + " " + Build.MODEL
                + " · Android " + Build.VERSION.RELEASE + "（API " + Build.VERSION.SDK_INT + "）"
                + " · root 不是必需项");
        ui.postDelayed(this::checkUpdate, 3000);
        if (autoUnlock) {
            log("[auto] 启动接近自动解锁引擎");
            auto.start();
        }
    }

    // ═════════════════ 基础绘制 ═════════════════

    private int dp(float v) { return (int) (v * getResources().getDisplayMetrics().density); }

    /**
     * 背景 = 圆角形状 + 水波纹按压反馈。
     *
     * 之前只用 GradientDrawable 且调了 setStateListAnimator(null)，
     * 按钮既没有 ripple 也没有 elevation 动画 → 点了完全没反应（用户反馈"不知道点没点"）。
     * 现在统一返回 RippleDrawable：深色底用白色水波，浅色底用黑色水波，圆角用同形状做 mask。
     */
    private Drawable bg(int color, float r) {
        GradientDrawable shape = new GradientDrawable();
        shape.setColor(color);
        shape.setCornerRadius(dp(r));
        GradientDrawable mask = new GradientDrawable();
        mask.setColor(Color.WHITE);
        mask.setCornerRadius(dp(r));
        int ripple = isDark(color) ? 0x40FFFFFF : 0x33000000;
        return new RippleDrawable(ColorStateList.valueOf(ripple), shape, mask);
    }

    /** 粗判底色深浅，决定水波纹用白还是黑 */
    private boolean isDark(int color) {
        double lum = 0.2126 * Color.red(color) + 0.7152 * Color.green(color) + 0.0722 * Color.blue(color);
        return lum < 150;
    }

    /** 纯文字链接（无底色）用这个：点按时给一块淡灰水波 */
    private void pressableText(TextView t) {
        GradientDrawable shape = new GradientDrawable();
        shape.setColor(Color.TRANSPARENT);
        shape.setCornerRadius(dp(8));
        GradientDrawable mask = new GradientDrawable();
        mask.setColor(Color.WHITE);
        mask.setCornerRadius(dp(8));
        t.setBackground(new RippleDrawable(ColorStateList.valueOf(0x33000000), shape, mask));
    }

    private int alpha(int c) { return Color.argb(28, Color.red(c), Color.green(c), Color.blue(c)); }

    private TextView tv(String s, float sp, int color, boolean bold) {
        TextView t = new TextView(this);
        t.setText(s);
        t.setTextSize(sp);
        t.setTextColor(color);
        if (bold) t.setTypeface(Typeface.DEFAULT, Typeface.BOLD);
        return t;
    }

    private LinearLayout card() {
        LinearLayout c = new LinearLayout(this);
        c.setOrientation(LinearLayout.VERTICAL);
        c.setBackground(bg(CARD, 16));
        c.setPadding(dp(16), dp(14), dp(16), dp(14));
        c.setElevation(dp(1));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.bottomMargin = dp(12);
        c.setLayoutParams(lp);
        return c;
    }

    private LinearLayout titleRow(String title, String pill, int pillColor) {
        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.addView(tv(title, 16, T1, true),
                new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        if (pill != null && !pill.isEmpty()) {
            TextView p = tv(pill, 11, pillColor, false);
            p.setPadding(dp(9), dp(4), dp(9), dp(4));
            p.setBackground(bg(alpha(pillColor), 8));
            row.addView(p);
        }
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.bottomMargin = dp(10);
        row.setLayoutParams(lp);
        return row;
    }

    private void line(LinearLayout parent) {
        View v = new View(this);
        v.setBackgroundColor(LINE);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, Math.max(1, dp(0.7f)));
        lp.topMargin = dp(10);
        lp.bottomMargin = dp(10);
        parent.addView(v, lp);
    }

    /** 「标题 + 副标题」在左，控件在右的一行 */
    private LinearLayout switchRow(String title, String sub, boolean on,
                                   boolean[] holder, Runnable onChange) {
        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setMinimumHeight(dp(52));
        LinearLayout col = new LinearLayout(this);
        col.setOrientation(LinearLayout.VERTICAL);
        col.addView(tv(title, 14, T1, false));
        if (sub != null && !sub.isEmpty()) col.addView(tv(sub, 11, T3, false));
        row.addView(col, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        Switch sw = new Switch(this);
        sw.setChecked(on);
        sw.setOnCheckedChangeListener((v, checked) -> {
            if (holder != null) holder[0] = checked;
            if (onChange != null) onChange.run();
        });
        row.addView(sw);
        return row;
    }

    private LinearLayout dataRow(String label, TextView value) {
        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setMinimumHeight(dp(34));
        row.addView(tv(label, 13, T2, false),
                new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        row.addView(value);
        return row;
    }

    private Button solid(String s, int color, int textColor) {
        Button b = new Button(this);
        b.setText(s);
        b.setAllCaps(false);
        b.setTextSize(13);
        b.setTextColor(textColor);
        b.setBackground(bg(color, 18));
        b.setMinHeight(0);
        b.setMinimumHeight(0);
        b.setPadding(dp(14), dp(8), dp(14), dp(8));
        return b;
    }

    private Button primary(String s) {
        Button b = solid(s, BRAND, Color.WHITE);
        b.setTextSize(15);
        b.setLayoutParams(new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(44)));
        return b;
    }

    private Button ghost(String s) {
        Button b = solid(s, FILL, T1);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, dp(40), 1f);
        b.setLayoutParams(lp);
        return b;
    }

    private EditText field(String hint, String value, boolean password) {
        EditText e = new EditText(this);
        e.setHint(hint);
        e.setText(value);
        e.setTextSize(14);
        e.setTextColor(T1);
        e.setHintTextColor(T3);
        e.setBackground(bg(FILL, 10));
        e.setPadding(dp(12), dp(9), dp(12), dp(9));
        if (password) e.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.topMargin = dp(6);
        e.setLayoutParams(lp);
        return e;
    }

    /**
     * 一行等宽按钮。★ 必须重建 LayoutParams 并保留 weight：
     * 之前用原 LayoutParams 复制，weight 被丢掉 → 宽度 0，同排第 2 个以后的按钮完全看不见。
     */
    private LinearLayout rowOf(View... vs) {
        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        for (int i = 0; i < vs.length; i++) {
            View v = vs[i];
            int h = dp(40);
            if (v.getLayoutParams() != null && v.getLayoutParams().height > 0) {
                h = v.getLayoutParams().height;
            }
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, h, 1f);
            if (i > 0) lp.leftMargin = dp(8);
            row.addView(v, lp);
        }
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.topMargin = dp(8);
        row.setLayoutParams(lp);
        return row;
    }

    private ScrollView page() {
        ScrollView sv = new ScrollView(this);
        LinearLayout inner = new LinearLayout(this);
        inner.setOrientation(LinearLayout.VERTICAL);
        inner.setPadding(dp(16), dp(10), dp(16), dp(24));
        sv.addView(inner);
        sv.setTag(inner);
        return sv;
    }

    private LinearLayout inner(View v) { return (LinearLayout) v.getTag(); }

    // ═════════════════ 骨架 ═════════════════

    private void buildUi() {
        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setBackgroundColor(BG);

        // 顶部
        LinearLayout header = new LinearLayout(this);
        header.setOrientation(LinearLayout.VERTICAL);
        header.setPadding(dp(16), dp(12), dp(16), dp(6));
        LinearLayout r1 = new LinearLayout(this);
        r1.setOrientation(LinearLayout.HORIZONTAL);
        r1.setGravity(Gravity.CENTER_VERTICAL);
        r1.addView(tv("哪吒车钥匙", 24, T1, true),
                new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        tvPill = tv("未连接", 11, T2, false);
        tvPill.setPadding(dp(10), dp(5), dp(10), dp(5));
        tvPill.setBackground(bg(FILL, 10));
        r1.addView(tvPill);
        header.addView(r1);
        tvSub = tv("", 12, T3, false);
        header.addView(tvSub);
        root.addView(header);

        // 页面
        LinearLayout host = new LinearLayout(this);
        host.setOrientation(LinearLayout.VERTICAL);
        pages = new View[]{buildControlPage(), buildStatusPage(), buildKeyPage(), buildDebugPage()};
        for (View p : pages) {
            host.addView(p, new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        }
        root.addView(host, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));

        // 底部 Tab
        LinearLayout tabs = new LinearLayout(this);
        tabs.setOrientation(LinearLayout.HORIZONTAL);
        tabs.setBackgroundColor(CARD);
        tabs.setElevation(dp(8));
        String[] names = {"车控", "车况", "钥匙", "调试"};
        tabLabels = new TextView[names.length];
        tabIconsView = new ImageView[names.length];
        // 【2026-10-28 20:1x 美化】每个 Tab 从"纯文字"改成「文字 + 选中指示条」：
        // 选中态在文字下方压一条 3dp 品牌色短线，点按区域也更高（易点中）
        tabBars = new View[names.length];
        for (int i = 0; i < names.length; i++) {
            final int idx = i;
            LinearLayout cell = new LinearLayout(this);
            cell.setOrientation(LinearLayout.VERTICAL);
            cell.setGravity(Gravity.CENTER);
            cell.setPadding(0, dp(11), 0, dp(6));
            // Material 规范：图标在上、文字在下（鸿蒙端同样是图标+文字，只是图形各自按平台风格）
            int[] tabIcons = {R.drawable.ic_tab_control, R.drawable.ic_tab_status,
                    R.drawable.ic_tab_key, R.drawable.ic_tab_debug};
            ImageView ico = new ImageView(this);
            ico.setImageResource(tabIcons[i]);
            ico.setColorFilter(i == 0 ? BRAND : T3);
            cell.addView(ico, new LinearLayout.LayoutParams(dp(22), dp(22)));
            TextView t = tv(names[i], 12, i == 0 ? BRAND : T3, i == 0);
            t.setGravity(Gravity.CENTER);
            LinearLayout.LayoutParams tlp = new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            tlp.topMargin = dp(2);
            cell.addView(t, tlp);
            View bar = new View(this);
            bar.setBackground(bg(i == 0 ? BRAND : Color.TRANSPARENT, 2));
            LinearLayout.LayoutParams blp = new LinearLayout.LayoutParams(dp(22), dp(3));
            blp.topMargin = dp(5);
            cell.addView(bar, blp);
            cell.setOnClickListener(v -> switchTab(idx));
            tabLabels[i] = t;
            tabIconsView[i] = ico;
            tabBars[i] = bar;
            tabs.addView(cell, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        }
        root.addView(tabs);
        setContentView(root);
        switchTab(0);
    }

    private void switchTab(int idx) {
        for (int i = 0; i < pages.length; i++)
            pages[i].setVisibility(i == idx ? View.VISIBLE : View.GONE);
        for (int i = 0; i < tabLabels.length; i++) {
            tabLabels[i].setTextColor(i == idx ? BRAND : T3);
            tabLabels[i].setTypeface(Typeface.DEFAULT, i == idx ? Typeface.BOLD : Typeface.NORMAL);
            if (tabBars != null && tabBars[i] != null)
                tabBars[i].setBackground(bg(i == idx ? BRAND : Color.TRANSPARENT, 2));
            if (tabIconsView != null && tabIconsView[i] != null)
                tabIconsView[i].setColorFilter(i == idx ? BRAND : T3);
        }
    }

    // ═════════════════ 车控 ═════════════════

    private View buildControlPage() {
        ScrollView sv = page();
        LinearLayout c = inner(sv);

        tvLastCmd = tv("最近：—", 12, T3, false);
        c.addView(tvLastCmd);

        // 远程车控
        LinearLayout cc = card();
        final LinearLayout[] holder = new LinearLayout[1];
        final LinearLayout trTitle = titleRow("远程车控", cloudCmdOn ? "58 项 · 云端" : "蓝牙直连", BRAND);
        LinearLayout tr = trTitle;
        cc.addView(tr);
        cc.addView(switchRow("用云端下发",
                cloudCmdOn ? "开：车控指令走云端（需联网/登录）" : "关：车控指令走蓝牙（需人在车边）",
                cloudCmdOn, new boolean[1], () -> {
                    cloudCmdOn = !cloudCmdOn;
                    Store.setStr("cloudCmdOn", cloudCmdOn ? "1" : "0");
                    refreshChannelUi();
                    tvLastCmd.setText("已切换为" + (cloudCmdOn ? "云端下发" : "蓝牙直连"));
                    log("[cfg] 车控通道=" + (cloudCmdOn ? "云端" : "蓝牙"));
                }));

        // 分组
        HorizontalScrollView hs = new HorizontalScrollView(this);
        hs.setHorizontalScrollBarEnabled(false);
        llGroups = new LinearLayout(this);
        llGroups.setOrientation(LinearLayout.HORIZONTAL);
        hs.addView(llGroups);
        LinearLayout.LayoutParams hlp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        hlp.topMargin = dp(10);
        cc.addView(hs, hlp);

        llCmdGrid = new LinearLayout(this);
        llCmdGrid.setOrientation(LinearLayout.VERTICAL);
        LinearLayout.LayoutParams glp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        glp.topMargin = dp(8);
        cc.addView(llCmdGrid, glp);

        tvCmdFooter = tv("走云端下发，需要联网；不依赖蓝牙，人在外地也能用", 10, T3, false);
        LinearLayout.LayoutParams flp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        flp.topMargin = dp(10);
        cc.addView(tvCmdFooter, flp);

        // 蓝牙版面（只放已实测能用的动作）：云端开关关掉时显示，云端版面同时隐藏
        llNearGrid = new LinearLayout(this);
        llNearGrid.setOrientation(LinearLayout.VERTICAL);
        LinearLayout.LayoutParams nlp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        nlp.topMargin = dp(8);
        cc.addView(llNearGrid, nlp);
        tvNearFooter = tv("走蓝牙直连车机，需要人车在 5 米内；不消耗流量。这里只放已实测能用的动作（解锁/闭锁/尾门）", 10, T3, false);
        LinearLayout.LayoutParams nflp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        nflp.topMargin = dp(10);
        cc.addView(tvNearFooter, nflp);

        llCloudGroupScroll = hs;
        c.addView(cc);
        renderGroups();
        renderCmdGrid();
        renderNearGrid();
        refreshChannelUi();

        // 自动解锁与保活
        LinearLayout kc = card();
        kc.addView(titleRow("自动解锁与保活", "", 0));
        kc.addView(switchRow("接近自动解锁", "走近自动开锁（纯蓝牙）", autoUnlock, new boolean[1], () -> {
            autoUnlock = !autoUnlock;
            Store.setStr("autoUnlock", autoUnlock ? "1" : "0");
            log("[cfg] 接近自动解锁=" + (autoUnlock ? "开" : "关"));
            if (autoUnlock) auto.start(); else auto.stop();
        }));
        line(kc);
        final LinearLayout thBody = new LinearLayout(this);
        thBody.setOrientation(LinearLayout.VERTICAL);
        boolean thOpen = !"0".equals(Store.str("thOpen", "0"));

        LinearLayout thHead = new LinearLayout(this);
        thHead.setOrientation(LinearLayout.HORIZONTAL);
        thHead.setGravity(Gravity.CENTER_VERTICAL);
        thHead.addView(tv("自动解锁判定", 12, T1, true),
                new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        tvPreset = tv("当前：" + presetName(), 11, BRAND, true);
        tvPreset.setPadding(dp(8), dp(3), dp(8), dp(3));
        tvPreset.setBackground(bg(Color.parseColor("#EAF7F1"), 9));
        thHead.addView(tvPreset);
        // 展开/收拢只用图标（与鸿蒙同一套细圆头 chevron，展开时旋转 180°）
        final android.widget.ImageView thArrow = new android.widget.ImageView(this);
        thArrow.setImageResource(com.netal.key.R.drawable.ic_chevron_down);
        thArrow.setRotation(thOpen ? 180f : 0f);
        LinearLayout.LayoutParams alp = new LinearLayout.LayoutParams(dp(14), dp(9));
        alp.leftMargin = dp(6);
        thHead.addView(thArrow, alp);
        thHead.setOnClickListener(v -> {
            boolean now = thBody.getVisibility() != View.VISIBLE;
            thBody.setVisibility(now ? View.VISIBLE : View.GONE);
            thArrow.setRotation(now ? 180f : 0f);
            Store.setStr("thOpen", now ? "1" : "0");
        });
        kc.addView(thHead);
        kc.addView(thBody);
        thBody.setVisibility(thOpen ? View.VISIBLE : View.GONE);

        LinearLayout chips = new LinearLayout(this);
        chips.setOrientation(LinearLayout.HORIZONTAL);
        for (final String nm : new String[]{"近", "中", "远", "自定义"}) {
            TextView chip = tv(nm, 13, T2, false);
            chip.setPadding(dp(14), dp(7), dp(14), dp(7));
            chip.setBackground(bg(Color.parseColor("#F2F3F5"), 18));
            chip.setOnClickListener(v -> {
                applyPreset(nm);
                // 重刷一遍 chip 高亮
                for (int k = 0; k < chips.getChildCount(); k++) {
                    TextView chip2 = (TextView) chips.getChildAt(k);
                    boolean on = presetName().equals(chip2.getText().toString());
                    chip2.setTextColor(on ? Color.WHITE : T2);
                    chip2.setBackground(bg(Color.parseColor(on ? "#1B7AF5" : "#F2F3F5"), 18));
                }
            });
            LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            clp.rightMargin = dp(8);
            chips.addView(chip, clp);
        }
        LinearLayout.LayoutParams chlp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        chlp.bottomMargin = dp(6);
        thBody.addView(chips, chlp);
        thBody.addView(thRow("建连门槛（多远开始连）", "调高=更近才连 / 调低=更远就连", 0, -110, -40, " dBm"));
        thBody.addView(thRow("保持门槛（低了就断链上锁）", "调高=稍弱就锁 / 调低=更抗干扰", 1, -120, -40, " dBm"));
        thBody.addView(thRow("抖动拍数（连续几拍才断）", "越大越不容易误锁", 2, 1, 12, " 拍"));
        thBody.addView(thRow("平滑样本（RSSI 取平均）", "越大越稳但反应慢", 3, 1, 9, " 个"));
        thBody.addView(thRow("界面判「已解锁」", "只影响锁图标，不动车门", 4, -110, -40, " dBm"));
        thBody.addView(thRow("界面判「已闭锁」", "只影响锁图标，不动车门", 5, -120, -40, " dBm"));
        line(kc);
        tvAutoState = tv(auto == null ? "" : ("引擎：" + auto.stateText()), 11, T3, false);
        LinearLayout.LayoutParams asl = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        asl.bottomMargin = dp(6);
        kc.addView(tvAutoState, asl);
        line(kc);
        kc.addView(switchRow("云端兜底解锁",
                "蓝牙确实没起作用（车端静默满 8 秒）才用云端补一次；2 分钟内不重复",
                cloudFallback, new boolean[1], () -> {
                    cloudFallback = !cloudFallback;
                    Store.setStr("cloudFallback2", cloudFallback ? "1" : "0");
                    log("[cfg] 云端兜底解锁=" + (cloudFallback ? "开" : "关"));
                }));
        line(kc);
        kc.addView(switchRow("车边重连", "到车边蓝牙掉链后，自动重连一次（省电，默认关）",
                nearReconnect, new boolean[1], () -> {
                    nearReconnect = !nearReconnect;
                    Store.setStr("nearReconnect", nearReconnect ? "1" : "0");
                    log("[cfg] 车边重连=" + (nearReconnect ? "开" : "关"));
                }));
        line(kc);
        LinearLayout ka = new LinearLayout(this);
        ka.setOrientation(LinearLayout.HORIZONTAL);
        ka.setGravity(Gravity.CENTER_VERTICAL);
        LinearLayout kcol = new LinearLayout(this);
        kcol.setOrientation(LinearLayout.VERTICAL);
        kcol.addView(tv("后台保活", 14, T1, false));
        kcol.addView(tv("Android 由前台服务/电池策略决定", 11, T3, false));
        ka.addView(kcol, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        Button chk = solid("检查", FILL, BRAND);
        chk.setOnClickListener(v -> log("[keep] 电池优化白名单："
                + (isIgnoringBattery() ? "已加入" : "未加入（设置→电池→不受限制）")));
        ka.addView(chk);
        kc.addView(ka);
        line(kc);
        LinearLayout as = new LinearLayout(this);
        as.setOrientation(LinearLayout.VERTICAL);
        as.addView(tv("开机自启", 14, T1, false));
        as.addView(tv("三方应用只能查状态，开关需你在系统设置里改", 11, T3, false));
        kc.addView(as);
        c.addView(kc);

        // 蓝牙状态
        LinearLayout bc = card();
        bc.addView(titleRow("蓝牙状态", "", 0));
        tvBleState = tv("未连接", 14, T1, false);
        bc.addView(dataRow("蓝牙状态", tvBleState));
        tvTarget = tv("未发现", 14, T1, false);
        bc.addView(dataRow("目标车", tvTarget));
        line(bc);

        LinearLayout dr = new LinearLayout(this);
        dr.setOrientation(LinearLayout.HORIZONTAL);
        dr.setGravity(Gravity.CENTER_VERTICAL);
        dr.addView(tv("附近的蓝牙设备", 14, T1, false),
                new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        Button scan = solid("扫描", BRAND, Color.WHITE);
        scan.setOnClickListener(v -> {
            llDevices.removeAllViews();
            ble.scanAndConnect(12);
        });
        dr.addView(scan);
        bc.addView(dr);

        llDevices = new LinearLayout(this);
        llDevices.setOrientation(LinearLayout.VERTICAL);
        LinearLayout.LayoutParams dlp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        dlp.topMargin = dp(8);
        bc.addView(llDevices, dlp);
        c.addView(bc);

        tvRecentLog = tv("", 11, T3, false);
        c.addView(tvRecentLog);
        return sv;
    }

    private boolean isIgnoringBattery() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true;
        android.os.PowerManager pm = (android.os.PowerManager) getSystemService(POWER_SERVICE);
        return pm != null && pm.isIgnoringBatteryOptimizations(getPackageName());
    }

    private void loadFav() {
        fav.clear();
        String raw = Store.str("favCmds", "");
        if (raw.isEmpty()) {
            // 默认：解锁/闭锁 大，后备箱/空调/启动 中，寻车/天窗 小
            fav.add(new int[]{1, 2}); fav.add(new int[]{2, 2});
            fav.add(new int[]{10, 1}); fav.add(new int[]{11, 1});
            fav.add(new int[]{23, 1}); fav.add(new int[]{47, 1});
            fav.add(new int[]{16, 0}); fav.add(new int[]{3, 0});
            saveFav();
            return;
        }
        for (String seg : raw.split(",")) {
            String[] kv = seg.split(":");
            if (kv.length != 2) continue;
            try {
                int o = Integer.parseInt(kv[0]);
                int sz = Integer.parseInt(kv[1]);
                if (findCmd(o) != null) fav.add(new int[]{o, Math.max(0, Math.min(2, sz))});
            } catch (Exception ignored) { }
        }
        if (fav.isEmpty()) fav.add(new int[]{1, 2});
    }

    private void saveFav() {
        StringBuilder sb = new StringBuilder();
        for (int[] f : fav) {
            if (sb.length() > 0) sb.append(",");
            sb.append(f[0]).append(":").append(f[1]);
        }
        Store.setStr("favCmds", sb.toString());
    }

    private boolean favHas(int opr) {
        for (int[] f : fav) if (f[0] == opr) return true;
        return false;
    }

    private void favToggle(int opr) {
        for (int i = 0; i < fav.size(); i++) {
            if (fav.get(i)[0] == opr) { fav.remove(i); saveFav(); return; }
        }
        fav.add(new int[]{opr, 1});
        saveFav();
    }

    private CloudCmds.Cmd findCmd(int opr) {
        for (CloudCmds.Cmd c : CloudCmds.ALL) if (c.opr == opr) return c;
        return null;
    }

    private String szName(int sz) { return sz == 2 ? "大" : (sz == 1 ? "中" : "小"); }

    private void renderGroups() {
        llGroups.removeAllViews();
        List<String> order = new ArrayList<>();
        order.add("常用");
        order.addAll(groups.keySet());
        for (String g : order) {
            final String gname = g;
            boolean on = g.equals(cmdGroup);
            TextView t = tv(g, 13, on ? Color.WHITE : T2, on);
            t.setPadding(dp(14), dp(7), dp(14), dp(7));
            t.setBackground(bg(on ? BRAND : FILL, 16));
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            lp.rightMargin = dp(8);
            t.setLayoutParams(lp);
            t.setOnClickListener(v -> { cmdGroup = gname; renderGroups(); renderCmdGrid(); });
            llGroups.addView(t);
        }
    }

    /** 蓝牙版面：解锁/闭锁各占半行（大），尾门两个小块在下（小） */
    private void renderNearGrid() {
        if (llNearGrid == null) return;
        llNearGrid.removeAllViews();

        // ① 主控：解锁 / 闭锁
        LinearLayout row1 = new LinearLayout(this);
        row1.setOrientation(LinearLayout.HORIZONTAL);
        String[][] mainItems = {{"解锁车门", "1", "DOOR_UNLOCK"}, {"闭锁车门", "2", "DOOR_LOCK"}};
        for (int i = 0; i < mainItems.length; i++) {
            row1.addView(nearCell(mainItems[i][0], Integer.parseInt(mainItems[i][1]), true),
                    weighted(dp(6)));
        }
        llNearGrid.addView(row1);

        // ② 尾门：打开 / 关闭（小块）
        LinearLayout row2 = new LinearLayout(this);
        row2.setOrientation(LinearLayout.HORIZONTAL);
        String[][] trunkItems = {{"打开后备箱", "10", "TRUNK_UNLOCK"}, {"关闭后备箱", "11", "TRUNK_LOCK"}};
        for (int i = 0; i < trunkItems.length; i++) {
            row2.addView(nearCell(trunkItems[i][0], Integer.parseInt(trunkItems[i][1]), false),
                    weighted(dp(6)));
        }
        LinearLayout.LayoutParams r2p = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        r2p.topMargin = dp(10);
        llNearGrid.addView(row2, r2p);
    }

    private LinearLayout.LayoutParams weighted(int rightMargin) {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0,
                ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
        lp.rightMargin = rightMargin;
        return lp;
    }

    /** 一个蓝牙动作块。big=true 用于解锁/闭锁（更高更醒目），false 用于尾门（小一号） */
    private LinearLayout nearCell(String label, int opr, boolean big) {
        LinearLayout cell = new LinearLayout(this);
        cell.setOrientation(LinearLayout.VERTICAL);
        cell.setGravity(android.view.Gravity.CENTER);
        cell.setBackground(bg(FILL, big ? 18 : 14));
        cell.setMinimumHeight(dp(big ? 128 : 66));

        // 安卓端没有官方图标资源，用字号/字重区分主次
        TextView t = tv(label, big ? 17 : 12, big ? T1 : T2, big);
        t.setGravity(android.view.Gravity.CENTER);
        cell.addView(t);
        cell.setOnClickListener(v -> doNear(opr, label));
        return cell;
    }

    /** 云端开关切换时，两个版面互斥显示 */
    private void refreshChannelUi() {
        int cloudVis = cloudCmdOn ? android.view.View.VISIBLE : android.view.View.GONE;
        int nearVis = cloudCmdOn ? android.view.View.GONE : android.view.View.VISIBLE;
        if (llCloudGroupScroll != null) llCloudGroupScroll.setVisibility(cloudVis);
        if (llCmdGrid != null) llCmdGrid.setVisibility(cloudVis);
        if (tvCmdFooter != null) tvCmdFooter.setVisibility(cloudVis);
        if (llNearGrid != null) llNearGrid.setVisibility(nearVis);
        if (tvNearFooter != null) tvNearFooter.setVisibility(nearVis);
    }

    /** 蓝牙版面点击：opr 1 解锁 / 2 上锁 / 10 开尾门 / 11 关尾门 / 12 尾门停止 */
    private void doNear(int opr, String label) {
        if (ble == null) { toast("蓝牙未就绪"); return; }
        log("[near] 蓝牙版面点「" + label + "」opr=" + opr);
        tvLastCmd.setText("「" + label + "」下发中…");
        switch (opr) {
            case 1: ble.nearLock(true); break;
            case 2: ble.nearLock(false); break;
            case 10: ble.nearTrunk(true); break;
            case 11: ble.nearTrunk(false); break;
            default: toast("这条指令还没做蓝牙帧");
        }
    }

    private void renderCmdGrid() {
        llCmdGrid.removeAllViews();
        if ("常用".equals(cmdGroup)) { renderFavGrid(); return; }
        List<CloudCmds.Cmd> list = groups.get(cmdGroup);
        if (list == null) return;
        LinearLayout row = null;
        for (int i = 0; i < list.size(); i++) {
            if (i % 3 == 0) {
                row = new LinearLayout(this);
                row.setOrientation(LinearLayout.HORIZONTAL);
                LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
                lp.topMargin = dp(8);
                llCmdGrid.addView(row, lp);
            }
            CloudCmds.Cmd cmd = list.get(i);
            Button b = solid(cmd.name, FILL, T1);
            b.setTextSize(12);
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, dp(40), 1f);
            lp.rightMargin = dp(8);
            b.setLayoutParams(lp);
            b.setOnClickListener(v -> doCloudCmd(cmd));
            row.addView(b);
        }
    }

    /** 常用：大中小三档混排 + 编辑态 */
    private void renderFavGrid() {
        // ★【2026-10-28 20:4x 修】这里以前没有清空 llCmdGrid，而编辑态的每个回调
        // （编辑/大中小/↑↓/✕/网格里的指令）都直接调用本方法 —— 每点一次整个「常用」块
        // 就往下再叠一份，「常用 · N 个」表头和编辑行越叠越多，编辑根本没法用。
        android.util.Log.w("netaUI", "renderFavGrid edit=" + favEdit
                + " childBefore=" + (llCmdGrid == null ? -1 : llCmdGrid.getChildCount()));
        llCmdGrid.removeAllViews();
        LinearLayout head = new LinearLayout(this);
        head.setOrientation(LinearLayout.HORIZONTAL);
        head.setGravity(Gravity.CENTER_VERTICAL);
        head.addView(tv("常用 · " + fav.size() + " 个", 12, T2, false),
                new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        TextView ed = tv(favEdit ? "完成" : "编辑", 12, BRAND, true);
        ed.setPadding(dp(12), dp(5), dp(12), dp(5));
        ed.setBackground(bg(BRAND_LIGHT, 16));
        ed.setOnClickListener(v -> { favEdit = !favEdit; renderFavGrid(); });
        head.addView(ed);
        llCmdGrid.addView(head);

        if (favEdit) {
            for (int i = 0; i < fav.size(); i++) {
                final int[] f = fav.get(i);
                CloudCmds.Cmd c = findCmd(f[0]);
                LinearLayout row = new LinearLayout(this);
                row.setOrientation(LinearLayout.HORIZONTAL);
                row.setGravity(Gravity.CENTER_VERTICAL);
                row.setPadding(0, dp(6), 0, dp(6));
                row.addView(tv(c == null ? ("opr " + f[0]) : c.name, 12, T1, false),
                        new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
                for (int sz = 2; sz >= 0; sz--) {
                    final int s2 = sz;
                    TextView t = tv(szName(sz), 11, f[1] == sz ? Color.WHITE : T2, false);
                    t.setPadding(dp(8), dp(3), dp(8), dp(3));
                    t.setBackground(bg(f[1] == sz ? BRAND : FILL, 8));
                    LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                            ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
                    lp.rightMargin = dp(4);
                    t.setOnClickListener(v -> { f[1] = s2; saveFav(); renderFavGrid(); });
                    row.addView(t, lp);
                }
                // 上移 / 下移 / 移除：安卓 Material 线框图标（不用文字字符）
                ImageView up = new ImageView(this);
                up.setImageResource(R.drawable.ic_arrow_up);
                up.setColorFilter(T2);
                up.setPadding(dp(3), dp(3), dp(3), dp(3));
                up.setOnClickListener(v -> moveFav(f[0], -1));
                row.addView(up, new LinearLayout.LayoutParams(dp(26), dp(26)));
                ImageView dn = new ImageView(this);
                dn.setImageResource(R.drawable.ic_arrow_down);
                dn.setColorFilter(T2);
                dn.setPadding(dp(3), dp(3), dp(3), dp(3));
                dn.setOnClickListener(v -> moveFav(f[0], 1));
                row.addView(dn, new LinearLayout.LayoutParams(dp(26), dp(26)));
                ImageView del = new ImageView(this);
                del.setImageResource(R.drawable.ic_close);
                del.setColorFilter(0xFFD93A3A);
                del.setPadding(dp(3), dp(3), 0, dp(3));
                del.setOnClickListener(v -> { favToggle(f[0]); renderFavGrid(); });
                row.addView(del, new LinearLayout.LayoutParams(dp(26), dp(26)));
                llCmdGrid.addView(row);
            }
            line(llCmdGrid);
            llCmdGrid.addView(tv("点一下加入常用（已加入的再点即移出）", 11, T3, false));
            LinearLayout grid = null;
            CloudCmds.Cmd[] all = CloudCmds.ALL;
            for (int i = 0; i < all.length; i++) {
                if (i % 3 == 0) {
                    grid = new LinearLayout(this);
                    grid.setOrientation(LinearLayout.HORIZONTAL);
                    LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
                    lp.topMargin = dp(6);
                    llCmdGrid.addView(grid, lp);
                }
                CloudCmds.Cmd c = all[i];
                boolean on = favHas(c.opr);
                Button b = solid(c.name, on ? BRAND_LIGHT : FILL, on ? BRAND : T2);
                b.setTextSize(11);
                LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, dp(36), 1f);
                lp.rightMargin = dp(6);
                b.setLayoutParams(lp);
                b.setOnClickListener(v -> { favToggle(c.opr); renderFavGrid(); });
                grid.addView(b);
            }
            return;
        }

        // 展示态：大(2)=整行 / 中(1)=一行 2 个 / 小(0)=一行 3 个
        // ★【2026-10-28 21:1x 修】原来只有一个 usedSlots 计数且大按钮那一路没有归零：
        //   大按钮行把 row 指向自己后 continue，接着的中/小按钮就往"大按钮那一行"里塞，
        //   而大按钮是 MATCH_PARENT 宽度 → 挤到屏幕外，看图就是"只显示三栏、后面的不见了"。
        //   现在按档位各走各的行，换档或行满都新起一行；行尾不再留右间距。
        LinearLayout row = null;
        int rowCols = 0;   // 当前行能放几列（2 或 3）
        int used = 0;      // 当前行已放几个
        for (int[] f : fav) {
            CloudCmds.Cmd c = findCmd(f[0]);
            if (c == null) continue;
            int sz = f[1];                 // 2=大 1=中 0=小
            if (sz == 2) {
                // 大：独占整行，并把"当前行"清掉，后面的按钮必须另起一行
                row = null;
                rowCols = 0;
                used = 0;
                LinearLayout lr = new LinearLayout(this);
                lr.setOrientation(LinearLayout.HORIZONTAL);
                LinearLayout.LayoutParams llp = new LinearLayout.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
                llp.topMargin = dp(8);
                llCmdGrid.addView(lr, llp);
                Button lb = solid(c.name, BRAND_LIGHT, BRAND);
                lb.setTextSize(16);
                lb.setGravity(Gravity.CENTER);
                lb.setOnClickListener(v -> doCloudCmd(c));
                lr.addView(lb, new LinearLayout.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT, dp(58)));
                continue;
            }
            final int cols = sz == 1 ? 2 : 3;
            if (row == null || rowCols != cols || used >= cols) {
                row = new LinearLayout(this);
                row.setOrientation(LinearLayout.HORIZONTAL);
                LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
                lp.topMargin = dp(8);
                llCmdGrid.addView(row, lp);
                rowCols = cols;
                used = 0;
            }
            Button b = solid(c.name, FILL, T1);
            b.setTextSize(sz == 1 ? 14 : 12);
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                    0, dp(sz == 1 ? 52 : 44), 1f);
            if (used < cols - 1) {
                lp.rightMargin = dp(8);    // 行尾那个不加右间距，否则右边会空一块
            }
            b.setLayoutParams(lp);
            b.setOnClickListener(v -> doCloudCmd(c));
            row.addView(b);
            used++;
        }
    }

    private void moveFav(int opr, int dir) {
        for (int i = 0; i < fav.size(); i++) {
            if (fav.get(i)[0] != opr) continue;
            int j = i + dir;
            if (j < 0 || j >= fav.size()) return;
            int[] t = fav.get(i);
            fav.set(i, fav.get(j));
            fav.set(j, t);
            saveFav();
            renderFavGrid();
            return;
        }
    }

    // ═════════════════ 车况 ═════════════════

    private View buildStatusPage() {
        ScrollView sv = page();
        LinearLayout c = inner(sv);

        // 我的车辆（支持多车 / 哪吒 S 等其它车型）
        LinearLayout vhc = card();
        LinearLayout vhr = new LinearLayout(this);
        vhr.setOrientation(LinearLayout.HORIZONTAL);
        vhr.setGravity(Gravity.CENTER_VERTICAL);
        vhr.addView(tv("我的车辆", 16, T1, true),
                new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        Button rl = solid("刷新", BRAND_LIGHT, BRAND);
        rl.setOnClickListener(v -> refreshVehicles());
        vhr.addView(rl);
        vhc.addView(vhr);
        tvVehicleHint = tv(token.isEmpty() ? "登录后读取绑定车辆" : "点右上「刷新」读取", 11, T3, false);
        vhc.addView(tvVehicleHint);
        llVehicles = new LinearLayout(this);
        llVehicles.setOrientation(LinearLayout.VERTICAL);
        vhc.addView(llVehicles);
        c.addView(vhc);

        LinearLayout lc = card();
        LinearLayout lr = new LinearLayout(this);
        lr.setOrientation(LinearLayout.HORIZONTAL);
        lr.setGravity(Gravity.CENTER_VERTICAL);
        lr.addView(tv("当前位置", 16, T1, true),
                new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        Button read = solid("读取", BRAND, Color.WHITE);
        read.setOnClickListener(v -> doVehicleData());
        lr.addView(read);
        lc.addView(lr);
        tvAddr = tv("（还没读取）", 15, T1, true);
        LinearLayout.LayoutParams alp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        alp.topMargin = dp(8);
        lc.addView(tvAddr, alp);
        tvCloudPos = tv("云端定位 —", 11, T3, false);
        lc.addView(tvCloudPos);
        c.addView(lc);

        // 胎压
        LinearLayout tc = card();
        tc.addView(titleRow("胎压", "", 0));
        tvTireFL = tv("—", 20, T1, true);
        tvTireFR = tv("—", 20, T1, true);
        tvTireRL = tv("—", 20, T1, true);
        tvTireRR = tv("—", 20, T1, true);
        tc.addView(tireRow("左前", tvTireFL, "右前", tvTireFR));
        tc.addView(tireRow("左后", tvTireRL, "右后", tvTireRR));
        c.addView(tc);

        tvDataAt = tv("数据 未拉取", 11, T3, false);
        c.addView(tvDataAt);

        // 尾门状态（鸿蒙端卡片上那个尾门图标的数据源；安卓这边以文字呈现）
        tvTrunk = tv("尾门 —", 12, T2, false);
        c.addView(tvTrunk);

        // ── 位置的三个动作（鸿蒙端「车辆位置 / 手机上报位置 / 常停车点」）──
        LinearLayout locRow = new LinearLayout(this);
        locRow.setOrientation(LinearLayout.HORIZONTAL);
        locRow.setPadding(0, dp(8), 0, 0);
        Button bMap = ghost("地图打开");
        bMap.setOnClickListener(v -> openMap());
        Button bReport = ghost("上报手机位置");
        bReport.setOnClickListener(v -> reportPhoneLoc());
        Button bSpot = ghost("常停车点");
        bSpot.setOnClickListener(v -> loadParkingSpots());
        locRow.addView(bMap, new LinearLayout.LayoutParams(0, dp(36), 1f));
        locRow.addView(bReport, new LinearLayout.LayoutParams(0, dp(36), 1f));
        locRow.addView(bSpot, new LinearLayout.LayoutParams(0, dp(36), 1f));
        c.addView(locRow);
        tvParkSpot = tv("常停车点 —", 11, T3, false);
        c.addView(tvParkSpot);

        // 车辆状态
        LinearLayout vc = card();
        LinearLayout vr = new LinearLayout(this);
        vr.setOrientation(LinearLayout.HORIZONTAL);
        vr.setGravity(Gravity.CENTER_VERTICAL);
        LinearLayout vcol = new LinearLayout(this);
        vcol.setOrientation(LinearLayout.VERTICAL);
        vcol.addView(tv("车辆状态", 16, T1, true));
        vcol.addView(tv(vin, 11, T3, false));
        vr.addView(vcol, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        Button re = solid("刷新", BRAND_LIGHT, BRAND);
        re.setOnClickListener(v -> doVehicleData());
        vr.addView(re);
        vc.addView(vr);
        LinearLayout metrics = new LinearLayout(this);
        metrics.setOrientation(LinearLayout.HORIZONTAL);
        tvSoc = tv("—", 22, T1, true);
        tvMileage = tv("—", 22, T1, true);
        tvSpeed = tv("—", 22, T1, true);
        metrics.addView(metric("电量", tvSoc, "%"));
        metrics.addView(metric("总里程", tvMileage, "km"));
        metrics.addView(metric("车速", tvSpeed, "km/h"));
        LinearLayout.LayoutParams mlp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        mlp.topMargin = dp(12);
        vc.addView(metrics, mlp);
        line(vc);
        LinearLayout rc = new LinearLayout(this);
        rc.setOrientation(LinearLayout.VERTICAL);
        rc.addView(tv("续航 / 充电", 14, T1, true));
        tvRange = tv("—", 22, T1, true);
        rc.addView(tvRange);
        vc.addView(rc);
        c.addView(vc);

        tvBleCarInfo = tv("蓝牙直读：—", 11, T3, false);
        c.addView(tvBleCarInfo);
        TextView foot = tv("已登录后每 60 秒自动刷新（安卓版手动刷新同样生效）", 11, T3, false);
        LinearLayout.LayoutParams flp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        flp.topMargin = dp(10);
        c.addView(foot, flp);
        return sv;
    }

    private LinearLayout metric(String label, TextView value, String unit) {
        LinearLayout col = new LinearLayout(this);
        col.setOrientation(LinearLayout.VERTICAL);
        col.addView(tv(label, 11, T3, false));
        LinearLayout r = new LinearLayout(this);
        r.setOrientation(LinearLayout.HORIZONTAL);
        r.setGravity(Gravity.BOTTOM);
        r.addView(value);
        r.addView(tv(" " + unit, 11, T3, false));
        col.addView(r);
        col.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        return col;
    }

    private LinearLayout tireRow(String l1, TextView v1, String l2, TextView v2) {
        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setPadding(0, dp(6), 0, dp(6));
        row.addView(chip(l1, v1), new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
        lp.leftMargin = dp(10);
        row.addView(chip(l2, v2), lp);
        return row;
    }

    private LinearLayout chip(String label, TextView value) {
        LinearLayout col = new LinearLayout(this);
        col.setOrientation(LinearLayout.VERTICAL);
        col.setBackground(bg(FILL, 12));
        col.setPadding(dp(12), dp(10), dp(12), dp(10));
        col.addView(tv(label, 11, T3, false));
        col.addView(value);
        return col;
    }

    // ═════════════════ 钥匙 ═════════════════

    private View buildKeyPage() {
        ScrollView sv = page();
        LinearLayout c = inner(sv);

        LinearLayout ac = card();
        ac.addView(titleRow("账号", token.isEmpty() ? "未登录" : "已登录", token.isEmpty() ? T3 : OK));
        tvAccount = tv("", 12, T3, false);
        ac.addView(tvAccount);
        tvOnline = tv("云端状态检查中…", 12, T3, false);
        ac.addView(tvOnline);
        tvKeyValid = tv("", 12, T3, false);
        LinearLayout.LayoutParams kvlp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        kvlp.topMargin = dp(4);
        ac.addView(tvKeyValid, kvlp);
        etPhone = field("手机号", Store.str("phone", ""), false);
        etPhone.setInputType(InputType.TYPE_CLASS_NUMBER);
        ac.addView(etPhone);
        etCode = field("短信验证码", "", false);
        etCode.setInputType(InputType.TYPE_CLASS_NUMBER);
        ac.addView(etCode);
        Button sendCode = ghost("发码");
        Button login = ghost("登录");
        sendCode.setOnClickListener(v -> doSendCode());
        login.setOnClickListener(v -> doLogin());
        ac.addView(rowOf(sendCode, login));
        Button logout = ghost("退出登录");
        logout.setTextColor(DANGER);
        logout.setOnClickListener(v -> new android.app.AlertDialog.Builder(this)
                .setTitle("退出登录？")
                .setMessage("退出后云端车控、车况、刷新钥匙都不能用了；已签发的数字钥匙会保留，蓝牙解锁照旧可用。重新登录需要短信验证码。")
                .setNegativeButton("取消", null)
                .setPositiveButton("确认退出", (d, w) -> {
                    token = "";
                    Store.setStr("token", "");
                    refreshHeader();
                    toast("已退出登录");
                })
                .show());
        ac.addView(rowOf(logout));
        c.addView(ac);

        LinearLayout kc = card();
        kc.addView(titleRow("数字钥匙", key == null ? "未签发" : "已签发", key == null ? T3 : OK));
        tvKeyInfo = tv("", 12, T2, false);
        kc.addView(tvKeyInfo);
        checkCloudOnline();
        refreshKeyValidity();
        tvKeyBackup = tv("备份状态检查中…", 12, T2, false);
        LinearLayout.LayoutParams kbp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        kbp.topMargin = dp(4);
        kc.addView(tvKeyBackup, kbp);
        // 【2026-10-28 15:4x】清除本地钥匙：抹掉 Storage 里的钥匙与回滚副本，回到「未签发」，
        // 方便点刷新看新钥匙有没有下发成功（设备密钥/登录态/备份都不动）
        // 握手详情（鸿蒙端「钥匙」页同款）：验签/执行态/白名单/钥匙版本
        tvKeyAck = tv(ackSummary.isEmpty() ? "握手 —（连上蓝牙车后自动填）" : ("握手 " + ackSummary), 11, T3, false);
        LinearLayout.LayoutParams kap = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        kap.topMargin = dp(6);
        kc.addView(tvKeyAck, kap);

        // 钥匙修复向导：一条链路上最容易出问题的三处，逐个给出结论和一键修复
        Button fixWiz = ghost("钥匙用不了？修复向导");
        fixWiz.setTextColor(0xFFF5822B);
        fixWiz.setOnClickListener(v -> showFixWizard());
        LinearLayout.LayoutParams fwp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        fwp.topMargin = dp(6);
        kc.addView(fixWiz, fwp);

        Button clearKey = ghost("清除本地钥匙");
        clearKey.setTextColor(0xFFC0392B);
        clearKey.setOnClickListener(v -> new android.app.AlertDialog.Builder(this)
                .setTitle("清除本地数字钥匙？")
                .setMessage("会把本机存的钥匙（含加密副本与回滚副本）全部清掉，板块回到「未签发」。\n\n"
                        + "设备密钥、登录态、VIN、服务器上的备份都不受影响。\n"
                        + "清除后点「刷新钥匙」可重新下载服务器上的钥匙，用来确认新钥匙是否下发成功。")
                .setNegativeButton("取消", null)
                .setPositiveButton("清除", (d, w) -> clearLocalKey())
                .show());
        LinearLayout.LayoutParams cklp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, dp(40));
        cklp.topMargin = dp(8);
        kc.addView(clearKey, cklp);

        Button refreshKey = primary("刷新钥匙（重新签发/激活）");
        refreshKey.setOnClickListener(v -> new android.app.AlertDialog.Builder(this)
                .setTitle("刷新钥匙？")
                .setMessage("会重新签发/激活钥匙并重启蓝牙引擎。现在钥匙能用的话不要点，只有车边连得上但车不解锁时才需要。")
                .setNegativeButton("取消", null)
                .setPositiveButton("确认刷新", (d, w) -> doProvisionKey())
                .show());
        LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, dp(44));
        rlp.topMargin = dp(10);
        kc.addView(refreshKey, rlp);

        // 更换 / 还原设备密钥（只在车端不认主号时才用）
        LinearLayout kr = new LinearLayout(this);
        kr.setOrientation(LinearLayout.HORIZONTAL);
        TextView rot = tv("更换设备密钥", 12, WARN, true);
        rot.setPadding(0, dp(8), 0, dp(8));
        rot.setOnClickListener(v -> new android.app.AlertDialog.Builder(this)
                .setTitle("更换设备密钥对？")
                .setMessage("会生成新的 P-256 密钥并重新签发钥匙。现在钥匙能用的话不要点。失败可以点「还原设备密钥」退回原样。")
                .setNegativeButton("取消", null)
                .setPositiveButton("确认更换", (d, w) -> rotateDeviceKey())
                .show());
        kr.addView(rot, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        TextView rkey = tv("还原设备密钥", 12, T2, true);
        rkey.setPadding(0, dp(8), 0, dp(8));
        rkey.setOnClickListener(v -> new android.app.AlertDialog.Builder(this)
                .setTitle("还原设备密钥？")
                .setMessage("把私钥/公钥/钥匙原文恢复成更换前那一份，然后重启引擎。")
                .setNegativeButton("取消", null)
                .setPositiveButton("确认还原", (d, w) -> restoreDeviceKey())
                .show());
        kr.addView(rkey);
        kc.addView(kr);
        Button abandon = ghost("作废旧车主钥匙并重签");
        abandon.setTextColor(DANGER);
        abandon.setOnClickListener(v -> doAbandonAndReissue());
        kc.addView(rowOf(abandon));
        c.addView(kc);

        // 身份备份（未登录备份前只看得到「备份名 + 口令 + 登录」）
        LinearLayout bc = card();
        bc.addView(titleRow("身份备份 / 恢复", "", 0));
        bc.addView(tv("一个号一份、可自定义名字；口令只在本机参与加解密，服务器只存密文\n"
                + "★ 备份内容要用「备份名 + 口令」登录验证后才能查看 / 恢复\n"
                + "★ 登录备份后只显示该备份名对应账号的备份", 11, T3, false));
        // 账号行：显示当前账号 + 退出登录（只清登录态，设备身份与钥匙保留，蓝牙照旧可用）
        bkAccountRow = new LinearLayout(this);
        bkAccountRow.setOrientation(LinearLayout.HORIZONTAL);
        bkAccountRow.setGravity(Gravity.CENTER_VERTICAL);
        bkAccountRow.setBackground(bg(FILL, 10));
        bkAccountRow.setPadding(dp(10), dp(8), dp(10), dp(8));
        bkAccountTv = tv("", 12, T2, false);
        bkAccountRow.addView(bkAccountTv, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        // 管理员才有「管理备份名」入口（添加 / 删除 / 升级管理员）
        btnBkAdmin = ghost("管理备份名");
        btnBkAdmin.setTextSize(12);
        btnBkAdmin.setTextColor(BRAND);
        btnBkAdmin.setVisibility(View.GONE);
        btnBkAdmin.setOnClickListener(v -> openAccountAdmin());
        bkAccountRow.addView(btnBkAdmin);
        Button bkLogout = ghost("退出备份登录");
        bkLogout.setTextSize(12);
        bkLogout.setTextColor(DANGER);
        bkLogout.setOnClickListener(v -> new android.app.AlertDialog.Builder(this)
                .setTitle("退出备份登录？")
                .setMessage("只退出上面这个备份账号（下次要用「备份名 + 口令」重新登录）。\n"
                        + "主账号、设备身份、数字钥匙、蓝牙都不受影响。")
                .setNegativeButton("取消", null)
                .setPositiveButton("确认退出", (d, w) -> doBkLogout())
                .show());
        bkAccountRow.addView(bkLogout);
        bc.addView(bkAccountRow, lp(0, 8, 0, 0));

        // ── 未解锁面板 ──
        bkLockedPanel = new LinearLayout(this);
        bkLockedPanel.setOrientation(LinearLayout.VERTICAL);
        etBkName = field("备份名", "", false);
        bkLockedPanel.addView(etBkName);
        etBkPass = field("口令（至少 6 位）", "", true);
        bkLockedPanel.addView(etBkPass);
        Button loginBk = ghost("登录备份");
        loginBk.setTextColor(Color.WHITE);
        loginBk.setBackground(bg(BRAND, 18));
        loginBk.setOnClickListener(v -> doBackupLogin());
        Button newBk = ghost("新建 / 覆盖备份");
        newBk.setOnClickListener(v -> doBackup());
        btnBkNew = newBk;
        bkLockedPanel.addView(rowOf(loginBk, newBk));
        bkLockedPanel.addView(tv("同一个备份名再次备份时，服务器会删掉旧的那份，只保留最新", 10, T3, false));
        bc.addView(bkLockedPanel);

        // ── 已解锁面板 ──
        bkUnlockedPanel = new LinearLayout(this);
        bkUnlockedPanel.setOrientation(LinearLayout.VERTICAL);
        LinearLayout vrow = new LinearLayout(this);
        vrow.setOrientation(LinearLayout.HORIZONTAL);
        vrow.setGravity(Gravity.CENTER_VERTICAL);
        vrow.setBackground(bg(BRAND_LIGHT, 10));
        vrow.setPadding(dp(10), dp(8), dp(10), dp(8));
        tvBkVerified = tv("已验证", 12, OK, false);
        vrow.addView(tvBkVerified, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        TextView lockTv = tv("锁定", 12, T3, false);
        lockTv.setPadding(dp(8), dp(4), dp(8), dp(4));
        lockTv.setOnClickListener(v -> setBkUnlocked(false, ""));
        vrow.addView(lockTv);
        bkUnlockedPanel.addView(vrow);
        etBkLabel = field("备注名（自命名，如「主号」「副号」，留空用备份名）", "", false);
        bkUnlockedPanel.addView(etBkLabel);
        Button bkp = ghost("备份到服务器");
        Button rst = ghost("从服务器恢复");
        bkp.setOnClickListener(v -> doBackup());
        rst.setOnClickListener(v -> doRestore());
        bkUnlockedPanel.addView(rowOf(bkp, rst));
        Button bkl = ghost("刷新备份列表");
        bkl.setOnClickListener(v -> refreshBkList());
        bkUnlockedPanel.addView(rowOf(bkl));
        tvBkMsg = tv("", 12, T3, false);
        bkUnlockedPanel.addView(tvBkMsg);
        llBkList = new LinearLayout(this);
        llBkList.setOrientation(LinearLayout.VERTICAL);
        bkUnlockedPanel.addView(llBkList);
        bc.addView(bkUnlockedPanel);
        setBkUnlocked(false, "");
        c.addView(bc);

        // 应用更新
        LinearLayout uc = card();
        uc.addView(titleRow("应用更新", Version.NAME, BRAND));
        tvUpdateInfo = tv("当前 " + Version.NAME + "（vc=" + Version.CODE + "）", 12, T2, false);
        uc.addView(tvUpdateInfo);
        tvUpdateNotes = tv("本版本更新内容读取中…", 11, T3, false);
        LinearLayout.LayoutParams unlp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        unlp.topMargin = dp(4);
        uc.addView(tvUpdateNotes, unlp);
        Button chk = primary("检查更新");
        chk.setOnClickListener(v -> checkUpdate());
        LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, dp(44));
        clp.topMargin = dp(10);
        uc.addView(chk, clp);
        Button dl = ghost("下载并安装");
        dl.setOnClickListener(v -> downloadAndInstall());
        uc.addView(rowOf(dl));
        c.addView(uc);

        TextView note = tv("不要卸载 App，否则设备 ID 会变，已签发的钥匙将失效", 11, Color.parseColor("#8A5A00"), false);
        note.setBackground(bg(Color.parseColor("#FFF7E6"), 12));
        note.setPadding(dp(12), dp(10), dp(12), dp(10));
        LinearLayout.LayoutParams nlp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        nlp.topMargin = dp(6);
        c.addView(note, nlp);

        // ── 分享（官方分享 + 本地钥匙分享）──
        c.addView(buildShareCard());

        return sv;
    }

    // ═════════════════ 调试 ═════════════════

      private View buildDebugPage() {
          ScrollView sv = page();
          LinearLayout c = inner(sv);

          // 界面车型：登录识别什么车型就进哪套界面；这里可以手动切过去看另一套长什么样
          LinearLayout pf = card();
          pf.addView(tv("界面车型", 16, T1, true));
          pf.addView(tv("登录识别到车型会自动切到对应界面；这里可临时切过去看另一套（写死在本地，不影响账号）",
                  11, T3, false));
          LinearLayout pr = new LinearLayout(this);
          pr.setOrientation(LinearLayout.HORIZONTAL);
          String[][] opts = {{"跟随登录", ""}, {"哪吒L", "L"}, {"哪吒S", "S"}, {"通用", "generic"}};
          for (String[] o : opts) {
              Button b = solid(o[0], "".equals(o[1]) ? FILL : BRAND_LIGHT,
                      "".equals(o[1]) ? T2 : BRAND);
              b.setTextSize(12);
              LinearLayout.LayoutParams blp = new LinearLayout.LayoutParams(0, dp(40), 1f);
              blp.rightMargin = dp(6);
              b.setLayoutParams(blp);
              b.setOnClickListener(v -> {
                  if ("".equals(o[1])) {
                      Store.setStr("carProfileManual", "");
                      String mc = Store.str("lastModelCode", "");
                      String sn = Store.str("lastSeriesName", "");
                      CarProfile p2 = CarProfile.of(mc, sn);
                      CarProfile.applyDetected(mc, sn);
                      profile = p2;
                      toast("界面跟随登录识别：" + p2.title);
                  } else {
                      CarProfile.override(CarProfile.byId(o[1]));
                      profile = CarProfile.current();
                      toast("界面已切到 " + profile.title + "（临时）");
                  }
                  applyProfile();
                  log("[车型] 手动切界面 → " + profile.id + " manual=" + Store.str("carProfileManual", ""));
              });
              pr.addView(b);
          }
          pf.addView(pr, lp(0, 8, 0, 0));
          c.addView(pf);

          // 云控单步测试入口（独立页面：一个 opr 一个按键 + 独立日志，L / S 都能测）
          LinearLayout entry = card();
          entry.addView(tv("云端单步测试", 16, T1, true));
          entry.addView(tv("一个编号一个按键，自带独立日志与打标签；切到哪吒 S 也能用", 11, T3, false));
          Button goCt = solid("进入云控测试", BRAND, Color.WHITE);
          goCt.setOnClickListener(v -> openCloudTest());
          entry.addView(goCt, lp(0, 8, 0, 0));
          c.addView(entry);

        LinearLayout dc = card();
        LinearLayout dr = new LinearLayout(this);
        dr.setOrientation(LinearLayout.HORIZONTAL);
        dr.setGravity(Gravity.CENTER_VERTICAL);
        dr.addView(tv("运行日志", 16, T1, true),
                new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        Button up = solid("上传日志", BRAND, Color.WHITE);
        up.setOnClickListener(v -> uploadLogsNow());
        dr.addView(up);
        Button clr = solid("清空", FILL, T2);
        clr.setOnClickListener(v -> {
            synchronized (logBuf) { logBuf.setLength(0); }
            if (tvLog != null) tvLog.setText("");
        });
        dr.addView(clr);
        dc.addView(dr);
        tvLog = tv("（暂无日志）", 10, T1, false);
        tvLog.setTypeface(Typeface.MONOSPACE);
        LinearLayout.LayoutParams llp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        llp.topMargin = dp(8);
        dc.addView(tvLog, llp);
        c.addView(dc);
        return sv;
    }

    // ═════════════════ 日志/回调 ═════════════════

    private void log(String s) {
        String line = new java.text.SimpleDateFormat("HH:mm:ss", java.util.Locale.US)
                .format(new java.util.Date()) + " " + s + "\n";
        synchronized (logBuf) {
            logBuf.append(line);
            if (logBuf.length() > 80000) logBuf.delete(0, logBuf.length() - 80000);
        }
        ui.post(() -> {
            if (tvLog != null) tvLog.setText(logBuf.toString());
            if (tvRecentLog != null) tvRecentLog.setText("最近：" + s);
        });
        android.util.Log.i("netaL", s);
    }

    @Override public void onLog(String s) { log(s); }

    @Override public void onState(String s, boolean connected) {
        ui.post(() -> {
            if (tvBleState != null) tvBleState.setText(s);
            if (tvPill != null) {
                tvPill.setText(connected ? "已连接" : "未连接");
                tvPill.setTextColor(connected ? OK : T2);
                tvPill.setBackground(bg(connected ? alpha(OK) : FILL, 10));
            }
            if (tvTarget != null && ble != null && !ble.targetMac.isEmpty())
                tvTarget.setText(ble.targetMac);
        });
    }

    @Override public void onAck(String summary) {
        log("[ack] " + summary);
        ackSummary = summary;
        Store.setStr("ackSummary", summary);
        ui.post(() -> { if (tvKeyAck != null) tvKeyAck.setText("握手 " + summary); });
        ui.post(() -> {
            if (tvPill != null) {
                tvPill.setText("已握手");
                tvPill.setTextColor(OK);
                tvPill.setBackground(bg(alpha(OK), 10));
            }
        });
    }

    @Override public void onRssi(int rssi) {
        if (auto != null) auto.onRssi(rssi);
        // ★卡片上的 dBm 要实时刷新：以前只在连接状态变化时写一次，信号变了卡片还挂在老读数上。
        // 变化 ≥3dB 且距上次 ≥15 秒才推（部件重绘有成本，别每 100ms 一次）。
        boolean bleOn = ble != null && ble.isConnected();
        if (bleOn && Math.abs(rssi - lastCardRssi) >= 3
                && System.currentTimeMillis() - lastRssiPushAt >= 15000) {
            lastCardRssi = rssi;
            lastRssiPushAt = System.currentTimeMillis();
            cardStatusText = "已连接 " + rssi + "dBm";
            syncWidgetState();
        }
    }

    /** 引擎推断的锁态 */
    private void onAutoZone(int lockState, String detail) {
        String txt = lockState > 0 ? "已解锁" : (lockState < 0 ? "已闭锁" : "未知");
        ui.post(() -> {
            if (tvPill != null) {
                tvPill.setText(txt);
                tvPill.setTextColor(lockState > 0 ? OK : T2);
                tvPill.setBackground(bg(lockState > 0 ? alpha(OK) : FILL, 10));
            }
        });
        log("[auto] " + txt + " · " + detail);
        // 【2026-10-28 20:3x 修】lockState==0 是"未知"，以前会当成"已闭锁"写进部件
        // （lockState>0 为 false）→ 车其实没上锁，桌面卡片却显示闭锁图标。未知就别改。
        if (lockState != 0) {
            lastPillOpen = lockState > 0;
            cardStatusText = lockState > 0 ? "已解锁" : "已闭锁";
            syncWidgetState();
        }
    }

    @Override public void onLock(boolean locked, String why) {
        if (auto != null) auto.onCarLockEvent(!locked);
        log("[lock] " + (locked ? "已闭锁" : "已解锁") + " · " + why);
        lastPillOpen = !locked;
        cardStatusText = locked ? "已闭锁" : "已解锁";
        syncWidgetState();
        ui.post(() -> {
            if (tvPill != null) {
                tvPill.setText(locked ? "已闭锁" : "已解锁");
                tvPill.setTextColor(locked ? T2 : OK);
                tvPill.setBackground(bg(locked ? FILL : alpha(OK), 10));
            }
        });
    }

    @Override public void onDevice(final String name, final String mac, final int rssi) {
        try {
            handleDevice(name, mac, rssi);
        } catch (Throwable e) {
            log("[ble] 设备列表异常: " + e);
        }
    }

    private void handleDevice(final String name, final String mac, final int rssi) {
        // ★不再在这里记 carMac：onDevice 对"扫描到的每一台设备"都会回调，
        // 以前谁出现就记谁 → carMac 变成隔壁设备的地址，直连必然"没有 FFF1 服务"。
        // 真正的记忆点移到 BleSession 握手通过那一刻。
        ui.post(() -> {
            if (llDevices == null) return;
            // ★同一地址只保留一行、原地刷新 RSSI：以前每收到一包广播就加一行，
            // 车本来只有一个地址，列表里就变成一片相同的地址（22:04 日志 12 秒扫描同一台刷了几十次）。
            TextView sub = devRows.get(mac);
            if (sub != null) {
                sub.setText(mac + " · " + rssi + " dBm");
                return;
            }
            LinearLayout row = new LinearLayout(this);
            row.setOrientation(LinearLayout.HORIZONTAL);
            row.setGravity(Gravity.CENTER_VERTICAL);
            row.setPadding(0, dp(6), 0, dp(6));
            LinearLayout col = new LinearLayout(this);
            col.setOrientation(LinearLayout.VERTICAL);
            col.addView(tv(name, 13, T1, false));
            TextView subTv = tv(mac + " · " + rssi + " dBm", 10, T3, false);
            col.addView(subTv);
            row.addView(col, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
            Button con = solid("连接", FILL, BRAND);
            con.setOnClickListener(v -> ble.connectByMac(mac));
            row.addView(con);
            if (llDevices.getChildCount() < 12) {
                llDevices.addView(row);
                devRows.put(mac, subTv);
            }
        });
    }

    // ═════════════════ 账号 ═════════════════

    /** 协议名是否属于有蓝牙的通道（官方 ControlUtilKt：OMEGA=TBOE / PEPS / PKI / PKI_JIT） */
    private boolean bleProtoSupported(String proto) {
        if (proto == null) return false;
        String p = proto.trim().toUpperCase(java.util.Locale.US);
        return p.equals("OMEGA") || p.equals("PEPS") || p.equals("PKI") || p.equals("PKI_JIT")
                || p.equals("TBOE") || p.equals("1");
    }

    /** 蓝牙能不能用：看协议，blePattern 只是服务端权限位 */
    private boolean bleOkOf(Provision.Vehicle v) {
        return v != null && (v.blePattern || bleProtoSupported(v.bleProtocol));
    }

    /** 顶栏标题：按登录识别到的车型（哪吒L / 哪吒S…），没识别到就用应用名 */
    private String carTitle() {
        String t = Store.str("carTitle", "");
        return t.isEmpty() ? "哪吒车钥匙" : t;
    }

    private void setCarTitle(String seriesName, String modelCode) {
        CarProfile detected = CarProfile.of(modelCode, seriesName);
        CarProfile old = profile;
        // 手动在调试页选过界面档的，不被登录识别覆盖（方便看另一套界面）
        boolean manual = "1".equals(Store.str("carProfileManual", ""));
        if (!manual) {
            CarProfile.applyDetected(modelCode, seriesName);
            profile = detected;
        }
        Store.setStr("lastModelCode", modelCode == null ? "" : modelCode);
        Store.setStr("lastSeriesName", seriesName == null ? "" : seriesName);
        String t = Store.str("carTitle", friendlyCarName(seriesName, modelCode));
        Store.setStr("carTitle", t);
        ui.post(() -> { if (tvTitle != null) tvTitle.setText(t); });
        log("[车] 顶栏标题 → " + t + "（seriesName=" + seriesName + " modelCode=" + modelCode
                + "）· 界面档案 " + old.id + " → " + profile.id + (manual ? "（手动锁定，不跟随）" : ""));
        if (!old.id.equals(profile.id)) {
            applyProfile();
        }
    }

    /**
     * 切档案后把界面按新车型重画：标题、车控常用默认（用户没自定义过才换）。
     * 车况里的油量行不看车型，只看实车有没有回油量（哪吒 S 也有混动）。
     */
    private void applyProfile() {
        log("[车型] 应用界面档案 " + profile.id + " · " + profile.title
                + " · 油箱判定=" + (CarProfile.hasFuel() ? "有" : "无")
                + "（油量行由实车数据决定，不按车系写死）");
        ui.post(() -> {
            if (tvTitle != null) tvTitle.setText(profile.title);
            try {
                if (Store.str("favCmds", "").isEmpty()) {
                    fav.clear();
                    for (int[] f : profile.favDefaults) fav.add(new int[]{f[0], f[1]});
                    saveFav();
                    renderFavGrid();
                }
            } catch (Exception e) {
                log("[车型] 重画常用失败: " + e);
            }
            refreshHeader();
        });
    }

    /** 服务端 seriesName（形如「L系」）+ modelCode → 「哪吒L / 哪吒S」 */
    private String friendlyCarName(String seriesName, String modelCode) {
        String sn = seriesName == null ? "" : seriesName.trim();
        String mc = modelCode == null ? "" : modelCode.trim().toUpperCase(java.util.Locale.US);
        if ("EP32".equals(mc) || sn.contains("L系")) return "哪吒L";
        if ("EP40".equals(mc) || sn.contains("S系")) return "哪吒S";
        String nm = sn.replace("系", "").trim();
        if (nm.isEmpty()) return "哪吒车钥匙";
        return nm.startsWith("哪吒") ? nm : ("哪吒" + nm);
    }

    private void refreshHeader() {
        ui.post(() -> {
            String p = Store.str("phone", "");
            if (tvSub != null)
                tvSub.setText((token.isEmpty() ? "未登录" : ("已登录 · " + (p.isEmpty() ? userName : p)))
                        + " · " + Version.NAME);
            if (tvAccount != null)
                tvAccount.setText(token.isEmpty() ? "未登录"
                        : ("已登录 " + p + "\nuserName=" + userName + "\nVIN=" + vin));
            if (bkAccountRow != null && bkAccountTv != null) {
                String acct = bkAccount();
                // ★【2026-10-28 23:1x】必须**本次**登录备份成功（bkUnlocked）才显示；
                // 单看 Store 里的账号会残留上一次的登录态
                boolean showAcct = bkUnlocked && !acct.isEmpty();
                bkAccountRow.setVisibility(showAcct ? View.VISIBLE : View.GONE);
                boolean isAdmin = "admin".equals(Store.str("bkRole", ""));
                bkAccountTv.setText("备份区账号：" + acct + (isAdmin ? "（管理员）" : ""));
                if (btnBkAdmin != null) btnBkAdmin.setVisibility(isAdmin ? View.VISIBLE : View.GONE);
                bkAccountTv.setTextColor(T1);
            }
            if (btnBkNew != null) {
                // 未登录：只能登录备份 + 恢复，不能新建/覆盖
                // 备份区独立：能不能新建只看有没有填备份名+口令（不看主账号）
                boolean canNew = true;
                btnBkNew.setEnabled(canNew);
                btnBkNew.setAlpha(canNew ? 1f : 0.45f);
                btnBkNew.setText("新建 / 覆盖备份");
            }
        });
    }

    /**
     * 把当前身份交给蓝牙会话。
     * ★【2026-10-28 22:1x】22:10 日志：`✗ 本机没有可用钥匙/私钥（key=null devKey=null）` ——
     * 主界面从来没调用过 BleSession.start(...)（只有 KeyService 里调了），
     * 所以主界面的 ble 永远拿不到 key/devKey，握手必然停在这一行。
     * 凡是 devKey/key 变化的地方都要调一次。
     */
    private void syncBleIdentity() {
        if (ble == null) return;
        ble.start(devKey, key, Store.deviceId());
        log("[ble] 身份已交给蓝牙会话: devKey=" + (devKey == null ? "null" : "有")
                + " key=" + (key == null ? "null" : "有") + " deviceId=" + Store.deviceId());
    }

    /**
     * 把一份身份（来自备份或别人分享）落到本机并立刻生效。
     * 和「从服务器恢复」走同一套：设备ID/私钥/钥匙/账号/登录态全写回，然后重建蓝牙身份。
     */
    private void applyIdentity(final Backup.Identity id) {
        if (id == null) return;
        if (!id.serialNo.isEmpty()) Store.setStr("serialNo", id.serialNo);
        if (!id.devicePriDer.isEmpty()) Store.setStr("devicePriDer", id.devicePriDer);
        if (!id.devicePubDer.isEmpty()) Store.setStr("devicePubDer", id.devicePubDer);
        if (!id.keyData.isEmpty()) Store.setStr("keyData", id.keyData);
        if (!id.userName.isEmpty()) { userName = id.userName; Store.setStr("userName", id.userName); }
        if (!id.phone.isEmpty()) Store.setStr("phone", id.phone);
        if (!id.vin.isEmpty()) { vin = id.vin; Store.setStr("vin", id.vin); }
        if (!id.token.isEmpty()) Store.setStr("token", id.token);
        if (!id.refreshToken.isEmpty()) Store.setStr("refreshToken", id.refreshToken);
        token = Store.str("token", "");
        devKey = DevKey.load(Store.str("devicePriDer", ""), Store.str("devicePubDer", ""));
        if (devKey == null) log("[share] 私钥加载失败: " + DevKey.lastNote);
        key = null;
        if (!id.keyData.isEmpty()) {
            try { key = KeyDer.parseB64(id.keyData); } catch (Exception e) { log("[share] 钥匙解析失败: " + e); }
        }
        syncBleIdentity();
        IdentityVault.snap(this);
        ui.post(() -> {
            refreshHeader();
            refreshKeyInfo();
            toast("已应用分享的钥匙");
        });
        log("[share] 身份已应用: keyID=" + (key == null ? "?" : key.keyID)
                + " 设备ID=" + Store.deviceId());
    }

    // ═════════════════ 分享（官方 + 本地钥匙分享） ═════════════════

    private LinearLayout llShareOut, llShareIn;
    private EditText etShareTarget, etShareDays;
    private TextView tvShareMsg;
    /** 分享栏是否展开（记住上次状态） */
    private boolean shareOpen = false;
    private ImageView[] tabIconsView;

    /** 我的备份名（本地钥匙分享里的「我」） */
    private String myShareName() {
        String n = Store.str("bkNameUsed", "");
        if (!n.isEmpty()) return n;
        String a = Store.str("bkAccount", "");
        return a;
    }

    private LinearLayout buildShareCard() {
        LinearLayout c = card();
        // 标题行：点击展开 / 收拢（默认收起，省版面）
        LinearLayout head = new LinearLayout(this);
        head.setOrientation(LinearLayout.HORIZONTAL);
        head.setGravity(Gravity.CENTER_VERTICAL);
        head.setPadding(0, dp(4), 0, dp(4));
        head.addView(tv("分享", 16, T1, true),
                new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        final ImageView arrow = new ImageView(this);
        arrow.setImageResource(R.drawable.ic_chevron_down);
        arrow.setColorFilter(T3);
        arrow.setRotation(shareOpen ? 180f : 0f);
        head.addView(arrow, new LinearLayout.LayoutParams(dp(16), dp(16)));
        c.addView(head);

        final LinearLayout content = new LinearLayout(this);
        content.setOrientation(LinearLayout.VERTICAL);
        content.setVisibility(shareOpen ? View.VISIBLE : View.GONE);
        c.addView(content);
        head.setOnClickListener(v -> {
            shareOpen = !shareOpen;
            Store.setStr("shareOpen", shareOpen ? "1" : "0");
            content.setVisibility(shareOpen ? View.VISIBLE : View.GONE);
            arrow.setRotation(shareOpen ? 180f : 0f);
            if (shareOpen) refreshShares();
        });

        // ── 官方分享 ──
        content.addView(tv("官方分享", 13, T1, true));
        content.addView(tv("走官方云端：把钥匙分享给手机号，对方用官方 App / 本 App 登录该号码即可用", 11, T3, false));
        Button offShare = ghost("官方：分享给其他手机号");
        offShare.setOnClickListener(v -> toast("官方分享请在「钥匙 → 已分享的人」里查看；新增分享要在官方 App 发起"));
        content.addView(rowOf(offShare));

        // ── 本地钥匙分享 ──
        content.addView(tv("本地钥匙分享", 13, T1, true));
        content.addView(tv("不走官方云端：输入对方的「备份名」，把当前这把钥匙（含登录态）加密分享过去；\n"
                + "对方在别的手机用那个备份名登录备份区，就能看到并恢复。可改天数或撤销。", 11, T3, false));

        etShareTarget = field("目标备份名（对方在身份备份里用的名字）", "", false);
        content.addView(etShareTarget);
        etShareDays = field("分享天数（留空=永久）", "", false);
        content.addView(etShareDays);
        Button doShare = ghost("分享当前钥匙");
        doShare.setTextColor(Color.WHITE);
        doShare.setBackground(bg(BRAND, 18));
        doShare.setOnClickListener(v -> doLocalShare());
        Button refreshShare = ghost("刷新");
        refreshShare.setOnClickListener(v -> refreshShares());
        content.addView(rowOf(doShare, refreshShare));

        tvShareMsg = tv("", 11, T3, false);
        content.addView(tvShareMsg);

        content.addView(tv("我分享出去的", 12, T2, true));
        llShareOut = new LinearLayout(this);
        llShareOut.setOrientation(LinearLayout.VERTICAL);
        content.addView(llShareOut);

        content.addView(tv("分享给我的", 12, T2, true));
        llShareIn = new LinearLayout(this);
        llShareIn.setOrientation(LinearLayout.VERTICAL);
        content.addView(llShareIn);

        ui.postDelayed(this::refreshShares, 1200);
        return c;
    }

    private void doLocalShare() {
        final String owner = myShareName();
        if (owner.isEmpty()) {
            toast("先在「身份备份 / 恢复」里用备份名 + 口令登录一次（分享要用你的备份名）");
            return;
        }
        if (token.isEmpty()) {
            toast("先登录账号（分享的是当前账号的这把钥匙）");
            return;
        }
        String target = etShareTarget.getText().toString().trim().replaceAll("[^A-Za-z0-9._-]", "");
        if (target.isEmpty()) { toast("填对方的备份名"); return; }
        int days = 0;
        String ds = etShareDays.getText().toString().trim();
        if (!ds.isEmpty()) {
            try { days = Integer.parseInt(ds); } catch (Exception e) { toast("天数填数字"); return; }
            if (days <= 0) days = 0;
        }
        final int fDays = days;
        final String createdAt = new java.text.SimpleDateFormat("yyyy-MM-dd HH:mm", java.util.Locale.US)
                .format(new java.util.Date());
        tvShareMsg.setText("分享中…");
        pool.execute(() -> {
            try {
                long exp = ShareClient.share(owner, target, fDays, createdAt);
                log("[share] 已分享 " + owner + " → " + target + "（" + (fDays <= 0 ? "永久" : fDays + " 天") + "）");
                ui.post(() -> {
                    tvShareMsg.setText("✅ 已分享给 " + target + (fDays <= 0 ? "（永久）" : "（" + fDays + " 天）")
                            + "\n对方用这个备份名登录备份区就能看到");
                    toast("已分享");
                });
                refreshShares();
            } catch (Exception e) {
                log("[share] 分享失败: " + e.getMessage());
                ui.post(() -> { tvShareMsg.setText("分享失败: " + e.getMessage()); toast("分享失败"); });
            }
        });
    }

    private void refreshShares() {
        final String me = myShareName();
        if (me.isEmpty()) {
            ui.post(() -> {
                if (tvShareMsg != null) tvShareMsg.setText("未登录备份：先用「备份名 + 口令」登录，才能用本地钥匙分享");
                if (llShareOut != null) llShareOut.removeAllViews();
                if (llShareIn != null) llShareIn.removeAllViews();
            });
            return;
        }
        pool.execute(() -> {
            List<ShareClient.Item> outList = new ArrayList<>();
            List<ShareClient.Item> inList = new ArrayList<>();
            String err = "";
            try { outList.addAll(ShareClient.listMine(me)); } catch (Exception e) { err = e.getMessage(); }
            try { inList.addAll(ShareClient.listToMe(me)); } catch (Exception e) { err = e.getMessage(); }
            // 切号后不能显示上一个账号的分享：回来时账号已变就整份丢掉
            if (!me.equals(myShareName())) {
                log("[share] 请求期间账号已切到「" + myShareName() + "」→ 丢弃这次「" + me + "」的列表");
                return;
            }
            // 再按字段兜一层：别人的分享一律不进来
            List<ShareClient.Item> fo = new ArrayList<>();
            List<ShareClient.Item> fi = new ArrayList<>();
            for (ShareClient.Item it : outList) if (me.equals(it.owner)) fo.add(it);
            for (ShareClient.Item it : inList) if (me.equals(it.target)) fi.add(it);
            final List<ShareClient.Item> ffo = fo, ffi = fi;
            final String ferr = err;
            ui.post(() -> renderShares(ffo, ffi, ferr, me));
        });
    }

    private void renderShares(List<ShareClient.Item> outList, List<ShareClient.Item> inList,
                              String err, String me) {
        if (llShareOut == null || llShareIn == null) return;
        llShareOut.removeAllViews();
        llShareIn.removeAllViews();
        if (tvShareMsg != null) tvShareMsg.setText(err.isEmpty() ? ("我的备份名：" + me) : ("读取失败: " + err));

        for (final ShareClient.Item it : outList) {
            LinearLayout row = new LinearLayout(this);
            row.setOrientation(LinearLayout.HORIZONTAL);
            row.setGravity(Gravity.CENTER_VERTICAL);
            row.setPadding(0, dp(6), 0, dp(6));
            LinearLayout col = new LinearLayout(this);
            col.setOrientation(LinearLayout.VERTICAL);
            col.addView(tv("→ " + it.target, 13, T1, false));
            col.addView(tv(it.days <= 0 ? "永久" : (it.days + " 天 · 剩 " + it.leftText()), 10, T3, false));
            row.addView(col, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
            Button edit = ghost("改天数");
            edit.setTextSize(11);
            edit.setOnClickListener(v -> editShareDays(it, me));
            row.addView(edit);
            Button rv = ghost("撤销");
            rv.setTextSize(11);
            rv.setTextColor(DANGER);
            rv.setOnClickListener(v -> revokeShare(it, me));
            row.addView(rv);
            llShareOut.addView(row);
        }
        if (outList.isEmpty()) llShareOut.addView(tv("还没有分享出去的钥匙", 11, T3, false));

        for (final ShareClient.Item it : inList) {
            LinearLayout row = new LinearLayout(this);
            row.setOrientation(LinearLayout.HORIZONTAL);
            row.setGravity(Gravity.CENTER_VERTICAL);
            row.setPadding(0, dp(6), 0, dp(6));
            LinearLayout col = new LinearLayout(this);
            col.setOrientation(LinearLayout.VERTICAL);
            col.addView(tv("来自 " + it.owner, 13, T1, false));
            col.addView(tv("剩 " + it.leftText() + " · " + it.createdAt, 10, T3, false));
            row.addView(col, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
            Button use = solid("恢复这把钥匙", BRAND_LIGHT, BRAND);
            use.setTextSize(11);
            use.setOnClickListener(v -> useSharedKey(it, me));
            row.addView(use);
            llShareIn.addView(row);
        }
        if (inList.isEmpty()) llShareIn.addView(tv("没有人分享钥匙给你", 11, T3, false));
    }

    private void editShareDays(final ShareClient.Item it, final String me) {
        final EditText input = field("新的天数（留空或 0 = 永久）", String.valueOf(it.days), false);
        new android.app.AlertDialog.Builder(this)
                .setTitle("改分享天数 · " + it.target)
                .setView(input)
                .setNegativeButton("取消", null)
                .setPositiveButton("保存", (d, w) -> {
                    int days = 0;
                    try { days = Integer.parseInt(input.getText().toString().trim()); } catch (Exception ignored) { }
                    final int fd = Math.max(0, days);
                    pool.execute(() -> {
                        try {
                            // 沿用原来的 createdAt，派生密钥才不会变（否则对方解不开）
                            ShareClient.share(me, it.target, fd, it.createdAt);
                            log("[share] 改天数 " + it.target + " → " + fd + " 天");
                            refreshShares();
                            ui.post(() -> toast("已改成 " + (fd <= 0 ? "永久" : fd + " 天")));
                        } catch (Exception e) {
                            ui.post(() -> toast("修改失败: " + e.getMessage()));
                        }
                    });
                })
                .show();
    }

    private void revokeShare(final ShareClient.Item it, final String me) {
        new android.app.AlertDialog.Builder(this)
                .setTitle("撤销分享？")
                .setMessage("撤销后 " + it.target + " 那边就不能再恢复这把钥匙了。")
                .setNegativeButton("取消", null)
                .setPositiveButton("确认撤销", (d, w) -> pool.execute(() -> {
                    try {
                        ShareClient.revoke(me, it.target);
                        log("[share] 已撤销 → " + it.target);
                        refreshShares();
                        ui.post(() -> toast("已撤销"));
                    } catch (Exception e) {
                        ui.post(() -> toast("撤销失败: " + e.getMessage()));
                    }
                }))
                .show();
    }

    /** 用别人分享给我的这把钥匙 */
    private void useSharedKey(final ShareClient.Item it, final String me) {
        new android.app.AlertDialog.Builder(this)
                .setTitle("恢复分享的钥匙？")
                .setMessage("来自 " + it.owner + "，剩余 " + it.leftText() + "。\n"
                        + "恢复会替换本机的设备身份与数字钥匙（和身份恢复一样）。")
                .setNegativeButton("取消", null)
                .setPositiveButton("确认恢复", (d, w) -> pool.execute(() -> {
                    try {
                        Backup.Identity id = ShareClient.fetch(it.owner, me, it.createdAt);
                        applyIdentity(id);
                        log("[share] 已应用分享钥匙: keyID=" + Backup.keyIdOf(id.keyData));
                        refreshShares();
                    } catch (Exception e) {
                        ui.post(() -> toast("恢复失败: " + e.getMessage()));
                    }
                }))
                .show();
    }

    private void refreshKeyInfo() {
        ui.post(() -> {
            if (tvKeyInfo == null) return;
            if (key == null) {
                tvKeyInfo.setText("未签发（点下面按钮签发）");
            } else {
                refreshKeyBackupBadge();
                tvKeyInfo.setText("keyID=" + key.keyID + "\nver=" + key.keyVersion
                        + " · type=" + key.type
                        + "\n本机公钥指纹=" + (devKey == null ? "?" : devKey.fingerprint())
                        + "\n有效期 " + key.startTime + " ~ " + key.endTime);
            }
        });
    }

    private void doSendCode() {
        String phone = etPhone.getText().toString().trim();
        Store.setStr("phone", phone);
        pool.execute(() -> {
            Api.Resp r = Provision.sendCode(phone, Store.deviceId());
            log("发码 → " + r.code + " " + r.message);
        });
    }

    private void doLogin() {
        final String phone = etPhone.getText().toString().trim();
        final String code = etCode.getText().toString().trim();
        Store.setStr("phone", phone);
        pool.execute(() -> {
            Api.Resp r = Provision.login(phone, code, Store.deviceId(), Store.deviceId());
            log("登录 → " + r.code + " " + r.message);
            if (!r.ok) return;
            String tk = extractToken(r.data);
            if (tk.isEmpty()) { log("登录成功但没取到 access_token"); return; }
            token = tk;
            Store.setStr("token", tk);
            IdentityVault.snap(this);
            String rt = extractRefresh(r.data);
            if (!rt.isEmpty()) Store.setStr("refreshToken", rt);
            String jwtUser = Provision.jwtUserName(tk);
            for (String cand : Provision.userNameCandidates(r.data, jwtUser, phone)) {
                Api.Resp kr = Provision.getKeyList(token, cand, Store.deviceId(), Store.deviceId());
                log("试 userName=" + cand + " → " + kr.code + " " + kr.message);
                if (kr.ok) { userName = cand; Store.setStr("userName", cand); break; }
            }
            refreshHeader();
            if (!token.isEmpty()) autoPickVin();
        });
    }

    private String extractToken(String data) {
        try {
            JSONObject o = new JSONObject(data);
            JSONObject t = o.optJSONObject("token");
            if (t != null) {
                String a = t.optString("access_token");
                if (a.isEmpty()) a = t.optString("token");
                return a;
            }
            return o.optString("access_token");
        } catch (Exception e) { return ""; }
    }

    private String extractRefresh(String data) {
        try {
            JSONObject o = new JSONObject(data);
            JSONObject t = o.optJSONObject("token");
            if (t != null) return t.optString("refresh_token");
        } catch (Exception ignored) { }
        return "";
    }

    // ═════════════════ 钥匙 ═════════════════

    /** 更换设备密钥对：备份 → 清空 → 重新生成并签发 */
    private void rotateDeviceKey() {
        log("[rotate] ===== 更换设备密钥对 开始 =====");
        Store.setStr("devicePriDerBak", Store.str("devicePriDer", ""));
        Store.setStr("devicePubDerBak", Store.str("devicePubDer", ""));
        Store.setStr("keyDataBak", Store.str("keyData", ""));
        Store.setStr("keyIDBak", Store.str("keyID", ""));
        Store.setStr("devicePriDer", "");
        Store.setStr("devicePubDer", "");
        devKey = null;
        key = null;
        syncBleIdentity();          // 清空了就得让蓝牙会话也知道，别拿着旧身份握手
        log("[rotate] 已备份并清空当前密钥对，开始重新签发");
        doProvisionKey();
    }

    /** 还原到更换前那一份 */
    private void restoreDeviceKey() {
        String pri = Store.str("devicePriDerBak", "");
        String pub = Store.str("devicePubDerBak", "");
        String kd = Store.str("keyDataBak", "");
        String kid = Store.str("keyIDBak", "");
        if (pri.isEmpty() || kd.isEmpty()) {
            toast("没有可还原的备份");
            return;
        }
        Store.setStr("devicePriDer", pri);
        Store.setStr("devicePubDer", pub);
        Store.setStr("keyData", kd);
        Store.setStr("keyID", kid);
        try {
            devKey = DevKey.load(pri, pub);
            key = KeyDer.parseB64(kd);
            syncBleIdentity();
            refreshKeyInfo();
            refreshKeyValidity();
        } catch (Exception e) {
            log("[rotate] 还原失败: " + e.getMessage());
        }
        log("[rotate] 已还原备份（keyID=" + kid + "）");
        toast("已还原，请划掉 App 重开");
    }

    private void doProvisionKey() {
        if (token.isEmpty()) { toast("请先登录"); return; }
        if (vin.isEmpty()) { toast("先到「车况 → 我的车辆」选一台车"); return; }
        final String serial = Store.deviceId();
        pool.execute(() -> {
            try {
                if (devKey == null) {
                    devKey = DevKey.generate();
                    Store.setStr("devicePriDer", devKey.priB64());
                    IdentityVault.snap(MainActivity.this);
                    Store.setStr("devicePubDer", devKey.pubB64());
                    log("已生成 P-256 设备密钥，公钥指纹=" + devKey.fingerprint());
                }
                Api.Resp up = Provision.uploadPubkey(token, userName, serial, Build.MODEL,
                        Build.VERSION.RELEASE, devKey, serial);
                log("上传公钥 → " + up.code + " " + up.message);
                Api.Resp kl = Provision.getKeyList(token, userName, serial, serial);
                String keyID = "";
                if (kl.ok) {
                    JSONArray arr = new JSONObject(kl.data).optJSONArray("keyList");
                    if (arr != null && arr.length() > 0)
                        keyID = new JSONObject(arr.get(0).toString()).optString("keyID");
                }
                log("钥匙列表 → " + kl.code + " 首把=" + (keyID.isEmpty() ? "(空)" : keyID));
                Api.Resp got;
                if (keyID.isEmpty()) {
                    // 车主钥匙列表为空 → 先看有没有「别人分享给我」的钥匙（被授权账号走这条）
                    log("车主钥匙列表为空 → 查共享钥匙");
                    Api.Resp sh = Provision.getSharedKeys(token, userName, serial);
                    String sharedID = sh.ok ? Provision.firstSharedKeyID(sh.data) : "";
                    log("共享钥匙 → " + sh.code + " keyID=" + (sharedID.isEmpty() ? "(空)" : sharedID));
                    if (!sharedID.isEmpty()) {
                        got = Provision.activeKeyByID(token, userName, serial, sharedID, serial);
                        log("激活共享钥匙 → " + got.code + " " + got.message);
                        if (!got.ok) {
                            log("激活失败，改下载原文");
                            got = Provision.downloadKeyRaw(token, userName, serial, new String[]{sharedID}, serial);
                        }
                    } else {
                        // 再按 VIN 查一次：getSharedKeys 的 currentKey 才是本机在这台车上可用的钥匙
                        log("无共享钥匙（按 userName）→ 按 VIN 查 getSharedKeys");
                        Api.Resp sk = Provision.getSharedKeysByVin(token, userName, serial, vin, serial);
                        String vinID = sk.ok ? Provision.keyIDFromShared(sk.data) : "";
                        log("按 VIN 共享钥匙 → " + sk.code + " " + sk.message + " keyID="
                                + (vinID.isEmpty() ? "(空)" : vinID)
                                + " | " + (sk.data == null ? "" : (sk.data.length() > 220 ? sk.data.substring(0, 220) : sk.data)));
                        if (!vinID.isEmpty()) {
                            got = Provision.activeKeyByID(token, userName, serial, vinID, serial);
                            log("激活（按 VIN）→ " + got.code + " " + got.message);
                            if (!got.ok) {
                                log("激活失败，改下载原文");
                                got = Provision.downloadKeyRaw(token, userName, serial, new String[]{vinID}, serial);
                            }
                        } else {
                            log("无共享钥匙 → 申请车主钥匙");
                            got = Provision.ownerKeyRequest(token, userName, serial, vin, serial);
                        }
                    }
                } else {
                    got = Provision.activeKeyByID(token, userName, serial, keyID, serial);
                    log("激活钥匙 → " + got.code + " " + got.message);
                    if (!got.ok) {
                        log("激活失败，改下载原文");
                        got = Provision.downloadKeyRaw(token, userName, serial, new String[]{keyID}, serial);
                    }
                }
                log("取钥匙 → " + got.code + " " + got.message);
                if (!got.ok) {
                    if (got.code == 110405) {
                        log("110405：这个账号不是该 VIN 的车主/被授权人。"
                                + "\n  ① 到「车况 → 我的车辆」确认选的是这台车（当前 VIN=" + vin + "）"
                                + "\n  ② 若是被分享的账号，需要车主在官方 App 里分享钥匙给你");
                    } else if (got.code == 110202) {
                        log("110202：该账号名下已有这把车的车主钥匙（钥匙绑在更早的公钥/设备上），"
                                + "需先「作废旧车主钥匙并重签」");
                    }
                    return;
                }
                KeyDer k = Provision.keyDataFrom(got);
                key = k;
                Store.setStr("keyData", k.raw);
                Store.setStr("keyID", k.keyID);
                log("KEY_DATA 解析成功: keyID=" + k.keyID + " ver=" + k.keyVersion);
                refreshKeyInfo();
            } catch (Exception e) {
                log("签发失败: " + e.getMessage());
            }
        });
    }

    /** 清空本地钥匙：Storage + 回滚副本；不清设备密钥/登录态/备份 */
    private void clearLocalKey() {
        try {
            log("[key] ===== 手动清除本地钥匙 =====");
            log("[key] 清除前: " + (key == null ? "(无)" : ("keyID=" + key.keyID + " ver=" + key.keyVersion)));
            Store.setStr("keyData", "");
            Store.setStr("keyID", "");
            Store.setStr("keyDataPrev", "");
            Store.setStr("keyIDPrev", "");
            key = null;
            if (tvKeyInfo != null) tvKeyInfo.setText("未签发");
            if (tvKeyBackup != null) tvKeyBackup.setText("");
            log("[key] 已清空本地钥匙 → 可点「刷新钥匙」确认新钥匙是否下发成功");
            toast("已清空本地钥匙");
        } catch (Exception e) {
            log("[key] 清除失败: " + e.getMessage());
            toast("清除失败");
        }
    }

    /** 作废旧车主钥匙 → 用当前公钥重签 */
    private void doAbandonAndReissue() {
        if (token.isEmpty()) { toast("请先登录"); return; }
        final String serial = Store.deviceId();
        final String oldKey = key == null ? Store.str("keyID", "") : key.keyID;
        if (oldKey.isEmpty()) { toast("本地没有钥匙，直接点「刷新钥匙」"); return; }
        pool.execute(() -> {
            log("作废旧车主钥匙 " + oldKey);
            Api.Resp ab = Provision.abandonOwnerKey(token, userName, serial, oldKey, serial);
            log("作废 → " + ab.code + " " + ab.message);
            if (!ab.ok) return;
            Api.Resp got = Provision.ownerKeyRequest(token, userName, serial, vin, serial);
            log("重新申请车主钥匙 → " + got.code + " " + got.message);
            if (!got.ok) {
                if (got.code == 110202) log("110202：服务端已有该公钥的车主钥匙（钥匙挂在更早的 deviceID 上）");
                if (got.code == 110405) log("110405：这个账号不是本车车主（授权用车人只能等车主分享）");
                return;
            }
            try {
                KeyDer k = Provision.keyDataFrom(got);
                key = k;
                Store.setStr("keyData", k.raw);
                Store.setStr("keyID", k.keyID);
                log("新钥匙: keyID=" + k.keyID + " ver=" + k.keyVersion);
                refreshKeyInfo();
            } catch (Exception e) {
                log("解析新钥匙失败: " + e.getMessage());
            }
        });
    }

    // ═════════════════ 我的车辆（多车型支持） ═════════════════

    /**
     * 登录后自动按「绑定车辆」纠正当前 VIN。
     *
     * 之前 VIN 默认写死哪吒 L（EXAMPLEVIN0000000），换一个账号/换一台车（比如哪吒 S）时
     * 拿的是别人的 VIN → ownerKeyRequest 直接 110405「userName 和 VIN 不具备车主关系」。
     * 现在：拉 listBindVehicle，优先 isCurrent，其次第一台，落库并打日志。
     */
    private void autoPickVin() {
        final String serial = Store.deviceId();
        pool.execute(() -> {
            Api.Resp r = Provision.listVehicles(token, serial);
            log("车辆列表 → " + r.code + " " + r.message);
            if (!r.ok) return;
            final List<Provision.Vehicle> list = Provision.parseVehicles(r.data);
            if (list.isEmpty()) {
                log("[车] 这个账号下没有绑定的车（可能没实名/没绑定）");
                return;
            }
            Provision.Vehicle chosen = null;
            for (Provision.Vehicle v : list) {
                if (v.current) { chosen = v; break; }
            }
            if (chosen == null) chosen = list.get(0);
            final Provision.Vehicle pick = chosen;
            boolean inList = false;
            for (Provision.Vehicle v : list) {
                if (v.vin.equals(vin)) inList = true;
            }
            if (!inList) {
                final String newVin = pick.vin;
                log("[车] 当前 VIN " + vin + " 不在绑定列表 → 自动切到 " + pick.seriesName
                        + "（" + pick.modelCode + "）VIN=" + newVin);
                vin = newVin;
                Store.setStr("vin", newVin);
            } else {
                log("[车] 当前 VIN 有效：" + vin);
            }
            log("[车] 车型代号 " + pick.modelCode + " · 蓝牙钥匙 " + (pick.blePattern ? "支持" : "不支持")
                    + " · 协议 " + (pick.bleProtocol.isEmpty() ? "?" : pick.bleProtocol));
            ui.post(() -> {
                refreshHeader();
                renderVehicles(list);
                if (tvVehicleHint != null)
                    tvVehicleHint.setText("共 " + list.size() + " 台 · 当前 " + pick.seriesName);
                    setCarTitle(pick.seriesName, pick.modelCode);
            });
        });
    }

    private void refreshVehicles() {
        if (token.isEmpty()) { toast("请先登录"); return; }
        final String serial = Store.deviceId();
        pool.execute(() -> {
            Api.Resp r = Provision.listVehicles(token, serial);
            log("车辆列表 → " + r.code + " " + r.message);
            if (!r.ok) {
                ui.post(() -> { if (tvVehicleHint != null) tvVehicleHint.setText("读取失败：" + r.code + " " + r.message); });
                return;
            }
            final List<Provision.Vehicle> list = Provision.parseVehicles(r.data);
            log("解析出 " + list.size() + " 台车");
            for (Provision.Vehicle v : list) {
                log("[车] " + v.seriesName + " · VIN " + v.vin + " · 代号 " + v.modelCode
                        + " · 蓝牙=" + v.blePattern + " · 协议=" + (v.bleProtocol.isEmpty() ? "?" : v.bleProtocol));
            }
            ui.post(() -> renderVehicles(list));
        });
    }

    private void renderVehicles(List<Provision.Vehicle> list) {
        if (llVehicles == null) return;
        llVehicles.removeAllViews();
        if (tvVehicleHint != null)
            tvVehicleHint.setText(list.isEmpty() ? "这个账号下没有绑定的车" : ("共 " + list.size() + " 台"));
        for (final Provision.Vehicle v : list) {
            boolean isCur = v.vin.equals(vin) || v.current;
            LinearLayout row = new LinearLayout(this);
            row.setOrientation(LinearLayout.VERTICAL);
            row.setBackground(bg(isCur ? BRAND_LIGHT : FILL, 12));
            row.setPadding(dp(12), dp(10), dp(12), dp(10));

            LinearLayout head = new LinearLayout(this);
            head.setOrientation(LinearLayout.HORIZONTAL);
            head.setGravity(Gravity.CENTER_VERTICAL);
            head.addView(tv(v.title() + (isCur ? "（当前）" : ""), 14, isCur ? BRAND : T1, true),
                    new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
            TextView act = tv(isCur ? "已选" : "切换", 12, isCur ? T3 : BRAND, false);
        pressableText(act);
            act.setPadding(dp(10), dp(6), dp(10), dp(6));
            act.setBackground(bg(isCur ? FILL : CARD, 8));
            if (!isCur) act.setOnClickListener(x -> switchVehicle(v));
            head.addView(act);
            row.addView(head);
            row.addView(tv(v.detail(), 11, T3, false));
            TextView warn = null;
            if (!v.blePattern) {
                warn = tv("这台车不走蓝牙钥匙 → 只能用云端车控/车况", 11, WARN, false);
            } else if (!v.bleProtocol.isEmpty() && !"tboe".equalsIgnoreCase(v.bleProtocol)
                    && !"1".equals(v.bleProtocol)) {
                warn = tv("该车蓝牙协议是「" + v.bleProtocol + "」，与哪吒 L 的 TBOE 不同，需另做适配", 11, WARN, false);
            }
            if (warn != null) row.addView(warn);

            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            lp.topMargin = dp(8);
            llVehicles.addView(row, lp);
        }
    }

    private void switchVehicle(Provision.Vehicle v) {
        final String serial = Store.deviceId();
        pool.execute(() -> {
            Api.Resp r = Provision.updateCurrentVehicle(token, v.vin, serial);
            log("切换车辆 → " + r.code + " " + r.message + " · " + v.vin);
            if (!r.ok) { toast("切换失败 " + r.code); return; }
            vin = v.vin;
            Store.setStr("vin", v.vin);
            log("[车] 当前车已切到 " + v.seriesName + "（" + v.modelCode + "）VIN=" + v.vin);
            ui.post(() -> {
                toast("已切到 " + v.seriesName);
                refreshHeader();
                refreshVehicles();
            });
            // 换车后旧钥匙通常不适用，提示重签；并断开现有蓝牙会话
            if (ble.isConnected()) ble.disconnect();
            log("[车] 若该车还没签钥匙，请在「钥匙」页点「刷新钥匙」重新签发");
        });
    }

    // ═════════════════ 云端车况 / 车控 ═════════════════

    /**
     * 把当前状态写进 Store 并刷新桌面部件。
     *
     * 部件（WidgetProvider）和 App 是同一个进程、同一份 SharedPreferences，
     * 所以这里写完直接 updateAppWidget 就同步了 —— 不用像鸿蒙端那样再过一道文件。
     * 写入的键是部件读取的一套：lockOpen / trunkOpen / socPct / fuelPct /
     * evRange / oilRange / cardStatus / cardOk / dataAt / widgetMsg
     */
    private void syncWidgetState() {
        try {
            boolean bleOn = ble != null && ble.isConnected();
            Store.setStr("carTitle", "哪吒L");
            Store.setStr("lockOpen", lastPillOpen ? "1" : "0");
            Store.setStr("trunkOpen", trunkOpen ? "1" : "0");
            // 来源三态：蓝牙在线=1(绿) / 仅云端=2(橙) / 都没有=0(灰)
            String ok = bleOn ? "1" : (!dataAtText.isEmpty() ? "2" : "0");
            Store.setStr("cardOk", ok);
            Store.setStr("cardStatus", cardStatusText);
            Store.setStr("dataAt", dataAtText);
            WidgetProvider.refreshAll(this);
        } catch (Throwable ignored) {
        }
    }

    // ═══════════ 位置：地图打开 / 上报手机位置 / 常停车点（从鸿蒙 CarLoc+Geo 移植） ═══════════

    /** 最近一次拿到的坐标（车或手机），给「地图打开」用 */
    private double lastLat = 0, lastLon = 0;

    private void openMap() {
        double la = lastLat, lo = lastLon;
        if (la == 0 || lo == 0) { toast("还没有坐标，先点「刷新」拉一次车况"); return; }
        try {
            android.content.Intent i = new android.content.Intent(android.content.Intent.ACTION_VIEW,
                    android.net.Uri.parse("geo:" + la + "," + lo + "?q=" + la + "," + lo
                            + "(哪吒L)"));
            startActivity(i);
        } catch (Exception e) {
            toast("没有可用的地图 App");
            log("[map] 打开失败: " + e.getMessage());
        }
    }

    /** 把手机当前位置报给服务端（补「车不上报位置」的时候，至少知道还车停在哪） */
    private void reportPhoneLoc() {
        if (checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[]{Manifest.permission.ACCESS_FINE_LOCATION}, 3);
            toast("先给定位权限，再点一次");
            return;
        }
        final android.location.LocationManager lm =
                (android.location.LocationManager) getSystemService(LOCATION_SERVICE);
        android.location.Location loc = null;
        try {
            loc = lm.getLastKnownLocation(android.location.LocationManager.GPS_PROVIDER);
            if (loc == null) loc = lm.getLastKnownLocation(android.location.LocationManager.NETWORK_PROVIDER);
        } catch (SecurityException ignored) {
        }
        if (loc == null) { toast("手机没有已知位置（室内可在窗边试一次）"); return; }
        final double la = loc.getLatitude(), lo = loc.getLongitude();
        final double acc = loc.hasAccuracy() ? loc.getAccuracy() : 0;
        lastLat = la; lastLon = lo;
        log("[phoneloc] 上报 " + la + "," + lo + (acc > 0 ? (" ±" + Math.round(acc) + "m") : ""));
        pool.execute(() -> {
            try {
                org.json.JSONObject body = new org.json.JSONObject();
                body.put("lat", la);
                body.put("lon", lo);
                body.put("ts", System.currentTimeMillis() / 1000);
                body.put("kind", "manual");
                body.put("vin", vin);
                body.put("phone", Store.str("phone", ""));
                body.put("acc", acc);
                String r = ParkApi.postJson("/phoneloc", body.toString());
                log("[phoneloc] 服务端: " + r);
                ui.post(() -> toast("已上报手机位置"));
            } catch (Exception e) {
                log("[phoneloc] 上报失败: " + e.getMessage());
                ui.post(() -> toast("上报失败：" + e.getMessage()));
            }
        });
    }

    /** 拉服务端算好的常停车点 */
    private void loadParkingSpots() {
        pool.execute(() -> {
            try {
                String r = ParkApi.get("/spots");
                org.json.JSONObject o = new org.json.JSONObject(r);
                org.json.JSONArray arr = o.optJSONArray("spots");
                StringBuilder sb = new StringBuilder();
                int n = arr == null ? 0 : Math.min(arr.length(), 3);
                for (int i = 0; i < n; i++) {
                    org.json.JSONObject sp = arr.getJSONObject(i);
                    String name = sp.optString("label", sp.optString("name", ""));
                    int cnt = sp.optInt("count", 0);
                    sb.append(i > 0 ? " · " : "").append(name.isEmpty() ? ("点" + (i + 1)) : name);
                    if (cnt > 0) sb.append("×").append(cnt);
                }
                final String line = sb.length() == 0 ? "常停车点：服务端还没有数据" : ("常停车点 " + sb);
                log("[spots] " + line);
                ui.post(() -> { if (tvParkSpot != null) tvParkSpot.setText(line); });
            } catch (Exception e) {
                log("[spots] 拉取失败: " + e.getMessage());
                ui.post(() -> { if (tvParkSpot != null) tvParkSpot.setText("常停车点 拉取失败"); });
            }
        });
    }

    /**
     * 钥匙修复向导（对应鸿蒙端「钥匙用不了？修复向导」）：
     * 按链路顺序给出三处结论，并给一键修复动作。
     *   ① 钥匙是否已签发（本地 keyData）
     *   ② 设备公钥是否上传过（devicePriDer/devicePubDer 是否成对）
     *   ③ 车端是否验签通过（最近一次握手 ACK：白名单 vN / 钥匙 vN / 执行态）
     */
    private void showFixWizard() {
        boolean hasKey = key != null;
        boolean hasDk = devKey != null;
        boolean ackOk = !ackSummary.isEmpty() && ackSummary.contains("验签通过");
        StringBuilder sb = new StringBuilder();
        sb.append(hasKey ? "① 数字钥匙：已签发 ✓" : "① 数字钥匙：未签发 → 点下面「刷新钥匙」重新签发");
        sb.append("\n\n");
        sb.append(hasDk ? "② 设备密钥：本机已有并成对 ✓" : "② 设备密钥：缺失或不成对 → 需要重新登录/刷新钥匙");
        sb.append("\n\n");
        sb.append(ackOk ? ("③ 车端握手：" + ackSummary) : "③ 车端握手：还没验签通过（连上蓝牙并靠近车再试）");
        sb.append("\n\n");
        sb.append("顺序：先确认 ①，再连蓝牙看 ③；③ 一直不出就重连一次蓝牙。");

        new android.app.AlertDialog.Builder(this)
                .setTitle("钥匙修复向导")
                .setMessage(sb.toString())
                .setPositiveButton("刷新钥匙", (d, w) -> doProvisionKey())
                .setNeutralButton("重连蓝牙", (d, w) -> {
                    try {
                        if (ble != null) {
                            ble.disconnect();
                            log("[wizard] 已断开，等自动重连");
                            if (auto != null) {
                                auto.stop();
                                ui.postDelayed(() -> auto.start(), 1200);
                            }
                        }
                    } catch (Throwable e) {
                        log("[wizard] 重连失败: " + e.getMessage());
                    }
                })
                .setNegativeButton("关闭", null)
                .show();
    }

    /** 静默续期（官方的 refreshApiToken）：成功就换上新 token 并立刻拉一次车况 */
    private void renewTokenAsync() {
        final String rt = Store.str("refreshToken", "");
        if (rt.isEmpty()) {
            log("[token] 没有 refresh_token，无法续期");
            return;
        }
        final String serial = Store.deviceId();
        pool.execute(() -> {
            Api.Resp r = Provision.refreshToken(rt, serial);
            log("[token] 续期: code=" + r.code + " " + r.message);
            if (!r.ok) return;
            try {
                JSONObject o = new JSONObject(r.data);
                JSONObject tk = o.optJSONObject("token");
                if (tk == null) tk = o;
                String nt = tk.optString("access_token", tk.optString("token", ""));
                String nrt = tk.optString("refresh_token", "");
                if (nt.length() < 20) {
                    log("[token] 续期返回里没拿到新 token");
                    return;
                }
                token = nt;
                Store.setStr("token", nt);
                if (nrt.length() > 20) Store.setStr("refreshToken", nrt);
                IdentityVault.snap(MainActivity.this);
                log("[token] 续期成功，新 token " + nt.length() + " 字符（用户无感）");
                ui.post(() -> {
                    refreshHeader();
                    doVehicleData();
                });
            } catch (Exception e) {
                log("[token] 续期解析异常: " + e.getMessage());
            }
        });
    }

    private void doVehicleData() {
        if (token.isEmpty()) { toast("请先登录"); return; }
        final String serial = Store.deviceId();
        pool.execute(() -> {
            Api.Resp r = Provision.vehicleData(token, vin, serial);
            log("车况 → " + r.code + " " + r.message);
            if (!r.ok) return;
            String raw = r.data;
            String soc = findKey(raw, "soc", "batterySoc");
            String mile = findKey(raw, "mileage", "totalMileage");
            String spd = findKey(raw, "speed");
            String tire = findKey(raw, "tirePressure", "tireStatus");
            String addr = findKey(raw, "address", "addressName", "positionDesc");
            String lat = findKey(raw, "lat", "latitude");
            String lon = findKey(raw, "lon", "lng", "longitude");
            String stamp = new java.text.SimpleDateFormat("HH:mm:ss", java.util.Locale.US)
                    .format(new java.util.Date());
            vehAtMs = System.currentTimeMillis();
            ui.post(() -> {
                // 续航：官方 NetV3ConditionConverter.initElectricAndGas() → raw/10（>=65534 无效）
                if (tvRange != null) {
                    String ev = mileKm(raw, "powerResidueMileage");
                    String oil = mileKm(raw, "fuelMileageRemaining");
                    String tot = mileKm(raw, "availableMileage");
                    if (tot.isEmpty()) {
                        if (!ev.isEmpty() && !oil.isEmpty()) {
                            tot = String.valueOf(Integer.parseInt(ev) + Integer.parseInt(oil));
                        } else {
                            tot = ev;
                        }
                    }
                    StringBuilder sb = new StringBuilder();
                    if (!ev.isEmpty()) sb.append("纯电 ").append(ev).append(" km");
                    if (!oil.isEmpty()) sb.append(sb.length() > 0 ? " · 油 " : "油 ").append(oil).append(" km");
                    if (!tot.isEmpty()) sb.append(sb.length() > 0 ? " · 总 " : "总 ").append(tot).append(" km");
                    String fuelPct = mileFuelPct(raw);
                    // 有没有油箱只看实车数据：哪吒 S 也有混动车型，不能按车系写死
                    CarProfile.noteFuel(!oil.isEmpty() || !fuelPct.isEmpty(), "云端");
                    if (!fuelPct.isEmpty()) sb.append(sb.length() > 0 ? " · 油量 " : "油量 ").append(fuelPct).append("%");
                    if (sb.length() > 0) tvRange.setText(sb.toString());
                }
                if (tvSoc != null && !soc.isEmpty()) tvSoc.setText(soc);
                if (tvMileage != null && !mile.isEmpty()) tvMileage.setText(mile);
                if (tvSpeed != null && !spd.isEmpty()) tvSpeed.setText(spd);
                // 数据来源标签（鸿蒙端口径）：蓝牙在线 > 云端 > 离线(保留最后一份)
                boolean bleOn = ble != null && ble.isConnected();
                String src = bleOn ? "蓝牙" : "云端";
                if (tvDataAt != null) tvDataAt.setText("数据 " + stamp + " · " + src);
                dataAtText = stamp;
                cardStatusText = bleOn
                        ? (lastCardRssi != 0 ? ("已连接 " + lastCardRssi + "dBm") : "已连接")
                        : ("云端 " + stamp.substring(0, 5));
                Store.setStr("socPct", soc.replace("%", "").trim());
                Store.setStr("evRange", mileKm(raw, "powerResidueMileage"));
                Store.setStr("oilRange", mileKm(raw, "fuelMileageRemaining"));
                Store.setStr("fuelPct", mileFuelPct(raw));
                syncWidgetState();
                // 云端车锁真值（lockStatus 四门对象）
                applyCloudLock(raw);
                // 云端尾门状态（carBoarStatus / doorCoverStatus）
                applyCloudTrunk(raw);
                if (tvAddr != null && !addr.isEmpty()) tvAddr.setText(addr);
                if (tvCloudPos != null && !lat.isEmpty() && !lon.isEmpty())
                    tvCloudPos.setText("云端定位 " + lat + ", " + lon);
                if (!lat.isEmpty() && !lon.isEmpty()) {
                    try {
                        double la = Double.parseDouble(lat), lo = Double.parseDouble(lon);
                        if (la != 0 && lo != 0) { lastLat = la; lastLon = lo; }
                    } catch (Exception ignored) {
                    }
                }
                  // 胎压：官方换算 bar = (raw + 0.5) × 0.0177（raw>=254 无效）
                  if (tvTireFL != null) {
                      String fl = tireBar(raw, "tireLeftFrontPress");
                      String fr = tireBar(raw, "tireRightFrontPress");
                      String rl = tireBar(raw, "tireLeftAfterPress");
                      String rr = tireBar(raw, "tireRightAfterPress");
                      if (!"—".equals(fl)) {
                          tvTireFL.setText(fl);
                          tvTireFR.setText(fr);
                          tvTireRL.setText(rl);
                          tvTireRR.setText(rr);
                      }
                  }
            });
            log("车况原文: " + (raw.length() > 700 ? raw.substring(0, 700) + "…" : raw));
        });
    }

    // ═══════════ 云端锁态 / 尾门（从鸿蒙端 cloudLockState / cloudTrunkState 移植） ═══════════

    /**
     * 云端车锁真值：lockStatus 是**对象**，四门各一个字段。
     * 实测（鸿蒙端 17:58~17:59）：0 = 已上锁，1 = 已解锁 —— 一开始按 1=上锁理解反了。
     * 返回：1=已解锁 / -1=已闭锁 / 0=未知（字段缺失或数据陈旧）
     */
    private int cloudLockState(String raw) {
        if (raw == null || raw.isEmpty()) return 0;
        try {
            JSONObject o = new JSONObject(raw);
            String[] names = {"driverSizeDoorLockStatus", "coDriverSizeDoorLockStatus",
                    "leftAfterDoorLockStatus", "rightAfterDoorLockStatus"};
            List<Integer> vals = new ArrayList<>();
            JSONObject ls = o.optJSONObject("lockStatus");
            if (ls != null) {
                String sLs = ls.toString();
                if (!sLs.equals(lockObjRaw)) { lockObjRaw = sLs; log("[lock] lockStatus 对象 = " + sLs); }
                for (String n : names) {
                    if (ls.has(n)) vals.add(ls.optInt(n, -1));
                }
            }
            for (String n : names) {              // 顶层同名兜底
                if (o.has(n)) vals.add(o.optInt(n, -1));
            }
            if (vals.isEmpty()) return 0;
            // 新鲜度：reportTime 超 10 分钟不信（车休眠时云端数据不更新）
            long rt = o.optLong("reportTime", 0);
            boolean stale = rt > 1000000000L && (System.currentTimeMillis() - rt) > 900000L;
            int lockedCnt = 0, openCnt = 0;
            StringBuilder sigB = new StringBuilder();
            for (int v : vals) {
                sigB.append(v).append('/');
                if (v == 0) lockedCnt++;
                else if (v == 1 || v == 2) openCnt++;
            }
            String sig = sigB + (stale ? "S" : "");
            if (!sig.equals(lastLockSig)) {
                lastLockSig = sig;
                log("[lock] 云端四门锁原值 " + sigB + "（0=锁车 1=解锁）→ 锁车 " + lockedCnt
                        + " 门 · 解锁 " + openCnt + " 门" + (stale ? "（数据陈旧，仅记录）" : ""));
            }
            if (stale) return 0;
            if (openCnt >= lockedCnt && openCnt > 0) return 1;
            return -1;
        } catch (Exception e) {
            return 0;
        }
    }

    /** 云端尾门：carBoarStatus / carBoarLockStatus 顶层字段，实测 0=关 其它=开 */
    private int cloudTrunkState(String raw) {
        if (raw == null || raw.isEmpty()) return 0;
        try {
            JSONObject o = new JSONObject(raw);
            if (o.has("carBoarStatus") || o.has("carBoarLockStatus")) {
                int v = o.optInt(o.has("carBoarStatus") ? "carBoarStatus" : "carBoarLockStatus", 0);
                return v == 0 ? -1 : 1;
            }
            JSONObject dc = o.optJSONObject("doorCoverStatus");
            if (dc != null) {
                String sDc = dc.toString();
                if (!sDc.equals(trunkObjRaw)) { trunkObjRaw = sDc; log("[trunk] doorCoverStatus 对象 = " + sDc); }
                String[] names = {"tailDoorStatus", "trunkStatus", "trunkState", "doorBackStatus"};
                for (String n : names) {
                    if (dc.has(n)) return dc.optInt(n, 0) == 0 ? -1 : 1;
                }
            }
            return 0;
        } catch (Exception e) {
            return 0;
        }
    }

    /** 云端锁态 → 顶栏胶囊（连续 2 轮一致才采纳，云端有 10~30 秒延迟） */
    private void applyCloudLock(String raw) {
        int st = cloudLockState(raw);
        if (st == 0) return;
        boolean open = st > 0;
        if (open == lastPillOpen) { cloudLockDisagree = 0; return; }
        cloudLockDisagree++;
        if (cloudLockDisagree < 2) {
            log("[tile] 云端车锁与本地不一致（" + (open ? "云端已解锁" : "云端已闭锁") + "，第 "
                    + cloudLockDisagree + " 次）→ 再等一轮");
            return;
        }
        log("[tile] 车锁以云端为准 → " + (open ? "已解锁" : "已闭锁"));
        cloudLockDisagree = 0;
        lastPillOpen = open;
        syncWidgetState();
        ui.post(() -> {
            if (tvPill != null) {
                tvPill.setText(open ? "已解锁" : "已闭锁");
                tvPill.setTextColor(open ? OK : T2);
                tvPill.setBackground(bg(open ? alpha(OK) : FILL, 10));
            }
        });
    }

    /** 云端尾门 → 车况页那一行 */
    private void applyCloudTrunk(String raw) {
        int st = cloudTrunkState(raw);
        if (st == 0 || tvTrunk == null) return;
        boolean open = st > 0;
        if (open != trunkOpen) {
            trunkOpen = open;
            Store.setStr("trunkOpen", open ? "1" : "0");
            log("[trunk] 云端尾门 → " + (open ? "已打开" : "已关闭"));
        }
        ui.post(() -> tvTrunk.setText("尾门 " + (open ? "已打开" : "已关闭")));
        syncWidgetState();
    }

    /** 在 JSON 里递归找第一个匹配 key 的标量值（车况字段嵌套很深） */
    /** 云端胎压原始值 → "2.20"（官方 NetV3ConditionConverter.initTire 的公式） */
    /** 云端续航原始值 → 公里整数串（官方 initElectricAndGas：raw/10，>=65534 无效） */
    /** 云端油量百分比（官方 initElectricAndGas：estimateFuelPercent，>=254 无效） */
    private String mileFuelPct(String raw) {
        String v = findKey(raw, "estimateFuelPercent");
        if (v == null || v.isEmpty()) return "";
        try {
            if (v.endsWith(".0")) v = v.substring(0, v.length() - 2);
            int n = Integer.parseInt(v.trim());
            if (n < 0 || n >= 254) return "";
            return String.valueOf(n);
        } catch (Exception e) {
            return "";
        }
    }

    private String mileKm(String raw, String key) {
        String v = findKey(raw, key);
        if (v == null || v.isEmpty()) return "";
        try {
            if (v.endsWith(".0")) v = v.substring(0, v.length() - 2);
            int n = Integer.parseInt(v.trim());
            if (n >= 65534 || n <= 0) return "";
            return String.valueOf(n / 10);
        } catch (Exception e) {
            return "";
        }
    }

    private String tireBar(String raw, String key) {
        try {
            String v = findKey(raw, key);
            if (v.isEmpty()) return "—";
            int n = (int) Double.parseDouble(v.replaceAll("[^0-9.\\-]", ""));
            if (n < 0 || n >= 254) return "—";
            double bar = (n + 0.5d) * 0.0177d;
            if (bar < 0.5d || bar > 5.0d) return "—";
            return String.format(java.util.Locale.US, "%.2f", bar);
        } catch (Exception e) {
            return "—";
        }
    }

    private static String findKey(String json, String... names) {
        try {
            Object root = new org.json.JSONTokener(json).nextValue();
            return findIn(root, names);
        } catch (Exception e) {
            return "";
        }
    }

    private static String findIn(Object node, String... names) {
        if (node instanceof JSONObject) {
            JSONObject o = (JSONObject) node;
            for (String n : names) {
                if (o.has(n) && !o.isNull(n)) {
                    Object v = o.opt(n);
                    if (v instanceof Number || v instanceof String) {
                        String s = String.valueOf(v).trim();
                        if (!s.isEmpty() && !"0".equals(s)) return s;
                    }
                }
            }
            java.util.Iterator<String> it = o.keys();
            while (it.hasNext()) {
                Object v = o.opt(it.next());
                String r = findIn(v, names);
                if (!r.isEmpty()) return r;
            }
        } else if (node instanceof JSONArray) {
            JSONArray a = (JSONArray) node;
            for (int i = 0; i < a.length(); i++) {
                String r = findIn(a.opt(i), names);
                if (!r.isEmpty()) return r;
            }
        }
        return "";
    }

    // ═════════════════ 云控单步测试（独立页） ═════════════════

    /** 打开云控测试页（不动调试页原有那排按钮） */
    private void openCloudTest() {
        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setBackgroundColor(BG);

        // 顶部
        LinearLayout head = new LinearLayout(this);
        head.setOrientation(LinearLayout.HORIZONTAL);
        head.setGravity(Gravity.CENTER_VERTICAL);
        head.setPadding(dp(12), dp(10), dp(12), dp(8));
        Button back = solid("返回", CARD, T1);
        back.setOnClickListener(v -> closeCloudTest());
        head.addView(back);
        head.addView(tv("云端单步测试", 17, T1, true),
                new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        Button clrTag = solid("清标签", CARD, T2);
        clrTag.setOnClickListener(v -> { Store.setStr("oprTags", ""); toast("已清空全部标签"); renderCtGrid(); });
        head.addView(clrTag);
        Button clrLog = solid("清空记录", CARD, T2);
        clrLog.setOnClickListener(v -> { ctBuf.setLength(0); if (ctLogView != null) ctLogView.setText(""); });
        LinearLayout.LayoutParams clrp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        clrp.leftMargin = dp(8);
        head.addView(clrLog, clrp);
        root.addView(head);

        // 当前车辆（测哪吒 S：先在车况页把车切到 S）
        LinearLayout vinRow = new LinearLayout(this);
        vinRow.setOrientation(LinearLayout.HORIZONTAL);
        vinRow.setGravity(Gravity.CENTER_VERTICAL);
        ctVinView = tv("当前车辆 VIN：" + (vin.isEmpty() ? "(未选择)" : vin), 11, T3, false);
        vinRow.addView(ctVinView, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        Button sw = solid("换车", BRAND_LIGHT, BRAND);
        sw.setOnClickListener(v -> pickVehicleForTest());
        vinRow.addView(sw);
        root.addView(vinRow, lp(12, 0, 12, 6));

        // 备注行
        LinearLayout noteRow = new LinearLayout(this);
        noteRow.setOrientation(LinearLayout.HORIZONTAL);
        noteRow.setGravity(Gravity.CENTER_VERTICAL);
        ctLastView = tv("备注", 12, BRAND, true);
        noteRow.addView(ctLastView);
        ctNote = new EditText(this);
        ctNote.setHint("车实际做了什么？(在这里打字)");
        ctNote.setTextSize(12);
        noteRow.addView(ctNote, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        Button keep = solid("保存", BRAND, Color.WHITE);
        keep.setOnClickListener(v -> saveCtNote());
        noteRow.addView(keep);
        root.addView(noteRow, lp(12, 0, 12, 6));

        // 指令按键 + 日志
        LinearLayout body = new LinearLayout(this);
        body.setOrientation(LinearLayout.VERTICAL);
        ScrollView sv = new ScrollView(this);
        LinearLayout wrap = new LinearLayout(this);
        wrap.setOrientation(LinearLayout.VERTICAL);
        wrap.setPadding(dp(12), 0, dp(12), dp(10));
        wrap.setTag("ctWrap");
        sv.addView(wrap);
        body.addView(sv, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, 0, 3f));

        ctLogView = tv("", 11, T2, false);
        ctLogView.setTextIsSelectable(true);
        ScrollView lsv = new ScrollView(this);
        lsv.setBackgroundColor(CARD);
        lsv.setPadding(dp(10), dp(8), dp(10), dp(8));
        lsv.addView(ctLogView);
        body.addView(lsv, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, 0, 2f));
        root.addView(body, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));

        ctRoot = root;
        setContentView(root);
        renderCtGrid();
    }

    /** 测试页里直接切车（L ↔ S 不用退出测试页） */
    private void pickVehicleForTest() {
        if (token.isEmpty()) { toast("请先登录"); return; }
        final String serial = Store.deviceId();
        pool.execute(() -> {
            Api.Resp r = Provision.listVehicles(token, serial);
            if (!r.ok) { toast("读取车辆失败 " + r.code); return; }
            final java.util.List<Provision.Vehicle> list = Provision.parseVehicles(r.data);
            if (list.isEmpty()) { toast("没有绑定车辆"); return; }
            final String[] items = new String[list.size()];
            for (int i = 0; i < list.size(); i++) {
                Provision.Vehicle v = list.get(i);
                items[i] = v.seriesName + "  " + v.vin;
            }
            ui.post(() -> new android.app.AlertDialog.Builder(this)
                    .setTitle("选择要测试的车")
                    .setItems(items, (d, idx) -> {
                        Provision.Vehicle v = list.get(idx);
                        switchVehicle(v);
                        if (ctVinView != null) ctVinView.setText("当前车辆 VIN：" + v.vin);
                        ctLog("已切到 " + v.seriesName + "（VIN=" + v.vin + "），接下来的 opr 都发到这台车");
                    })
                    .setNegativeButton("取消", null)
                    .show());
        });
    }

    private void closeCloudTest() {
        ctRoot = null;
        ctLogView = null;
        buildUi();
    }

    private LinearLayout.LayoutParams lp(int l, int t, int r, int b) {
        LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        p.leftMargin = dp(l); p.topMargin = dp(t); p.rightMargin = dp(r); p.bottomMargin = dp(b);
        return p;
    }

    /** 标签表：JSON {opr: 名称} */
    private JSONObject ctTags() {
        try {
            String raw = Store.str("oprTags", "");
            return raw.isEmpty() ? new JSONObject() : new JSONObject(raw);
        } catch (Exception e) {
            return new JSONObject();
        }
    }

    private String ctLabel(CloudCmds.Cmd c) {
        String t = ctTags().optString(String.valueOf(c.opr), "");
        return t.isEmpty() ? c.name : t;
    }

    /** 渲染 opr 按键网格（一个 opr 一个键；把同一 opr 的重复指令合并） */
    private void renderCtGrid() {
        if (ctRoot == null) return;
        LinearLayout wrap = ctRoot.findViewWithTag("ctWrap");
        if (wrap == null) return;
        wrap.removeAllViews();
        wrap.addView(tv("点任一编号单独发一条指令，结果写在下方的测试日志里", 11, T3, false));
        java.util.TreeMap<Integer, CloudCmds.Cmd> uniq = new java.util.TreeMap<>();
        for (CloudCmds.Cmd c : CloudCmds.ALL) if (!uniq.containsKey(c.opr)) uniq.put(c.opr, c);

        LinearLayout row = null;
        int col = 0;
        for (java.util.Map.Entry<Integer, CloudCmds.Cmd> e : uniq.entrySet()) {
            if (col == 0) {
                row = new LinearLayout(this);
                row.setOrientation(LinearLayout.HORIZONTAL);
                LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
                rlp.topMargin = dp(6);
                wrap.addView(row, rlp);
            }
            final CloudCmds.Cmd c = e.getValue();
            LinearLayout cell = new LinearLayout(this);
            cell.setOrientation(LinearLayout.VERTICAL);
            cell.setGravity(Gravity.CENTER);
            cell.setBackground(bg(FILL, 10));
            cell.setPadding(dp(4), dp(6), dp(4), dp(6));
            cell.addView(tv(String.valueOf(c.opr), 14, BRAND, true));
            TextView nm = tv(ctLabel(c), 9, T3, false);
            nm.setMaxLines(1);
            nm.setEllipsize(android.text.TextUtils.TruncateAt.END);
            cell.addView(nm);
            cell.setOnClickListener(v -> ctSend(c));
            LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(0, dp(52), 1f);
            clp.rightMargin = dp(6);
            row.addView(cell, clp);
            if (++col >= 4) col = 0;
        }
        // 保底：把最后一行剩余列占满，避免宽度错乱
        if (row != null && col > 0) {
            for (int i = col; i < 4; i++) {
                View sp = new View(this);
                row.addView(sp, new LinearLayout.LayoutParams(0, dp(52), 1f));
            }
        }
    }

    private void ctLog(String s) {
        String line = new java.text.SimpleDateFormat("HH:mm:ss", java.util.Locale.US)
                .format(new java.util.Date()) + " " + s + "\n";
        synchronized (ctBuf) {
            ctBuf.append(line);
            if (ctBuf.length() > 60000) ctBuf.delete(0, ctBuf.length() - 60000);
        }
        final String all = ctBuf.toString();
        ui.post(() -> { if (ctLogView != null) ctLogView.setText(all); });
        log("[cst] " + s);   // 同时镜像到主日志，上传后能一起看
    }

    /** 单步发一条 */
    private void ctSend(CloudCmds.Cmd c) {
        if (token.isEmpty()) { toast("请先登录"); return; }
        ctLastOpr = c.opr;
        ui.post(() -> { if (ctLastView != null) ctLastView.setText("opr=" + c.opr + " 备注"); });
        final String serial = Store.deviceId();
        final String v = vin;
        ctLog("→ 发送 opr=" + c.opr + "（" + ctLabel(c) + "）params=" + (c.params.isEmpty() ? "(空)" : c.params));
        pool.execute(() -> {
            Api.Resp r = Provision.rvcAll(token, v, c.opr, c.value, c.params, serial);
            ctLog("← opr=" + c.opr + " 返回 " + r.code + " " + r.message);
            if (r.code != 20000 && r.code != 200) {
                ctLog("   原始响应：" + (r.data == null ? "" : r.data));
            }
            ctLog("   （15 秒后可回读车况确认车身动作）");
        });
    }

    private void saveCtNote() {
        if (ctLastOpr <= 0) { toast("先发一条指令"); return; }
        String note = ctNote.getText().toString().trim();
        if (note.isEmpty()) { toast("先打字"); return; }
        try {
            JSONObject o = ctTags();
            o.put(String.valueOf(ctLastOpr), note);
            Store.setStr("oprTags", o.toString());
            ctLog("已标记 opr=" + ctLastOpr + " → " + note);
            renderCtGrid();
        } catch (Exception e) {
            toast("保存失败：" + e.getMessage());
        }
    }

    /**
     * 蓝牙近场兜底（从鸿蒙端 nearFallback 移植）：云端不可用时按同一 opr 走蓝牙。
     * 只有解锁/上锁/开尾门/关尾门这 4 条蓝牙帧已验证过，其它 opr 返回 false 交回云端处理。
     */
    private boolean nearFallback(int opr) {
        if (ble == null || !ble.isConnected()) return false;
        String label;
        switch (opr) {
            case 1: label = "解锁"; break;
            case 2: label = "上锁"; break;
            case 10: label = "开后备箱"; break;
            case 11: label = "关后备箱"; break;
            default: return false;
        }
        log("[near] 云端不可用 → 改用蓝牙下发「" + label + "」");
        ui.post(() -> { if (tvLastCmd != null) tvLastCmd.setText("云端不可用，改走蓝牙…"); });
        switch (opr) {
            case 1: ble.nearLock(true); break;
            case 2: ble.nearLock(false); break;
            case 10: ble.nearTrunk(true); break;
            case 11: ble.nearTrunk(false); break;
            default: return false;
        }
        return true;
    }

    private void doCloudCmd(CloudCmds.Cmd c) {
        if (c == null) return;
        // 开关关 = 只用蓝牙（与鸿蒙端同一口径：开=云端，关=蓝牙）
        if (!cloudCmdOn) {
            if (nearFallback(c.opr)) return;
            toast("蓝牙不可用（没连上车？）");
            return;
        }
        if (token.isEmpty()) {
            if (nearFallback(c.opr)) return;
            toast("请先登录");
            return;
        }
        final String serial = Store.deviceId();
        ui.post(() -> { if (tvLastCmd != null) tvLastCmd.setText("最近：已下发「" + c.name + "」"); });
        pool.execute(() -> {
            log("云控「" + c.name + "」opr=" + c.opr);
            Api.Resp r = Provision.rvcAll(token, vin, c.opr, c.value, c.params, serial);
            log("云控 → " + r.code + " " + r.message);
            if (!r.ok) {
                // ★云端失败（网络/未登录/服务端拒绝）→ 有蓝牙链路就走蓝牙，别让用户点了没反应
                final boolean[] fell = {false};
                ui.post(() -> { fell[0] = nearFallback(c.opr); });
                ui.postDelayed(() -> {
                    if (!fell[0] && tvLastCmd != null)
                        tvLastCmd.setText("最近：「" + c.name + "」→ 失败 " + r.code);
                }, 350);
                return;
            }
            ui.post(() -> {
                if (tvLastCmd != null)
                    tvLastCmd.setText("最近：「" + c.name + "」→ 已受理");
            });
        });
    }

    // ═════════════════ 身份备份 ═════════════════

    private Backup.Log bkLog() { return s -> log("[backup] " + s); }

    private void setBkUnlocked(boolean unlocked, String verified) {
        bkUnlocked = unlocked;
        ui.post(() -> {
            if (bkLockedPanel != null) bkLockedPanel.setVisibility(unlocked ? View.GONE : View.VISIBLE);
            if (bkUnlockedPanel != null) bkUnlockedPanel.setVisibility(unlocked ? View.VISIBLE : View.GONE);
            if (tvBkVerified != null) tvBkVerified.setText(verified.isEmpty() ? "已验证" : verified);
            if (!unlocked && llBkList != null) llBkList.removeAllViews();
            refreshHeader();   // 账号行的显示条件依赖 bkUnlocked，解锁/锁定都要重算
        });
    }

    /**
     * 备份区绑定的账号 —— 整个备份区只认这一个账号，不管应用在什么登录状态。
     *   已登录（有 phone）→ 以登录账号为准
     *   未登录          → 以「登录备份」解出来的那个账号为准（bkAccount）
     */
    private String bkAccount() {
        // ★【2026-10-28 23:0x】用户要求：备份区是**独立**的登录，和账号区的登录账号分开。
        // 所以这里只认「登录备份」解出来的账号，不跟 Store.phone（主登录）联动。
        return Store.str("bkAccount", "");
    }

    /**
     * 退出登录（备份区的账号也随之解绑）。
     * 只清登录态：token / refreshToken / 账号信息；设备密钥、keyData、蓝牙都不动，
     * 所以退出后蓝牙解锁/闭锁照旧可用，只是云端车控需要重新登录。
     */
    /** 启动时恢复上次的备份登录（不卸载、没点退出就一直在线） */
    private void restoreBkLogin() {
        String acct = Store.str("bkAccount", "");
        boolean logged = "1".equals(Store.str("bkLogged", ""));
        if (!logged || acct.isEmpty()) {
            log("[backup] 未登录备份（启动状态）");
            return;
        }
        log("[backup] 恢复上次的备份登录：账号 " + acct + "（不卸载就一直在线）");
        // 角色每次启动重新核对（管理员权限可能刚被改过）
        pool.execute(() -> {
            try {
                Store.setStr("bkRole", AccountsClient.roleOf(acct));
            } catch (Exception ignored) {
            }
            ui.post(this::refreshBkList);
            ui.post(this::refreshHeader);
        });
        setBkUnlocked(true, Store.str("bkVerifiedLabel", acct));
        refreshBkList();
    }

    /** 管理员：备份名列表 + 添加 / 删除 / 升级管理员 */
    private void openAccountAdmin() {
        final String me = bkAccount();
        if (me.isEmpty()) { toast("先登录备份"); return; }
        pool.execute(() -> {
            List<AccountsClient.Acct> list;
            try {
                list = AccountsClient.list();
            } catch (Exception e) {
                ui.post(() -> toast("读取失败: " + e.getMessage()));
                return;
            }
            ui.post(() -> showAccountAdmin(me, list));
        });
    }

    private void showAccountAdmin(final String me, final List<AccountsClient.Acct> list) {
        LinearLayout box = new LinearLayout(this);
        box.setOrientation(LinearLayout.VERTICAL);
        box.setPadding(dp(12), dp(8), dp(12), dp(8));

        for (final AccountsClient.Acct a : list) {
            LinearLayout row = new LinearLayout(this);
            row.setOrientation(LinearLayout.HORIZONTAL);
            row.setGravity(Gravity.CENTER_VERTICAL);
            row.setPadding(0, dp(6), 0, dp(6));
            LinearLayout col = new LinearLayout(this);
            col.setOrientation(LinearLayout.VERTICAL);
            col.addView(tv(a.name + (a.isAdmin() ? "（管理员）" : ""), 13, T1, a.isAdmin()));
            col.addView(tv("角色 " + a.roleText() + (a.at.isEmpty() ? "" : " · " + a.at), 10, T3, false));
            row.addView(col, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
            if (!a.isAdmin()) {
                TextView up = tv("升级管理员", 12, BRAND, false);
                up.setPadding(dp(6), dp(4), dp(6), dp(4));
                up.setOnClickListener(v -> pool.execute(() -> {
                    try {
                        AccountsClient.promote(a.name, me);
                        ui.post(() -> { toast(a.name + " 已升级为管理员"); });
                        openAccountAdmin();     // 面板立即重开（新状态）
                        ui.post(this::refreshBkList);
                    } catch (Exception e) {
                        ui.post(() -> toast("升级失败: " + e.getMessage()));
                    }
                }));
                row.addView(up);
            }
            if (!a.name.equals(me)) {
                TextView del = tv("删除", 12, DANGER, false);
                del.setPadding(dp(6), dp(4), 0, dp(4));
                del.setOnClickListener(v -> pool.execute(() -> {
                    // ★ 删除账号会连带删掉它名下所有备份（不可恢复）→ 先查份数，弹窗写清后果
                    int cnt = -1;
                    try { cnt = AccountsClient.backupCount(a.name); } catch (Exception ignored) { }
                    final int fCnt = cnt;
                    ui.post(() -> new android.app.AlertDialog.Builder(this)
                            .setTitle("删除账号「" + a.name + "」？")
                            .setMessage("⚠ 此操作不可恢复\n\n"
                                    + (fCnt > 0 ? ("该账号名下的 " + fCnt + " 份备份会被一起删除，")
                                                : "该账号名下目前没有备份，")
                                    + "删除后 " + a.name + " 将无法再登录备份区，已分享给它的钥匙也会失效。\n\n确认要删除吗？")
                            .setNegativeButton("取消", null)
                            .setPositiveButton("删除", (d, w) -> pool.execute(() -> {
                                try {
                                    AccountsClient.delete(a.name, me);
                                    log("[acct] 删除账号 " + a.name + "，连带 " + fCnt + " 份备份");
                                    ui.post(() -> toast("已删除 " + a.name + (fCnt > 0 ? "（含 " + fCnt + " 份备份）" : "")));
                                    openAccountAdmin();
                                    ui.post(this::refreshBkList);
                                } catch (Exception e) {
                                    ui.post(() -> toast("删除失败: " + e.getMessage()));
                                }
                            }))
                            .show());
                }));
                row.addView(del);
            }
            box.addView(row);
        }

        final EditText input = field("新备份名（对方用它可以登录并自己设口令）", "", false);
        box.addView(input, lp(0, 10, 0, 0));
        Button addBtn = ghost("添加备份名");
        addBtn.setTextColor(Color.WHITE);
        addBtn.setBackground(bg(BRAND, 16));
        addBtn.setOnClickListener(v -> {
            String n = input.getText().toString().trim().replaceAll("[^A-Za-z0-9._-]", "");
            if (n.isEmpty()) { toast("填备份名"); return; }
            pool.execute(() -> {
                try {
                    AccountsClient.add(n, me);
                    log("[acct] 管理员 " + me + " 添加备份名 " + n);
                    input.setText("");
                    ui.post(() -> toast("已添加 " + n));
                    openAccountAdmin();
                    ui.post(this::refreshBkList);
                } catch (Exception e) {
                    ui.post(() -> toast("添加失败: " + e.getMessage()));
                }
            });
        });
        box.addView(rowOf(addBtn));

        if (acctDlg != null && acctDlg.isShowing()) {
            acctDlg.dismiss();      // 关掉旧面板，下面立刻重开一份新的（升级/删除后立即看到新状态）
        }
        acctDlg = new android.app.AlertDialog.Builder(this)
                .setTitle("管理备份名（管理员）")
                .setView(box)
                .setNegativeButton("关闭", null)
                .show();
    }

    private void doBkLogout() {
        log("[backup] 退出备份登录（只清备份区账号，主账号与设备身份都不动）");
        ui.post(() -> {
            if (llShareOut != null) llShareOut.removeAllViews();
            if (llShareIn != null) llShareIn.removeAllViews();
            if (tvShareMsg != null) tvShareMsg.setText("未登录备份：先用「备份名 + 口令」登录，才能用本地钥匙分享");
        });
        Store.setStr("bkRole", "");
        Store.setStr("bkLogged", "");
        Store.setStr("bkVerifiedLabel", "");
        Store.setStr("bkAccount", "");
        Store.setStr("bkPassCacheEnc", "");
        setBkUnlocked(false, "");
        refreshHeader();
        ui.post(() -> toast("已退出备份登录"));
    }

    /** 备份登录：备份名 + 口令 解密成功才解锁 */
    private void doBackupLogin() {
        String name = etBkName.getText().toString().trim();
        if (name.isEmpty()) name = defaultBkName();
        final String finalName = name.replaceAll("[^A-Za-z0-9._-]", "");
        final String pass = etBkPass.getText().toString();
        if (pass.length() < 6) { toast("口令至少 6 位"); return; }
        pool.execute(() -> {
            try {
                // ① 备份名必须在服务器登记过（只有管理员能添加），否则直接提示联系管理员
                String role = "";
                try {
                    role = AccountsClient.roleOf(finalName);
                } catch (Exception e) {
                    log("[backup] 备份名校验跳过（网络）: " + e.getMessage());
                }
                if (role.isEmpty()) {
                    log("[backup] 备份名未登记: " + finalName);
                    setBkUnlocked(false, "");
                    ui.post(() -> new android.app.AlertDialog.Builder(this)
                            .setTitle("备份名错误")
                            .setMessage("备份名错误，请联系管理员。\n\n备份名必须由管理员在服务器上添加后才能登录。")
                            .setPositiveButton("知道了", null)
                            .show());
                    return;
                }
                Store.setStr("bkRole", role);
                Backup.Identity id = Backup.restore(finalName, pass, bkLog());
                // 备份区账号以**备份名**为准（这一栏独立，不跟账号栏联动）
                String bakPhone = finalName;
                Store.setStr("bkAccount", bakPhone);
                Store.setStr("bkLogged", "1");
                Store.setStr("bkNameUsed", finalName);
                log("[backup] 备份区账号绑定 → " + bakPhone + "（登录态已持久化，重启保持在线）");
                // 换（或换回）备份名 → 分享栏立刻换成这个账号的，先清空再拉
                ui.post(() -> {
                    if (llShareOut != null) llShareOut.removeAllViews();
                    if (llShareIn != null) llShareIn.removeAllViews();
                    refreshShares();
                });
                String keyId = Backup.keyIdOf(id.keyData);
                // 备份名只是标签，真正生效的是备份里的账号：两个都显示，不一致就警告
                final String line = finalName
                        + (id.phone.isEmpty() ? "" : " · 里面是 " + id.phone + " 的钥匙")
                        + (keyId.isEmpty() ? "" : " · 钥匙 " + (keyId.length() > 8 ? keyId.substring(0, 8) : keyId))
                        + (id.createdAt.isEmpty() ? "" : " · " + id.createdAt);
                log("[backup] 登录成功 name=" + finalName + " → " + line);
                Store.setStr("bkVerifiedLabel", line);
                setBkUnlocked(true, line);
                refreshHeader();
                refreshBkList();
            } catch (Exception e) {
                log("[backup] 登录失败: " + e.getMessage());
                setBkUnlocked(false, "");
                ui.post(() -> toast("备份名或口令不对"));
            }
        });
    }

    private String defaultBkName() {
        String p = Store.str("phone", "");
        if (p.isEmpty()) p = "noid";
        String k = "nokey";
        String kd = Store.str("keyData", "");
        if (!kd.isEmpty()) {
            String id = Backup.keyIdOf(kd);
            if (id.length() >= 6) k = id.substring(0, 6);
        }
        return p + "-" + k;
    }

    private void doBackup() {
        // ★【2026-10-29 00:0x 用户明确】身份备份这一栏是独立的，不受账号栏管理：
        // 新建 / 覆盖备份只要求「备份名 + 口令」（备份区自己的登录），不需要主账号登录。
        String name = etBkName.getText().toString().trim();
        if (name.isEmpty()) name = defaultBkName();
        name = name.replaceAll("[^A-Za-z0-9._-]", "");
        final String pass = etBkPass.getText().toString();
        final String label = etBkLabel.getText().toString().trim();
        if (pass.length() < 6) { toast("口令至少 6 位"); return; }
        final String finalName = name;
        pool.execute(() -> {
            try {
                Backup.Identity id = new Backup.Identity();
                id.serialNo = Store.deviceId();
                // ★【2026-10-28 23:3x 用户最终定调】只有「身份备份/恢复」这一栏要重新用备份名+口令登录，
                // 其它影响开门/锁车的都要跟着备份走 —— token/refreshToken 必须带，否则恢复后云端车控用不了
                id.token = Store.str("token", "");
                id.refreshToken = Store.str("refreshToken", "");
                id.devicePriDer = Store.str("devicePriDer", "");
                id.devicePubDer = Store.str("devicePubDer", "");
                id.keyData = Store.str("keyData", "");
                // 一律从 Store 取，不用内存字段 —— 内存里的 userName 可能是启动时的旧值（空），
                // 会做出 userName 为空的备份（实测最新那份就是这样）
                id.userName = Store.str("userName", "");
                id.phone = Store.str("phone", "");
                id.vin = Store.str("vin", "");
                log("[backup] 打包身份: serial=" + id.serialNo
                        + " token=" + id.token.length() + "字符"
                        + " refresh=" + id.refreshToken.length() + "字符"
                        + " userName=" + (id.userName.isEmpty() ? "空" : "有")
                        + " 私钥=" + id.devicePriDer.length() + "字节"
                        + " 钥匙=" + (id.keyData.isEmpty() ? "无" : "有"));
                id.createdAt = new java.text.SimpleDateFormat("yyyy-MM-dd HH:mm", java.util.Locale.US)
                        .format(new java.util.Date());
                log("[backup] 开始备份 名称=" + finalName + " 备注=" + label);
                String host = Backup.backup(finalName, pass, id, label, bkLog());
                ui.post(() -> { if (tvBkMsg != null) tvBkMsg.setText("✅ 备份完成（" + finalName + " @ " + host + "）"); });
                refreshBkList();
            } catch (Exception e) {
                log("[backup] 失败: " + e.getMessage());
                ui.post(() -> { if (tvBkMsg != null) tvBkMsg.setText("备份失败: " + e.getMessage()); });
            }
        });
    }

    private void doRestore() {
        if (!bkUnlocked) { toast("请先用「备份名 + 口令」登录备份"); return; }
        String name = etBkName.getText().toString().trim();
        if (name.isEmpty()) name = defaultBkName();
        final String finalName = name.replaceAll("[^A-Za-z0-9._-]", "");
        final String pass = etBkPass.getText().toString();
        if (pass.length() < 6) { toast("口令至少 6 位"); return; }
        pool.execute(() -> {
            try {
                Backup.Identity id = Backup.restore(finalName, pass, bkLog());
                Store.setStr("serialNo", id.serialNo);
                // 登录态跟着备份恢复（云端车控才可用）
                if (!id.token.isEmpty()) Store.setStr("token", id.token);
                if (!id.refreshToken.isEmpty()) Store.setStr("refreshToken", id.refreshToken);
                if (!id.devicePriDer.isEmpty()) Store.setStr("devicePriDer", id.devicePriDer);
                if (!id.devicePubDer.isEmpty()) Store.setStr("devicePubDer", id.devicePubDer);
                if (!id.keyData.isEmpty()) Store.setStr("keyData", id.keyData);
                if (!id.userName.isEmpty()) { userName = id.userName; Store.setStr("userName", id.userName); }
                if (!id.phone.isEmpty()) Store.setStr("phone", id.phone);
                if (!id.vin.isEmpty()) { vin = id.vin; Store.setStr("vin", id.vin); }
                token = Store.str("token", "");
                devKey = DevKey.load(Store.str("devicePriDer", ""), Store.str("devicePubDer", ""));
                key = null;
                if (!id.keyData.isEmpty()) {
                    try { key = KeyDer.parseB64(id.keyData); } catch (Exception e) { log("✗ 恢复的钥匙解析失败: " + e); }
                }
                if (devKey == null) {
                    log("✗ 恢复后设备私钥仍不可用: " + DevKey.lastNote);
                }
                syncBleIdentity();
                IdentityVault.snap(this);
                log("[backup] 回读落盘: serial=" + Store.str("serialNo", "")
                        + " token=" + Store.str("token", "").length() + "字符"
                        + " 私钥=" + Store.str("devicePriDer", "").length() + "字节"
                        + " 钥匙=" + (Store.str("keyData", "").isEmpty() ? "无" : "有"));
                Store.setStr("bkAccount", id.phone.isEmpty() ? finalName : id.phone);
                log("[backup] 恢复完成: keyID=" + (key == null ? "?" : key.keyID)
                        + " token=" + (token.isEmpty() ? "无（需登录）" : "已恢复 " + token.length() + " 字符"));
                log("[backup] 登录态已恢复: token=" + (token.isEmpty() ? "无（需登录）" : token.length() + "字符"));
                if (!token.isEmpty()) {
                    renewTokenAsync();   // 备份可能是几小时前做的 → 静默续期
                }
                ui.post(() -> {
                    if (tvBkMsg != null) tvBkMsg.setText("✅ 已恢复（设备ID " + id.serialNo + "）"
                            + (id.phone.isEmpty() ? "" : "\n钥匙与登录态都已恢复（" + id.phone + "）"));
                    refreshHeader();
                    refreshKeyInfo();
                });
            } catch (Exception e) {
                log("[backup] 恢复失败: " + e.getMessage());
                ui.post(() -> { if (tvBkMsg != null) tvBkMsg.setText("恢复失败: " + e.getMessage()); });
            }
        });
    }

    /**
     * 钥匙有效期：以服务端账号记录为准（车主在官方 App 改期限后，本地钥匙原文不会自动变）。
     *   ① getKeyList 里按 keyID 匹配 → endTime
     *   ② 没有（被分享账号）→ getSharedKeysByVin 的 currentKey.endTime
     */
    private void refreshKeyValidity() {
        if (tvKeyValid == null) return;
        if (token.isEmpty()) { tvKeyValid.setText(""); return; }
        if (key == null || key.keyID.isEmpty()) {
            tvKeyValid.setText("未签发钥匙，无需看有效期");
            return;
        }
        final String myId = key.keyID;
        final String localEnd = key.endTime;
        pool.execute(() -> {
            String end = "";
            try {
                Api.Resp kl = Provision.getKeyList(token, userName, Store.deviceId(), Store.deviceId());
                if (kl.ok) {
                    JSONArray arr = new JSONObject(kl.data).optJSONArray("keyList");
                    if (arr != null) {
                        JSONObject hit = null;
                        for (int i = 0; i < arr.length(); i++) {
                            JSONObject e = arr.optJSONObject(i);
                            if (e == null) continue;
                            if (e.optString("keyID").equals(myId)) { hit = e; break; }
                            if (hit == null) hit = e;
                        }
                        if (hit != null) end = hit.optString("endTime");
                    }
                }
                if (end.isEmpty()) {
                    Api.Resp sk = Provision.getSharedKeysByVin(token, userName, Store.deviceId(), vin, Store.deviceId());
                    if (sk.ok) {
                        JSONObject bo = new JSONObject(sk.data).optJSONObject("businessObj");
                        if (bo != null) {
                            JSONObject cur = bo.optJSONObject("currentKey");
                            if (cur != null) end = cur.optString("endTime");
                        }
                    }
                }
            } catch (Exception e) {
                log("[valid] 查服务器有效期失败: " + e.getMessage());
            }
            final String fend = end;
            final String ltext = fmtEnd(localEnd);
            final String stext = fmtEnd(fend);
            ui.post(() -> {
                if (tvKeyValid == null) return;
                if (stext.isEmpty()) {
                    tvKeyValid.setText(ltext.isEmpty() ? "" : ("钥匙有效期 " + ltext));
                    tvKeyValid.setTextColor(T3);
                } else {
                    boolean same = ltext.equals(stext);
                    tvKeyValid.setText("钥匙有效期 " + stext
                            + (ltext.isEmpty() ? "" : (" · 本地 " + ltext + (same ? "（一致）" : "（不一致，建议刷新钥匙）"))));
                    tvKeyValid.setTextColor(same ? OK : WARN);
                }
            });
        });
    }

    /** 秒级时间戳 → 「永久有效（yyyy-MM-dd） / 有效期至 yyyy-MM-dd（剩 N 天） / 已过期」 */
    private String fmtEnd(String sec) {
        if (sec == null || sec.isEmpty()) return "";
        long end;
        try { end = Long.parseLong(sec.trim()); } catch (Exception e) { return ""; }
        if (end <= 0) return "";
        java.text.SimpleDateFormat f = new java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.US);
        String ymd = f.format(new java.util.Date(end * 1000L));
        long days = (end * 1000L - System.currentTimeMillis()) / 86400000L;
        if (days > 365L * 30) return "永久有效（" + ymd + "）";
        if (days < 0) return "已过期（" + ymd + "）";
        return "有效期至 " + ymd + "（剩 " + days + " 天）";
    }

    /** 云端在线探测：打一次车况接口，按真实结果更新「在线/离线」 */
    /** 当前设置属于哪一档 */
    private String presetName() {
        for (int i = 0; i < PRESETS.length; i++) {
            if (th[0] == PRESETS[i][0] && th[1] == PRESETS[i][1] && th[2] == PRESETS[i][2]) {
                return PRESET_NAMES[i];
            }
        }
        return "自定义";
    }

    /** 切换预设：近/中/远 改数值，自定义保持不动 */
    private void applyPreset(String name) {
        for (int i = 0; i < PRESET_NAMES.length; i++) {
            if (!PRESET_NAMES[i].equals(name)) continue;
            th[0] = PRESETS[i][0];
            th[1] = PRESETS[i][1];
            th[2] = PRESETS[i][2];
            applyThresholds();
            refreshThViews();
            log("[cfg] 预设已切换：" + name + " → 建连 " + th[0] + " / 保持 " + th[1] + " / " + th[2] + " 拍");
            return;
        }
    }

    /** 把 th[] 刷回界面 */
    private void refreshThViews() {
        String[] unit = {" dBm", " dBm", " 拍", " 个", " dBm", " dBm"};
        for (int i = 0; i < thViews.length; i++) {
            if (thViews[i] != null) thViews[i].setText(th[i] + unit[i]);
        }
        if (tvPreset != null) tvPreset.setText("当前：" + presetName());
    }

    /** 读回阈值并应用（启动时 / 改动时都走这里） */
    private void loadThresholds() {
        th[0] = parseIntOr(Store.str("thUnlock", "-95"), -95);
        th[1] = parseIntOr(Store.str("thHold", "-95"), -95);
        th[2] = parseIntOr(Store.str("thTicks", "4"), 4);
        th[3] = parseIntOr(Store.str("thSamples", "3"), 3);
        th[4] = parseIntOr(Store.str("thZoneU", "-72"), -72);
        th[5] = parseIntOr(Store.str("thZoneL", "-82"), -82);
        AutoUnlock.applyThresholds(th[0], th[1], th[2], th[3], th[4], th[5]);
    }

    /** 改动后：存盘 + 立即生效 */
    private void applyThresholds() {
        Store.setStr("thUnlock", String.valueOf(th[0]));
        Store.setStr("thHold", String.valueOf(th[1]));
        Store.setStr("thTicks", String.valueOf(th[2]));
        Store.setStr("thSamples", String.valueOf(th[3]));
        Store.setStr("thZoneU", String.valueOf(th[4]));
        Store.setStr("thZoneL", String.valueOf(th[5]));
        AutoUnlock.applyThresholds(th[0], th[1], th[2], th[3], th[4], th[5]);
        log("[cfg] 阈值已应用：建连 " + th[0] + " / 保持 " + th[1] + " × " + th[2]
                + " 拍 / 平滑 " + th[3] + " 样本 / 界面 " + th[4] + "/" + th[5]);
    }

    private int parseIntOr(String s, int def) {
        try { return Integer.parseInt(s.trim()); } catch (Exception e) { return def; }
    }

    /** 阈值行：名称 + 说明 + 当前值 + [−][＋] */
    private LinearLayout thRow(String label, String hint, final int idx, final int lo, final int hi, final String unit) {
        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setPadding(0, dp(7), 0, dp(7));
        LinearLayout texts = new LinearLayout(this);
        texts.setOrientation(LinearLayout.VERTICAL);
        texts.addView(tv(label, 13, T1, false));
        texts.addView(tv(hint, 10, T3, false));
        row.addView(texts, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));

        final TextView val = tv(th[idx] + unit, 13, BRAND, true);
        thViews[idx] = val;
        val.setGravity(Gravity.END);
        row.addView(val, new LinearLayout.LayoutParams(dp(76), ViewGroup.LayoutParams.WRAP_CONTENT));

        TextView minus = tv("−", 19, T1, false);
        minus.setGravity(Gravity.CENTER);
        minus.setBackground(bg(Color.parseColor("#F2F3F5"), 17));
        final TextView plus = tv("＋", 16, T1, false);
        plus.setGravity(Gravity.CENTER);
        plus.setBackground(bg(Color.parseColor("#F2F3F5"), 17));
        LinearLayout.LayoutParams blp = new LinearLayout.LayoutParams(dp(34), dp(34));
        blp.leftMargin = dp(6);
        row.addView(minus, blp);
        LinearLayout.LayoutParams blp2 = new LinearLayout.LayoutParams(dp(34), dp(34));
        blp2.leftMargin = dp(6);
        row.addView(plus, blp2);

        minus.setOnClickListener(v -> {
            if (th[idx] > lo) {
                th[idx] = th[idx] - 1;
                val.setText(th[idx] + unit);
                applyThresholds();
                if (tvPreset != null) tvPreset.setText("当前：" + presetName());
                if (tvPreset != null) tvPreset.setText("当前：" + presetName());
            }
        });
        plus.setOnClickListener(v -> {
            if (th[idx] < hi) {
                th[idx] = th[idx] + 1;
                val.setText(th[idx] + unit);
                applyThresholds();
            }
        });
        return row;
    }

    private void checkCloudOnline() {
        if (tvOnline == null) return;
        if (token.isEmpty()) {
            tvOnline.setText("未登录（云端不可用）");
            tvOnline.setTextColor(T3);
            return;
        }
        pool.execute(() -> {
            String text;
            boolean ok = false;
            try {
                Api.Resp r = Provision.vehicleData(token, vin, Store.deviceId());
                if (r.code == 20000 || r.code == 200) {
                    text = "在线 · 云端可用（" + hhmm() + "）";
                    ok = true;
                } else if (r.code == 30229 || r.code == 110516 || r.code == 41141) {
                    text = "离线 · 登录已失效（" + r.code + "）";
                } else {
                    // 其它业务码说明网络与鉴权都通
                    text = "在线 · 云端可用（" + r.code + "）";
                    ok = true;
                }
            } catch (Exception e) {
                text = "离线 · 网络不可达";
            }
            final String ft = text;
            final boolean fok = ok;
            ui.post(() -> {
                if (tvOnline != null) {
                    tvOnline.setText(ft);
                    tvOnline.setTextColor(fok ? OK : T3);
                }
            });
        });
    }

    private String hhmm() {
        java.util.Calendar c = java.util.Calendar.getInstance();
        int h = c.get(java.util.Calendar.HOUR_OF_DAY), m = c.get(java.util.Calendar.MINUTE);
        return (h < 10 ? "0" + h : "" + h) + ":" + (m < 10 ? "0" + m : "" + m);
    }

    /** 钥匙备份徽标：按当前 keyID 在服务器备份列表里找，有就显示已备份（备份名+时间） */
    private void refreshKeyBackupBadge() {
        if (tvKeyBackup == null) return;
        final String keyId = Store.str("keyID", "");
        if (keyId.isEmpty()) {
            tvKeyBackup.setText("● 未签发钥匙，无需备份");
            tvKeyBackup.setTextColor(T2);
            return;
        }
        tvKeyBackup.setText("● 检查备份…");
        pool.execute(() -> {
            String text;
            boolean ok = false;
            try {
                List<Backup.Meta> list = Backup.list(bkLog());
                Backup.Meta hit = null;
                for (int i = 0; i < list.size(); i++) {
                    if (keyId.equals(list.get(i).keyID)) { hit = list.get(i); break; }
                }
                if (hit != null) {
                    text = "● 已备份 · " + hit.name + " · " + hit.ts;
                    ok = true;
                } else {
                    text = "● 未备份（建议现在备份一次）";
                }
            } catch (Exception e) {
                text = "● 备份状态未知（离线）";
            }
            final String ft = text;
            final boolean fok = ok;
            ui.post(() -> {
                if (tvKeyBackup != null) {
                    tvKeyBackup.setText(ft);
                    tvKeyBackup.setTextColor(fok ? BRAND : T2);
                }
            });
        });
    }

    private void refreshBkList() {
        if (!bkUnlocked) {
            ui.post(() -> { if (tvBkMsg != null) tvBkMsg.setText("先登录备份才能查看列表"); });
            return;
        }
        pool.execute(() -> {
            try {
                final List<Backup.Meta> list = Backup.list(bkLog());
                ui.post(() -> renderBkList(list));
            } catch (Exception e) {
                ui.post(() -> { if (tvBkMsg != null) tvBkMsg.setText("读取列表失败: " + e.getMessage()); });
            }
        });
    }

    private void renderBkList(List<Backup.Meta> list) {
        if (llBkList == null) return;
        // 【2026-10-28 15:0x】每个账号的备份互相独立：只显示当前登录账号名下的
        String mePhone = Store.str("phone", "");
        String meUser = Store.str("userName", "");
        if (meUser.isEmpty()) meUser = userName;
        final List<Backup.Meta> mine = new ArrayList<>();
        for (Backup.Meta m : list) {
            boolean byPhone = !mePhone.isEmpty() && mePhone.equals(m.phone);
            boolean byUser = !meUser.isEmpty() && meUser.equals(m.userName);
            if (byPhone || byUser) mine.add(m);
        }
        // ★【2026-10-28 22:5x】用户要求：不管在什么状态下，都以这个备份区登录的账号为准，
        // 只能看自己这个账号的备份（之前"未登录时显示全部"的做法撤掉）。
        String acct = bkAccount();
        // ★【2026-10-29 00:3x 用户明确】这个页面任何角色都只显示自己那份备份；
        // 管理员的权力只在「管理备份名」面板里（添加/删除/升级）
        mine.clear();
        if (!acct.isEmpty()) {
            for (Backup.Meta m : list) {
                if (acct.equals(m.name) || acct.equals(m.label) || acct.equals(m.title())) {
                    mine.add(m);
                }
            }
        }
        boolean notLoggedIn = acct.isEmpty();
        int hidden = list.size() - mine.size();
        llBkList.removeAllViews();
        final String who = mePhone.isEmpty() ? "未登录" : mePhone;
        if (tvBkMsg != null) {
            if (notLoggedIn) {
                tvBkMsg.setText("还没有登录备份：先用「备份名 + 口令」登录");
            } else {
                tvBkMsg.setText(mine.isEmpty()
                        ? ("账号 " + acct + " 还没有备份" + (hidden > 0 ? "（其它账号的 " + hidden + " 份已隐藏）" : ""))
                        : ("账号 " + acct + " 共 " + mine.size() + " 份备份" + (hidden > 0 ? "（其它账号的 " + hidden + " 份已隐藏）" : "")));
            }
        }
        list = mine;
        for (Backup.Meta m : list) {
            LinearLayout row = new LinearLayout(this);
            row.setOrientation(LinearLayout.HORIZONTAL);
            row.setGravity(Gravity.CENTER_VERTICAL);
            row.setBackground(bg(FILL, 10));
            row.setPadding(dp(12), dp(9), dp(8), dp(9));
            LinearLayout col = new LinearLayout(this);
            col.setOrientation(LinearLayout.VERTICAL);
            col.addView(tv(m.title(), 13, T1, true));
            col.addView(tv(m.sub(), 10, T3, false));
            row.addView(col, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
            TextView use = tv("选用", 12, BRAND, false);
        pressableText(use);
            use.setPadding(dp(10), dp(6), dp(10), dp(6));
            use.setBackground(bg(BRAND_LIGHT, 8));
            use.setOnClickListener(v -> {
                if (etBkName != null) etBkName.setText(m.name);
                if (etBkLabel != null) etBkLabel.setText(m.label);
                if (tvBkMsg != null) tvBkMsg.setText("已选中「" + m.title() + "」，输口令后点「从服务器恢复」");
            });
            row.addView(use);
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            lp.topMargin = dp(6);
            llBkList.addView(row, lp);
        }
    }

    // ═════════════════ 在线更新 ═════════════════

    /** 上传日志到服务器（未 root 的手机也能取日志的唯一通道） */
    private void uploadLogsNow() {
        String text;
        synchronized (logBuf) { text = logBuf.toString(); }
        final String head = "# 哪吒L 车钥匙（安卓版）调试日志\n"
                + "# 时间: " + new java.text.SimpleDateFormat("yyyy-MM-dd HH:mm:ss", java.util.Locale.US)
                        .format(new java.util.Date()) + "\n"
                + "# 机型: " + Build.MANUFACTURER + " " + Build.MODEL
                + " / Android " + Build.VERSION.RELEASE + " (API " + Build.VERSION.SDK_INT + ")\n"
                + "# 版本: " + Version.NAME + " (vc=" + Version.CODE + ")\n"
                + "# 账号: " + Store.str("phone", "?") + "\n"
                + "# ----------------------------------------\n";
        final String body = head + text;
        final String phone = Store.str("phone", "noid");
        final String name = phone.replaceAll("[^0-9]", "") + "-android-" + Version.NAME;
        pool.execute(() -> {
            try {
                Backup.uploadLogs(body, name, s -> log(s));
                ui.post(() -> toast("日志已上传"));
            } catch (Exception e) {
                log("[upload] 失败: " + e.getMessage());
                ui.post(() -> toast("上传失败: " + e.getMessage()));
            }
        });
    }

    private void checkUpdate() {
        checkUpdate(false);
    }

    /**
     * 检查更新。manual=false 是打开 App 时的自动检查：
     *   有新版本 → 主页弹窗（更新内容 + 立即更新），同一版本只弹一次
     *   已是最新 → 自动检查时静默，手动点才提示
     */
    private void checkUpdate(final boolean manual) {
        pool.execute(() -> {
            final Updater.Info info = Updater.check(s -> log(s));
            updInfo = info;
            ui.post(() -> {
                // 本版本更新内容（常显在卡片里；读不到就说明没写的说明）
                if (tvUpdateNotes != null) {
                    if (info == null) {
                        tvUpdateNotes.setText("本版本更新内容读取失败（网络或服务器不可达）");
                        tvUpdateNotes.setTextColor(T3);
                    } else {
                        String cn = info.curNotes == null ? "" : info.curNotes.trim();
                        tvUpdateNotes.setText(cn.isEmpty() ? "本版本更新内容：这个版本没写说明" : ("本版本更新内容\n" + cn));
                        tvUpdateNotes.setTextColor(T2);
                    }
                }
                if (tvUpdateInfo != null) {
                    if (info == null) {
                        tvUpdateInfo.setText("检查失败（网络或 versions.json 无 android 段）");
                    } else if (!info.newerThan(Version.CODE)) {
                        tvUpdateInfo.setText("已是最新 " + Version.NAME + "（vc=" + Version.CODE + "）");
                    } else {
                        tvUpdateInfo.setText("发现新版本 " + info.name + "（vc=" + info.code + "，"
                                + (info.size / 1024) + " KB）\n" + info.notes);
                    }
                }
                if (info == null) {
                    if (manual) toast("检查失败（网络或服务器无 android 段）");
                    return;
                }
                if (!info.newerThan(Version.CODE)) {
                    if (manual) showLatestDialog(info);
                    return;
                }
                String shown = Store.str("updPrompted", "");
                if (!manual && shown.equals(info.name)) {
                    log("[update] 新版本 " + info.name + " 已提示过，本次静默（可手动检查更新）");
                    return;
                }
                Store.setStr("updPrompted", info.name);
                showUpdateDialog(info);
            });
        });
    }

    /** 主页弹窗：更新内容 + 立即更新 */
    private void showUpdateDialog(final Updater.Info info) {
        String notes = (info.notes == null || info.notes.isEmpty()) ? "（这个版本没写更新说明）" : info.notes;
        new android.app.AlertDialog.Builder(this)
                .setTitle("发现新版本 " + info.name)
                .setMessage("当前 " + Version.NAME + "（vc=" + Version.CODE + "）"
                        + " → " + info.name + "（vc=" + info.code + "，" + (info.size / 1024) + " KB）\n\n"
                        + "本次更新\n" + notes)
                .setNegativeButton("稍后", null)
                .setPositiveButton("立即更新", (d, w) -> downloadAndInstall())
                .show();
        log("[update] 已弹出新版本提示窗（" + info.name + "）");
    }

    /** 已是最新：手动检查时告诉用户这个版本更新了什么 */
    private void showLatestDialog(final Updater.Info info) {
        String notes = (info.curNotes == null || info.curNotes.isEmpty())
                ? "当前已是最新版本，没有新的更新内容。" : ("本版本更新了什么\n\n" + info.curNotes);
        new android.app.AlertDialog.Builder(this)
                .setTitle("已是最新版本 " + Version.NAME)
                .setMessage(notes)
                .setPositiveButton("知道了", null)
                .show();
    }

    private void downloadAndInstall() {
        if (updInfo == null || !updInfo.newerThan(Version.CODE)) {
            toast("已是最新版本");
            return;
        }
        if (!Updater.canInstall(this)) {
            toast("请先允许「安装未知来源应用」");
            Updater.openInstallSettings(this);
            return;
        }
        toast("开始下载 " + updInfo.name);
        pool.execute(() -> {
            try {
                File apk = Updater.download(this, updInfo, s -> log(s));
                ui.post(() -> Updater.install(MainActivity.this, apk, s -> log(s)));
            } catch (Exception e) {
                log("[update] 失败: " + e.getMessage());
                ui.post(() -> toast("下载失败: " + e.getMessage()));
            }
        });
    }

    private void toast(String s) {
        log(s);
        ui.post(() -> android.widget.Toast.makeText(this, s, android.widget.Toast.LENGTH_SHORT).show());
    }

    @Override protected void onDestroy() {
        super.onDestroy();
        if (ble != null) ble.disconnect();
    }
}
