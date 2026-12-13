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
 * 事务矩阵探测：对 IVehicleDataService 的每个事务号，换不同的参数形态各试一次，
 * 记录「返回大小 + 前几个 int」和回调内容，用来推断方法签名。
 * 只读，不发写命令。
 */
public class ProbeMatrix extends Activity {
    private static final String ACTION = "io.github.netamade.action.BIND_VEHICLE_DATA";
    private static final String PKG = "io.github.netamade";
    private final Handler h = new Handler(Looper.getMainLooper());
    private IBinder vds = null;
    private String desc = "io.github.netamade.aidl.vehicledata.IVehicleDataService";

    // 充电相关的 VHAL 属性 ID（carprop 现在用的那几个）
    private static final int[] PROPS = {0x21400618, 0x2140061a, 0x2140061b, 0x1160030c, 0x1120030b};

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        VdsCore.log("=== 矩阵探测开始 ===");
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
                    VdsCore.log("已绑定 desc=" + desc);
                    h.post(new Runnable() {
                        public void run() {
                            matrix();
                            finish();
                        }
                    });
                }

                @Override
                public void onServiceDisconnected(ComponentName name) {
                    VdsCore.log("断开");
                }
            }, Context.BIND_AUTO_CREATE);
        } catch (Throwable e) {
            VdsCore.log("绑定异常 " + e);
            finish();
        }
    }

    private android.os.Binder cb() {
        return new android.os.Binder() {
            @Override
            protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) {
                try {
                    byte[] raw = data.marshall();
                    StringBuilder hex = new StringBuilder();
                    for (int q = 0; q < raw.length && q < 120; q++) hex.append(String.format("%02x", raw[q]));
                    VdsCore.log("CB code=" + code + " size=" + raw.length + " " + hex);
                } catch (Throwable e) {
                    VdsCore.log("CB err " + e);
                }
                return true;
            }
        };
    }

    private void matrix() {
        // 形态：0 空参 / 1 binder / 2 binder+int[] / 3 binder+int[]+int / 4 int[] / 5 int / 6 binder+int
        for (int code = 3; code <= 12; code++) {
            for (int shape = 0; shape <= 6; shape++) {
                Parcel d = Parcel.obtain();
                Parcel r = Parcel.obtain();
                try {
                    d.writeInterfaceToken(desc);
                    if (shape == 1 || shape == 2 || shape == 3 || shape == 6) d.writeStrongBinder(cb());
                    if (shape == 2 || shape == 3 || shape == 4) d.writeIntArray(PROPS);
                    if (shape == 3 || shape == 5 || shape == 6) d.writeInt(200);
                    boolean t = vds.transact(code, d, r, 0);
                    r.setDataPosition(0);
                    int size = r.dataSize();
                    StringBuilder sb = new StringBuilder();
                    int n = Math.min(8, size / 4);
                    for (int k = 0; k < n; k++) sb.append(r.readInt()).append(' ');
                    if (t) {
                        VdsCore.log("M code=" + code + " shape=" + shape + " size=" + size + " [" + sb.toString().trim() + "]");
                    }
                } catch (Throwable e) {
                    // 参数不匹配会抛异常，说明这个形态不对，静默跳过
                } finally {
                    d.recycle();
                    r.recycle();
                }
            }
        }
        VdsCore.log("=== 矩阵探测结束 ===");
    }
}
