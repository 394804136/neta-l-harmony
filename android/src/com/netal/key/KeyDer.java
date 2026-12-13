package com.netal.key;

import java.nio.charset.StandardCharsets;
import java.util.Base64;

/** KEY_DATA 解析（ASN.1 DER，base64 包裹）+ protobuf 兜底 —— 对齐鸿蒙版 core/KeyData.ets */
public class KeyDer {
    public String keyID = "";
    public int keyVersion = 0;
    public String type = "";
    public String seid = "";
    public String mobilePubkey = "";
    public String vehiclePubkey = "";
    public int offlineCount = 0;
    public String perm = "";
    public String startTime = "";
    public String endTime = "";
    public String raw = "";

    private static class Cur {
        byte[] b; int p = 0;
        Cur(byte[] b) { this.b = b; }
        int tag() { return b[p++] & 0xff; }
        int len() {
            int l = b[p++] & 0xff;
            if ((l & 0x80) != 0) {
                int n = l & 0x7f; l = 0;
                for (int i = 0; i < n; i++) l = l * 256 + (b[p++] & 0xff);
            }
            return l;
        }
        byte[] bytes(int n) {
            byte[] o = new byte[n];
            System.arraycopy(b, p, o, 0, n);
            p += n;
            return o;
        }
        String str() {
            int t = tag(); int n = len(); byte[] v = bytes(n);
            if (t == 0x0c || t == 0x13 || t == 0x16) return new String(v, StandardCharsets.UTF_8);
            return "";
        }
        long uint() {
            tag(); int n = len(); byte[] v = bytes(n);
            long r = 0;
            for (byte x : v) r = r * 256 + (x & 0xff);
            return r;
        }
    }

    public static KeyDer parseB64(String b64) {
        byte[] bytes = Base64.getDecoder().decode(b64);
        if (bytes.length > 4 && (bytes[0] & 0xff) == 0x30) return parseDer(bytes, b64);
        return parsePb(bytes, b64);
    }

    private static KeyDer parseDer(byte[] bytes, String b64) {
        Cur c = new Cur(bytes);
        if (c.tag() != 0x30) throw new RuntimeException("KEY_DATA 不是 DER SEQUENCE");
        c.len();
        c.uint();
        if (c.tag() != 0x30) throw new RuntimeException("KEY_DATA 缺少载荷 SEQUENCE");
        int plen = c.len();
        Cur p = new Cur(c.bytes(plen));
        KeyDer k = new KeyDer();
        k.raw = b64;
        k.keyID = p.str();
        k.keyVersion = (int) p.uint();
        k.type = p.str();
        k.startTime = p.str();
        k.endTime = p.str();
        k.offlineCount = (int) p.uint();
        k.perm = p.str();
        k.seid = p.str();
        k.mobilePubkey = p.str();
        k.vehiclePubkey = p.str();
        if (k.keyID.isEmpty()) throw new RuntimeException("KEY_DATA 缺 keyID（DER）");
        return k;
    }

    private static KeyDer parsePb(byte[] bytes, String b64) {
        KeyDer k = new KeyDer();
        k.raw = b64;
        byte[] item = null;
        for (Pb.Field f : Pb.fields(bytes)) {
            if (f.field == 1 && f.wire == 2) item = f.bytes;
        }
        if (item == null) throw new RuntimeException("KEY_DATA 缺少 KeyItem");
        for (Pb.Field f : Pb.fields(item)) {
            if (f.field == 0 && f.wire == 2) k.keyID = Pb.utf8(f.bytes);
            else if (f.field == 1 && f.wire == 0) k.keyVersion = (int) f.num;
            else if (f.field == 2 && f.wire == 2) k.type = Pb.utf8(f.bytes);
            else if (f.field == 3 && f.wire == 2) k.startTime = Pb.utf8(f.bytes);
            else if (f.field == 4 && f.wire == 2) k.endTime = Pb.utf8(f.bytes);
            else if (f.field == 5 && f.wire == 0) k.offlineCount = (int) f.num;
            else if (f.field == 6 && f.wire == 2) k.perm = Pb.utf8(f.bytes);
            else if (f.field == 7 && f.wire == 2) k.seid = Pb.utf8(f.bytes);
            else if (f.field == 8 && f.wire == 2) k.vehiclePubkey = Pb.utf8(f.bytes);
        }
        if (k.keyID.isEmpty()) throw new RuntimeException("KEY_DATA 缺 keyID");
        return k;
    }
}
