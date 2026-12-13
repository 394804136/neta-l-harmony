package com.netal.key;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.os.Build;
import android.os.IBinder;

import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

/**
 * 蓝牙一次性遥控服务 —— 补上桌面小部件「云端不通时走蓝牙」这一环。
 *
 * 为什么需要它：AppWidget 的接收器跑在 App 进程里，但没有 BleSession
 * （那是 MainActivity 建的，界面没打开就不存在）。这里用一个前台服务临时建一条
 * 蓝牙链路：连上 → 握手 → 发一条近场指令 → 断开 → 自停。全程不需要用户打开 App。
 *
 * 判定口径与 App 内一致：
 *   · 云端先试（快、不需要靠近车）；云端不成才走这里
 *   · 蓝牙帧只有 解锁(4) / 上锁(12) / 开尾门 / 关尾门 这四条实测可用
 *   · 下发成功只代表"车端收到并验签"，真实锁态仍以车端 cat8/cat9 推送为准
 */
public class KeyService extends Service {

    static final String EXTRA_OP = "op";
    private static final String CH_ID = "netal_key_svc";
    private static final int NOTI_ID = 5101;

    /** 从任意地方（小部件接收器）发起：优先前台服务，被系统拒绝就退化成同步跑一次 */
    public static void launch(Context ctx, String op) {
        Intent i = new Intent(ctx, KeyService.class);
        i.putExtra(EXTRA_OP, op);
        try {
            if (Build.VERSION.SDK_INT >= 26) ctx.startForegroundService(i);
            else ctx.startService(i);
        } catch (Throwable t) {
            // Android 12+ 后台起前台服务有 BAL 限制 → 直接在本线程跑一次（10 秒内能完成握手+下发）
            new Thread(() -> runOnce(ctx, op)).start();
        }
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        final String op = intent == null ? "" : intent.getStringExtra(EXTRA_OP);
        try {
            startForeground(NOTI_ID, notification());
        } catch (Throwable ignored) {
        }
        new Thread(() -> {
            try {
                runOnce(this, op);
            } finally {
                stopSelf();
            }
        }).start();
        return START_NOT_STICKY;
    }

    private Notification notification() {
        Notification.Builder b = Build.VERSION.SDK_INT >= 26
                ? new Notification.Builder(this, CH_ID) : new Notification.Builder(this);
        if (Build.VERSION.SDK_INT >= 26) {
            NotificationManager nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
            if (nm != null) {
                NotificationChannel ch = new NotificationChannel(CH_ID, "蓝牙控车",
                        NotificationManager.IMPORTANCE_LOW);
                ch.setShowBadge(false);
                nm.createNotificationChannel(ch);
            }
        }
        b.setContentTitle("哪吒车钥匙").setContentText("正在通过蓝牙下发指令…")
                .setSmallIcon(android.R.drawable.stat_sys_data_bluetooth)
                .setOngoing(true);
        return b.build();
    }

    // ═══════════════ 核心：一次完整的蓝牙遥控 ═══════════════

    /** 返回是否成功下发（不等于车动了，车端执行结果看 cat8/cat9） */
    public static boolean runOnce(Context ctx, String op) {
        Crash.install(ctx);
        Store.init(ctx);
        boolean lockOpen = "1".equals(Store.str("lockOpen", "0"));
        boolean trunkOpen = "1".equals(Store.str("trunkOpen", "0"));
        boolean isLock = "lock".equals(op);
        boolean isTrunk = "trunk".equals(op);
        if (!isLock && !isTrunk) {
            return false;
        }
        String kd = Store.str("keyData", "");
        DevKey dk = DevKey.load(Store.str("devicePriDer", ""), Store.str("devicePubDer", ""));
        if (kd.isEmpty() || dk == null) {
            Store.setStr("widgetMsg", "本机没有数字钥匙，无法蓝牙控车");
            WidgetProvider.refreshAll(ctx);
            return false;
        }
        KeyDer key;
        try {
            key = KeyDer.parseB64(kd);
        } catch (Throwable t) {
            Store.setStr("widgetMsg", "钥匙解析失败：" + t.getMessage());
            WidgetProvider.refreshAll(ctx);
            return false;
        }

        final CountDownLatch acked = new CountDownLatch(1);
        BleSession ble = new BleSession(ctx, new BleSession.Listener() {
            @Override public void onLog(String s) {
                Store.setStr("bleMsg", s);
            }
            @Override public void onState(String s, boolean connected) { }
            @Override public void onAck(String summary) {
                Store.setStr("ackSummary", summary);
                acked.countDown();
            }
            @Override public void onLock(boolean locked, String why) {
                Store.setStr("lockOpen", locked ? "0" : "1");
                Store.setStr("cardStatus", locked ? "已闭锁" : "已解锁");
                WidgetProvider.refreshAll(ctx);
            }
        });
        ble.start(dk, key, Store.deviceId());

        boolean ok = false;
        try {
            String mac = Store.str("carMac", "");
            if (!mac.isEmpty()) {
                ble.connectByMac(mac);
                // 记着的地址可能已经不是车（换车/地址漂移/以前记错）→ 4 秒没验签就改扫
                for (int i = 0; i < 20 && !ble.isAuthorized(); i++) {
                    Thread.sleep(200);
                }
                if (!ble.isAuthorized()) {
                    Store.setStr("widgetMsg", "直连 " + mac + " 没验签，改扫描…");
                    try { ble.disconnect(); } catch (Exception ignored) { }
                    Thread.sleep(400);
                    ble.scanAndConnect(8);
                }
            } else {
                ble.scanAndConnect(8);      // 不知道车的公共地址时现扫
            }
            // 等握手验签通过：最多 12 秒（MTU/订阅/挑战码/验签一串都要走）
            for (int i = 0; i < 60 && !ble.isAuthorized(); i++) {
                Thread.sleep(200);
            }
            if (!ble.isAuthorized()) {
                Store.setStr("widgetMsg", "蓝牙没连上（离车太远或没开蓝牙）");
                return false;
            }
            if (isLock) {
                ble.nearLock(!lockOpen);
                Store.setStr("widgetMsg", (lockOpen ? "上锁" : "解锁") + "已通过蓝牙下发 " + now());
            } else {
                ble.nearTrunk(!trunkOpen);
                Store.setStr("widgetMsg", (trunkOpen ? "关后备箱" : "开后备箱") + "已通过蓝牙下发 " + now());
            }
            ok = true;
            // 等一小会收车端锁态推送（cat8/cat9），onLock 里会刷新部件
            Thread.sleep(2500);
        } catch (Throwable t) {
            Store.setStr("widgetMsg", "蓝牙下发异常：" + t.getMessage());
        } finally {
            try {
                ble.disconnect();
            } catch (Throwable ignored) {
            }
            Store.setStr("bleMsg", "");
            WidgetProvider.refreshAll(ctx);
        }
        return ok;
    }

    private static String now() {
        return new java.text.SimpleDateFormat("HH:mm", java.util.Locale.US)
                .format(new java.util.Date());
    }
}
