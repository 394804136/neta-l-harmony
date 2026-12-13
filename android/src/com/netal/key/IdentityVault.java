package com.netal.key;

import android.content.Context;

import org.json.JSONObject;

import java.io.File;
import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;

/**
 * 本地身份副本（防"恢复完退出应用就没了"）。
 *
 * ★【2026-10-28 21:4x】用户实测：小米5s 上恢复备份后退出应用再打开，身份/登录态又没了。
 * SharedPreferences 在某些 ROM（MIUI「退出应用」= 直接杀进程、清理后台）上并不保证一定落盘，
 * 恢复那一下连着写十几个键尤其危险。所以除了把 setStr 改成同步 commit()，再存一份明文副本到
 * filesDir/identity.json（原子写：先写 .tmp 再 rename），启动时如果 prefs 里的关键字段空了就回灌。
 *
 * 只存"恢复身份"必需的 8 个键；不含任何用户名密码，内容与 prefs 等价（都在应用私有目录）。
 */
public class IdentityVault {
    private static final String FILE = "identity.json";
    private static final String[] KEYS = {
            "serialNo", "devicePriDer", "devicePubDer", "keyData",
            "userName", "phone", "vin", "token", "refreshToken"
    };

    private static File file(Context ctx) {
        return new File(ctx.getFilesDir(), FILE);
    }

    /** 把当前 prefs 里的身份字段抄一份到文件（login / 恢复 / 签发 / 续期成功后调用） */
    public static void snap(Context ctx) {
        try {
            JSONObject o = new JSONObject();
            for (String k : KEYS) o.put(k, Store.str(k, ""));
            o.put("at", System.currentTimeMillis());
            File f = file(ctx);
            File tmp = new File(f.getAbsolutePath() + ".tmp");
            try (FileOutputStream fos = new FileOutputStream(tmp)) {
                fos.write(o.toString().getBytes(StandardCharsets.UTF_8));
                fos.getFD().sync();          // 落盘后再改名，避免半个文件
            }
            if (!tmp.renameTo(f)) {
                // rename 失败就退回直接覆盖（至少内容是对的）
                try (FileOutputStream fos = new FileOutputStream(f)) {
                    fos.write(o.toString().getBytes(StandardCharsets.UTF_8));
                    fos.getFD().sync();
                }
            }
        } catch (Exception ignored) {
        }
    }

    /**
     * 启动时调用：prefs 里的设备身份/钥匙都不见了（被清过、没落盘、换机）但本地有副本 → 回灌。
     * 返回是否真的做了回灌。
     */
    public static boolean restoreIfMissing(Context ctx) {
        try {
            File f = file(ctx);
            if (!f.exists()) return false;
            boolean prefsEmpty = Store.str("devicePriDer", "").isEmpty()
                    && Store.str("keyData", "").isEmpty();
            if (!prefsEmpty) return false;
            String json = new String(Files.readAllBytes(f.toPath()), StandardCharsets.UTF_8);
            JSONObject o = new JSONObject(json);
            int n = 0;
            for (String k : KEYS) {
                String v = o.optString(k, "");
                if (v.length() > 0 && Store.str(k, "").isEmpty()) {
                    Store.setStr(k, v);
                    n++;
                }
            }
            return n > 0;
        } catch (Exception e) {
            return false;
        }
    }

    /** 副本里记的字段摘要，供调试页显示 */
    public static String summary(Context ctx) {
        try {
            File f = file(ctx);
            if (!f.exists()) return "无副本";
            JSONObject o = new JSONObject(new String(Files.readAllBytes(f.toPath()), StandardCharsets.UTF_8));
            return "副本 serial=" + o.optString("serialNo", "")
                    + " token=" + o.optString("token", "").length() + "字符"
                    + " 钥匙=" + (o.optString("keyData", "").isEmpty() ? "无" : "有");
        } catch (Exception e) {
            return "副本读取失败: " + e.getMessage();
        }
    }
}
