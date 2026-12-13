package com.netal.vdsbridge;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/**
 * 车机开机自启：拉起前台服务 + 透明 Activity（用前台身份完成 bind）。
 * 车一上/下电 Android 会重启，没有这一步桥接就永久失效。
 */
public class BootReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context ctx, Intent intent) {
        VdsCore.log("开机广播 " + (intent == null ? "?" : intent.getAction()) + " → 启动桥接");
        try {
            Intent s = new Intent(ctx, VdsService.class);
            ctx.startForegroundService(s);
        } catch (Throwable e) {
            VdsCore.log("启动服务失败 " + e);
        }
        try {
            Intent a = new Intent(ctx, VdsActivity.class);
            a.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_NO_ANIMATION
                    | Intent.FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS);
            ctx.startActivity(a);
        } catch (Throwable e) {
            VdsCore.log("启动透明页失败（缺 SYSTEM_ALERT_WINDOW？）" + e);
        }
    }
}
