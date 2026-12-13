package com.netal.key;

import android.content.Context;
import android.content.SharedPreferences;

/** 本机存储（等价鸿蒙版 core/Store.ets） */
public class Store {
    private static SharedPreferences sp;

    public static void init(Context ctx) {
        sp = ctx.getSharedPreferences("neta_l", Context.MODE_PRIVATE);
    }

    public static String str(String k, String def) {
        return sp.getString(k, def);
    }

    /**
     * 写盘必须是同步的 commit()。
     *
     * ★【2026-10-28 21:4x】用户实测：在小米5s 上恢复备份后，退出应用再打开就"又没有了"。
     * apply() 只把值写进内存、磁盘交给后台线程；MIUI 上「退出应用」= 直接杀进程，
     * 恢复那一下连着写十来个键（token/私钥/keyData/serialNo…）很容易还没落盘就被杀 → 恢复等于没做。
     * 键值量很小（几十个键、值都是短串或几百字节的 base64），改同步 commit() 感知不到性能差异。
     */
    public static void setStr(String k, String v) {
        sp.edit().putString(k, v).commit();
    }

    /**
     * 设备号（云端接口的 deviceID / serial）。
     *
     * ★【2026-10-28 21:3x 跨端恢复修复】鸿蒙端一直用登录时服务端给的 serialNo 当 deviceID，
     * 而我们这里只返回本地随机串；结果鸿蒙的备份恢复到安卓后，云端接口拿的是另一台设备的
     * deviceID → 账号绑定对不上（110516），备份等于只能用蓝牙。
     * 现在：有 serialNo（登录得到或从备份恢复）就沿用它，没有才用本地随机串。
     */
    public static String deviceId() {
        String serial = str("serialNo", "");
        if (serial.length() > 0) return serial;
        String s = str("deviceId", "");
        if (s.length() == 0) {
            String hex = "0123456789abcdef";
            StringBuilder sb = new StringBuilder();
            java.util.Random r = new java.util.Random();
            for (int i = 0; i < 16; i++) sb.append(hex.charAt(r.nextInt(16)));
            s = sb.toString();
            setStr("deviceId", s);
        }
        return s;
    }
}
