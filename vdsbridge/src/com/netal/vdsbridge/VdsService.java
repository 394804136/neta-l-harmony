package com.netal.vdsbridge;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.Service;
import android.content.Intent;
import android.os.IBinder;

/**
 * 前台服务：绑定美式共享服务后常驻，5Hz 轮询锁态/电源，并对外提供本地 HTTP :26001。
 * 只读，不写车端属性。
 */
public class VdsService extends Service {
    private static final String CH = "vds";

    @Override
    public void onCreate() {
        super.onCreate();
        try {
            NotificationManager nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
            nm.createNotificationChannel(new NotificationChannel(CH, "车辆数据桥", NotificationManager.IMPORTANCE_MIN));
            Notification n = new Notification.Builder(this, CH)
                    .setContentTitle("车辆数据桥")
                    .setContentText("只读车端锁态/电源")
                    .setSmallIcon(android.R.drawable.stat_sys_data_bluetooth)
                    .setOngoing(true)
                    .build();
            startForeground(1, n);
        } catch (Throwable e) {
            VdsCore.log("startForeground 失败 " + e);
        }
        VdsCore.bind(this);
        VdsCore.startHttp();
        DriveUploader.start(this);
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        VdsCore.startHttp();
        return START_STICKY;
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }
}
