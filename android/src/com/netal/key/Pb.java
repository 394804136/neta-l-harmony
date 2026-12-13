package com.netal.key;

import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;

/** protobuf 手写编解码 —— 对齐鸿蒙版 core/Pb.ets */
public class Pb {
    public static class Writer {
        private final ByteArrayOutputStream out = new ByteArrayOutputStream();

        public Writer varint(long v) {
            if (v < 0) { v = v & 0xFFFFFFFFL; }
            while (v > 127) { out.write((int) (v & 127) | 128); v >>>= 7; }
            out.write((int) v);
            return this;
        }

        public Writer tag(int field, int wire) { return varint(field * 8 + wire); }

        public Writer uint(int field, long v) { return tag(field, 0).varint(v); }

        public Writer raw(int field, byte[] b) {
            if (b == null || b.length == 0) return this;
            tag(field, 2).varint(b.length);
            out.write(b, 0, b.length);
            return this;
        }

        public Writer str(int field, String s) {
            if (s == null || s.isEmpty()) return this;
            return raw(field, s.getBytes(StandardCharsets.UTF_8));
        }

        public byte[] done() { return out.toByteArray(); }
    }

    public static class Field {
        public int field; public int wire; public long num; public byte[] bytes;
    }

    /** 读取整段 protobuf，按字段回调 */
    public static List<Field> fields(byte[] data) {
        List<Field> list = new ArrayList<>();
        int pos = 0;
        while (pos < data.length) {
            long key = 0; int shift = 0;
            while (true) {
                int b = data[pos++] & 0xff;
                key += (long) (b & 127) << shift;
                if ((b & 128) == 0) break;
                shift += 7;
                if (shift > 63) return list;
            }
            Field f = new Field();
            f.field = (int) (key >>> 3);
            f.wire = (int) (key & 7);
            if (f.wire == 0) {
                long r = 0; int sh = 0;
                while (true) {
                    int b = data[pos++] & 0xff;
                    r += (long) (b & 127) << sh;
                    if ((b & 128) == 0) break;
                    sh += 7;
                    if (pos >= data.length) break;
                }
                f.num = r;
                f.bytes = new byte[0];
            } else if (f.wire == 2) {
                long len = 0; int sh = 0;
                while (true) {
                    int b = data[pos++] & 0xff;
                    len += (long) (b & 127) << sh;
                    if ((b & 128) == 0) break;
                    sh += 7;
                }
                int n = (int) len;
                if (pos + n > data.length) n = data.length - pos;
                f.bytes = new byte[n];
                System.arraycopy(data, pos, f.bytes, 0, n);
                pos += n;
                f.num = n;
            } else if (f.wire == 5) {
                f.bytes = new byte[4];
                System.arraycopy(data, pos, f.bytes, 0, Math.min(4, data.length - pos));
                pos += 4;
            } else if (f.wire == 1) {
                f.bytes = new byte[8];
                System.arraycopy(data, pos, f.bytes, 0, Math.min(8, data.length - pos));
                pos += 8;
            } else {
                break;
            }
            list.add(f);
        }
        return list;
    }

    public static String utf8(byte[] b) { return new String(b, StandardCharsets.UTF_8); }
}
