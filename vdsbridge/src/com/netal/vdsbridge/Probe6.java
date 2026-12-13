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
 * code=6 的参数阶梯：单 int 会回 "Parcelable too small"，说明它要读一个 Parcelable。
 * 这里试 int 个数 / String / byte[] 等形态，看错误信息怎么变，反推签名。
 */
public class Probe6 extends Activity {
    private static final String ACTION = "io.github.netamade.action.BIND_VEHICLE_DATA";
    private static final String PKG = "io.github.netamade";
    private final Handler h = new Handler(Looper.getMainLooper());
    private IBinder vds = null;
    private String desc = "io.github.netamade.aidl.vehicledata.IVehicleDataService";

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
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
                        run6();
                        finish();
                    }
                });
            }

            @Override
            public void onServiceDisconnected(ComponentName n) {
            }
        }, Context.BIND_AUTO_CREATE);
    }

    private void t(String tag, int code, int mode) {
        Parcel d = Parcel.obtain();
        Parcel r = Parcel.obtain();
        try {
            d.writeInterfaceToken(desc);
            if (mode == 1) { d.writeInt(0x21400618); d.writeInt(0); }
            if (mode == 2) { d.writeInt(0x21400618); d.writeInt(0); d.writeInt(0); }
            if (mode == 3) { d.writeString("0x21400618"); }
            if (mode == 4) { d.writeString("0x21400618"); d.writeInt(0); }
            if (mode == 5) { d.writeInt(0x21400618); d.writeString("v"); }
            if (mode == 6) { d.writeInt(0x21400618); d.writeInt(0); d.writeInt(0); d.writeInt(0); d.writeInt(0); }
            if (mode == 7) { d.writeIntArray(new int[]{0x21400618}); d.writeInt(0); }
            boolean ok = vds.transact(code, d, r, 0);
            byte[] raw = r.marshall();
            StringBuilder txt = new StringBuilder();
            int pos = 0;
            StringBuilder sb = new StringBuilder();
            for (int k = 0; k < Math.min(10, raw.length / 4); k++) {
                sb.append(r.readInt()).append(' ');
            }
            // 若像字符串就把 UTF-16 部分解出来
            if (raw.length > 8) {
                try {
                    r.setDataPosition(8);
                    int len = r.readInt();
                    StringBuilder ch = new StringBuilder();
                    for (int q = 0; q < len && r.dataPosition() + 2 <= raw.length; q++) {
                        ch.append((char) r.readInt());
                    }
                    txt.append(" len=").append(len).append(" text=").append(ch);
                } catch (Throwable ignored) {
                }
            }
            VdsCore.log("S6 " + tag + " code=" + code + " mode=" + mode + " ok=" + ok
                    + " size=" + raw.length + " [" + sb.toString().trim() + "]" + txt);
        } catch (Throwable e) {
            VdsCore.log("S6 " + tag + " mode=" + mode + " 异常 " + e.getClass().getSimpleName() + ":" + e.getMessage());
        } finally {
            d.recycle();
            r.recycle();
        }
    }

    private void run6() {
        VdsCore.log("=== code6 阶梯开始 ===");
        for (int mode = 1; mode <= 7; mode++) {
            t("c6", 6, mode);
        }
        // 顺便看看 code=5 换成别的形态会不会给出计数之外的语义
        for (int mode = 1; mode <= 7; mode++) {
            t("c5", 5, mode);
        }
        VdsCore.log("=== code6 阶梯结束 ===");
    }
}
