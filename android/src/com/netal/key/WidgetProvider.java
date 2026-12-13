package com.netal.key;

import android.app.PendingIntent;
import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProvider;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.os.Bundle;
import android.widget.RemoteViews;

/**
 * 桌面小部件 —— 对应鸿蒙端那张 2*4 服务卡片。
 *
 * 设计（与鸿蒙端同一口径）：
 *   ① 数据全部来自 Store（App 与部件同进程、同一份 SharedPreferences）：
 *        lockOpen/trunkOpen（图标态）、socPct、fuelPct、evRange、oilRange、
 *        cardStatus（状态文字）、dataAt（刷新时间）
 *   ② 点锁/尾门图标 → 发广播 → 本类在后台线程直接下发云端指令，**不用打开 App**；
 *      云端不成时不装样子：提示"打开 App 可走蓝牙"（蓝牙会话在 App 进程里，部件进程没有）
 *   ③ App 里任何状态变化都调 refreshAll()，部件立即重绘
 */
public class WidgetProvider extends AppWidgetProvider {

    static final String ACTION_CMD = "com.netal.key.WIDGET_CMD";
    private static final int REQ_BODY = 201, REQ_LOCK = 202, REQ_TRUNK = 203;

    /** 安卓端菜单里没有 VIN_DEFAULT 的公共常量，这里保持一致 */
    private static final String VIN_DEFAULT = "EXAMPLEVIN0000000";

    @Override
    public void onUpdate(Context ctx, AppWidgetManager mgr, int[] ids) {
        for (int id : ids) {
            mgr.updateAppWidget(id, build(ctx));
        }
    }

    @Override
    public void onReceive(Context ctx, Intent it) {
        super.onReceive(ctx, it);
        if (it == null || !ACTION_CMD.equals(it.getAction())) return;
        final String op = it.getStringExtra("op");
        final PendingResult pr = goAsync();
        new Thread(() -> {
            try {
                runCmd(ctx, op);
            } catch (Throwable t) {
                Store.setStr("widgetMsg", "指令异常：" + t.getMessage());
            } finally {
                refreshAll(ctx);
                pr.finish();
            }
        }).start();
    }

    // ═══════════════ 发指令（后台线程，不需要界面） ═══════════════

    private static void runCmd(Context ctx, String op) {
        Store.init(ctx);
        String token = Store.str("token", "");
        String vin = Store.str("vin", VIN_DEFAULT);
        boolean lockOpen = "1".equals(Store.str("lockOpen", "0"));
        boolean trunkOpen = "1".equals(Store.str("trunkOpen", "0"));

        int opr;
        String label;
        if ("lock".equals(op)) {
            opr = lockOpen ? 2 : 1;          // 已解锁 → 上锁，否则解锁
            label = lockOpen ? "上锁" : "解锁";
        } else if ("trunk".equals(op)) {
            opr = trunkOpen ? 11 : 10;        // 10 开 / 11 关（实测值）
            label = trunkOpen ? "关后备箱" : "开后备箱";
        } else {
            return;
        }

        if (token.isEmpty()) {
            // 没登录也不代表不能控车：只要本机有数字钥匙，蓝牙通道照样能用
            Store.setStr("widgetMsg", "未登录，改走蓝牙…");
            KeyService.launch(ctx, op);
            return;
        }
        Api.Resp r = Provision.rvcAll(token, vin, opr, "", "", Store.deviceId());
        if (r.ok) {
            // 乐观翻转：车端真实状态随后由蓝牙 cat8/cat9 或云端 lockStatus 纠正
            if ("lock".equals(op)) Store.setStr("lockOpen", lockOpen ? "0" : "1");
            if ("trunk".equals(op)) Store.setStr("trunkOpen", trunkOpen ? "0" : "1");
            Store.setStr("widgetMsg", "「" + label + "」已下发 " + now());
        } else {
            // ★云端不通就走蓝牙（用户定调）：交给 KeyService 临时建链路下发
            Store.setStr("widgetMsg", "「" + label + "」云端失败(" + r.code + ")，改走蓝牙…");
            KeyService.launch(ctx, op);
        }
    }

    private static String now() {
        return new java.text.SimpleDateFormat("HH:mm", java.util.Locale.US)
                .format(new java.util.Date());
    }

    // ═══════════════ 绘制 ═══════════════

    private static RemoteViews build(Context ctx) {
        // 【2026-10-28 20:3x 修】部件可能在 App 从未启动过时就被系统刷新（开机后直接看桌面），
        // 这时 Store.sp 还是 null → 下面每个 Store.str() 都 NPE，整张卡片画不出来。
        Store.init(ctx);
        RemoteViews v = new RemoteViews(ctx.getPackageName(), R.layout.widget_neta);

        String title = Store.str("carTitle", "哪吒L");
        if (title.isEmpty()) title = "哪吒L";
        v.setTextViewText(R.id.w_title, title);

        String status = Store.str("cardStatus", "");
        if (status.isEmpty()) status = Store.str("token", "").isEmpty() ? "点卡片登录" : "打开 App 同步";
        v.setTextViewText(R.id.w_status, status);

        // 圆点：1=蓝牙在线（绿） 2=仅云端（橙） 其它=离线（灰）
        String okv = Store.str("cardOk", "0");
        int dot = "1".equals(okv) ? R.drawable.w_dot_on
                : ("2".equals(okv) ? R.drawable.w_dot_mid : R.drawable.w_dot_off);
        v.setImageViewResource(R.id.w_dot, dot);

        String soc = Store.str("socPct", "");
        String fuel = Store.str("fuelPct", "");
        String ev = Store.str("evRange", "");
        String oil = Store.str("oilRange", "");
        v.setTextViewText(R.id.w_soc, soc.isEmpty() ? "电量 —" : ("电量 " + soc + "%"));
        v.setTextViewText(R.id.w_fuel, fuel.isEmpty() ? "油量 —" : ("油量 " + fuel + "%"));
        v.setTextViewText(R.id.w_ev, ev.isEmpty() ? "" : ("纯电 " + ev + " km"));
        v.setTextViewText(R.id.w_oil, oil.isEmpty() ? "" : ("油 " + oil + " km"));

        String msg = Store.str("widgetMsg", "");
        if (msg.isEmpty()) {
            String at = Store.str("dataAt", "");
            msg = at.isEmpty() ? "" : ("数据 " + at);
        }
        v.setTextViewText(R.id.w_msg, msg);

        // 图标态（与 App 内 / 鸿蒙卡片同一套官方图标）
        boolean lockOpen = "1".equals(Store.str("lockOpen", "0"));
        boolean trunkOpen = "1".equals(Store.str("trunkOpen", "0"));
        v.setImageViewResource(R.id.w_lock, lockOpen ? R.drawable.w_lock_open : R.drawable.w_lock_closed);
        v.setImageViewResource(R.id.w_trunk, trunkOpen ? R.drawable.w_trunk_open : R.drawable.w_trunk_closed);
        v.setInt(R.id.w_lock, "setBackgroundResource",
                lockOpen ? R.drawable.w_chip_on : R.drawable.w_chip_off);
        v.setInt(R.id.w_trunk, "setBackgroundResource",
                trunkOpen ? R.drawable.w_chip_on : R.drawable.w_chip_off);

        // 点击：锁 / 尾门 → 后台下发；其余区域 → 打开 App
        v.setOnClickPendingIntent(R.id.w_lock, cmd(ctx, "lock", REQ_LOCK));
        v.setOnClickPendingIntent(R.id.w_trunk, cmd(ctx, "trunk", REQ_TRUNK));

        Intent open = new Intent(ctx, MainActivity.class);
        open.setFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        int flags = PendingIntent.FLAG_UPDATE_CURRENT;
        if (android.os.Build.VERSION.SDK_INT >= 23) flags |= PendingIntent.FLAG_IMMUTABLE;
        v.setOnClickPendingIntent(R.id.w_root, PendingIntent.getActivity(ctx, REQ_BODY, open, flags));
        return v;
    }

    private static PendingIntent cmd(Context ctx, String op, int req) {
        Intent i = new Intent(ctx, WidgetProvider.class);
        i.setAction(ACTION_CMD);
        i.putExtra("op", op);
        int flags = PendingIntent.FLAG_UPDATE_CURRENT;
        if (android.os.Build.VERSION.SDK_INT >= 23) flags |= PendingIntent.FLAG_IMMUTABLE;
        return PendingIntent.getBroadcast(ctx, req, i, flags);
    }

    /** App 内状态变化 / 指令回执后调用：把所有部件重绘一遍 */
    public static void refreshAll(Context ctx) {
        try {
            Store.init(ctx);
            AppWidgetManager mgr = AppWidgetManager.getInstance(ctx);
            ComponentName cn = new ComponentName(ctx, WidgetProvider.class);
            int[] ids = mgr.getAppWidgetIds(cn);
            if (ids == null || ids.length == 0) return;
            for (int id : ids) mgr.updateAppWidget(id, build(ctx));
        } catch (Throwable ignored) {
        }
    }
}
