package com.netal.key;

import android.os.Handler;
import android.os.Looper;

/**
 * 接近自动解锁引擎（安卓版）—— 移植自鸿蒙 core/AutoUnlock.ets + core/UnlockPolicy.ets
 *
 * 关键认识（鸿蒙版现场取证得出的结论，别自己改）：
 *   · 车端自己看「授权钥匙的连接是否持续在场」来决定弹把手/开门，
 *     BLE 上不需要我们发任何解锁指令（官方 App 离线开锁抓包也是这样）
 *   · 所以本引擎的职责不是"发指令"，而是：找到车 → 保持连接在场 → 信号太弱才断开
 *   · 门锁状态车端不通过 BLE 下发，界面锁态只能用「人离车远近」推断：
 *       3 样本均值 ≥ -72 且持续 3 秒  → 判已解锁
 *       3 样本均值 ≤ -82 且持续 30 秒 → 判已闭锁
 *   · 阈值 -72 / -82 一字不能改（用户明确要求"只治抖动不动阈值"）
 *
 * 时钟参数全部沿用鸿蒙实测值：
 *   minConnectRssi -95（约 15~20 米就建连，制造完整接近过程）
 *   holdRssi -95 / holdTicks 4（短暂掉到 -90 不许主动断链）
 *   armed 采样 4 秒 / 扫描 空闲 1.5s（低功耗）、看到车 1.2s（高占空）
 *   车端拒接（订阅失败/2900099）→ 冷却 10 分钟
 */
public class AutoUnlock {

    public interface Cb {
        void onLog(String tag, String msg);
        void onState(String state, String msg);
        /** 1=已解锁 -1=已闭锁 0=未知（本地推断） */
        void onZone(int lockState, String detail);
        /** 云端兜底解锁（由界面层提供，内部会带冷却） */
        void cloudUnlock();
    }

    // ── 决策参数（对应鸿蒙 defaultConfig）──
    // 界面可调（见 applyThresholds）：不要改回 final
    private static int MIN_CONNECT_RSSI = -95;
    private static int HOLD_RSSI = -95;
    private static int HOLD_TICKS = 4;
    private static int RSSI_SAMPLES = 3;
    private static final int ARMED_POLL_MS = 4000;
    private static final int SCAN_MS_LOW = 1200;      // 空闲：低功耗短扫
    private static final int SCAN_GAP_IDLE = 1500;    // 空闲两轮之间
    private static final int SCAN_MS_NEAR = 900;      // 看到车：高占空
    private static final int SCAN_GAP_NEAR = 1200;
    private static final int MAX_BACKOFF_MS = 60000;
    private static final int COOLDOWN_CAR_MS = 10 * 60000;   // 车端拒接冷却 10 分钟
    private static int ZONE_UNLOCK = -72;
    private static int ZONE_LOCK = -82;

    /** 界面调阈值：改完立即生效（下一个 tick 就用新值） */
    public static void applyThresholds(int unlock, int hold, int ticks, int samples,
                                       int zoneU, int zoneL) {
        // 兜底保护：保持门槛比建连门槛高太多会反复断链重连 → 自动对齐
        int holdFixed = hold;
        if (hold > unlock + 10) {
            holdFixed = Math.max(unlock - 5, -115);
        }
        MIN_CONNECT_RSSI = unlock;
        HOLD_RSSI = holdFixed;
        HOLD_TICKS = Math.max(1, ticks);
        RSSI_SAMPLES = Math.max(1, samples);
        ZONE_UNLOCK = zoneU;
        ZONE_LOCK = zoneL;
    }

    /** 当前阈值（界面回显）：[建连, 保持, 拍数, 样本, 界面解锁, 界面闭锁] */
    public static int[] thresholds() {
        return new int[]{MIN_CONNECT_RSSI, HOLD_RSSI, HOLD_TICKS, RSSI_SAMPLES, ZONE_UNLOCK, ZONE_LOCK};
    }
    private static final int PRESENCE_HOLD_MS = 120000;      // 解锁后 2 分钟内不主动断链

    private final BleSession ble;
    private final Cb cb;
    private final Handler h = new Handler(Looper.getMainLooper());

    private boolean running = false;
    private boolean busy = false;
    private String state = "idle";
    private int attempt = 0;
    private int lowTicks = 0;
    private int lastRssi = 0;
    private int lastSeenRssi = 0;
    private long lastRxAt = 0;

    private final int[] hist = new int[16];
    private int histLen = 0;
    private long zoneInAt = 0, zoneOutAt = 0;
    private boolean zoneOpen = false;
    /**
     * 车刚锁上、手机还在解锁区间里 → 禁止立刻再自动解锁（必须先离开再回来）。
     * ★【2026-10-28 22:2x】22:28 日志里出现过「解锁 → cat8 闭锁 → 2 秒后又解锁 → 又闭锁」的
     * 乒乓：车端推 cat8 时把 zoneOpen 置 false，人还站在车边（均值 -71 仍 ≥ 阈值），
     * 于是下一轮采样又把车解开了。
     */
    private boolean needLeave = false;
    private long lastNeedLeaveLog = 0;
    private long presenceUntil = 0;
    private long cooldownUntil = 0;
    private long cloudFiredAt = 0;

    public AutoUnlock(BleSession ble, Cb cb) {
        this.ble = ble;
        this.cb = cb;
    }

    public boolean isRunning() { return running; }
    public String stateText() { return state; }
    public int rssi() { return lastRssi; }

    public void start() {
        if (running) return;
        running = true;
        attempt = 0;
        setState("scanning", "开始扫描找车");
        h.post(this::tick);
    }

    public void stop() {
        running = false;
        h.removeCallbacksAndMessages(null);
        setState("idle", "已停止");
        try { ble.disconnect(); } catch (Exception ignored) { }
    }

    private void setState(String s, String msg) {
        state = s;
        cb.onState(s, msg);
    }

    private void schedule(long ms) {
        if (!running) return;
        h.removeCallbacksAndMessages(null);
        h.postDelayed(this::tick, Math.max(0, ms));
    }

    private void log(String tag, String msg) { cb.onLog(tag, msg); }

    private static long backoff(int attempt) {
        long v = 2000;
        for (int i = 0; i < Math.max(0, attempt); i++) {
            v *= 2;
            if (v >= MAX_BACKOFF_MS) return MAX_BACKOFF_MS;
        }
        return v;
    }

    // ───────────────────────── 主循环 ─────────────────────────

    private void tick() {
        if (!running || busy) return;
        busy = true;
        try {
            if (System.currentTimeMillis() < cooldownUntil) {
                long left = (cooldownUntil - System.currentTimeMillis()) / 1000;
                setState("paused", "车端拒接冷却中（还剩 " + left + " 秒）");
                schedule(30000);
                return;
            }
            if (state.equals("armed")) {
                poll();
            } else {
                scanRound();
            }
        } catch (Exception e) {
            attempt++;
            setState("backoff", "异常后退避：" + e.getMessage());
            log("error", "自动解锁异常：" + e.getMessage());
            schedule(backoff(attempt));
        } finally {
            busy = false;
        }
    }

    private void scanRound() {
        setState("scanning", "扫描中…");
        boolean lowPower = state.equals("idle") || lastSeenRssi == 0;
        ble.scanRound(lowPower ? SCAN_MS_LOW : SCAN_MS_NEAR, lowPower, (name, mac, rssi) -> {
            if (!running) return;
            if (mac == null || mac.isEmpty()) {
                setState("idle", "没看到车（保持低功耗监听）");
                schedule(lowPower ? SCAN_GAP_IDLE : SCAN_GAP_NEAR);
                return;
            }
            // 信号不够强先不连（省电 + 车端首次采样不会太弱）
            if (rssi < MIN_CONNECT_RSSI) {
                lastSeenRssi = rssi;
                setState("scanning", "看到车 " + rssi + "dBm（< " + MIN_CONNECT_RSSI + "）先不连");
                schedule(SCAN_GAP_NEAR);
                return;
            }
            lastSeenRssi = rssi;
            lastRssi = rssi;
            setState("connecting", "建连 " + name + "（" + rssi + "dBm）");
            log("log", "尝试连接 " + mac + "（握手通过后才记住）");
            ble.connectByMac(mac);
            // 给连接 + 握手留时间；成功与否由 poll 里的 isConnected/isAuthorized 判断
            schedule(6000);
        });
    }

    private void poll() {
        if (!ble.isConnected()) {
            // 掉线：统计拒接，必要时冷却
            if (ble.hadLinkError()) {
                ble.clearLinkError();
                cooldownUntil = System.currentTimeMillis() + COOLDOWN_CAR_MS;
                ble.disconnect();
                setState("paused", "车端拒接 → 冷却 10 分钟（反复掐链会让车端记住我们）");
                log("warn", "[cooldown] 车端拒接：暂停扫描/连接 10 分钟");
                schedule(30000);
                return;
            }
            attempt++;
            long wait = attempt == 1 ? 100 : (attempt <= 3 ? 800L * (attempt - 1) : backoff(attempt));
            setState("backoff", "掉线，退避重连（第 " + attempt + " 次，" + (wait / 1000.0) + "s）");
            log("warn", "会话已断开，回到扫描");
            schedule(wait);
            return;
        }
        if (!ble.isAuthorized()) {
            setState("connecting", "已连接，等握手…");
            schedule(3000);
            return;
        }
        // armed：读一次 RSSI 并判定
        ble.requestRssi();
        schedule(ARMED_POLL_MS);
    }

    /** 由界面层把 onRssi 转发进来 */
    public void onRssi(int rssi) {
        if (!running) return;
        lastRssi = rssi;
        int avg = pushRssi(rssi);
        if (state.equals("connecting")) setState("armed", "已连接 · 等车端识别");
        noteZone(avg);
        if (ble.isConnected()) {
            lastRxAt = ble.lastRx();
            checkCloudFallback(avg);
        }
        if (rssi < HOLD_RSSI) {
            lowTicks++;
            log("rssi", "信号偏弱 " + rssi + "dBm（" + lowTicks + "/" + HOLD_TICKS + "，阈值 " + HOLD_RSSI + "）");
            if (lowTicks >= HOLD_TICKS) {
                if (System.currentTimeMillis() < presenceUntil) {
                    log("rssi", "保护期内不主动断开（还剩 "
                            + ((presenceUntil - System.currentTimeMillis()) / 1000) + " 秒）");
                } else {
                    log("rssi", "连续偏弱 → 主动断开，恢复扫描");
                    ble.disconnect();
                    lowTicks = 0;
                    histLen = 0;
                    schedule(SCAN_GAP_NEAR);
                }
            }
        } else {
            lowTicks = 0;
        }
    }

    private int pushRssi(int v) {
        if (histLen < RSSI_SAMPLES) {
            hist[histLen++] = v;
        } else {
            // 整体左移一格，末尾放最新值
            for (int i = 0; i < histLen - 1; i++) hist[i] = hist[i + 1];
            hist[histLen - 1] = v;
        }
        int sum = 0;
        for (int i = 0; i < histLen; i++) sum += hist[i];
        return Math.round((float) sum / Math.max(1, histLen));
    }

    /** 锁态推断：进入解锁区间 3 秒 → 已解锁；退到上锁区间 30 秒 → 已闭锁 */
    private void noteZone(int avg) {
        String detail = "（3 样本均值 " + avg + "）";
        long now = System.currentTimeMillis();
        if (avg >= ZONE_UNLOCK) {
            zoneOutAt = 0;
            if (zoneInAt == 0) { zoneInAt = now; return; }
            if (!zoneOpen && now - zoneInAt >= 3000) {
                if (needLeave) {
                    // 刚锁过，人还在车边 → 不下发，等离开再说
                    if (now - lastNeedLeaveLog > 15000) {
                        lastNeedLeaveLog = now;
                        log("log", "[rssi] 已在解锁区间，但车刚锁上 → 需先离开再回来才自动解锁");
                    }
                    return;
                }
                zoneOpen = true;
                presenceUntil = now + PRESENCE_HOLD_MS;
                log("rssi", "[rssi] 进入解锁区间" + detail + " → 判定已解锁");
                cb.onZone(1, "进入解锁区间" + detail);
            }
        } else if (avg <= ZONE_LOCK) {
            zoneInAt = 0;
            if (needLeave) {
                needLeave = false;
                log("log", "[rssi] 已离开解锁区间 → 重新允许自动解锁");
            }
            if (zoneOutAt == 0) { zoneOutAt = now; return; }
            if (zoneOpen && now - zoneOutAt >= 30000) {
                zoneOpen = false;
                log("rssi", "[rssi] 退出上锁区间" + detail + " → 判定已闭锁");
                cb.onZone(-1, "退到上锁区间" + detail);
            }
        }
    }

    /** 云端兜底：人在车边满 8 秒 + 车端静默 ≥8 秒 + 2 分钟内没补过 → 云端补一次 */
    private void checkCloudFallback(int avg) {
        if (avg < ZONE_UNLOCK) return;
        long now = System.currentTimeMillis();
        if (zoneInAt == 0 || now - zoneInAt < 8000) return;
        if (now - cloudFiredAt < 120000) return;
        long silent = lastRxAt == 0 ? 999999 : (now - lastRxAt);
        if (silent < 8000) {
            log("log", "[near] 车边满 8 秒，但车端 " + (silent / 1000)
                    + " 秒前还在正常应答 → 蓝牙工作正常，不重复调云端");
            return;
        }
        cloudFiredAt = now;
        log("log", "[near] 蓝牙没起作用（车端静默 " + (silent / 1000) + " 秒）→ 云端补解锁");
        cb.cloudUnlock();
    }

    /** 车端推送 cat8/cat9 时由界面层转发（优先级高于本地推断） */
    public void onCarLockEvent(boolean unlocked) {
        zoneOpen = unlocked;
        if (unlocked) {
            presenceUntil = System.currentTimeMillis() + PRESENCE_HOLD_MS;
            needLeave = false;
        } else {
            // 锁上时如果人还在解锁区间里（zoneInAt != 0），必须先离开才允许再次自动解锁
            needLeave = (zoneInAt != 0);
            log("log", "[rssi] 车端已闭锁" + (needLeave ? " · 人还在车边，禁止立刻再解锁" : ""));
        }
        cb.onZone(unlocked ? 1 : -1, "车端推送 " + (unlocked ? "cat9" : "cat8"));
    }
}
