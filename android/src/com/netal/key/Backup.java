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
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.ArrayList;
import java.util.Base64;
import java.util.List;

import javax.crypto.Cipher;
import javax.crypto.Mac;
import javax.crypto.SecretKeyFactory;
import javax.crypto.spec.IvParameterSpec;
import javax.crypto.spec.PBEKeySpec;
import javax.crypto.spec.SecretKeySpec;

/**
 * 身份备份 / 恢复 —— 与鸿蒙版 core/Backup.ets 完全同一套格式，两边备份可互认：
 *   keyMaterial = PBKDF2-SHA256(口令, salt16, 20000 次, 64B) → encKey 前32 / macKey 后32
 *   cipher = AES-256-CBC-PKCS7(iv16, 明文 JSON)
 *   tag    = HMAC-SHA256(macKey, cipher)
 *   blob   = base64( salt(16) | iv(16) | tag(32) | cipher )
 *
 * 支持多账号各备一份（按 name 分槽）+ 自命名备注（明文旁注，不含密钥）。
 */
public class Backup {
    static final String BACKUP_TOKEN = "CHANGE_ME_BACKUP_TOKEN";
    /** 依次试：公网域名 → 家里 LAN → EasyTier */
    static final String[] HOSTS = {
            "https://neta.example.com:10845",
            "http://192.168.1.10:2027",
            "http://10.0.0.1:2027"
    };

    public interface Log { void log(String s); }

    /** 备份里装的东西 */
    public static class Identity {
        public int version = 1;
        public String serialNo = "";
        public String devicePriDer = "";
        public String devicePubDer = "";
        public String keyData = "";
        public String userName = "";
        public String phone = "";
        public String vin = "";
        public String createdAt = "";
        /** 登录令牌：随备份一起加密（口令保护），恢复后不必再登录；过期自动用 refreshToken 续 */
        public String token = "";
        public String refreshToken = "";

        public String toJson() {
            try {
                JSONObject o = new JSONObject();
                o.put("version", version);
                o.put("serialNo", serialNo);
                o.put("devicePriDer", devicePriDer);
                o.put("devicePubDer", devicePubDer);
                o.put("keyData", keyData);
                o.put("userName", userName);
                o.put("phone", phone);
                o.put("vin", vin);
                o.put("createdAt", createdAt);
                o.put("token", token);
                o.put("refreshToken", refreshToken);
                return o.toString();
            } catch (Exception e) {
                throw new RuntimeException(e);
            }
        }

        public static Identity from(String json) throws Exception {
            JSONObject o = new JSONObject(json);
            Identity id = new Identity();
            id.version = o.optInt("version", 1);
            id.serialNo = o.optString("serialNo");
            id.devicePriDer = o.optString("devicePriDer");
            id.devicePubDer = o.optString("devicePubDer");
            id.keyData = o.optString("keyData");
            id.userName = o.optString("userName");
            id.phone = o.optString("phone");
            id.vin = o.optString("vin");
            id.createdAt = o.optString("createdAt");
            id.token = o.optString("token");
            id.refreshToken = o.optString("refreshToken");
            return id;
        }
    }

    /** 列表里的一行 */
    public static class Meta {
        public String name = "", ts = "", label = "", phone = "", userName = "", keyID = "", serialNo = "";
        public long size = 0;
        public String title() { return label.isEmpty() ? name : label; }
        public String sub() {
            StringBuilder sb = new StringBuilder(name);
            if (!phone.isEmpty()) sb.append(" · ").append(phone);
            if (!keyID.isEmpty()) sb.append(" · 钥匙 ").append(keyID.length() > 6 ? keyID.substring(0, 6) : keyID);
            sb.append(" · ").append(ts);
            return sb.toString();
        }
    }

    private static byte[] rnd(int n) {
        byte[] b = new byte[n];
        new SecureRandom().nextBytes(b);
        return b;
    }

    static byte[] derive(String pass, byte[] salt) throws Exception {
        PBEKeySpec spec = new PBEKeySpec(pass.toCharArray(), salt, 20000, 512);
        return SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec).getEncoded();
    }

    static String encrypt(String pass, String plain) throws Exception {
        byte[] salt = rnd(16), iv = rnd(16);
        byte[] okm = derive(pass, salt);
        byte[] encKey = new byte[32], macKey = new byte[32];
        System.arraycopy(okm, 0, encKey, 0, 32);
        System.arraycopy(okm, 32, macKey, 0, 32);
        Cipher c = Cipher.getInstance("AES/CBC/PKCS5Padding");
        c.init(Cipher.ENCRYPT_MODE, new SecretKeySpec(encKey, "AES"), new IvParameterSpec(iv));
        byte[] cipher = c.doFinal(plain.getBytes(StandardCharsets.UTF_8));
        Mac mac = Mac.getInstance("HmacSHA256");
        mac.init(new SecretKeySpec(macKey, "HmacSHA256"));
        byte[] tag = mac.doFinal(cipher);
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        out.write(salt); out.write(iv); out.write(tag); out.write(cipher);
        return Base64.getEncoder().encodeToString(out.toByteArray());
    }

    static String decrypt(String pass, String b64) throws Exception {
        byte[] all = Base64.getDecoder().decode(b64);
        if (all.length < 64 + 16) throw new RuntimeException("备份数据长度异常");
        byte[] salt = new byte[16], iv = new byte[16], tag = new byte[32];
        System.arraycopy(all, 0, salt, 0, 16);
        System.arraycopy(all, 16, iv, 0, 16);
        System.arraycopy(all, 32, tag, 0, 32);
        byte[] cipher = new byte[all.length - 64];
        System.arraycopy(all, 64, cipher, 0, cipher.length);
        byte[] okm = derive(pass, salt);
        byte[] encKey = new byte[32], macKey = new byte[32];
        System.arraycopy(okm, 0, encKey, 0, 32);
        System.arraycopy(okm, 32, macKey, 0, 32);
        Mac mac = Mac.getInstance("HmacSHA256");
        mac.init(new SecretKeySpec(macKey, "HmacSHA256"));
        byte[] calc = mac.doFinal(cipher);
        if (!MessageDigest.isEqual(calc, tag)) throw new RuntimeException("口令错误或备份已损坏");
        Cipher c = Cipher.getInstance("AES/CBC/PKCS5Padding");
        c.init(Cipher.DECRYPT_MODE, new SecretKeySpec(encKey, "AES"), new IvParameterSpec(iv));
        return new String(c.doFinal(cipher), StandardCharsets.UTF_8);
    }

    private static String b64url(String s) {
        return Base64.getUrlEncoder().withoutPadding()
                .encodeToString(s.getBytes(StandardCharsets.UTF_8));
    }

    private static HttpURLConnection open(String url, String method, int ct, int rt) throws Exception {
        HttpURLConnection c = (HttpURLConnection) new URL(url).openConnection();
        c.setRequestMethod(method);
        c.setConnectTimeout(ct);
        c.setReadTimeout(rt);
        c.setRequestProperty("X-Backup-Token", BACKUP_TOKEN);
        return c;
    }

    private static String readAll(HttpURLConnection c) throws Exception {
        int sc = c.getResponseCode();
        InputStream in = sc >= 400 ? c.getErrorStream() : c.getInputStream();
        ByteArrayOutputStream bo = new ByteArrayOutputStream();
        if (in != null) {
            byte[] buf = new byte[8192];
            int n;
            while ((n = in.read(buf)) > 0) bo.write(buf, 0, n);
            in.close();
        }
        String body = bo.toString("UTF-8");
        if (sc != 200) throw new RuntimeException("HTTP " + sc + " " + body);
        return body;
    }

    /** 备份（加密 → 上传 → 回读解密校验） */
    public static String backup(String name, String pass, Identity id, String label, Log log) {
        String plain = id.toJson();
        String blob;
        try {
            blob = encrypt(pass, plain);
            if (!plain.equals(decrypt(pass, blob))) throw new RuntimeException("加密自检失败");
        } catch (Exception e) {
            throw new RuntimeException("加密失败: " + e.getMessage());
        }
        log.log("加密自检通过，密文 " + blob.length() + " 字符");

        JSONObject note = new JSONObject();
        try {
            note.put("label", label.isEmpty() ? name : label);
            note.put("phone", id.phone);
            note.put("serialNo", id.serialNo);
            note.put("userName", id.userName);
            note.put("keyID", keyIdOf(id.keyData));
            note.put("vin", id.vin);
            note.put("createdAt", id.createdAt);
        } catch (Exception ignored) { }

        String lastErr = "未知错误";
        for (String host : HOSTS) {
            try {
                String url = host + "/backup?name=" + URLEncoder.encode(name, "UTF-8");
                HttpURLConnection c = open(url, "POST", 8000, 20000);
                c.setDoOutput(true);
                c.setRequestProperty("Content-Type", "application/octet-stream");
                c.setRequestProperty("X-Backup-Meta", b64url(note.toString()));
                OutputStream os = c.getOutputStream();
                os.write(blob.getBytes(StandardCharsets.UTF_8));
                os.flush();
                os.close();
                readAll(c);
                c.disconnect();
                log.log("上传成功 → " + host);

                HttpURLConnection g = open(host + "/backup?name=" + URLEncoder.encode(name, "UTF-8"),
                        "GET", 8000, 20000);
                String got = readAll(g);
                g.disconnect();
                if (!plain.equals(decrypt(pass, got))) throw new RuntimeException("回读解密不一致");
                log.log("服务器回读校验通过");
                return host;
            } catch (Exception e) {
                lastErr = e.getMessage();
                log.log(host + " 失败: " + lastErr);
            }
        }
        throw new RuntimeException("备份失败：" + lastErr);
    }

    /** 恢复：返回 Identity（调用方负责写回 Store） */
    public static Identity restore(String name, String pass, Log log) {
        String lastErr = "未知错误";
        for (String host : HOSTS) {
            try {
                HttpURLConnection g = open(host + "/backup?name=" + URLEncoder.encode(name, "UTF-8"),
                        "GET", 8000, 20000);
                String blob = readAll(g);
                g.disconnect();
                log.log("已取回密文 " + blob.length() + " 字符（" + host + "）");
                Identity id = Identity.from(decrypt(pass, blob));
                if (id.serialNo.isEmpty()) throw new RuntimeException("备份里没有设备身份");
                return id;
            } catch (Exception e) {
                lastErr = e.getMessage();
                log.log(host + " 失败: " + lastErr);
            }
        }
        throw new RuntimeException("恢复失败：" + lastErr);
    }

    /** 列出服务器上的备份 */
    public static List<Meta> list(Log log) {
        String lastErr = "未知错误";
        for (String host : HOSTS) {
            try {
                HttpURLConnection g = open(host + "/backup/list", "GET", 8000, 20000);
                String body = readAll(g);
                g.disconnect();
                JSONObject o = new JSONObject(body);
                JSONArray arr = o.optJSONArray("list");
                List<Meta> out = new ArrayList<>();
                if (arr != null) {
                    for (int i = 0; i < arr.length(); i++) {
                        JSONObject it = arr.getJSONObject(i);
                        Meta m = new Meta();
                        m.name = it.optString("name");
                        m.ts = it.optString("ts");
                        m.size = it.optLong("size");
                        JSONObject meta = it.optJSONObject("meta");
                        if (meta != null) {
                            m.label = meta.optString("label");
                            m.phone = meta.optString("phone");
                            m.serialNo = meta.optString("serialNo");
                            m.userName = meta.optString("userName");
                            m.keyID = meta.optString("keyID");
                        }
                        out.add(m);
                    }
                }
                log.log("列表取自 " + host + "，共 " + out.size() + " 份");
                return out;
            } catch (Exception e) {
                lastErr = e.getMessage();
                log.log(host + " 失败: " + lastErr);
            }
        }
        throw new RuntimeException("读取列表失败：" + lastErr);
    }

    /** 上传调试日志（服务端 /log?name=，用 X-Backup-Token 鉴权；落 applogs 目录） */
    public static String uploadLogs(String text, String name, Log log) {
        String lastErr = "未知错误";
        for (String host : HOSTS) {
            try {
                String url = host + "/log?name=" + URLEncoder.encode(name, "UTF-8");
                log.log("[upload] 日志 → " + host + "（" + text.length() + " 字符）");
                long t0 = System.currentTimeMillis();
                HttpURLConnection c = open(url, "POST", 8000, 30000);
                c.setDoOutput(true);
                c.setRequestProperty("Content-Type", "text/plain; charset=utf-8");
                OutputStream os = c.getOutputStream();
                os.write(text.getBytes(StandardCharsets.UTF_8));
                os.flush();
                os.close();
                String body = readAll(c);
                c.disconnect();
                log.log("[upload] 成功（" + (System.currentTimeMillis() - t0) + "ms）: " + body);
                return body;
            } catch (Exception e) {
                lastErr = e.getMessage();
                log.log("[upload] " + host + " 失败: " + lastErr);
            }
        }
        throw new RuntimeException("日志上传失败：" + lastErr);
    }

    static String keyIdOf(String keyDataB64) {
        if (keyDataB64 == null || keyDataB64.isEmpty()) return "";
        try {
            return KeyDer.parseB64(keyDataB64).keyID;
        } catch (Exception e) {
            return "";
        }
    }
}
