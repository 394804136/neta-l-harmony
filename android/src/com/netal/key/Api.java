package com.netal.key;

import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.net.URLEncoder;
import java.security.MessageDigest;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Random;

/**
 * 合众云接入层 —— 逐行对齐鸿蒙版 core/Api.ets（签名算法一致）。
 *
 * 关键点：
 *   1. json 分支签名原文 = "POST"+path + appid: + appkey: + nonce: + timestamp: + "json:"+body + appSecret
 *   2. form 分支没有 json: 段，改为按「键小写:值」依次拼接（中间无分隔符）
 *   3. 两分支最后都对整串做 java.net.URLEncoder.encode(UTF-8)，再取 SHA-256 小写 hex
 */
public class Api {
    public static final String BASE_URL  = "https://appapi-pki.chehezhi.cn:18443";
    public static final String DEVICE_URL = "https://appapi-pki.chehezhi.cn:18444";
    public static final String APP_ID    = "YOUR_APP_ID";
    public static final String APP_KEY   = "YOUR_APP_KEY";
    public static final String APP_SECRET= "YOUR_APP_SECRET";
    public static final String APP_VERSION = "6.4.2";

    public static class Resp {
        public boolean ok; public int code; public String message = ""; public String data = "";
        public Resp(boolean ok, int code, String message, String data) {
            this.ok = ok; this.code = code; this.message = message; this.data = data;
        }
        @Override public String toString() { return "code=" + code + " " + message; }
    }

    private static final char[] HEX = "0123456789abcdef".toCharArray();

    static String hex(byte[] b) {
        StringBuilder sb = new StringBuilder(b.length * 2);
        for (byte x : b) sb.append(HEX[(x >> 4) & 0xf]).append(HEX[x & 0xf]);
        return sb.toString();
    }

    static String sha256Hex(String s) {
        try {
            MessageDigest md = MessageDigest.getInstance("SHA-256");
            return hex(md.digest(s.getBytes("UTF-8")));
        } catch (Exception e) {
            throw new RuntimeException(e);
        }
    }

    static String md5HexUpper(String s) {
        try {
            MessageDigest md = MessageDigest.getInstance("MD5");
            StringBuilder sb = new StringBuilder();
            for (byte x : md.digest(s.getBytes("UTF-8"))) {
                sb.append(Character.forDigit((x >> 4) & 0xf, 16)).append(Character.forDigit(x & 0xf, 16));
            }
            return sb.toString().toUpperCase();
        } catch (Exception e) {
            throw new RuntimeException(e);
        }
    }

    static String urlEnc(String s) {
        try {
            return URLEncoder.encode(s, "UTF-8");
        } catch (Exception e) {
            throw new RuntimeException(e);
        }
    }

    public static String nonce() {
        String hex = "0123456789abcdef";
        StringBuilder sb = new StringBuilder();
        Random r = new Random();
        for (int i = 0; i < 32; i++) sb.append(hex.charAt(r.nextInt(16)));
        return sb.toString();
    }

    private static String signJson(String path, String body, String nonce, long ts) {
        String raw = "POST" + path
                + "appid:" + APP_ID
                + "appkey:" + APP_KEY
                + "nonce:" + nonce
                + "timestamp:" + ts
                + "json:" + body
                + APP_SECRET;
        return sha256Hex(urlEnc(raw));
    }

    private static String signParams(String path, String[][] pairs, String nonce, long ts) {
        StringBuilder raw = new StringBuilder("POST" + path
                + "appid:" + APP_ID + "appkey:" + APP_KEY
                + "nonce:" + nonce + "timestamp:" + ts);
        for (String[] p : pairs) raw.append(p[0].toLowerCase()).append(':').append(p[1]);
        raw.append(APP_SECRET);
        return sha256Hex(urlEnc(raw.toString()));
    }

    private static Map<String, String> baseHeaders(String nonce, long ts, String sign, String deviceId, String token) {
        Map<String, String> h = new LinkedHashMap<>();
        h.put("appId", APP_ID);
        h.put("appKey", APP_KEY);
        h.put("appVersion", APP_VERSION);
        h.put("login_channel", "1");
        h.put("channel", "android");
        h.put("nonce", nonce);
        h.put("timestamp", String.valueOf(ts));
        h.put("sign", sign);
        h.put("Accept", "application/json");
        h.put("request-id", "Android-SDK-" + deviceId + "-" + ts);
        if (token != null && token.length() > 0) h.put("Authorization", token);
        return h;
    }

    private static Resp exec(String url, Map<String, String> headers, byte[] body, int ct, int rt) {
        HttpURLConnection c = null;
        try {
            c = (HttpURLConnection) new URL(url).openConnection();
            c.setRequestMethod("POST");
            c.setConnectTimeout(ct);
            c.setReadTimeout(rt);
            c.setDoOutput(true);
            for (Map.Entry<String, String> e : headers.entrySet()) c.setRequestProperty(e.getKey(), e.getValue());
            if (body != null && body.length > 0) {
                OutputStream os = c.getOutputStream();
                os.write(body);
                os.flush();
                os.close();
            }
            int sc = c.getResponseCode();
            InputStream in = sc >= 400 ? c.getErrorStream() : c.getInputStream();
            ByteArrayOutputStream bo = new ByteArrayOutputStream();
            if (in != null) {
                byte[] buf = new byte[8192];
                int n;
                while ((n = in.read(buf)) > 0) bo.write(buf, 0, n);
                in.close();
            }
            return parse(bo.toString("UTF-8"));
        } catch (Exception e) {
            return new Resp(false, -9, "异常: " + e.getMessage(), "");
        } finally {
            if (c != null) c.disconnect();
        }
    }

    public static Resp parse(String text) {
        int code = -1;
        String message = "";
        String data = "";
        try {
            JSONObject o = new JSONObject(text);
            if (o.has("code")) code = o.optInt("code");
            if (o.has("message")) message = o.optString("message");
            else if (o.has("description")) message = o.optString("description");
            if (o.has("data") && !o.isNull("data")) {
                Object d = o.opt("data");
                data = (d instanceof String) ? (String) d : String.valueOf(d);
            } else if (o.has("businessObj") && !o.isNull("businessObj")) {
                data = String.valueOf(o.opt("businessObj"));
            }
        } catch (Exception e) {
            return new Resp(false, -4, "响应不是 JSON: " + text.substring(0, Math.min(120, text.length())), "");
        }
        boolean ok = (code == 200 || code == 20000 || code == 0);
        return new Resp(ok, code, message, data);
    }

    /** JSON body 请求 */
    public static Resp postJson(String path, String body, String deviceId, String token, String base) {
        String n = nonce();
        long ts = System.currentTimeMillis();
        Map<String, String> h = baseHeaders(n, ts, signJson(path, body, n, ts), deviceId, token);
        h.put("Content-Type", "application/json");
        return exec(base + path, h, body.getBytes(java.nio.charset.StandardCharsets.UTF_8), 8000, 12000);
    }

    public static Resp postJson(String path, String body, String deviceId, String token) {
        return postJson(path, body, deviceId, token, BASE_URL);
    }

    /** form 请求 */
    public static Resp postForm(String path, String[][] pairs, String deviceId, String token) {
        String n = nonce();
        long ts = System.currentTimeMillis();
        StringBuilder body = new StringBuilder();
        for (int i = 0; i < pairs.length; i++) {
            if (i > 0) body.append('&');
            body.append(urlEnc(pairs[i][0])).append('=').append(urlEnc(pairs[i][1]));
        }
        Map<String, String> h = baseHeaders(n, ts, signParams(path, pairs, n, ts), deviceId, token);
        h.put("Content-Type", "application/x-www-form-urlencoded;charset=utf-8");
        return exec(BASE_URL + path, h, body.toString().getBytes(java.nio.charset.StandardCharsets.UTF_8), 8000, 12000);
    }
}
