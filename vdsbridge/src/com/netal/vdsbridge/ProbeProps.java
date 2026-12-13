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
 * 针对 code=6（单 int 参数）逐个属性 ID 取样：
 *   矩阵探测里 code=6 + 单个 int 返回了 56 字节且内容像字符串，
 *   怀疑是「读某个属性/字段」的接口。
 */
public class ProbeProps extends Activity {
    private static final String ACTION = "io.github.netamade.action.BIND_VEHICLE_DATA";
    private static final String PKG = "io.github.netamade";
    private final Handler h = new Handler(Looper.getMainLooper());
    private IBinder vds = null;
    private String desc = "io.github.netamade.aidl.vehicledata.IVehicleDataService";

    private static final int[] IDS = {
            0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12,
            0x21400618, 0x2140061a, 0x2140061b, 0x1160030c, 0x1120030b,
            0x21400550, 0x16400b00, 0x214005ec
    };

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        VdsCore.log("=== 属性探测开始 ===");
        Intent i = new Intent(ACTION);
        i.setPackage(PKG);
        try {
            bindService(i, new ServiceConnection() {
                @Override
                public void onServiceConnected(ComponentName name, IBinder binder) {
                    vds = binder;
                    try {
                        String d = binder.getInterfaceDescriptor();
                        if (d != null && d.length() > 0) desc = d;
                    } catch (Throwable ignored) {
                    }
                    h.post(new Runnable() {
                        public void run() {
                            probe();
                            finish();
                        }
                    });
                }

                @Override
                public void onServiceDisconnected(ComponentName name) {
                }
            }, Context.BIND_AUTO_CREATE);
        } catch (Throwable e) {
            VdsCore.log("绑定异常 " + e);
            finish();
        }
    }

    private void probe() {
        for (int id : IDS) {
            Parcel d = Parcel.obtain();
            Parcel r = Parcel.obtain();
            try {
                d.writeInterfaceToken(desc);
                d.writeInt(id);
                boolean t = vds.transact(6, d, r, 0);
                byte[] raw = r.marshall();
                StringBuilder hex = new StringBuilder();
                for (int q = 0; q < raw.length; q++) hex.append(String.format("%02x", raw[q]));
                String str = "";
                try {
                    r.setDataPosition(0);
                    String s1 = r.readString();
                    if (s1 != null) str = "str0=" + s1;
                } catch (Throwable ignored) {
                }
                VdsCore.log("P id=0x" + Integer.toHexString(id) + " ok=" + t + " size=" + raw.length
                        + " " + str + " hex=" + hex);
            } catch (Throwable e) {
                VdsCore.log("P id=0x" + Integer.toHexString(id) + " err " + e.getClass().getSimpleName());
            } finally {
                d.recycle();
                r.recycle();
            }
        }
        VdsCore.log("=== 属性探测结束 ===");
    }
}
