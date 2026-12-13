package com.netal.key;

import java.security.KeyFactory;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.MessageDigest;
import java.security.PrivateKey;
import java.security.PublicKey;
import java.security.Signature;
import java.security.spec.ECGenParameterSpec;
import java.security.spec.PKCS8EncodedKeySpec;
import java.security.spec.X509EncodedKeySpec;
import java.util.Arrays;
import java.util.Base64;

/**
 * 设备密钥（EC P-256）—— 对齐鸿蒙版 core/Key.ets
 *
 * Android 侧 sign() 输出的就是 ASN.1 DER 签名（SHA256withECDSA）
 *   pubDer = publicKey.getEncoded()  → X.509 SubjectPublicKeyInfo（91 B）
 *   priDer = privateKey.getEncoded() → PKCS#8（标准 67 B）
 *
 * ★【2026-10-28 22:2x】鸿蒙端存的私钥是 **51 B 精简编码**（日志：私钥 51B / 公钥 91B），
 * 安卓标准 PKCS#8 是 67 B，直接 load 必失败 → 鸿蒙备份恢复到安卓后能解出钥匙但签不了名。
 *
 * ★ 第一次的修法（ECPrivateKeySpec + 公钥参数重建）在小米5s 上翻车：
 *   `To generate a key pair in Android Keystore, use KeyPairGenerator initialized with
 *    android.security.keystore.KeyGenParameterSpec`
 *   —— 那台机器的 KeyFactory 落到了 AndroidKeyStore provider，不吃 ECPrivateKeySpec。
 * 现在改成：**把 32 字节标量重新包成标准 PKCS#8 DER（带 prime256v1 OID）**，
 * 仍走 PKCS8EncodedKeySpec —— 和生成密钥时同一种格式，任何 provider 都吃。
 * 本地 JDK 实测：自建 DER 与系统生成的 67B 逐字节相同。
 * 重建后依然要做「签一段 + 原公钥验签」自检，验不过绝不当成功。
 */
public class DevKey {
    private PrivateKey pri;
    public byte[] pubDer;
    public byte[] priDer;
    /** 上次 load 的结果说明（给日志用） */
    public static String lastNote = "";

    private static final String[] PROVIDERS = {null, "BC", "AndroidOpenSSL", "Conscrypt"};

    public static DevKey generate() {
        try {
            KeyPairGenerator g = KeyPairGenerator.getInstance("EC");
            g.initialize(new ECGenParameterSpec("secp256r1"));
            KeyPair kp = g.generateKeyPair();
            DevKey k = new DevKey();
            k.pri = kp.getPrivate();
            k.pubDer = kp.getPublic().getEncoded();
            k.priDer = kp.getPrivate().getEncoded();
            return k;
        } catch (Exception e) {
            throw new RuntimeException("生成 P-256 密钥失败: " + e.getMessage());
        }
    }

    public static DevKey load(String priB64, String pubB64) {
        lastNote = "";
        if (priB64 == null || priB64.isEmpty()) {
            lastNote = "私钥为空";
            return null;
        }
        byte[] pri;
        byte[] pub = new byte[0];
        try {
            pri = Base64.getDecoder().decode(priB64);
        } catch (Exception e) {
            lastNote = "私钥 base64 解码失败";
            return null;
        }
        try {
            if (pubB64 != null && !pubB64.isEmpty()) pub = Base64.getDecoder().decode(pubB64);
        } catch (Exception ignored) {
        }

        // ① 标准 PKCS#8（本机自己生成的 67B）
        PrivateKey p = makePrivate(pri);
        String how = "标准 PKCS#8（" + pri.length + "B）";
        byte[] keep = pri;

        // ② 精简编码（鸿蒙 51B）→ 抠 32B 标量，重新包成标准 PKCS#8
        if (p == null) {
            byte[] scalar = extractScalar(pri);
            if (scalar == null) {
                lastNote = "私钥 " + pri.length + "B 既不是 PKCS#8，也抠不出 32B 标量";
                return null;
            }
            byte[] wrapped = buildPkcs8(scalar);
            p = makePrivate(wrapped);
            if (p == null) {
                lastNote = "私钥 " + pri.length + "B 是精简编码，重打包成 PKCS#8（" + wrapped.length + "B）仍加载失败";
                return null;
            }
            keep = wrapped;
            how = "精简编码（" + pri.length + "B）按 P-256 重打包成 PKCS#8";
        }

        DevKey k = new DevKey();
        k.pri = p;
        k.priDer = keep;
        k.pubDer = pub;
        if (!selfCheck(k)) {
            lastNote = how + "，但签名和公钥对不上（私钥公钥不是一对）";
            return null;
        }
        lastNote = how;
        return k;
    }

    /** 依次用默认/BC/AndroidOpenSSL/Conscrypt 的 EC KeyFactory 加载 PKCS#8 */
    private static PrivateKey makePrivate(byte[] der) {
        for (String prov : PROVIDERS) {
            try {
                KeyFactory kf = prov == null ? KeyFactory.getInstance("EC") : KeyFactory.getInstance("EC", prov);
                PrivateKey k = kf.generatePrivate(new PKCS8EncodedKeySpec(der));
                if (k != null) return k;
            } catch (Throwable ignored) {
            }
        }
        return null;
    }

    private static PublicKey makePublic(byte[] der) {
        for (String prov : PROVIDERS) {
            try {
                KeyFactory kf = prov == null ? KeyFactory.getInstance("EC") : KeyFactory.getInstance("EC", prov);
                PublicKey k = kf.generatePublic(new X509EncodedKeySpec(der));
                if (k != null) return k;
            } catch (Throwable ignored) {
            }
        }
        return null;
    }

    /** 从各种编码里抠出 32 字节私钥标量 */
    private static byte[] extractScalar(byte[] d) {
        if (d == null) return null;
        if (d.length == 32) return Arrays.copyOf(d, 32);
        for (int i = 0; i + 34 <= d.length; i++) {           // OCTET STRING 04 20 <32>
            if ((d[i] & 0xff) == 0x04 && (d[i + 1] & 0xff) == 0x20) {
                return Arrays.copyOfRange(d, i + 2, i + 34);
            }
        }
        for (int i = 0; i + 35 <= d.length; i++) {           // INTEGER 编码 04 21 00 <32>
            if ((d[i] & 0xff) == 0x04 && (d[i + 1] & 0xff) == 0x21 && (d[i + 2] & 0xff) == 0x00) {
                return Arrays.copyOfRange(d, i + 3, i + 35);
            }
        }
        if (d.length > 32 && d.length <= 96) {               // 精简编码里标量总在末尾
            return Arrays.copyOfRange(d, d.length - 32, d.length);
        }
        return null;
    }

    // ───────── DER 组包（标准 PKCS#8 + prime256v1） ─────────

    private static byte[] derLen(int len) {
        if (len < 0x80) return new byte[]{(byte) len};
        if (len < 0x100) return new byte[]{(byte) 0x81, (byte) len};
        return new byte[]{(byte) 0x82, (byte) (len >> 8), (byte) len};
    }

    private static byte[] derSeq(byte[] content) {
        return concat(new byte[]{0x30}, derLen(content.length), content);
    }

    private static byte[] derOctet(byte[] v) {
        return concat(new byte[]{0x04}, derLen(v.length), v);
    }

    private static byte[] concat(byte[]... arrs) {
        int n = 0;
        for (byte[] a : arrs) n += a.length;
        byte[] r = new byte[n];
        int o = 0;
        for (byte[] a : arrs) {
            System.arraycopy(a, 0, r, o, a.length);
            o += a.length;
        }
        return r;
    }

    /** PKCS#8 = SEQUENCE{ INTEGER 0, SEQUENCE{OID ecPublicKey, OID prime256v1}, OCTET STRING{ SEC1 } } */
    static byte[] buildPkcs8(byte[] scalar32) {
        byte[] oidEcPub = new byte[]{0x06, 0x07, 0x2a, (byte) 0x86, 0x48, (byte) 0xce, 0x3d, 0x02, 0x01};
        byte[] oidP256 = new byte[]{0x06, 0x08, 0x2a, (byte) 0x86, 0x48, (byte) 0xce, 0x3d, 0x03, 0x01, 0x07};
        byte[] algId = derSeq(concat(oidEcPub, oidP256));
        byte[] sec1 = derSeq(concat(new byte[]{0x02, 0x01, 0x01}, derOctet(scalar32)));
        return derSeq(concat(new byte[]{0x02, 0x01, 0x00}, algId, derOctet(sec1)));
    }

    /** 签一段固定数据，用公钥验一遍；验不过说明私钥和公钥不是一对 */
    private static boolean selfCheck(DevKey k) {
        if (k.pubDer == null || k.pubDer.length == 0) return true;   // 没有公钥没法验，先放过
        try {
            byte[] msg = "neta-self-check".getBytes("UTF-8");
            Signature s = Signature.getInstance("SHA256withECDSA");
            s.initSign(k.pri);
            s.update(msg);
            byte[] sig = s.sign();
            PublicKey pub = makePublic(k.pubDer);
            if (pub == null) return true;      // 公钥加载不了（少见），不因此否定私钥
            Signature v = Signature.getInstance("SHA256withECDSA");
            v.initVerify(pub);
            v.update(msg);
            return v.verify(sig);
        } catch (Exception e) {
            return false;
        }
    }

    public String pubB64() { return Base64.getEncoder().encodeToString(pubDer); }
    public String priB64() { return Base64.getEncoder().encodeToString(priDer); }

    /** SHA256withECDSA → DER 签名 */
    public byte[] sign(byte[] data) {
        try {
            Signature s = Signature.getInstance("SHA256withECDSA");
            s.initSign(pri);
            s.update(data);
            return s.sign();
        } catch (Exception e) {
            throw new RuntimeException("签名失败: " + e.getMessage());
        }
    }

    /** 公钥指纹（sha256 前 16 位 hex），用于和钥匙里的 mobilePubkey 比对 */
    public String fingerprint() {
        try {
            MessageDigest md = MessageDigest.getInstance("SHA-256");
            byte[] d = md.digest(pubDer);
            StringBuilder sb = new StringBuilder();
            for (int i = 0; i < 8; i++) sb.append(String.format("%02x", d[i]));
            return sb.toString();
        } catch (Exception e) {
            return "";
        }
    }
}
