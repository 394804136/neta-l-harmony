package com.netal.vdsbridge;

import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.os.IBinder;
import android.os.Parcel;
import android.util.Log;

import java.io.BufferedReader;
import java.io.File;
import java.io.FileWriter;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.ServerSocket;
import java.net.Socket;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.Locale;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.TimeUnit;

import io.github.netamade.aidl.vehicledata.IVehicleDataService;
import io.github.netamade.aidl.vehicledata.IVehiclePropertyCallback;
import io.github.netamade.aidl.vehicledata.IVehiclePropertyService;
import io.github.netamade.aidl.vehicledata.VehiclePropertyConfig;
import io.github.netamade.aidl.vehicledata.VehiclePropertyResult;
import io.github.netamade.aidl.vehicledata.VehiclePropertySubscription;
import io.github.netamade.aidl.vehicledata.VehiclePropertyValue;

/**
 * 车端数据桥核心（只读）
 *
 * 协议（黑盒探测得出，见技能 neta-car-side-capabilities）：
 *   binder 描述符 io.github.netamade.aidl.vehicledata.IVehicleDataService
 *   transact(2) 返回 56 字节快照，14 个 int：
 *     [8]  0 正常 / 65535 过渡
 *     [9]  锁车状态 1=已闭锁 2=已解锁
 *     [10] 电源状态 1=下电 2=上电
 *     [11..12] 快照时间戳（毫秒）
 *   注意：美式不主动推 5Hz，只能轮询（实测 0.5 秒一次能跟上变化）
 *
 * 暴露本地 HTTP：GET /state → JSON
 */
public final class VdsCore {
    private static final String TAG = "VdsBridge";
    private static final String ACTION = "io.github.netamade.action.BIND_VEHICLE_DATA";
    private static final String PKG = "io.github.netamade";
    private static final String DESC_FALLBACK = "io.github.netamade.aidl.vehicledata.IVehicleDataService";
    public static final int PORT = 26001;

    private static volatile IBinder binder = null;
    private static volatile String desc = DESC_FALLBACK;
    private static volatile Context appCtx = null;
    private static volatile boolean bound = false;
    private static ScheduledExecutorService poller = null;
    private static ServerSocket server = null;
    private static volatile boolean httpStarting = false;

    // 最近一次解析结果
    static volatile int lockState = 0;    // 1 闭锁 2 解锁 0 未知
    static volatile int powerState = 0;   // 1 下电 2 上电 0 未知
    static volatile int auxState = 0;     // [8]
    static volatile long snapshotTs = 0;
    static volatile long lastOkAt = 0;
    static volatile int lastSize = 0;
    static volatile String lastHex = "";

    private static ServiceConnection conn;
    private static volatile boolean binding = false;

    // 【2026-12-11 阶段一】锁态改读车机自己的 VHAL：
    //   HZ_CENTER_LOCK_ON (0x21400550) 1=闭锁 0=解锁，车端起效比美式快、且不依赖美式
    private static final int PROP_CENTER_LOCK = 0x21400550;
    static volatile int vhalLock = -1;        // 1 闭锁 2 解锁 -1 未取到
    static volatile long vhalOkAt = 0;
    static volatile String vhalErr = "";
    private static volatile Object propMgrObj = null;

    // 【2026-12-31】锁态/充电状态改走美式 SDK 的通用属性订阅（IVehiclePropertyService）
    //   0x21400550 中控锁状态：1=闭锁 0=解锁；0x21400618 充电状态：HZ_CHARGE_STATE
    private static final int PROP_CENTER_LOCK_ON = 0x21400550;
    private static final int PROP_CHARGE_STATE = 0x21400618;
    static volatile int sdkLock = -1;        // 1 闭锁 2 解锁 -1 未就绪
    static volatile long sdkLockAt = 0;
    static volatile int sdkChg = -1;         // HZ_CHARGE_STATE 原始值
    static volatile long sdkChgAt = 0;
    static volatile String sdkErr = "";
    static volatile boolean sdkSubscribed = false;
    private static IVehiclePropertyService propSvc = null;

    private static synchronized Object propMgr() {
        if (propMgrObj != null) return propMgrObj;
        if (appCtx == null) return null;
        try {
            Class<?> carCls = Class.forName("android.car.Car");
            Object car = carCls.getMethod("createCar", Context.class).invoke(null, appCtx);
            propMgrObj = carCls.getMethod("getCarManager", String.class).invoke(car, "property");
            log("VHAL CarPropertyManager=" + (propMgrObj != null));
        } catch (Throwable e) {
            vhalErr = e.getClass().getSimpleName() + " " + e.getMessage();
            log("VHAL 初始化失败: " + vhalErr);
        }
        return propMgrObj;
    }

    private static int readIntProp(Object mgr, int prop) throws Exception {
        try {
            return (Integer) mgr.getClass().getMethod("getIntProperty", int.class, int.class)
                    .invoke(mgr, prop, 0);
        } catch (NoSuchMethodException ignored) {
        }
        try {
            return (Integer) mgr.getClass().getMethod("getIntProperty", int.class).invoke(mgr, prop);
        } catch (NoSuchMethodException ignored) {
        }
        try {
            Object v = mgr.getClass().getMethod("getProperty", int.class).invoke(mgr, prop);
            return (Integer) v.getClass().getMethod("getValue").invoke(v);
        } catch (NoSuchMethodException ignored) {
        }
        Object v = mgr.getClass().getMethod("getProperty", Class.class, int.class)
                .invoke(mgr, Integer.TYPE, prop);
        return (Integer) v.getClass().getMethod("getValue").invoke(v);
    }

    /** 5Hz 读一次中央锁；失败只记错，不抛 */
    static void readVhalLock() {
        Object mgr = propMgr();
        if (mgr == null) return;
        try {
            int v = readIntProp(mgr, PROP_CENTER_LOCK);
            vhalLock = (v == 1) ? 1 : 2;
            vhalOkAt = System.currentTimeMillis();
            vhalErr = "";
        } catch (Throwable e) {
            vhalLock = -1;
            Throwable c = e;
            StringBuilder sb = new StringBuilder();
            while (c != null && sb.length() < 200) {
                sb.append(c.getClass().getName()).append('(').append(c.getMessage()).append(") <- ");
                c = c.getCause();
            }
            vhalErr = sb.toString();
            log("VHAL 读锁失败: " + vhalErr);
        }
    }

    private VdsCore() {
    }

    /** 必须在 Activity 可见时调用（Android 8+ 后台 bindService 会直接返回 false） */
    public static synchronized boolean bind(Context ctx) {
        appCtx = ctx.getApplicationContext();
        if (binder != null && binder.pingBinder()) {
            log("已经绑定，跳过重复 bind");
            return true;
        }
        if (binding) {
            log("正在绑定中，跳过");
            return true;
        }
        binding = true;
        Intent i = new Intent(ACTION);
        i.setPackage(PKG);
        conn = new ServiceConnection() {
            @Override
            public void onServiceConnected(ComponentName name, IBinder b) {
                binder = b;
                bound = true;
                binding = false;
                try {
                    String d = b.getInterfaceDescriptor();
                    if (d != null && d.length() > 0) {
                        desc = d;
                    }
                } catch (Throwable e) {
                    log("取描述符失败，用兜底名 " + e);
                }
                log("已连接 " + name.flattenToShortString() + " desc=" + desc);
                try {
                    b.linkToDeath(new IBinder.DeathRecipient() {
                        @Override
                        public void binderDied() {
                            log("binder 断了（美式重启？），5 秒后重试");
                            binder = null;
                            bound = false;
                            sdkDrop("binder 断");
                            scheduleRebind();
                        }
                    }, 0);
                } catch (Throwable e) {
                    log("linkToDeath 失败 " + e);
                }
                startSdk(b);
                startPolling();
            }

            @Override
            public void onServiceDisconnected(ComponentName name) {
                log("服务断开 " + name.flattenToShortString());
                binder = null;
                bound = false;
                binding = false;
                sdkDrop("服务断开");
            }
        };
        boolean ok;
        try {
            ok = appCtx.bindService(i, conn, Context.BIND_AUTO_CREATE);
        } catch (Throwable e) {
            log("bind 异常 " + e.getClass().getSimpleName() + ":" + e.getMessage());
            ok = false;
            binding = false;
        }
        log("bindService=" + ok);
        if (!ok) binding = false;
        return ok;
    }

    /**
     * 后台进程 bindService 会被拒（返回 false），所以重绑要靠透明 Activity 拿一次前台身份。
     * 需要 SYSTEM_ALERT_WINDOW（"显示在其他应用上层"）授权，否则 Android 10+ 禁止后台启动 Activity。
     */
    private static void scheduleRebind() {
        if (appCtx == null) return;
        new Thread(new Runnable() {
            public void run() {
                for (int attempt = 1; attempt <= 3; attempt++) {
                    try {
                        Thread.sleep(5000);
                    } catch (InterruptedException ignored) {
                    }
                    binding = false;
                    boolean ok = bind(appCtx);
                    if (ok) {
                        log("重绑成功（第 " + attempt + " 次，直接绑）");
                        return;
                    }
                    try {
                        Intent it = new Intent(appCtx, VdsActivity.class);
                        it.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_NO_ANIMATION
                                | Intent.FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS);
                        appCtx.startActivity(it);
                        log("用透明 Activity 重绑（第 " + attempt + " 次）");
                    } catch (Throwable e) {
                        log("启动透明 Activity 失败 " + e.getClass().getSimpleName());
                    }
                    try {
                        Thread.sleep(3000);
                    } catch (InterruptedException ignored) {
                    }
                    if (binder != null) return;
                }
                log("重绑 3 次都失败");
            }
        }).start();
    }

    private static synchronized void startPolling() {
        if (poller != null && !poller.isShutdown()) return;
        poller = Executors.newSingleThreadScheduledExecutor();
        poller.scheduleWithFixedDelay(new Runnable() {
            public void run() {
                pollOnce();
            }
        }, 0, 200, TimeUnit.MILLISECONDS);
        log("开始 5Hz 轮询（200ms）");
    }

    private static void pollOnce() {
        IBinder b = binder;
        if (b == null) return;
        Parcel d = Parcel.obtain();
        Parcel r = Parcel.obtain();
        try {
            d.writeInterfaceToken(desc);
            if (!b.transact(2, d, r, 0)) {
                log("transact 返回 false");
                return;
            }
            byte[] raw = r.marshall();
            lastSize = raw.length;
            StringBuilder hex = new StringBuilder();
            for (int q = 0; q < raw.length; q++) hex.append(String.format("%02x", raw[q]));
            String cur = hex.toString();
            if (!cur.equals(lastHex)) {
                lastHex = cur;
                parse(raw);
                log("变化 lock=" + lockState + " power=" + powerState + " aux=" + auxState + " " + cur);
            }
            lastOkAt = System.currentTimeMillis();
        } catch (Throwable e) {
            log("轮询失败 " + e.getClass().getSimpleName());
            binder = null;
            bound = false;
            scheduleRebind();
        } finally {
            d.recycle();
            r.recycle();
        }
    }

    /** 【2026-12-31】订阅 SDK 通用属性（只读）：锁态 + 充电状态 */
    private static void startSdk(IBinder b) {
        try {
            IVehicleDataService s = IVehicleDataService.Stub.asInterface(b);
            IVehiclePropertyService ps = s.getPropertyService();
            if (ps == null) {
                sdkErr = "getPropertyService=null";
                log("SDK 订阅不可用: " + sdkErr);
                return;
            }
            propSvc = ps;
            int pv = ps.getProtocolVersion();
            IVehiclePropertyCallback cb = new IVehiclePropertyCallback.Stub() {
                @Override
                public void onResult(VehiclePropertyResult res) {
                    if (res != null && res.resultCode != IVehiclePropertyService.RESULT_SUCCESS) {
                        sdkErr = "subscribe code=" + res.resultCode + " " + res.message;
                        log("SDK 订阅失败: " + sdkErr);
                    }
                }

                @Override
                public void onPropertyConfigs(long requestId, VehiclePropertyConfig[] configs, boolean complete) {
                }

                @Override
                public void onPropertyChanged(VehiclePropertyValue v) {
                    if (v == null) return;
                    long now = System.currentTimeMillis();
                    if (v.propId == PROP_CENTER_LOCK_ON && v.int32Values != null && v.int32Values.length > 0) {
                        int nv = v.int32Values[0] == 1 ? 1 : 2;
                        if (nv != sdkLock) log("SDK 中控锁 → " + nv);
                        sdkLock = nv;
                        sdkLockAt = now;
                    } else if (v.propId == PROP_CHARGE_STATE && v.int32Values != null && v.int32Values.length > 0) {
                        int nv = v.int32Values[0];
                        if (nv != sdkChg) log("SDK 充电状态 → " + nv);
                        sdkChg = nv;
                        sdkChgAt = now;
                    }
                }

                @Override
                public void onSubscriptionStateChanged(int propId, int areaId, int resultCode) {
                    boolean ok = resultCode == IVehiclePropertyService.RESULT_SUCCESS;
                    log("SDK 订阅状态 prop=0x" + Integer.toHexString(propId) + " area=" + areaId
                            + " code=" + resultCode);
                    if (!ok) {
                        sdkErr = "subState code=" + resultCode + " prop=0x" + Integer.toHexString(propId);
                        if (propId == PROP_CENTER_LOCK_ON) sdkLock = -1;
                        if (propId == PROP_CHARGE_STATE) sdkChg = -1;
                    } else if (propId == PROP_CENTER_LOCK_ON) {
                        sdkSubscribed = true;
                    }
                }
            };
            VehiclePropertySubscription[] opts = new VehiclePropertySubscription[2];
            opts[0] = new VehiclePropertySubscription();
            opts[0].propId = PROP_CENTER_LOCK_ON;
            opts[0].areaId = 0;
            opts[0].sampleRate = 0f;
            opts[1] = new VehiclePropertySubscription();
            opts[1].propId = PROP_CHARGE_STATE;
            opts[1].areaId = 0;
            opts[1].sampleRate = 0f;
            ps.subscribe(1L, opts, cb);
            log("SDK 订阅已提交 pv=" + pv + " 锁+充电");
        } catch (Throwable e) {
            propSvc = null;
            sdkErr = e.getClass().getSimpleName() + ":" + e.getMessage();
            log("SDK 订阅异常: " + sdkErr);
        }
    }

    private static void sdkDrop(String why) {
        sdkLock = -1;
        sdkChg = -1;
        sdkSubscribed = false;
        propSvc = null;
        sdkErr = why;
    }

    private static void parse(byte[] raw) {
        if (raw.length < 48) return;
        int[] v = new int[raw.length / 4];
        for (int i = 0; i < v.length; i++) {
            v[i] = (raw[i * 4] & 0xff) | ((raw[i * 4 + 1] & 0xff) << 8)
                    | ((raw[i * 4 + 2] & 0xff) << 16) | ((raw[i * 4 + 3] & 0xff) << 24);
        }
        if (v.length >= 14) {
            auxState = v[8];
            lockState = v[9];
            powerState = v[10];
            snapshotTs = (v[11] & 0xffffffffL) | (((long) v[12]) << 32);
        }
    }

    /** 本地 HTTP：给 NAS 轮询用 */
    public static synchronized void startHttp() {
        if (httpStarting || server != null) return;
        httpStarting = true;
        new Thread(new Runnable() {
            public void run() {
                try {
                    server = new ServerSocket(PORT);
                    log("HTTP 已监听 :" + PORT);
                    while (true) {
                        Socket s = server.accept();
                        try {
                            BufferedReader in = new BufferedReader(new InputStreamReader(s.getInputStream()));
                            String line = in.readLine();
                            String path = "/";
                            if (line != null && line.contains(" ")) {
                                String[] p = line.split(" ");
                                if (p.length > 1) path = p[1];
                            }
                            String body;
                            if (path.startsWith("/upload")) {
                                double qlat = 0;
                                double qlon = 0;
                                int qi = path.indexOf('?');
                                if (qi > 0) {
                                    for (String kv : path.substring(qi + 1).split("&")) {
                                        int e = kv.indexOf('=');
                                        if (e <= 0) continue;
                                        try {
                                            double v = Double.parseDouble(kv.substring(e + 1));
                                            if (kv.startsWith("lat=")) qlat = v;
                                            if (kv.startsWith("lon=")) qlon = v;
                                        } catch (Throwable ignored) {
                                        }
                                    }
                                }
                                boolean ok = (qlat != 0 || qlon != 0)
                                        ? DriveUploader.uploadFixed(qlat, qlon, "手动")
                                        : DriveUploader.uploadOnce(appCtx, "手动");
                                body = "{\"ok\":" + ok + "," + DriveUploader.status() + "}";
                            } else if (path.startsWith("/state")) {
                                long now = System.currentTimeMillis();
                                int effLock = sdkLock > 0 ? sdkLock : lockState;
                                body = "{\"ok\":" + (lastOkAt > 0 || sdkLock > 0)
                                        + ",\"locked\":" + effLock
                                        + ",\"mmLock\":" + lockState
                                        + ",\"sdkLock\":" + sdkLock
                                        + ",\"sdkLockAgeMs\":" + (sdkLockAt == 0 ? -1 : now - sdkLockAt)
                                        + ",\"sdkChg\":" + sdkChg
                                        + ",\"sdkChgAgeMs\":" + (sdkChgAt == 0 ? -1 : now - sdkChgAt)
                                        + ",\"lockSrc\":\"" + (sdkLock > 0 ? "sdk" : "mm") + "\""
                                        + ",\"sdkErr\":\"" + sdkErr.replace("\"", "'") + "\""
                                        + ",\"power\":" + powerState
                                        + ",\"aux\":" + auxState
                                        + ",\"snapshotTs\":" + snapshotTs
                                        + ",\"ageMs\":" + (lastOkAt == 0 ? -1 : now - lastOkAt)
                                        + "," + DriveUploader.status()
                                        + ",\"size\":" + lastSize + "}";
                            } else {
                                body = "{\"ok\":true,\"help\":\"GET /state | GET /upload\"}";
                            }
                            OutputStream os = s.getOutputStream();
                            byte[] out = body.getBytes("UTF-8");
                            os.write(("HTTP/1.1 200 OK\r\nContent-Type: application/json; charset=utf-8\r\n"
                                    + "Content-Length: " + out.length + "\r\nConnection: close\r\n\r\n").getBytes("UTF-8"));
                            os.write(out);
                            os.flush();
                        } catch (Throwable e) {
                            // 单连接异常不影响服务
                        } finally {
                            try { s.close(); } catch (Throwable ignored) { }
                        }
                    }
                } catch (Throwable e) {
                    log("HTTP 启动失败 " + e);
                }
            }
        }).start();
    }

    static void log(String m) {
        Log.i(TAG, m);
        try {
            if (appCtx == null) return;
            File f = new File(appCtx.getExternalFilesDir(null), "vds.log");
            FileWriter w = new FileWriter(f, true);
            w.write(new SimpleDateFormat("HH:mm:ss.SSS", Locale.US).format(new Date()) + " [core] " + m + "\n");
            w.close();
        } catch (Throwable ignored) {
        }
    }
}
