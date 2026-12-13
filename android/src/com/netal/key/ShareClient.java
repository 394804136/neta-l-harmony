package com.netal.key;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;

/**
 * 本地钥匙分享（不经官方云端，走我们自己的服务器）。
 *
 * 用法（用户 2026-10-28 23:4x 提的需求）：
 *   ① 分享人：输入「目标备份名」+ 分享天数 → 把自己当前的身份（设备ID+私钥+钥匙原文+登录态）加密上传
 *   ② 接收人在别的手机用那个备份名登录备份区 → 看到「分享给我的钥匙」→ 恢复即用
 *   ③ 分享人可改天数或撤销；撤销/到期后服务端取不到密文，对方也就用不了
 *
 * 加密：口令 = "netashare|来源备份名|目标备份名|创建时间"，PBKDF2-SHA256 20000 + AES-256-CBC + HMAC-SHA256
 * （直接复用 Backup 那套密码学实现，格式一致）。服务端只存密文。
 */
public class ShareClient {

    static final String[] HOSTS = {
            "https://neta.example.com:10845",
            "http://192.168.1.10:2027",
            "http://10.0.0.1:2027"
    };
    private static final String TOKEN = "CHANGE_ME_BACKUP_TOKEN";

    /** 一条分享记录（列表用，不含密文） */
    public static class Item {
        public String owner = "", target = "", createdAt = "", note = "";
        public int days = 0;
        public long expireAt = 0;

        public String leftText() {
            if (expireAt <= 0) return "永久";
            long ms = expireAt - System.currentTimeMillis();
            if (ms <= 0) return "已到期";
            long d = ms / 86400000L;
            long h = (ms % 86400000L) / 3600000L;
            return d > 0 ? (d + " 天 " + h + " 小时") : (h + " 小时 " + ((ms % 3600000L) / 60000L) + " 分");
        }

        public String sub(String iAm) {
            return ("我 → " + target).equals(iAm) ? ("给 " + target + " · " + days + " 天 · 剩 " + leftText())
                    : (owner + " → 我 · " + days + " 天 · 剩 " + leftText());
        }
    }

    // ───────── 对外接口 ─────────

    /** 我要分享出去的：owner=我的备份名 */
    public static List<Item> listMine(String owner) throws Exception {
        return list("owner", owner);
    }

    /** 分享给我的：target=我的备份名 */
    public static List<Item> listToMe(String target) throws Exception {
        return list("target", target);
    }

    /** 新建/更新分享（days<=0 表示永久）。createdAt 变了会导致派生密钥变，所以更新时沿用旧值 */
    public static long share(String owner, String target, int days, String createdAt) throws Exception {
        Backup.Identity id = currentIdentity();
        String blob = Backup.encrypt(derive(owner, target, createdAt), id.toJson());
        long expireAt = days <= 0 ? 0 : System.currentTimeMillis() + days * 86400000L;
        JSONObject o = new JSONObject();
        o.put("owner", owner);
        o.put("target", target);
        o.put("days", days);
        o.put("createdAt", createdAt);
        o.put("expireAt", expireAt);
        o.put("blob", blob);
        String lastErr = "";
        for (String h : HOSTS) {
            try {
                String body = post(h + "/share", o.toString());
                JSONObject r = new JSONObject(body);
                if (r.optBoolean("ok")) return expireAt;
                lastErr = body;
            } catch (Exception e) {
                lastErr = e.getMessage();
            }
        }
        throw new RuntimeException("分享失败: " + lastErr);
    }

    /** 撤销 */
    public static void revoke(String owner, String target) throws Exception {
        JSONObject o = new JSONObject();
        o.put("owner", owner);
        o.put("target", target);
        String lastErr = "";
        for (String h : HOSTS) {
            try {
                JSONObject r = new JSONObject(post(h + "/share/revoke", o.toString()));
                if (r.optBoolean("ok")) return;
                lastErr = r.toString();
            } catch (Exception e) {
                lastErr = e.getMessage();
            }
        }
        throw new RuntimeException("撤销失败: " + lastErr);
    }

    /** 取一份分享并把身份解出来（过期/撤销会抛异常） */
    public static Backup.Identity fetch(String owner, String target, String createdAt) throws Exception {
        String lastErr = "";
        for (String h : HOSTS) {
            try {
                String body = get(h + "/share/get?target=" + URLEncoder.encode(target, "UTF-8")
                        + "&owner=" + URLEncoder.encode(owner, "UTF-8"));
                JSONObject r = new JSONObject(body);
                String blob = r.optString("blob");
                String ct = r.optString("createdAt", createdAt);
                if (blob.isEmpty()) throw new RuntimeException("这份分享没有内容");
                return Backup.Identity.from(Backup.decrypt(derive(owner, target, ct), blob));
            } catch (Exception e) {
                lastErr = e.getMessage();
            }
        }
        throw new RuntimeException("取分享失败: " + lastErr);
    }

    /** 当前设备的身份（要分享的内容） */
    static Backup.Identity currentIdentity() {
        Backup.Identity id = new Backup.Identity();
        id.version = 1;
        id.serialNo = Store.deviceId();
        id.devicePriDer = Store.str("devicePriDer", "");
        id.devicePubDer = Store.str("devicePubDer", "");
        id.keyData = Store.str("keyData", "");
        id.userName = Store.str("userName", "");
        id.phone = Store.str("phone", "");
        id.vin = Store.str("vin", "");
        id.createdAt = new java.text.SimpleDateFormat("yyyy-MM-dd HH:mm", java.util.Locale.US)
                .format(new java.util.Date());
        id.token = Store.str("token", "");
        id.refreshToken = Store.str("refreshToken", "");
        return id;
    }

    static String derive(String owner, String target, String createdAt) {
        return "netashare|" + owner + "|" + target + "|" + createdAt;
    }

    // ───────── 内部 ─────────

    private static List<Item> list(String key, String val) throws Exception {
        List<Item> out = new ArrayList<>();
        if (val == null || val.isEmpty()) return out;
        String lastErr = "";
        for (String h : HOSTS) {
            try {
                String body = get(h + "/share/list?" + key + "=" + URLEncoder.encode(val, "UTF-8"));
                JSONObject r = new JSONObject(body);
                JSONArray arr = r.optJSONArray("list");
                for (int i = 0; arr != null && i < arr.length(); i++) {
                    JSONObject o = arr.optJSONObject(i);
                    if (o == null) continue;
                    Item it = new Item();
                    it.owner = o.optString("owner");
                    it.target = o.optString("target");
                    it.days = o.optInt("days");
                    it.createdAt = o.optString("createdAt");
                    it.expireAt = o.optLong("expireAt");
                    it.note = o.optString("note");
                    out.add(it);
                }
                return out;
            } catch (Exception e) {
                lastErr = e.getMessage();
            }
        }
        throw new RuntimeException("列表失败: " + lastErr);
    }

    private static String post(String url, String json) throws Exception {
        HttpURLConnection c = (HttpURLConnection) new URL(url).openConnection();
        c.setConnectTimeout(6000);
        c.setReadTimeout(15000);
        c.setRequestMethod("POST");
        c.setDoOutput(true);
        c.setRequestProperty("X-Backup-Token", TOKEN);
        c.setRequestProperty("Content-Type", "application/json; charset=utf-8");
        OutputStream os = c.getOutputStream();
        os.write(json.getBytes(StandardCharsets.UTF_8));
        os.flush();
        os.close();
        String body = readAll(c);
        c.disconnect();
        return body;
    }

    private static String get(String url) throws Exception {
        HttpURLConnection c = (HttpURLConnection) new URL(url).openConnection();
        c.setConnectTimeout(6000);
        c.setReadTimeout(15000);
        c.setRequestProperty("X-Backup-Token", TOKEN);
        String body = readAll(c);
        int code = c.getResponseCode();
        c.disconnect();
        if (code >= 400) throw new RuntimeException("HTTP " + code + " " + body);
        return body;
    }

    private static String readAll(HttpURLConnection c) throws Exception {
        InputStream is = c.getResponseCode() >= 400 ? c.getErrorStream() : c.getInputStream();
        if (is == null) return "";
        ByteArrayOutputStream bo = new ByteArrayOutputStream();
        byte[] buf = new byte[4096];
        int n;
        while ((n = is.read(buf)) > 0) bo.write(buf, 0, n);
        is.close();
        return new String(bo.toByteArray(), StandardCharsets.UTF_8);
    }
}
