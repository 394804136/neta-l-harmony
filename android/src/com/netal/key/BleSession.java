package com.netal.key;

import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothDevice;
import android.bluetooth.BluetoothGatt;
import android.bluetooth.BluetoothGattCallback;
import android.bluetooth.BluetoothGattCharacteristic;
import android.bluetooth.BluetoothGattDescriptor;
import android.bluetooth.BluetoothGattService;
import android.bluetooth.BluetoothManager;
import android.bluetooth.BluetoothProfile;
import android.bluetooth.le.BluetoothLeScanner;
import android.bluetooth.le.ScanCallback;
import android.bluetooth.le.ScanResult;
import android.bluetooth.le.ScanSettings;
import android.content.Context;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;

import java.nio.charset.StandardCharsets;
import java.util.ArrayDeque;
import java.util.Base64;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;

/**
 * 蓝牙会话 —— 移植自鸿蒙版 core/Ble.ets + core/Session.ets
 *
 * 协议要点（全部为真车实测所得，改一行就可能被车端拒绝）：
 *   · 服务 FFF1：通知特征 FFF1 / 写特征 FFF2（两个不同特征，不是单特征复用）
 *   · 8 字节帧头，msgId：0=握手 1=车况查询 2=车端挑战码推送/近场车控 4=钥匙同步
 *   · 握手体 {1:29, 2:时间戳, 3:挑战码, 4:MD5(keyID+挑战码), 5:deviceId} = 81 字节
 *   · 握手外层 {1:握手体, 2:base64(ECDSA-DER 签名)}
 *   · 车控内层 {1:1, 2:时间戳, 3:参数, 4:MD5(keyID)}，参数 = allDoorsLock<<2（解锁 4 / 锁车 12）
 */
public class BleSession {
    public interface Listener {
        void onLog(String s);
        void onState(String s, boolean connected);
        void onAck(String summary);
        void onLock(boolean locked, String why);
        /** 扫描到的车（供「附近的蓝牙设备」列表用） */
        default void onDevice(String name, String mac, int rssi) { }
        /** 每次读到 RSSI（自动解锁引擎用） */
        default void onRssi(int rssi) { }
    }

    private static final UUID SVC = UUID.fromString(Tboe.SERVICE_UUID);
    private static final UUID NOTIFY = UUID.fromString(Tboe.NOTIFY_UUID);
    private static final UUID WRITE = UUID.fromString(Tboe.WRITE_UUID);
    private static final UUID CCCD = UUID.fromString(Tboe.CCCD_UUID);

    private final Context ctx;
    private final Listener cb;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService pool = Executors.newSingleThreadExecutor();
    private final Map<Integer, CountDownLatch> waiting = new HashMap<>();
    private final Map<Integer, byte[]> answers = new HashMap<>();
    private final ArrayDeque<byte[]> writeQueue = new ArrayDeque<>();
    private final Tboe.Assembler asm = new Tboe.Assembler();

    private BluetoothGatt gatt;
    private BluetoothGattCharacteristic writeChar;
    private BluetoothLeScanner scanner;

    private DevKey devKey;
    private KeyDer key;
    private String deviceId = "";
    private volatile boolean connected = false;
    private volatile boolean authorized = false;
    /**
     * 「连上但没有 FFF1 服务」的地址黑名单（地址 → 到期时间）。
     * ★【2026-10-28 21:5x】日志实测：一分钟内 7 次 `直连 AA:BB:CC:DD:EE:02 … 没有 FFF1 服务`，
     * 说明选中的根本不是车（按名字/随便命中），而且失败的地址会被反复重试、还写进了 carMac。
     */
    private final java.util.HashMap<String, Long> badMacs = new java.util.HashMap<>();
    private static final long BAD_MAC_TTL = 10 * 60 * 1000L;

    private boolean isBad(String mac) {
        if (mac == null) return false;
        Long t = badMacs.get(mac);
        if (t == null) return false;
        if (System.currentTimeMillis() > t) { badMacs.remove(mac); return false; }
        return true;
    }

    private void markBad(String mac, String why) {
        markBad(mac, why, BAD_MAC_TTL);
    }

    /**
     * @param ttlMs 拉黑时长。结构性不符（没有 FFF 通道/特征值能力不对）用 10 分钟；
     *              偶发失败（订阅被拒，可能是车端忙/别的手机占着）只用 3 分钟，
     *              免得一次瞬时失败把真车锁在外面。
     */
    private void markBad(String mac, String why, long ttlMs) {
        if (mac == null || mac.isEmpty()) return;
        if (ttlMs == 0) ttlMs = BAD_MAC_TTL;
        badMacs.put(mac, System.currentTimeMillis() + ttlMs);
        log("屏蔽 " + mac + " " + (ttlMs / 60000) + " 分钟（" + why + "）");
        // 之前记错的车地址要一并清掉，否则小部件/KeyService 还会照着它直连失败
        if (mac.equalsIgnoreCase(Store.str("carMac", ""))) {
            Store.setStr("carMac", "");
            log("carMac 已清除（原来是错设备），下次改按广播里的 FFF1 扫");
        }
    }

    /** 当前 carMac 是否被判定为错设备 */
    public boolean isCarMacBad() { return isBad(targetMac); }
    private boolean keySynced = false;
    private volatile int mtu = 23;
    private int ridCounter = 1;
    private volatile String challenge = "";
    private volatile long lastRxAt = 0;
    private boolean writeBusy = false;
    private final StringBuilder notifBuf = new StringBuilder();

    public BleSession(Context ctx, Listener cb) {
        this.ctx = ctx;
        this.cb = cb;
    }

    private void log(String s) { cb.onLog(s); }

    // ───────────────────────── 扫描 / 连接 ─────────────────────────

    public void scanAndConnect(int seconds) {
        BluetoothManager bm = (BluetoothManager) ctx.getSystemService(Context.BLUETOOTH_SERVICE);
        if (bm == null) { log("没有蓝牙服务"); return; }
        BluetoothAdapter ad = bm.getAdapter();
        if (ad == null || !ad.isEnabled()) { log("蓝牙未开启"); return; }
        scanner = ad.getBluetoothLeScanner();
        if (scanner == null) { log("拿不到扫描器"); return; }
        ScanSettings st = new ScanSettings.Builder()
                .setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build();
        log("开始扫描（" + seconds + " 秒，找 HOZON_KEY*）…");
        main.postDelayed(() -> stopScan(), seconds * 1000L);
        scanner.startScan(null, st, scanCb);
    }

    public interface ScanRoundCb {
        /** name/mac/rssi；没找到车时 mac 为空 */
        void onResult(String name, String mac, int rssi);
    }

    private ScanRoundCb roundCb;
    private String bestName, bestMac;
    /** 广播里直接带 FFF0/FFF1/FFF2 的强命中（比“名字像车”可靠） */
    private String bestStrongName, bestStrongMac;
    /** 名字里带 HOZON_KEY 的车（最强命中） */
    private String bestKeyName, bestKeyMac;
    private int bestKeyRssi = -127;
    private int bestStrongRssi = -127;
    private int bestRssi = -127;

    /** 扫一轮（ms 毫秒），结束时回调信号最强的目标车；不自动连接（由 AutoUnlock 决定） */
    public void scanRound(int ms, boolean lowPower, ScanRoundCb cb) {
        BluetoothManager bm = (BluetoothManager) ctx.getSystemService(Context.BLUETOOTH_SERVICE);
        if (bm == null || bm.getAdapter() == null || !bm.getAdapter().isEnabled()) { cb.onResult(null, null, 0); return; }
        scanner = bm.getAdapter().getBluetoothLeScanner();
        if (scanner == null) { cb.onResult(null, null, 0); return; }
        roundCb = cb;
        bestMac = null; bestName = null; bestRssi = -127;
        bestStrongMac = null; bestStrongName = null; bestStrongRssi = -127;
        bestKeyMac = null; bestKeyName = null; bestKeyRssi = -127;
        ScanSettings st = new ScanSettings.Builder()
                .setScanMode(lowPower ? ScanSettings.SCAN_MODE_LOW_POWER : ScanSettings.SCAN_MODE_LOW_LATENCY)
                .build();
        scanner.startScan(null, st, roundScanCb);
        main.postDelayed(() -> {
            try { if (scanner != null) scanner.stopScan(roundScanCb); } catch (Exception ignored) { }
            ScanRoundCb c = roundCb;
            roundCb = null;
            // 强命中（广播里就有 FFF0/FFF1/FFF2）优先
            if (c != null) {
                if (bestKeyMac != null) c.onResult(bestKeyName, bestKeyMac, bestKeyRssi);
                else if (bestStrongMac != null) c.onResult(bestStrongName, bestStrongMac, bestStrongRssi);
                else c.onResult(bestName, bestMac, bestRssi);
            }
        }, ms);
    }

    private final ScanCallback roundScanCb = new ScanCallback() {
        @Override public void onScanResult(int type, ScanResult r) {
            BluetoothDevice d = r.getDevice();
            String name = d.getName();
            if (name == null) name = "";
            String lower = name.toLowerCase();
            boolean nameHit = lower.contains("hozon") || lower.contains("neta") || lower.contains("heta") || lower.contains("hozon_key");
            boolean uuidHit = false;
            if (r.getScanRecord() != null) {
                java.util.List<android.os.ParcelUuid> us = r.getScanRecord().getServiceUuids();
                if (us != null) {
                    for (android.os.ParcelUuid u : us) {
                        String us2 = u.toString().toLowerCase();
                        if (us2.contains("fff0") || us2.contains("fff1") || us2.contains("fff2")) { uuidHit = true; break; }
                    }
                }
            }
            boolean hit = nameHit || uuidHit;
            String addr = d.getAddress();
            cb.onDevice(name.isEmpty() ? addr : name, addr, r.getRssi());
            if (isBad(addr)) return;          // 连过但没 FFF1 的地址，10 分钟内不再选它
            if (!hit) return;
            // 广播里带 FFF0/FFF1/FFF2 的强命中，优先于“名字像车”的弱命中
            if (lower.contains("hozon_key")) {          // 车钥匙通道的最强标识
                if (r.getRssi() > bestKeyRssi) {
                    bestKeyRssi = r.getRssi();
                    bestKeyMac = addr;
                    bestKeyName = name.isEmpty() ? addr : name;
                }
                return;
            }
            if (uuidHit) {
                if (r.getRssi() > bestStrongRssi) {
                    bestStrongRssi = r.getRssi();
                    bestStrongMac = addr;
                    bestStrongName = name.isEmpty() ? addr : name;
                }
                return;
            }
            if (r.getRssi() > bestRssi) {
                bestRssi = r.getRssi();
                bestMac = addr;
                bestName = name.isEmpty() ? bestMac : name;
            }
        }
    };

    /** 只读一次 RSSI（触发 onReadRemoteRssi 回调） */
    public void requestRssi() {
        try { if (gatt != null) gatt.readRemoteRssi(); } catch (Exception ignored) { }
    }

    /** 最后一次收到车端任意数据的时间（判断车端是否静默） */
    public long lastRx() { return lastRxAt; }

    /** 订阅/写特征失败（2900099 等）——用于车端拒接冷却 */
    public boolean hadLinkError() { return linkError; }

    public void clearLinkError() { linkError = false; }

    private volatile boolean linkError = false;

    private final ScanCallback scanCb = new ScanCallback() {
        @Override public void onScanResult(int type, ScanResult r) {
            BluetoothDevice d = r.getDevice();
            String name = d.getName();
            if (name == null) return;
            cb.onDevice(name, d.getAddress(), r.getRssi());
            if (name.startsWith("HOZON_KEY") || name.contains("HOZON")) {
                log("发现车辆蓝牙: " + name + " (" + d.getAddress() + ") RSSI=" + r.getRssi());
                stopScan();
                main.post(() -> connect(d));
            }
        }
        @Override public void onScanFailed(int code) { log("扫描失败 code=" + code); if (code == 1 || code == 2) linkError = true; }
    };

    private void stopScan() {
        try { if (scanner != null) scanner.stopScan(scanCb); } catch (Exception ignored) { }
    }

    public void connectByMac(String mac) {
        BluetoothManager bm = (BluetoothManager) ctx.getSystemService(Context.BLUETOOTH_SERVICE);
        if (bm == null) return;
        BluetoothDevice d = bm.getAdapter().getRemoteDevice(mac);
        connect(d);
    }

    /** 正在建连（防止同一时刻开好几个 GATT，日志里会看到两套 MTU/握手） */
    private volatile boolean connecting = false;

    private void connect(BluetoothDevice d) {
        // ★【2026-10-28 22:2x】22:17 日志里"已连接，发现服务…"同时出现 2~3 次、
        // MTU 协商/握手也重复，说明多个 GATT 连接并存（自动解锁 + 手动连接/补连撞在一起）。
        // 车端只有一个可交互连接，多开会互相踢。这里做单连接保护。
        if (connecting || connected) {
            log("已有连接（connecting=" + connecting + " connected=" + connected + "），忽略 " + d.getAddress() + " 的建连请求");
            return;
        }
        connecting = true;
        targetMac = d.getAddress();
        log("直连 " + d.getAddress() + " …");
        cb.onState("连接中", false);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            gatt = d.connectGatt(ctx, false, gattCb, BluetoothDevice.TRANSPORT_LE);
        } else {
            gatt = d.connectGatt(ctx, false, gattCb);
        }
    }

    private final BluetoothGattCallback gattCb = new BluetoothGattCallback() {
        @Override public void onConnectionStateChange(BluetoothGatt g, int status, int newState) {
          try {
            if (newState == BluetoothProfile.STATE_CONNECTED) {
                connected = true;
                connecting = false;
                log("已连接，发现服务…");
                g.discoverServices();
            } else if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                lastDisconnectStatus = status;
                connected = false;
                connecting = false;
                authorized = false;
                cb.onState("已断开", false);
                log("连接断开 status=" + status);
            }
          } catch (Throwable e) { log("✗ 连接回调异常: " + e); }
        }

        @Override public void onServicesDiscovered(BluetoothGatt g, int status) {
            try {
                handleServices(g, status);
            } catch (Throwable e) {
                log("服务发现异常: " + e);
                linkError = true;
            }
        }

        private void handleServices(BluetoothGatt g, int status) {
            // 先把 GATT 表原样打出来：以后“服务找不到”能直接看车端到底给了什么
            StringBuilder dump = new StringBuilder();
            for (BluetoothGattService s : g.getServices()) {
                dump.append("\n   svc ").append(s.getUuid().toString().toLowerCase());
                for (BluetoothGattCharacteristic ch : s.getCharacteristics()) {
                    dump.append("\n      char ").append(ch.getUuid().toString().toLowerCase())
                        .append(" prop=0x").append(Integer.toHexString(ch.getProperties()));
                }
            }
            log("发现服务 status=" + status + " 共 " + g.getServices().size() + " 个服务" + dump);
            if (status != BluetoothGatt.GATT_SUCCESS) {
                // 服务发现本身失败了（MIUI/老安卓上常见 129/133）：重试一次，别急着判“错设备”
                log("服务发现失败 status=" + status + " → 重试 discoverServices()");
                try { g.discoverServices(); } catch (Exception ignored) { }
                return;
            }
            BluetoothGattService svc = g.getService(SVC);
            if (svc == null) {
                // 兜底：不认服务 UUID，就在所有服务里找带 FFF1(notify)/FFF2(write) 特征值的那一个
                for (BluetoothGattService s : g.getServices()) {
                    if (s.getCharacteristic(NOTIFY) != null && s.getCharacteristic(WRITE) != null) {
                        svc = s;
                        log("服务 UUID 不是 FFF0，改用带 FFF1/FFF2 特征值的服务：" + s.getUuid().toString().toLowerCase());
                        break;
                    }
                }
            }
            if (svc == null) {
                String addr = g.getDevice().getAddress();
                log("设备上没有 FFF0/FFF1/FFF2 通道，可能连错设备：" + addr);
                markBad(addr, "没有 FFF 通道");
                linkError = true;          // 让上层按“拒接”处理并换下一台
                try { g.disconnect(); } catch (Exception ignored) { }
                return;
            }
            BluetoothGattCharacteristic n = svc.getCharacteristic(NOTIFY);
            writeChar = svc.getCharacteristic(WRITE);
            if (n == null || writeChar == null) {
                log("特征缺失 notify=" + (n != null) + " write=" + (writeChar != null));
                markBad(g.getDevice().getAddress(), "缺 FFF1/FFF2 特征");
                linkError = true;
                try { g.disconnect(); } catch (Exception ignored) { }
                return;
            }
            // ★【2026-10-28 22:2x】22:25 日志：先连上 AA:BB:CC:DD:EE:03（3 个服务、fff2 只能
            // write-no-response、多出 fff3/fff4/fff5）→ 订阅被拒 status=1、MTU 26、没有挑战码，
            // 而单连接保护又把真车 AA:BB:CC:DD:EE:02 挡在门外，空挑战码硬发必超时。
            // 真车（HOZON_KEY_00000）的 fff2 是 prop=0xc（write + write-no-response）、fff1 prop=0x10（notify）。
            boolean canNotify = (n.getProperties() & BluetoothGattCharacteristic.PROPERTY_NOTIFY) != 0;
            boolean canWrite = (writeChar.getProperties()
                    & (BluetoothGattCharacteristic.PROPERTY_WRITE
                       | BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE)) != 0;
            if (!canNotify || !canWrite) {
                log("通道能力不对（notify=" + canNotify + " write=" + canWrite
                        + " fff1=0x" + Integer.toHexString(n.getProperties())
                        + " fff2=0x" + Integer.toHexString(writeChar.getProperties())
                        + "），不是车钥匙通道，换下一台");
                markBad(g.getDevice().getAddress(), "FFF 通道能力不符");
                linkError = true;
                try { g.disconnect(); } catch (Exception ignored) { }
                return;
            }
            g.setCharacteristicNotification(n, true);
            BluetoothGattDescriptor d = n.getDescriptor(CCCD);
            if (d != null) {
                d.setValue(BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE);
                g.writeDescriptor(d);
                log("已订阅通知，等车端推挑战码");
            } else {
                g.requestMtu(Tboe.WANT_MTU);
            }
        }

        @Override public void onDescriptorWrite(BluetoothGatt g, BluetoothGattDescriptor d, int status) {
            try {
                if (status != BluetoothGatt.GATT_SUCCESS) {
                    linkError = true;
                    log("订阅通知失败 status=" + status + "（车端拒接的典型码）→ 当错设备，断开换下一台");
                    markBad(g.getDevice().getAddress(), "订阅通知被拒", 3 * 60 * 1000L);
                    try { g.disconnect(); } catch (Exception ignored) { }
                    return;
                }
                g.requestMtu(Tboe.WANT_MTU);
            } catch (Throwable e) { log("✗ 订阅回调异常: " + e); }
        }

        @Override public void onMtuChanged(BluetoothGatt g, int newMtu, int status) {
            try {
                mtu = newMtu > 0 ? newMtu : 23;
                log("MTU 协商=" + mtu);
                cb.onState("已连接", true);
                pool.execute(() -> doHandshake());
            } catch (Throwable e) { log("✗ MTU 回调异常: " + e); }
        }

        @Override public void onReadRemoteRssi(BluetoothGatt g, int rssi, int status) {
            if (status == BluetoothGatt.GATT_SUCCESS) onRssi(rssi);
        }

        @Override public void onCharacteristicWrite(BluetoothGatt g, BluetoothGattCharacteristic c, int status) {
            onCharWrite(c);
        }

        @Override public void onCharacteristicChanged(BluetoothGatt g, BluetoothGattCharacteristic c) {
            try {
                byte[] v = c.getValue();
                if (v != null) onRaw(v);
            } catch (Throwable e) { log("✗ 通知回调异常: " + e); }
        }
    };

    // ───────────────────────── 收帧 ─────────────────────────

    private static String hex(byte[] b) {
        StringBuilder sb = new StringBuilder();
        for (byte x : b) sb.append(String.format("%02x", x & 0xff));
        return sb.toString();
    }

    private void onRaw(byte[] data) {
        try {
            onRaw0(data);
        } catch (Throwable e) {
            log("✗ 收帧异常: " + e);
        }
    }

    private void onRaw0(byte[] data) {
        lastRxAt = System.currentTimeMillis();
        Tboe.Frame f = Tboe.parse(data);
        if (f == null) {
            log("← 非法帧 " + data.length + "B hex=" + hex(data));
            return;
        }
        byte[] payload = asm.feed(f);
        if (payload == null) return;
        if (f.isResponse) {
            synchronized (waiting) {
                CountDownLatch l = waiting.get(f.rid);
                if (l != null) { answers.put(f.rid, payload); l.countDown(); }
            }
            log("← 应答 msgId=" + f.msgId + " rid=" + f.rid + " len=" + payload.length);
            return;
        }
        // 车端主动推送
        log("← 推送 msgId=" + f.msgId + " len=" + payload.length + " hex=" + hex(payload));
        if (f.msgId == 2) {
            String c = challengeFrom(payload);
            if (c.length() > 0) { challenge = c; log("收到挑战码: " + c); }
            return;
        }
        if (f.msgId == 1 || f.msgId == 0) {
            List<Pb.Field> fs = Pb.fields(payload);
            if (!fs.isEmpty() && fs.get(0).wire == 0) {
                int cat = (int) fs.get(0).num;
                if (cat == 8) cb.onLock(true, "车端推送 cat8");
                else if (cat == 9) cb.onLock(false, "车端推送 cat9");
            }
        }
    }

    private boolean isCode(String s) {
        if (s.length() < 6) return false;
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (c < '0' || c > '9') return false;
        }
        return true;
    }

    private String scanDigitRun(byte[] b) {
        String best = "", cur = "";
        for (byte x : b) {
            if (x >= '0' && x <= '9') {
                cur += (char) x;
                if (cur.length() > best.length()) best = cur;
            } else cur = "";
        }
        return (best.length() >= 6 && best.length() <= 16) ? best : "";
    }

    private String challengeFrom(byte[] payload) {
        String code = "";
        List<Pb.Field> fs = Pb.fields(payload);
        for (Pb.Field f : fs) {
            if (f.field == 1 && f.wire == 2) {
                String t = Pb.utf8(f.bytes);
                if (isCode(t)) code = t;
                else {
                    for (Pb.Field g : Pb.fields(f.bytes)) {
                        if (g.field == 1 && g.wire == 2) {
                            String t2 = Pb.utf8(g.bytes);
                            if (isCode(t2)) code = t2;
                        }
                    }
                }
            }
        }
        if (code.isEmpty()) code = scanDigitRun(payload);
        return code;
    }

    // ───────────────────────── 发送 ─────────────────────────

    private int nextRid() {
        ridCounter = (ridCounter + 1) & 0xffff;
        if (ridCounter == 0) ridCounter = 1;
        return ridCounter;
    }

    private void writeNext() {
        synchronized (writeQueue) {
            if (writeBusy) return;
            byte[] f = writeQueue.poll();
            if (f == null) return;
            writeBusy = true;
            BluetoothGattCharacteristic c = writeChar;
            if (c == null || gatt == null) { writeBusy = false; return; }
            c.setValue(f);
            c.setWriteType(BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT);
            gatt.writeCharacteristic(c);
        }
    }

    private void enqueue(byte[] frame) {
        synchronized (writeQueue) { writeQueue.add(frame); }
        main.post(this::writeNext);
        // 简单节流：下一条由 onCharacteristicWrite 触发
    }

    public void onCharWrite(BluetoothGattCharacteristic c) {
        synchronized (writeQueue) { writeBusy = false; }
        main.postDelayed(this::writeNext, 25);
    }

    /** 发一帧并等应答；超时返回空数组 */
    private byte[] send(int msgId, byte[] payload, int timeoutMs) {
        int rid = nextRid();
        CountDownLatch l = new CountDownLatch(1);
        synchronized (waiting) { waiting.put(rid, l); }
        for (byte[] f : Tboe.build(msgId, rid, payload, false, mtu)) enqueue(f);
        boolean got;
        try {
            got = l.await(timeoutMs, TimeUnit.MILLISECONDS);
        } catch (InterruptedException e) {
            got = false;
        }
        byte[] ans;
        synchronized (waiting) {
            waiting.remove(rid);
            ans = answers.remove(rid);
        }
        if (!got || ans == null) return new byte[0];
        return ans;
    }

    // ───────────────────────── 握手 / 车况 / 车控 ─────────────────────────

    private void doHandshake() {
        try {
            doHandshake0();
        } catch (Throwable e) {
            StringBuilder sb = new StringBuilder();
            for (StackTraceElement el : e.getStackTrace()) {
                if (el.getClassName().startsWith("com.netal.key")) sb.append(" | ").append(el);
            }
            log("✗ 握手异常: " + e + sb);
            cb.onState("握手异常", false);
        }
    }

    private void doHandshake0() {
        // ★【2026-10-28 22:1x】闪退根因候选：服务 UUID 修好后握手真的跑起来了，
        // 而这里直接 key.keyID / devKey.sign —— 钥匙原文解析失败(key==null) 或没私钥(devKey==null)
        // 就是 NPE，而且抛在 pool 线程上没人接 → 进程被杀（闪退）。
        if (key == null || devKey == null) {
            log("✗ 本机没有可用钥匙/私钥（key=" + (key == null ? "null" : "有")
                    + " devKey=" + (devKey == null ? "null" : "有") + "），停止握手");
            cb.onState("缺少钥匙", false);
            return;
        }
        // 等挑战码（车端约在订阅后 1 秒内推 msgId 2）
        long t0 = System.currentTimeMillis();
        while (challenge.isEmpty() && System.currentTimeMillis() - t0 < 2500) {
            try { Thread.sleep(100); } catch (InterruptedException ignored) { }
        }
        if (challenge.isEmpty()) {
            log("✗ 2.5 秒内没收到挑战码 → 放弃本次握手（空挑战码发过去必被车端拒，还会占着连接）");
            cb.onState("未收到挑战码", false);
            linkError = true;
            disconnect();
            return;
        }

        long ts = System.currentTimeMillis();
        String md5 = Api.md5HexUpper(key.keyID + challenge);
        log("字段4 = MD5(keyID+" + (challenge.isEmpty() ? "<空>" : challenge) + ") = " + md5);

        // 与鸿蒙版 buildHandshakeBody 完全一致：真车实测 84 字节（含 field6=机型 / field7=256）。
        // 曾经按「81 字节基准」去掉 field6/7，鸿蒙版日志里就是 84 字节，所以这里必须带上。
        String model = android.os.Build.MODEL == null ? "" : android.os.Build.MODEL;
        byte[] body = new Pb.Writer()
                .uint(1, 29).uint(2, ts)
                .str(3, challenge).str(4, md5).str(5, deviceId)
                .str(6, model).uint(7, 256).done();
        log("握手体 " + body.length + " 字节（真车实测 84 · 含机型 " + model + "）");
        byte[] sig = devKey.sign(body);
        byte[] frame = new Pb.Writer().raw(1, body)
                .str(2, Base64.getEncoder().encodeToString(sig)).done();
        log("连接请求 → " + frame.length + " 字节（真车基准 181）");

        byte[] resp = send(0, frame, 6000);
        if (resp.length == 0) {
            log("✗ 车端没有回应答（6 秒超时）→ 断开，下一轮重新挑设备");
            cb.onState("握手无应答", false);
            linkError = true;
            disconnect();
            return;
        }
        log("[ack] 应答 " + resp.length + "B hex=" + hex(resp));

        Ack ack = parseAck(resp);
        if (ack == null) { log("✗ 应答结构未识别为 ACK"); return; }
        log("车端应答字段: " + ack.dump);
        if ((ack.statusCode & 0x1000) == 0) {
            log("✗ 车端拒绝握手 status_code=" + ack.statusCode);
            return;
        }
        authorized = true;
        // 握手通过了才算真的车：解除黑名单并记住，小部件下次直连它
        if (targetMac != null) {
            badMacs.remove(targetMac);
            Store.setStr("carMac", targetMac);
            log("握手通过，记住车辆 MAC：" + targetMac);
        }
        String summary = "验签通过 · 执行态=" + ack.responseData + " · 白名单 v" + ack.whiteListVersion
                + " · 钥匙 v" + ack.keyVersion;
        log("[ack] " + summary);
        cb.onAck(summary);

        syncKeyToCar();
        startPolling();
    }

    private static class Ack {
        long statusCode = -1, whiteListVersion = -1, responseData = -1,
                timestamp = -1, keyVersion = -1, calibrationStatus = -1;
        String dump = "";
        boolean big = false;
    }

    private void absorb(List<Pb.Field> fs, boolean nested, Ack ack, StringBuilder dump) {
        for (Pb.Field f : fs) {
            if (f.wire == 2) {
                if (f.bytes.length > 60) ack.big = true;
                dump.append("#").append(f.field).append("=bytes(").append(f.bytes.length).append(") ");
                if (f.field == 1 && f.bytes.length > 0 && f.bytes.length <= 60) {
                    try { absorb(Pb.fields(f.bytes), true, ack, dump); } catch (Exception ignored) { }
                }
                continue;
            }
            dump.append(nested ? "·" : "").append("#").append(f.field).append('=').append(f.num).append(' ');
            if (f.field == 1) ack.statusCode = f.num;
            else if (f.field == 2) ack.whiteListVersion = f.num;
            else if (f.field == 3) ack.responseData = f.num;
            else if (f.field == 4) ack.timestamp = f.num;
            else if (f.field == 5) ack.keyVersion = f.num;
            else if (f.field == 6) ack.calibrationStatus = f.num;
        }
    }

    private Ack parseAck(byte[] raw) {
        Ack a = new Ack();
        StringBuilder d = new StringBuilder();
        try {
            absorb(Pb.fields(raw), false, a, d);
        } catch (Exception e) {
            log("ACK 解析失败: " + e.getMessage());
            return null;
        }
        a.dump = d.toString().trim();
        if (a.big || a.statusCode < 0) return null;
        return a;
    }

    /** 钥匙同步（msgId 4）：{1:时间戳, 2:KEY_DATA 原文} */
    private void syncKeyToCar() {
        if (keySynced || key.raw == null || key.raw.isEmpty()) return;
        keySynced = true;
        byte[] payload = new Pb.Writer().uint(1, System.currentTimeMillis())
                .str(2, key.raw).done();
        log("[sync] 钥匙同步 msgId=4（" + payload.length + " 字节）");
        byte[] r = send(4, payload, 3000);
        log("[sync] 应答 " + r.length + " 字节" + (r.length == 0 ? "（无应答，继续）" : " hex=" + hex(r)));
    }

    private volatile boolean polling = false;

    private void startPolling() {
        if (polling) return;
        polling = true;
        log("业务轮询已启动（20 秒 / 近车 45 秒）");
        main.post(new Runnable() {
            @Override public void run() {
                if (!polling || !connected) return;
                pool.execute(BleSession.this::sendStatusQuery);
                int gap = (lastRssi >= -80) ? 45000 : 20000;
                main.postDelayed(this, gap);
            }
        });
    }

    private volatile int lastRssi = -127;

    /** 车况查询 msgId 1：inner {1:4095, 2:ts, 3:MD5(keyID)} */
    private void sendStatusQuery() {
        if (!connected || !authorized) return;
        long ts = System.currentTimeMillis();
        String md5 = Api.md5HexUpper(key.keyID);
        byte[] inner = new Pb.Writer().uint(1, 4095).uint(2, ts).str(3, md5).done();
        byte[] sig = devKey.sign(inner);
        byte[] payload = new Pb.Writer().raw(1, inner)
                .str(2, Base64.getEncoder().encodeToString(sig)).done();
        send(1, payload, 5000);
        if (gatt != null) {
            boolean okRead = gatt.readRemoteRssi();
            log("轮询已发（msgId 1，" + payload.length + " 字节）RSSI 读取=" + okRead);
        }
    }

    public void onRssi(int rssi) {
        lastRssi = rssi;
        cb.onState("已连接 " + rssi + "dBm", true);
        cb.onRssi(rssi);
    }

    /** 蓝牙近场解锁/上锁：msgId 2，inner {1:1, 2:ts, 3:参数, 4:MD5(keyID)}，参数 解锁=4 / 锁车=12 */
    public void nearLock(boolean open) {
        nearCtrl(CMD_LOCK, open ? PARAM_UNLOCK : PARAM_LOCK, open ? "解锁" : "锁车");
    }

    /** 后备箱开/关（同一条 msgId 2 帧，参数换 trunkLock<<14） */
    public void nearTrunk(boolean open) {
        nearCtrl(CMD_DOOR, open ? PARAM_TRUNK_OPEN : PARAM_TRUNK_CLOSE, open ? "开后备箱" : "关后备箱");
    }

    // RCCOMMAND 指令类别（ebsp/Ebsp.java:14423）：1=锁车 2=车窗 3=车门/尾门
    public static final int CMD_LOCK = 1;
    public static final int CMD_DOOR = 3;

    public static final long PARAM_UNLOCK = 4L;          // allDoorsLock=1 << 2
    public static final long PARAM_LOCK = 12L;           // allDoorsLock=3 << 2
    // 后备箱用「门动作」编码（官方 Cdo.java case 4）：trunkDoorAction << 28，100=开 101=关 102=停
    public static final long PARAM_TRUNK_OPEN = 100L * 268435456L;
    public static final long PARAM_TRUNK_CLOSE = 101L * 268435456L;
    public static final long PARAM_TRUNK_STOP = 102L * 268435456L;

    /**
     * 近场控制统一入口。
     * 参数位域来自官方 SDK 反编译 p000case/Cdo.java（commandType=2）：
     *   rawParam = defaultLock + (allDoorsLock<<2) + (frontHatchLock<<12) + (trunkLock<<14) + …
     */
    public void nearCtrl(int command, long param, String label) {
        pool.execute(() -> {
            if (!connected || !authorized) { log("链路未就绪（连接=" + connected + " 授权=" + authorized + "）"); return; }
            long ts = System.currentTimeMillis();
            String md5 = Api.md5HexUpper(key.keyID);
            byte[] inner = new Pb.Writer().uint(1, command).uint(2, ts).uint(3, param).str(4, md5).done();
            byte[] sig = devKey.sign(inner);
            byte[] payload = new Pb.Writer().raw(1, inner)
                    .str(2, Base64.getEncoder().encodeToString(sig)).done();
            log("[nearlock] 下发「" + label + "」inner=" + inner.length
                    + " payload=" + payload.length + " command=" + command + " param=" + param + " innerHex=" + hex(inner));
            byte[] r = send(2, payload, 8000);
            log("[nearlock] 车端应答 " + r.length + " 字节" + (r.length > 0 ? " hex=" + hex(r) : ""));
            if (r.length > 0) cb.onLock(param == PARAM_LOCK || param == PARAM_TRUNK_CLOSE, "近场指令应答");
        });
    }

    // ───────────────────────── 生命周期 ─────────────────────────

    public void start(DevKey dk, KeyDer k, String devId) {
        this.devKey = dk; this.key = k; this.deviceId = devId;
    }

    public String targetMac = "";
    public int lastDisconnectStatus = 0;
    public int lastRssiValue() { return lastRssi; }
    public String challengeCode() { return challenge; }
    public boolean isConnected() { return connected; }
    public boolean isAuthorized() { return authorized; }

    public void disconnect() {
        polling = false;
        connecting = false;
        try { if (gatt != null) { gatt.disconnect(); gatt.close(); } } catch (Exception ignored) { }
        gatt = null;
        connected = false;
        authorized = false;
        cb.onState("已断开", false);
    }
}
