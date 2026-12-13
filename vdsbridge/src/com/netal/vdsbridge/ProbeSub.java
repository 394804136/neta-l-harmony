package com.netal.vdsbridge;

import android.app.Activity;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.os.Bundle;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.Parcel;

/**
 * 订阅类探测：看哪种订阅真能推数据（快照 / 属性），并统计 30 秒内推了几次。
 */
public class ProbeSub extends Activity {
    private static final String ACTION = "io.github.netamade.action.BIND_VEHICLE_DATA";
    private static final String PKG = "io.github.netamade";
    private static final int[] PROPS = {0x21400618, 0x2140061a, 0x2140061b, 0x1160030c, 0x1120030b};

    private final Handler h = new Handler(Looper.getMainLooper());
    private IBinder vds = null;
    private String desc = "io.github.netamade.aidl.vehicledata.IVehicleDataService";
    private int cbCount = 0;

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        VdsCore.log("=== 订阅探测开始 ===");
        Intent i = new Intent(ACTION);
        i.setPackage(PKG);
        bindService(i, new ServiceConnection() {
            @Override
            public void onServiceConnected(ComponentName n, IBinder binder) {
                vds = binder;
                try {
                    String d = binder.getInterfaceDescriptor();
                    if (d != null && d.length() > 0) desc = d;
                } catch (Throwable ignored) {
                }
                h.post(new Runnable() {
                    public void run() {
                        probe();
                    }
                });
            }

            @Override
            public void onServiceDisconnected(ComponentName n) {
            }
        }, Context.BIND_AUTO_CREATE);
    }

    private android.os.Binder cb(final String tag) {
        return new android.os.Binder() {
            @Override
            protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) {
                cbCount++;
                try {
                    byte[] raw = data.marshall();
                    StringBuilder hex = new StringBuilder();
                    for (int q = 0; q < raw.length && q < 200; q++) hex.append(String.format("%02x", raw[q]));
                    VdsCore.log("SUB_CB[" + tag + "] code=" + code + " size=" + raw.length + " " + hex);
                } catch (Throwable e) {
                    VdsCore.log("SUB_CB err " + e);
                }
                return true;
            }
        };
    }

    private void call(String tag, int code, int shape) {
        Parcel d = Parcel.obtain();
        Parcel r = Parcel.obtain();
        try {
            d.writeInterfaceToken(desc);
            if (shape == 1) d.writeStrongBinder(cb(tag));                    // 只有回调
            if (shape == 2) { d.writeStrongBinder(cb(tag)); d.writeInt(200); } // 回调 + 频率
            if (shape == 3) { d.writeStrongBinder(cb(tag)); d.writeIntArray(PROPS); }
            if (shape == 4) { d.writeIntArray(PROPS); }
            if (shape == 5) { d.writeStrongBinder(cb(tag)); d.writeIntArray(PROPS); d.writeInt(200); }
            boolean t = vds.transact(code, d, r, 0);
            r.setDataPosition(0);
            StringBuilder sb = new StringBuilder();
            int n = Math.min(10, r.dataSize() / 4);
            for (int k = 0; k < n; k++) sb.append(r.readInt()).append(' ');
            VdsCore.log("SUB " + tag + " code=" + code + " shape=" + shape + " ok=" + t
                    + " size=" + r.dataSize() + " [" + sb.toString().trim() + "]");
        } catch (Throwable e) {
            VdsCore.log("SUB " + tag + " 异常 " + e.getClass().getSimpleName() + ":" + e.getMessage());
        } finally {
            d.recycle();
            r.recycle();
        }
    }

    private void probe() {
        call("snap200", 3, 2);      // 快照订阅 + 200ms
        call("propA", 5, 3);        // 属性订阅(回调+ID表)
        call("propB", 5, 5);        // 属性订阅(回调+ID表+频率)
        call("propC", 4, 3);
        h.postDelayed(new Runnable() {
            public void run() {
                VdsCore.log("=== 订阅探测结束，回调总数=" + cbCount + " ===");
                finish();
            }
        }, 30000);
    }
}
