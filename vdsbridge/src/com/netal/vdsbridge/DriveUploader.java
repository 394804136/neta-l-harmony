package com.netal.vdsbridge;

import android.content.Context;
import android.location.Location;
import android.location.LocationListener;
import android.location.LocationManager;
import android.os.Bundle;
import android.os.HandlerThread;

import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

/**
 * 行驶中车辆位置上报（车机自己推，不依赖 NAS 来 adb 拉）。
 *
 *   挡位进 D  → 立刻上报一次，之后每 60 秒一次
 *   挡位离 D  → 停止
 *   地址顺序  → 内网 192.168.1.10:2999 → 失败换公网 :10845
 *
 * 挡位走 CarPropertyManager（反射调用，避免编译期依赖 android.car）：
 * GEAR_SELECTION 读不到就换 CURRENT_GEAR。VHAL GEAR 枚举 0=N 1=R 2=P 3=D；
 * 美式自己的口径是 1=N 2=R 4=P 8=D，两种都认。
 */
public final class DriveUploader {
    private static final String LAN = "http://192.168.1.10:2999/phoneloc";
    private static final String WAN = "https://neta.example.com:10845/phoneloc";
    private static final int GEAR_SELECTION = 0x11400400;
    private static final int CURRENT_GEAR = 0x11400401;
    private static final int INTERVAL_MS = 60000;

    private static volatile boolean started = false;
    private static volatile boolean driving = false;
    private static volatile long lastUpAt = 0;
    private static volatile int lastGear = Integer.MIN_VALUE;
    private static volatile String lastResult = "";
    private static Object propMgr = null;
    private static int gearProp = GEAR_SELECTION;

    private DriveUploader() {
    }

    public static synchronized void start(Context ctx) {
        if (started) {
            return;
        }
        started = true;
        final Context c = ctx.getApplicationContext();
        new Thread(new Runnable() {
            public void run() {
                loop(c);
            }
        }, "drive-loc").start();
        VdsCore.log("[geo] 行驶位置上报已启动");
    }

    static String status() {
        return "\"driving\":" + driving + ",\"gear\":" + lastGear
                + ",\"lastUpAt\":" + lastUpAt + ",\"lastResult\":\"" + lastResult + "\"";
    }

    private static void loop(Context c) {
        while (true) {
            try {
                int g = readGear(c);
                if (g != lastGear) {
                    lastGear = g;
                    VdsCore.log("[geo] 挡位=" + g + (gearProp == CURRENT_GEAR ? "(CURRENT_GEAR)" : ""));
                }
                boolean isDrive = (g == 3 || g == 8);
                if (isDrive && !driving) {
                    driving = true;
                    VdsCore.log("[geo] 进 D → 立即上报");
                    uploadOnce(c, "进D");
                    lastUpAt = System.currentTimeMillis();
                } else if (!isDrive && driving) {
                    driving = false;
                    VdsCore.log("[geo] 离开 D → 停止上报");
                }
                if (driving && System.currentTimeMillis() - lastUpAt >= INTERVAL_MS) {
                    uploadOnce(c, "60秒");
                    lastUpAt = System.currentTimeMillis();
                }
            } catch (Throwable e) {
                VdsCore.log("[geo] 循环异常 " + e.getClass().getSimpleName() + " " + e.getMessage());
            }
            try {
                Thread.sleep(5000);
            } catch (InterruptedException ignored) {
            }
        }
    }

    private static synchronized int readGear(Context c) {
        try {
            if (propMgr == null) {
                Class<?> carCls = Class.forName("android.car.Car");
                Object car = carCls.getMethod("createCar", Context.class).invoke(null, c);
                propMgr = carCls.getMethod("getCarManager", String.class).invoke(car, "property");
                VdsCore.log("[geo] CarPropertyService=" + (propMgr != null));
            }
            if (propMgr == null) {
                return -1;
            }
            try {
                return readProp(propMgr, gearProp);
            } catch (Throwable e) {
                if (gearProp == GEAR_SELECTION) {
                    gearProp = CURRENT_GEAR;
                    VdsCore.log("[geo] GEAR_SELECTION 不可用 → CURRENT_GEAR: " + brief(e));
                    return readProp(propMgr, gearProp);
                }
                throw e;
            }
        } catch (Throwable e) {
            VdsCore.log("[geo] 读挡位失败: " + brief(e));
            return -1;
        }
    }

    /** 不同车机版本 CarPropertyManager 的方法签名不一样，四种调用方式依次试 */
    private static int readProp(Object mgr, int prop) throws Exception {
        Throwable last = null;
        try {
            return (Integer) mgr.getClass().getMethod("getIntProperty", int.class, int.class)
                    .invoke(mgr, prop, 0);
        } catch (NoSuchMethodException e) {
            last = e;
        }
        try {
            return (Integer) mgr.getClass().getMethod("getIntProperty", int.class).invoke(mgr, prop);
        } catch (NoSuchMethodException e) {
            last = e;
        }
        try {
            Object v = mgr.getClass().getMethod("getProperty", int.class).invoke(mgr, prop);
            return (Integer) v.getClass().getMethod("getValue").invoke(v);
        } catch (NoSuchMethodException e) {
            last = e;
        }
        try {
            Object v = mgr.getClass().getMethod("getProperty", Class.class, int.class)
                    .invoke(mgr, Integer.TYPE, prop);
            return (Integer) v.getClass().getMethod("getValue").invoke(v);
        } catch (NoSuchMethodException e) {
            last = e;
        }
        StringBuilder sb = new StringBuilder();
        for (java.lang.reflect.Method m : mgr.getClass().getMethods()) {
            if (m.getName().toLowerCase().contains("get") && sb.length() < 300) {
                sb.append(m.getName()).append('/').append(m.getParameterCount()).append(' ');
            }
        }
        throw new NoSuchMethodException((last == null ? "" : last.getMessage()) + " | " + sb);
    }

    private static String brief(Throwable e) {
        String m = e.getMessage();
        if (m == null) {
            m = "";
        }
        if (m.length() > 160) {
            m = m.substring(0, 160);
        }
        return e.getClass().getSimpleName() + " " + m;
    }

    /** 现取一次定位；拿不到新的就用 2 分钟内的缓存 */
    private static Location bestLocation(Context c, long waitMs) {
        LocationManager lm = (LocationManager) c.getSystemService(Context.LOCATION_SERVICE);
        if (lm == null) {
            return null;
        }
        Location cached = null;
        for (String p : new String[]{LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER}) {
            try {
                Location l = lm.getLastKnownLocation(p);
                if (l != null && (cached == null || l.getAccuracy() < cached.getAccuracy())) {
                    cached = l;
                }
            } catch (Throwable ignored) {
            }
        }
        if (cached != null && System.currentTimeMillis() - cached.getTime() < 600000) {
            return cached;
        }
        HandlerThread ht = new HandlerThread("geo-loc");
        ht.start();
        final CountDownLatch latch = new CountDownLatch(1);
        final Location[] box = new Location[1];
        final LocationListener lis = new LocationListener() {
            public void onLocationChanged(Location l) {
                box[0] = l;
                latch.countDown();
            }

            public void onStatusChanged(String p, int s, Bundle b) {
            }

            public void onProviderEnabled(String p) {
            }

            public void onProviderDisabled(String p) {
            }
        };
        try {
            lm.requestSingleUpdate(LocationManager.GPS_PROVIDER, lis, ht.getLooper());
            latch.await(waitMs, TimeUnit.MILLISECONDS);
        } catch (Throwable e) {
            VdsCore.log("[geo] 单次定位失败: " + e.getClass().getSimpleName());
        } finally {
            try {
                lm.removeUpdates(lis);
            } catch (Throwable ignored) {
            }
            ht.quitSafely();
        }
        return box[0] != null ? box[0] : cached;
    }

    /** 取坐标并上报：内网优先，失败换外网 */
    static boolean uploadOnce(Context c, String why) {
        if (c == null) {
            lastResult = "无上下文";
            return false;
        }
        Location l = bestLocation(c, 6000);
        if (l == null) {
            lastResult = "无定位";
            VdsCore.log("[geo] 没有定位，跳过（" + why + "）");
            return false;
        }
        return send(l.getLatitude(), l.getLongitude(), l.hasAccuracy() ? l.getAccuracy() : 0, why);
    }

    /** 指定坐标上报（自测用：停车不动时 GPS 没有新帧也能验通路） */
    static boolean uploadFixed(double lat, double lon, String why) {
        return send(lat, lon, 0, why);
    }

    private static boolean send(double lat, double lon, float acc, String why) {
        String body = "{\"lat\":" + lat + ",\"lon\":" + lon
                + ",\"ts\":" + (System.currentTimeMillis() / 1000)
                + ",\"kind\":\"car\""
                + ",\"acc\":" + acc
                + ",\"src\":\"car\",\"via\":\"car\"}";
        String place = lat + "," + lon;
        if (post(LAN, body, 4000)) {
            lastResult = "内网";
            VdsCore.log("[geo] 已上报(内网) " + place + " ±" + (int) acc + "（" + why + "）");
            return true;
        }
        VdsCore.log("[geo] 内网不通 → 改外网");
        if (post(WAN, body, 8000)) {
            lastResult = "外网";
            VdsCore.log("[geo] 已上报(外网) " + place + " ±" + (int) acc + "（" + why + "）");
            return true;
        }
        lastResult = "失败";
        VdsCore.log("[geo] 上报失败（" + why + "）");
        return false;
    }

    private static boolean post(String url, String body, int timeoutMs) {
        HttpURLConnection cn = null;
        try {
            cn = (HttpURLConnection) new URL(url).openConnection();
            cn.setConnectTimeout(timeoutMs);
            cn.setReadTimeout(timeoutMs);
            cn.setRequestMethod("POST");
            cn.setDoOutput(true);
            cn.setRequestProperty("Content-Type", "application/json; charset=utf-8");
            byte[] b = body.getBytes("UTF-8");
            cn.setFixedLengthStreamingMode(b.length);
            OutputStream os = cn.getOutputStream();
            os.write(b);
            os.flush();
            os.close();
            int code = cn.getResponseCode();
            return code >= 200 && code < 300;
        } catch (Throwable e) {
            return false;
        } finally {
            if (cn != null) {
                cn.disconnect();
            }
        }
    }
}
