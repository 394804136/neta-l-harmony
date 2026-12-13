package com.netal.key;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.os.Build;
import android.provider.Settings;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;

/**
 * 安卓端在线更新 —— 读服务端 versions.json 的 android 段，
 * 下载到 cache + 用自带 ContentProvider 交给系统安装器。
 *
 * 与鸿蒙版共用同一个 versions.json（鸿蒙读 latest，安卓读 android）。
 */
public class Updater {

    static final String[] HOSTS = {
            "https://neta.example.com:10845",
            "http://192.168.1.10:2027",
            "http://10.0.0.1:2027"
    };

    public interface Log { void log(String s); }

    public static class Info {
        public int code = 0;
        public String name = "", fileName = "", notes = "", sha256 = "";
        /** 本机当前已安装版本在服务器发布记录里的说明（已是最新时展示） */
        public String curNotes = "";
        public long size = 0;

        public boolean newerThan(int localCode) { return code > localCode; }
    }

    /** 查最新版；网络失败返回 null */
    public static Info check(Log log) {
        String lastErr = "未知错误";
        for (String host : HOSTS) {
            try {
                HttpURLConnection c = (HttpURLConnection) new URL(host + "/versions.json").openConnection();
                c.setConnectTimeout(8000);
                c.setReadTimeout(15000);
                c.setRequestProperty("Cache-Control", "no-cache");
                InputStream in = c.getInputStream();
                java.io.ByteArrayOutputStream bo = new java.io.ByteArrayOutputStream();
                byte[] buf = new byte[8192];
                int n;
                while ((n = in.read(buf)) > 0) bo.write(buf, 0, n);
                in.close();
                c.disconnect();
                JSONObject o = new JSONObject(bo.toString("UTF-8"));
                JSONObject a = o.optJSONObject("android");
                if (a == null) { lastErr = "versions.json 里还没有 android 段"; continue; }
                Info i = new Info();
                i.code = a.optInt("versionCode");
                i.name = a.optString("versionName");
                i.fileName = a.optString("fileName");
                i.size = a.optLong("size");
                i.sha256 = a.optString("sha256");
                JSONArray notes = a.optJSONArray("notes");
                StringBuilder sb = new StringBuilder();
                if (notes != null) {
                    for (int k = 0; k < notes.length(); k++) {
                        if (sb.length() > 0) sb.append("\n");
                        sb.append("· ").append(notes.optString(k));
                    }
                }
                i.notes = sb.toString();
                // 已是最新时，用本机版本自己在发布记录里的说明
                i.curNotes = "";
                JSONObject src = null;
                if (i.code == Version.CODE) {
                    src = a;
                } else {
                    JSONArray hs = o.optJSONArray("androidHistory");
                    if (hs != null) {
                        for (int k = 0; k < hs.length(); k++) {
                            JSONObject e = hs.optJSONObject(k);
                            if (e != null && e.optInt("versionCode") == Version.CODE) { src = e; break; }
                        }
                    }
                }
                if (src != null) {
                    JSONArray cn = src.optJSONArray("notes");
                    StringBuilder cb = new StringBuilder();
                    if (cn != null) {
                        for (int k = 0; k < cn.length(); k++) {
                            if (cb.length() > 0) cb.append("\n");
                            cb.append("· ").append(cn.optString(k));
                        }
                    }
                    i.curNotes = cb.toString();
                }
                log.log("[update] " + host + " → " + i.name + " (vc=" + i.code + ")");
                return i;
            } catch (Exception e) {
                lastErr = e.getMessage();
                log.log("[update] " + host + " 失败: " + lastErr);
            }
        }
        log.log("[update] 检查更新失败：" + lastErr);
        return null;
    }

    /** 下载；返回本地文件，失败抛异常 */
    public static File download(Context ctx, Info info, Log log) throws Exception {
        File out = ApkProvider.fileFor(ctx, info.fileName);
        if (out.exists() && out.length() == info.size && info.size > 0) {
            log.log("[update] 本地已有完整安装包，直接用");
            return out;
        }
        String lastErr = "未知错误";
        for (String host : HOSTS) {
            try {
                log.log("[update] 下载 " + host + "/" + info.fileName);
                HttpURLConnection c = (HttpURLConnection) new URL(host + "/" + info.fileName).openConnection();
                c.setConnectTimeout(10000);
                c.setReadTimeout(60000);
                InputStream in = c.getInputStream();
                FileOutputStream fo = new FileOutputStream(out);
                byte[] buf = new byte[16384];
                int n;
                long total = 0;
                while ((n = in.read(buf)) > 0) {
                    fo.write(buf, 0, n);
                    total += n;
                }
                fo.close();
                in.close();
                c.disconnect();
                log.log("[update] 下载完成 " + (total / 1024) + " KB");
                if (info.size > 0 && total != info.size) {
                    lastErr = "长度不一致（" + total + " vs " + info.size + "）";
                    log.log("[update] " + lastErr);
                    out.delete();
                    continue;
                }
                return out;
            } catch (Exception e) {
                lastErr = e.getMessage();
                log.log("[update] " + host + " 失败: " + lastErr);
            }
        }
        throw new RuntimeException("下载失败：" + lastErr);
    }

    /** 是否已允许「安装未知来源应用」 */
    public static boolean canInstall(Activity a) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return true;
        return a.getPackageManager().canRequestPackageInstalls();
    }

    /** 跳到「安装未知来源应用」开关页 */
    public static void openInstallSettings(Activity a) {
        try {
            Intent i = new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:" + a.getPackageName()));
            a.startActivity(i);
        } catch (Exception e) {
            a.startActivity(new Intent(Settings.ACTION_SECURITY_SETTINGS));
        }
    }

    /** 交给系统安装器 */
    public static void install(Activity a, File apk, Log log) {
        try {
            Uri uri = ApkProvider.uriFor(apk.getName());
            Intent i = new Intent(Intent.ACTION_VIEW);
            i.setDataAndType(uri, "application/vnd.android.package-archive");
            i.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_ACTIVITY_NEW_TASK);
            a.startActivity(i);
            log.log("[update] 已交给系统安装器（按提示点「安装」）");
        } catch (Exception e) {
            log.log("[update] 拉起安装器失败: " + e.getMessage());
        }
    }
}
