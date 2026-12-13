package com.netal.key;

import java.io.ByteArrayOutputStream;
import java.util.ArrayList;
import java.util.List;

/** TBOE 分片帧（8 字节头）—— 对齐鸿蒙版 core/Tboe.ets */
public class Tboe {
    /**
     * ★【2026-10-28 22:0x】这里原来写成 fff1 —— 那是特征值，别拿它当服务。
     * 鸿蒙端 Ble.ets：SVC_UUID = 0000FFF0-…，FFF1=notify、FFF2=write。
     * 错误导致 getService(fff1) 永远返回 null → 日志里一直「没有 FFF1 服务，可能连错设备」，
     * 其实车就那台（HOZON_KEY_00000 @ AA:BB:CC:DD:EE:02），是服务找错了。
     */
    public static final String SERVICE_UUID = "0000fff0-0000-1000-8000-00805f9b34fb";
    public static final String NOTIFY_UUID  = "0000fff1-0000-1000-8000-00805f9b34fb";
    public static final String WRITE_UUID   = "0000fff2-0000-1000-8000-00805f9b34fb";
    public static final String CCCD_UUID    = "00002902-0000-1000-8000-00805f9b34fb";
    public static final int WANT_MTU = 247;
    public static final int HEADER = 8;
    public static final int OVERHEAD = 11;

    public static class Frame {
        public int dir, msgId, total, index, rid;
        public boolean isResponse, multi;
        public byte[] payload;
    }

    public static List<byte[]> build(int msgId, int rid, byte[] payload, boolean isResponse, int mtu) {
        int chunk = Math.max(1, mtu - OVERHEAD);
        int total = payload.length == 0 ? 1 : (payload.length + chunk - 1) / chunk;
        List<byte[]> out = new ArrayList<>();
        for (int i = 0; i < total; i++) {
            int off = i * chunk;
            int end = Math.min(off + chunk, payload.length);
            int len = end - off;
            byte[] f = new byte[HEADER + len];
            f[0] = 0x00;
            int flags = (isResponse ? 0x40 : 0) | (total > 1 ? 0x80 : 0) | (msgId & 0x1f);
            f[1] = (byte) flags;
            f[2] = (byte) (total > 1 ? total : 0);
            f[3] = (byte) (total > 1 ? i : 0);
            f[4] = (byte) (rid & 0xff);
            f[5] = (byte) ((rid >> 8) & 0xff);
            f[6] = (byte) (len & 0xff);
            f[7] = (byte) ((len >> 8) & 0xff);
            System.arraycopy(payload, off, f, HEADER, len);
            out.add(f);
        }
        return out;
    }

    /** 解析一帧；不是合法帧返回 null */
    public static Frame parse(byte[] buf) {
        if (buf == null || buf.length < HEADER) return null;
        int dir = buf[0] & 0xff;
        if (dir != 0x00 && dir != 0x01) return null;
        int flags = buf[1] & 0xff;
        int len = (buf[6] & 0xff) | ((buf[7] & 0xff) << 8);
        if (HEADER + len > buf.length) return null;
        Frame f = new Frame();
        f.dir = dir;
        f.isResponse = (flags & 0x40) != 0;
        f.multi = (flags & 0x80) != 0;
        f.msgId = flags & 0x1f;
        f.total = buf[2] & 0xff;
        f.index = buf[3] & 0xff;
        f.rid = (buf[4] & 0xff) | ((buf[5] & 0xff) << 8);
        f.payload = new byte[len];
        System.arraycopy(buf, HEADER, f.payload, 0, len);
        return f;
    }

    /** 多包拼装 */
    public static class Assembler {
        private byte[][] parts;
        private int expect = 0;
        private int rid = -1;
        private int msgId = -1;

        public byte[] feed(Frame f) {
            if (!f.multi) { reset(); return f.payload; }
            if (expect != f.total || rid != f.rid || msgId != f.msgId) {
                reset();
                expect = f.total; rid = f.rid; msgId = f.msgId;
                parts = new byte[expect][];
            }
            parts[f.index] = f.payload;
            int got = 0;
            for (int i = 0; i < expect; i++) if (parts[i] != null) got++;
            if (got < expect) return null;
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            for (int i = 0; i < expect; i++) out.write(parts[i], 0, parts[i].length);
            reset();
            return out.toByteArray();
        }

        private void reset() { parts = null; expect = 0; rid = -1; msgId = -1; }
    }
}
