package com.netal.key;

import android.content.Context;

import java.io.File;
import java.io.FileOutputStream;
import java.io.OutputStream;
import java.io.PrintWriter;
import java.io.StringWriter;
import java.net.HttpURLConnection;
import java.net.URL;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;

/**
 * 崩溃取证：把未捕获异常的堆栈发到服务端 /log（现有日志上传通道），同时落一份文件。
 *
 * ★【2026-10-28 22:1x】用户报「现在会闪退了」—— App 自己的调试日志抓不到崩溃，
 * 手边又没有连着 adb，只能先让崩溃自己上报：
 *   ① 崩溃当场（进程还没被收）用 4 秒超时把堆栈 POST 到日志服务，name = <账号>-android-<版本>-crash
 *   ② 同时写 filesDir/crash.txt；下次启动时由 MainActivity 读出来塞进调试日志并清空，双重保险
 */
public class Crash {

    private static final String[] HOSTS = {
            "https://neta.example.com:10845",
            "http://192.168.1.10:2027",
            "http://10.0.0.1:2027"
    };

    public static void install(final Context ctx) {
        final Thread.UncaughtExceptionHandler prev = Thread.getDefaultUncaughtExceptionHandler();
        Thread.setDefaultUncaughtExceptionHandler((t, e) -> {
            try {
                String trace = build(t, e);
                writeFile(ctx, trace);
                upload(ctx, trace);
            } catch (Throwable ignored) {
            }
            if (prev != null) {
                prev.uncaughtException(t, e);
            }
        });
    }

    /** 把上次崩溃的堆栈取出来并清掉文件（启动时调用，返回空串表示没有） */
    public static String takePrevious(Context ctx) {
        try {
            File f = new File(ctx.getFilesDir(), "crash.txt");
            if (!f.exists()) return "";
            String s = new String(java.nio.file.Files.readAllBytes(f.toPath()), StandardCharsets.UTF_8);
            //noinspection ResultOfMethodCallIgnored
            f.delete();
            return s;
        } catch (Exception e) {
            return "";
        }
    }

    private static String build(Thread t, Throwable e) {
        StringWriter sw = new StringWriter();
        PrintWriter pw = new PrintWriter(sw);
        pw.println("# 崩溃 " + new java.text.SimpleDateFormat("yyyy-MM-dd HH:mm:ss", java.util.Locale.US)
                .format(new java.util.Date()));
        pw.println("# 线程: " + t.getName());
        pw.println("# 版本: " + Version.NAME + " (vc=" + Version.CODE + ")");
        pw.println("# 机型: " + android.os.Build.MANUFACTURER + " " + android.os.Build.MODEL
                + " / Android " + android.os.Build.VERSION.RELEASE);
        pw.println("# ----------------------------------------");
        e.printStackTrace(pw);
        // 把 cause 链之外的本 App 栈帧单独摘出来，方便一眼定位
        pw.println("# ---- 本 App 栈帧 ----");
        for (StackTraceElement el : e.getStackTrace()) {
            if (el.getClassName().startsWith("com.netal.key")) pw.println("  at " + el);
        }
        pw.flush();
        return sw.toString();
    }

    private static void writeFile(Context ctx, String text) {
        try {
            File f = new File(ctx.getFilesDir(), "crash.txt");
            try (FileOutputStream fos = new FileOutputStream(f, true)) {
                fos.write(text.getBytes(StandardCharsets.UTF_8));
                fos.getFD().sync();
            }
        } catch (Exception ignored) {
        }
    }

    private static void upload(Context ctx, String text) {
        String phone = "";
        try {
            phone = Store.str("phone", "");
        } catch (Throwable ignored) {
        }
        String name = (phone.isEmpty() ? "noid" : phone.replaceAll("[^0-9]", ""))
                + "-android-" + Version.NAME + "-crash";
        for (String host : HOSTS) {
            HttpURLConnection c = null;
            try {
                URL u = new URL(host + "/log?name=" + URLEncoder.encode(name, "UTF-8"));
                c = (HttpURLConnection) u.openConnection();
                c.setConnectTimeout(4000);
                c.setReadTimeout(6000);
                c.setRequestMethod("POST");
                c.setDoOutput(true);
                c.setRequestProperty("X-Backup-Token", "CHANGE_ME_BACKUP_TOKEN");
                c.setRequestProperty("Content-Type", "text/plain; charset=utf-8");
                OutputStream os = c.getOutputStream();
                os.write(text.getBytes(StandardCharsets.UTF_8));
                os.flush();
                os.close();
                int code = c.getResponseCode();
                if (code >= 200 && code < 300) return;     // 成功就撤
            } catch (Throwable ignored) {
            } finally {
                if (c != null) {
                    try { c.disconnect(); } catch (Throwable ignored) { }
                }
            }
        }
    }
}
