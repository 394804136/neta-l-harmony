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
 * 备份名登记 / 管理员（服务端 accounts.json）。
 *
 * 规则（用户 2026-10-29 00:1x 定）：
 *   ① 只有服务器上登记过的备份名才能登录备份区；名字不对 → 「备份名错误，请联系管理员」
 *   ② 管理员可以：添加备份名、删除备份名、把已有账号升级成管理员；管理员之间权限相同
 *   ③ 新增的备份名自己设口令（第一次「新建 / 覆盖备份」时设置）
 */
public class AccountsClient {

    static final String[] HOSTS = {
            "https://neta.example.com:10845",
            "http://192.168.1.10:2027",
            "http://10.0.0.1:2027"
    };
    private static final String TOKEN = "CHANGE_ME_BACKUP_TOKEN";

    public static class Acct {
        public String name = "", role = "user", at = "";
        public boolean isAdmin() { return "admin".equals(role); }
        public String roleText() { return isAdmin() ? "管理员" : "普通"; }
    }

    /** 查备份名是否登记过；返回角色（空串=不存在） */
    public static String roleOf(String name) throws Exception {
        String lastErr = "";
        for (String h : HOSTS) {
            try {
                String body = get(h + "/acct/exists?name=" + URLEncoder.encode(name, "UTF-8"));
                JSONObject o = new JSONObject(body);
                return o.optString("role");
            } catch (Exception e) {
                lastErr = e.getMessage();
            }
        }
        throw new RuntimeException("无法校验备份名: " + lastErr);
    }

    public static List<Acct> list() throws Exception {
        List<Acct> out = new ArrayList<>();
        String lastErr = "";
        for (String h : HOSTS) {
            try {
                JSONObject o = new JSONObject(get(h + "/acct/list"));
                JSONArray arr = o.optJSONArray("accounts");
                for (int i = 0; arr != null && i < arr.length(); i++) {
                    JSONObject a = arr.optJSONObject(i);
                    if (a == null) continue;
                    Acct c = new Acct();
                    c.name = a.optString("name");
                    c.role = a.optString("role", "user");
                    c.at = a.optString("at");
                    out.add(c);
                }
                return out;
            } catch (Exception e) {
                lastErr = e.getMessage();
            }
        }
        throw new RuntimeException("读取备份名失败: " + lastErr);
    }

    public static void add(String name, String by) throws Exception {
        post("/acct/add", name, by, false);
    }

    /** 删除账号：带上 confirm=名字（服务端校验，防误删） */
    public static void delete(String name, String by) throws Exception {
        post("/acct/del", name, by, true);
    }

    /** 这个备份名名下有几份备份（删除前弹窗显示后果） */
    public static int backupCount(String name) throws Exception {
        String lastErr = "";
        for (String h : HOSTS) {
            try {
                JSONObject o = new JSONObject(get(h + "/acct/backups?name=" + URLEncoder.encode(name, "UTF-8")));
                return o.optInt("count");
            } catch (Exception e) {
                lastErr = e.getMessage();
            }
        }
        throw new RuntimeException("查询备份份数失败: " + lastErr);
    }

    public static void promote(String name, String by) throws Exception {
        post("/acct/promote", name, by, false);
    }

    private static void post(String path, String name, String by, boolean needConfirm) throws Exception {
        JSONObject o = new JSONObject();
        o.put("name", name);
        o.put("by", by);
        if (needConfirm) o.put("confirm", name);
        String lastErr = "";
        for (String h : HOSTS) {
            try {
                String body = postJson(h + path, o.toString());
                JSONObject r = new JSONObject(body);
                if (r.optBoolean("ok")) return;
                throw new RuntimeException(r.optString("message", body));
            } catch (RuntimeException e) {
                lastErr = e.getMessage();
            } catch (Exception e) {
                lastErr = e.getMessage();
            }
        }
        throw new RuntimeException(lastErr.isEmpty() ? "操作失败" : lastErr);
    }

    private static String postJson(String url, String json) throws Exception {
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
        if (code >= 400) throw new RuntimeException("HTTP " + code);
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
