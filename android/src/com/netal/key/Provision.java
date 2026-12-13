package com.netal.key;

import org.json.JSONArray;
import org.json.JSONObject;

import java.nio.charset.StandardCharsets;
import java.util.Base64;

/** 云端接口封装 —— 与鸿蒙版 core/Provision.ets 一一对应 */
public class Provision {

    public static Api.Resp sendCode(String phone, String deviceId) {
        return Api.postForm("/pivot/account/2.0/sendCodeAndSignCheck",
                new String[][]{{"phone", phone}}, deviceId, "");
    }

    /** 验证码登录：seriesNo 用本机持久化随机串 */
    public static Api.Resp login(String phone, String code, String seriesNo, String deviceId) {
        String body;
        try {
            JSONObject o = new JSONObject();
            o.put("phone", phone);
            o.put("code", code);
            o.put("appVersion", "6.4.2");
            o.put("seriesNo", seriesNo);
            o.put("deviceType", "2");
            o.put("pushToken", "app.netal");
            body = o.toString();
        } catch (Exception e) {
            return new Api.Resp(false, -9, e.getMessage(), "");
        }
        return Api.postJson("/pivot/account/2.0/accountSafe/registerOrLoginUncheck", body, deviceId, "");
    }

    public static Api.Resp refreshToken(String refreshToken, String serial) {
        return Api.postForm("/customer/account/info/refreshApiToken",
                new String[][]{{"refreshToken", refreshToken}}, serial, "");
    }

    public static Api.Resp uploadPubkey(String token, String userName, String deviceId,
                                        String deviceModel, String sysVer, DevKey k, String serial) {
        try {
            JSONObject o = new JSONObject();
            o.put("userName", userName);
            o.put("deviceID", deviceId);
            o.put("deviceModel", deviceModel);
            o.put("deviceSysVer", sysVer);
            o.put("eccPubkey", k.pubB64());
            return Api.postJson("/pivot/digitalkey/digitalkey/mobile/eccPubkeyUpload", o.toString(), serial, token);
        } catch (Exception e) {
            return new Api.Resp(false, -9, e.getMessage(), "");
        }
    }

    public static Api.Resp getKeyList(String token, String userName, String deviceId, String serial) {
        try {
            JSONObject o = new JSONObject();
            o.put("userName", userName);
            o.put("deviceID", deviceId);
            return Api.postJson("/pivot/digitalkey/digitalkey/mobile/getKeyListByUserName", o.toString(), serial, token);
        } catch (Exception e) {
            return new Api.Resp(false, -9, e.getMessage(), "");
        }
    }

    public static Api.Resp getSharedKeys(String token, String userName, String serial) {
        try {
            JSONObject o = new JSONObject();
            o.put("userName", userName);
            o.put("includeDisabled", true);
            return Api.postJson("/pivot/digitalkey/digitalkey/mobile/getSharedKeysByUserName", o.toString(), serial, token);
        } catch (Exception e) {
            return new Api.Resp(false, -9, e.getMessage(), "");
        }
    }

    /** 按 VIN 查「本机在这台车上可用/被分享的钥匙」，返回体里 currentKey 就是该设备的钥匙。 */
    public static Api.Resp getSharedKeysByVin(String token, String userName, String deviceId,
                                              String vin, String serial) {
        try {
            JSONObject o = new JSONObject();
            o.put("userName", userName);
            o.put("deviceID", deviceId);
            o.put("vin", vin);
            o.put("VIN", vin);   // 官方 bean 里字段大小写不统一，两个都带上
            return Api.postJson("/pivot/digitalkey/digitalkey/mobile/getSharedKeys", o.toString(), serial, token);
        } catch (Exception e) {
            return new Api.Resp(false, -9, e.getMessage(), "");
        }
    }

    /** 从 getSharedKeys 的返回里挑 keyID：优先 currentKey，其次 sharedKeyIDList[0]。 */
    public static String keyIDFromShared(String data) {
        try {
            JSONObject root = new JSONObject(data);
            JSONObject bo = root.optJSONObject("businessObj");
            if (bo == null) bo = root;
            JSONObject cur = bo.optJSONObject("currentKey");
            if (cur != null) {
                String id = cur.optString("keyID");
                if (id != null && id.length() > 0) return id;
            }
            String[] lists = {"sharedKeyIDList", "otherKeyIDList"};
            for (int i = 0; i < lists.length; i++) {
                JSONArray arr = bo.optJSONArray(lists[i]);
                if (arr == null || arr.length() == 0) continue;
                JSONObject it = new JSONObject(arr.get(0).toString());
                String id = it.optString("keyID");
                if (id != null && id.length() > 0) return id;
            }
        } catch (Exception e) {
        }
        return "";
    }

    /** 从 getSharedKeysByUserName 的返回里挑出第一个可用的 keyID（被分享给本账号的钥匙）。 */
    public static String firstSharedKeyID(String data) {
        try {
            JSONObject root = new JSONObject(data);
            JSONObject bo = root.optJSONObject("businessObj");
            if (bo == null) bo = root;
            String[] lists = {"MYsharedKeyList", "additionalKeyList", "sharedKeyList", "keyList"};
            for (int i = 0; i < lists.length; i++) {
                JSONArray arr = bo.optJSONArray(lists[i]);
                if (arr == null) continue;
                for (int j = 0; j < arr.length(); j++) {
                    JSONObject it = new JSONObject(arr.get(j).toString());
                    String id = it.optString("keyID");
                    if (id != null && id.length() > 0) return id;
                }
            }
        } catch (Exception e) {
        }
        return "";
    }

    public static Api.Resp ownerKeyRequest(String token, String userName, String deviceId, String vin, String serial) {
        try {
            long nowSec = System.currentTimeMillis() / 1000L;
            JSONObject o = new JSONObject();
            o.put("userName", userName);
            o.put("deviceID", deviceId);
            o.put("VIN", vin);
            o.put("startTime", nowSec);
            o.put("endTime", nowSec + 1576800000L);
            o.put("offlineCount", 10);
            return Api.postJson("/pivot/digitalkey/digitalkey/mobile/ownerKeyRequest", o.toString(), serial, token);
        } catch (Exception e) {
            return new Api.Resp(false, -9, e.getMessage(), "");
        }
    }

    public static Api.Resp abandonOwnerKey(String token, String userName, String deviceId, String keyID, String serial) {
        try {
            JSONObject o = new JSONObject();
            o.put("deviceID", deviceId);
            o.put("keyID", keyID);
            o.put("userName", userName);
            return Api.postJson("/pivot/digitalkey/digitalkey/mobile/abandonOwnerKey", o.toString(), serial, token);
        } catch (Exception e) {
            return new Api.Resp(false, -9, e.getMessage(), "");
        }
    }

    public static Api.Resp activeKeyByID(String token, String userName, String deviceId, String keyID, String serial) {
        try {
            JSONObject o = new JSONObject();
            o.put("userName", userName);
            o.put("deviceID", deviceId);
            o.put("keyID", keyID);
            return Api.postJson("/pivot/digitalkey/digitalkey/mobile/activeKeyByID", o.toString(), serial, token);
        } catch (Exception e) {
            return new Api.Resp(false, -9, e.getMessage(), "");
        }
    }

    public static Api.Resp downloadKeyRaw(String token, String userName, String deviceId,
                                          String[] keyIDs, String serial) {
        try {
            JSONObject o = new JSONObject();
            o.put("userName", userName);
            o.put("deviceID", deviceId);
            o.put("keyIDList", new org.json.JSONArray(java.util.Arrays.asList(keyIDs)));
            return Api.postJson("/pivot/digitalkey/digitalkey/mobile/downloadKeyRawDataByKeyIDList",
                    o.toString(), serial, token);
        } catch (Exception e) {
            return new Api.Resp(false, -9, e.getMessage(), "");
        }
    }

    public static Api.Resp whiteList(String token, String userName, String deviceId,
                                     String[] vins, String serial) {
        try {
            JSONObject o = new JSONObject();
            o.put("userName", userName);
            o.put("deviceID", deviceId);
            o.put("VINList", new org.json.JSONArray(java.util.Arrays.asList(vins)));
            return Api.postJson("/pivot/digitalkey/digitalkey/mobile/getWhiteListByVINList",
                    o.toString(), serial, token);
        } catch (Exception e) {
            return new Api.Resp(false, -9, e.getMessage(), "");
        }
    }

    /** 一台绑定的车（字段取自官方 CarsDetailInfo） */
    public static class Vehicle {
        public String vin = "", modelCode = "", seriesName = "", marketName = "",
                bleProtocol = "", bleMacAddress = "", plateNumber = "", vehicleId = "";
        public boolean blePattern = false, vehicleControl = false, current = false;
        public String permissionConfig = "";
        public String title() {
            String t = seriesName == null || seriesName.isEmpty() ? "车辆" : seriesName;
            if (plateNumber != null && !plateNumber.isEmpty()) t += " · " + plateNumber;
            return t;
        }
        public String detail() {
            return "VIN " + vin + "\n车型代号 " + modelCode
                    + (marketName == null || marketName.isEmpty() ? "" : " · " + marketName)
                    + "\n蓝牙钥匙 " + (blePattern ? "支持" : "不支持")
                    + (bleProtocol == null || bleProtocol.isEmpty() ? "" : "（协议 " + bleProtocol + "）")
                    + "\n车控权限 " + (vehicleControl ? "有" : "无");
        }
    }

    /** 绑定车辆列表（官方 listBindVehicle） */
    public static Api.Resp listVehicles(String token, String serial) {
        return Api.postJson("/pivot/mds-api/vehicleAccount/1.0/listBindVehicle", "{}", serial, token);
    }

    /** 当前选中的车（官方 getCurrentVehicle） */
    public static Api.Resp getCurrentVehicle(String token, String serial) {
        return Api.postJson("/pivot/mds-api/vehicleAccount/1.0/getCurrentVehicle", "{}", serial, token);
    }

    /** 切换当前车（官方 updateCurrentVehicle，form 参数 vin） */
    public static Api.Resp updateCurrentVehicle(String token, String vin, String serial) {
        return Api.postForm("/pivot/mds-api/vehicleAccount/1.0/updateCurrentVehicle",
                new String[][]{{"vin", vin}}, serial, token);
    }

    /** 解析车辆列表（兼容 data 是数组或包了一层 list 的两种形态） */
    public static java.util.List<Vehicle> parseVehicles(String dataJson) {
        java.util.List<Vehicle> out = new java.util.ArrayList<>();
        try {
            Object root = new org.json.JSONTokener(dataJson).nextValue();
            JSONArray arr = null;
            if (root instanceof JSONArray) arr = (JSONArray) root;
            else if (root instanceof JSONObject) {
                JSONObject o = (JSONObject) root;
                if (o.optJSONArray("list") != null) arr = o.optJSONArray("list");
                else if (o.optJSONArray("vehicleList") != null) arr = o.optJSONArray("vehicleList");
                else if (o.opt("data") instanceof JSONArray) arr = (JSONArray) o.opt("data");
            }
            if (arr == null) return out;
            for (int i = 0; i < arr.length(); i++) {
                JSONObject o = arr.getJSONObject(i);
                Vehicle v = new Vehicle();
                v.vin = o.optString("vin");
                v.modelCode = o.optString("modelCode");
                v.seriesName = o.optString("seriesName");
                v.marketName = o.optString("marketName");
                v.bleProtocol = o.optString("bleProtocol");
                v.bleMacAddress = o.optString("bleMacAddress");
                v.plateNumber = o.optString("plateNumber");
                v.vehicleId = o.optString("vehicleId");
                v.blePattern = o.optBoolean("blePattern");
                v.vehicleControl = o.optBoolean("isVehicleControl") || o.optBoolean("vehicleControl");
                v.current = o.optBoolean("isCurrent") || o.optBoolean("current");
                v.permissionConfig = o.optString("permissionConfig");
                if (!v.vin.isEmpty()) out.add(v);
            }
        } catch (Exception ignored) { }
        return out;
    }

    /** 云端车控（单指令） */
    public static Api.Resp rvcAll(String token, String vin, int opr, String value, String params, String serial) {
        java.util.List<String[]> ps = new java.util.ArrayList<>();
        ps.add(new String[]{"opr", String.valueOf(opr)});
        ps.add(new String[]{"vin", vin});
        if (value != null && value.length() > 0) ps.add(new String[]{"value", value});
        if (params != null && params.length() > 0) ps.add(new String[]{"params", params});
        return Api.postForm("/pivot/rvc-api/remoteControl/1.0/rvcAll",
                ps.toArray(new String[0][]), serial, token);
    }

    public static Api.Resp queryResult(String token, String eventId, String serial) {
        return Api.postForm("/pivot/rvc-api/remoteControl/1.0/queryResult",
                new String[][]{{"eventId", eventId}}, serial, token);
    }

    /** 云端车况（types 0~15 全量） */
    public static Api.Resp vehicleData(String token, String vin, String serial) {
        return Api.postForm("/pivot/veh-status/vehicle-status-control/1.0/getAppVehicleData",
                new String[][]{{"types", "0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15"}, {"vin", vin}},
                serial, token);
    }

    /** 从 JWT 里取 user_name（服务端要的 userName 来自 customer.id，这里是备选） */
    public static String jwtUserName(String token) {
        try {
            String[] parts = token.split("\\.");
            if (parts.length < 2) return "";
            String p = parts[1].replace('-', '+').replace('_', '/');
            while (p.length() % 4 != 0) p += "=";
            String json = new String(Base64.getDecoder().decode(p), StandardCharsets.UTF_8);
            JSONObject o = new JSONObject(json);
            String[] keys = {"user_name", "username", "userName", "sub", "loginName"};
            for (String k : keys) {
                if (o.has(k) && o.optString(k).length() > 0) return o.optString(k);
            }
        } catch (Exception ignored) {
        }
        return "";
    }

    /** 候选 userName：customer.id → JWT user_name 逗号前段 → JWT 原值 → 手机号 */
    public static java.util.List<String> userNameCandidates(String dataJson, String jwtUserName, String phone) {
        java.util.List<String> out = new java.util.ArrayList<>();
        if (dataJson != null && dataJson.length() > 0) {
            try {
                JSONObject o = new JSONObject(dataJson);
                JSONObject c = o.optJSONObject("customer");
                if (c != null && c.has("id")) {
                    String id = c.optString("id").trim();
                    if (id.length() > 0 && !out.contains(id)) out.add(id);
                }
            } catch (Exception ignored) {
            }
        }
        if (jwtUserName != null && jwtUserName.length() > 0) {
            String head = jwtUserName.split(",")[0].trim();
            if (head.length() > 0 && !out.contains(head)) out.add(head);
            if (!out.contains(jwtUserName)) out.add(jwtUserName);
        }
        if (phone != null && phone.length() > 0 && !out.contains(phone)) out.add(phone);
        return out;
    }

    /** 从响应里取出 KEY_DATA 原文并解析 */
    public static KeyDer keyDataFrom(Api.Resp r) {
        if (!r.ok) throw new RuntimeException("取 KEY_DATA 失败: " + r.code + " " + r.message);
        String raw = r.data;
        if (raw.startsWith("{")) {
            try {
                JSONObject o = new JSONObject(raw);
                if (o.has("keyData")) raw = o.optString("keyData");
                else if (o.has("KEY_DATA")) raw = o.optString("KEY_DATA");
            } catch (Exception ignored) {
            }
        }
        raw = raw.replaceAll("^\"|\"$", "");
        return KeyDer.parseB64(raw);
    }
}
