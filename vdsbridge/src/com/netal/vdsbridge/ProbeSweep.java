package com.netal.vdsbridge;

import android.app.Activity;
import android.content.Context;
import android.os.Bundle;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.ArrayList;
import java.util.List;

/**
 * VHAL 能力扫描（只读）
 *
 * 目的：把车机 1433 个属性逐个用 getProperty 试一遍，看**我们这个普通 App 的 uid**
 * 到底能读哪些、被哪个权限挡住。结果 CSV 回传到 NAS。
 *
 * 类型映射按美式字典的 dataType；MIXED/BYTES 跳过（无法用 getProperty 的强类型签名）。
 * 全程只调 getProperty，不写任何属性。
 */
public class ProbeSweep extends Activity {
    private static final String[] BASES = {"http://10.0.0.1:2027", "http://192.168.1.10:2027"};

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        VdsCore.log("=== VHAL 能力扫描开始 ===");
        new Thread(new Runnable() {
            public void run() {
                try {
                    sweep();
                } catch (Throwable e) {
                    VdsCore.log("扫描异常 " + e);
                } finally {
                    finish();
                }
            }
        }).start();
    }

    private String get(String url) throws Exception {
        HttpURLConnection c = (HttpURLConnection) new URL(url).openConnection();
        c.setConnectTimeout(8000);
        c.setReadTimeout(20000);
        InputStream in = c.getInputStream();
        BufferedReader r = new BufferedReader(new InputStreamReader(in, "UTF-8"));
        StringBuilder sb = new StringBuilder();
        String line;
        while ((line = r.readLine()) != null) {
            sb.append(line).append('\n');
        }
        r.close();
        return sb.toString();
    }

    private boolean post(String url, String body) {
        try {
            HttpURLConnection c = (HttpURLConnection) new URL(url).openConnection();
            c.setRequestMethod("POST");
            c.setConnectTimeout(8000);
            c.setReadTimeout(20000);
            c.setDoOutput(true);
            byte[] out = body.getBytes("UTF-8");
            c.setFixedLengthStreamingMode(out.length);
            OutputStream os = c.getOutputStream();
            os.write(out);
            os.flush();
            os.close();
            int code = c.getResponseCode();
            VdsCore.log("POST " + url + " → " + code);
            return code == 200;
        } catch (Throwable e) {
            VdsCore.log("POST 失败 " + url + " : " + e);
            return false;
        }
    }

    private void sweep() throws Exception {
        String propsJson = null;
        String base = null;
        for (String b : BASES) {
            try {
                propsJson = get(b + "/props.json");
                base = b;
                VdsCore.log("属性表来自 " + b);
                break;
            } catch (Throwable e) {
                VdsCore.log("取属性表失败 " + b + " : " + e.getClass().getSimpleName());
            }
        }
        if (propsJson == null) {
            VdsCore.log("拿不到 props.json，放弃");
            return;
        }
        JSONArray arr = new JSONArray(propsJson);
        VdsCore.log("待测属性 " + arr.length() + " 个");

        Class<?> carCls = Class.forName("android.car.Car");
        Object car = carCls.getMethod("createCar", Context.class).invoke(null, this);
        Object pm = carCls.getMethod("getCarManager", String.class).invoke(car, "property");
        Method getProp = null;
        for (Method m : pm.getClass().getMethods()) {
            if (m.getName().equals("getProperty") && m.getParameterTypes().length == 3) {
                getProp = m;
                break;
            }
        }
        if (getProp == null) {
            VdsCore.log("找不到 getProperty(Class,int,int)");
            return;
        }

        StringBuilder csv = new StringBuilder("propId,name,label,type,area,result,value\n");
        int ok = 0, sec = 0, type = 0, err = 0, skip = 0;
        long t0 = System.currentTimeMillis();
        for (int i = 0; i < arr.length(); i++) {
            JSONObject o = arr.optJSONObject(i);
            if (o == null) continue;
            int id = o.optInt("id", 0);
            String name = o.optString("n", "");
            String label = o.optString("l", "");
            String dt = o.optString("t", "INT32");
            int area = o.optInt("a", 0);
            Class<?> cls = null;
            if (dt.equals("INT32")) cls = Integer.class;
            else if (dt.equals("FLOAT")) cls = Float.class;
            else if (dt.equals("BOOLEAN")) cls = Boolean.class;
            else if (dt.equals("STRING")) cls = String.class;
            else if (dt.equals("INT64")) cls = Long.class;
            else if (dt.equals("INT32_VEC")) cls = int[].class;
            else if (dt.equals("FLOAT_VEC")) cls = float[].class;
            else if (dt.equals("INT64_VEC")) cls = long[].class;
            if (cls == null) {
                skip++;
                csv.append(id).append(',').append(name).append(',').append(label)
                        .append(',').append(dt).append(',').append(area).append(",SKIP,\n");
                continue;
            }
            String res;
            String val = "";
            try {
                Object v = getProp.invoke(pm, cls, id, area);
                res = "OK";
                ok++;
                if (v != null) {
                    // 返回的是 CarPropertyValue，真正要的是里面的 value + 时间戳
                    Object inner = v;
                    Object ts = null;
                    try {
                        inner = v.getClass().getMethod("getValue").invoke(v);
                        ts = v.getClass().getMethod("getTimestamp").invoke(v);
                    } catch (Throwable ignored) {
                    }
                    val = String.valueOf(inner);
                    if (val.length() > 40) val = val.substring(0, 40);
                    if (ts != null) val = val + " @" + ts;
                }
            } catch (InvocationTargetException ite) {
                Throwable c = ite.getCause() == null ? ite : ite.getCause();
                String msg = c.getMessage() == null ? "" : c.getMessage();
                if (c instanceof SecurityException) {
                    res = "SEC";
                    sec++;
                    int k = msg.indexOf("requires ");
                    if (k >= 0) res = "SEC:" + msg.substring(k + 9).split("[ ,]")[0];
                } else if (c instanceof IllegalArgumentException) {
                    res = "TYPE";
                    type++;
                    val = msg.length() > 40 ? msg.substring(0, 40) : msg;
                } else {
                    res = "ERR:" + c.getClass().getSimpleName();
                    err++;
                    val = msg.length() > 40 ? msg.substring(0, 40) : msg;
                }
            } catch (Throwable e) {
                res = "FAIL";
                err++;
            }
            csv.append(id).append(',').append(name).append(',').append(label)
                    .append(',').append(dt).append(',').append(area).append(',')
                    .append(res).append(',').append(val.replace(',', ';')).append('\n');
        }
        long ms = System.currentTimeMillis() - t0;
        String summary = "扫描完成 " + arr.length() + " 项，用时 " + ms + "ms → 可读 " + ok
                + " / 权限拒绝 " + sec + " / 类型不符 " + type + " / 其他错误 " + err + " / 跳过 " + skip;
        VdsCore.log(summary);
        csv.append("# ").append(summary).append('\n');
        boolean sent = post(base + "/probe?name=vhal_sweep.csv", csv.toString());
        if (!sent) {
            // 备用地址再试一次
            for (String b : BASES) {
                if (b.equals(base)) continue;
                if (post(b + "/probe?name=vhal_sweep.csv", csv.toString())) break;
            }
        }
    }
}
