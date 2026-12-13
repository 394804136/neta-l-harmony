package com.netal.key;

import java.io.BufferedReader;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;

/**
 * 位置/停车服务客户端（对应鸿蒙端 core/CarLoc.ets 的 CarLocApi）。
 *
 * 服务端：自建泊车服务（接口见 README）
 *   GET  /car         最近一次车的位置
 *   GET  /phoneloc    最近一次手机上报的位置
 *   POST /phoneloc    上报手机位置 {lat,lon,ts,kind,vin,phone}
 *   GET  /spots       常停车点（服务端按轨迹算好的）
 *
 * 三个地址按顺序试，粘住上次成功的那个（不在家时公网优先，回家后走 LAN 更快）。
 */
public class ParkApi {

    static final String[] HOSTS = {
            "https://neta.example.com:10845",
            "http://192.168.1.10:2999",
            "http://10.0.0.1:2999"
    };
    private static int lastOk = -1;
    /** 【2026-10-28 20:4x】失败的 host 记 30 分钟黑名单，别再排在前面白等 4~8 秒超时 */
    private static final long[] deadUntil = new long[HOSTS.length];
    private static final long DEAD_MS = 30 * 60 * 1000L;

    private static void markDead(int i) {
        if (i >= 0 && i < deadUntil.length) deadUntil[i] = System.currentTimeMillis() + DEAD_MS;
    }

    private static void markAlive(int i) {
        if (i >= 0 && i < deadUntil.length) deadUntil[i] = 0;
    }

    private static int[] order() {
        int[] o = new int[HOSTS.length];
        int k = 0;
        if (lastOk >= 0) o[k++] = lastOk;
        for (int i = 0; i < HOSTS.length; i++) {
            if (i == lastOk) continue;
            if (deadUntil[i] <= System.currentTimeMillis()) o[k++] = i;
        }
        for (int i = 0; i < HOSTS.length; i++) {   // 黑名单垫最后（全挂时还得试）
            if (i != lastOk && deadUntil[i] > System.currentTimeMillis()) o[k++] = i;
        }
        return o;
    }

    static String get(String path) throws Exception {
        Exception last = null;
        for (int hi : order()) {
            HttpURLConnection c = null;
            try {
                c = (HttpURLConnection) new URL(HOSTS[hi] + path).openConnection();
                c.setConnectTimeout(4000);
                c.setReadTimeout(8000);
                c.setRequestMethod("GET");
                if (c.getResponseCode() != 200) throw new Exception("HTTP " + c.getResponseCode());
                lastOk = hi;
                markAlive(hi);
                return read(c.getInputStream());
            } catch (Exception e) {
                markDead(hi);
                last = e;
            } finally {
                if (c != null) c.disconnect();
            }
        }
        throw last == null ? new Exception("全部地址失败") : last;
    }

    static String postJson(String path, String body) throws Exception {
        Exception last = null;
        for (int hi : order()) {
            HttpURLConnection c = null;
            try {
                c = (HttpURLConnection) new URL(HOSTS[hi] + path).openConnection();
                c.setConnectTimeout(4000);
                c.setReadTimeout(8000);
                c.setRequestMethod("POST");
                c.setDoOutput(true);
                c.setRequestProperty("Content-Type", "application/json");
                byte[] b = body.getBytes(StandardCharsets.UTF_8);
                try (OutputStream os = c.getOutputStream()) {
                    os.write(b);
                }
                if (c.getResponseCode() != 200) throw new Exception("HTTP " + c.getResponseCode());
                lastOk = hi;
                markAlive(hi);
                return read(c.getInputStream());
            } catch (Exception e) {
                markDead(hi);
                last = e;
            } finally {
                if (c != null) c.disconnect();
            }
        }
        throw last == null ? new Exception("全部地址失败") : last;
    }

    private static String read(InputStream in) throws Exception {
        StringBuilder sb = new StringBuilder();
        try (BufferedReader r = new BufferedReader(new InputStreamReader(in, StandardCharsets.UTF_8))) {
            String line;
            while ((line = r.readLine()) != null) sb.append(line);
        }
        return sb.toString();
    }
}
