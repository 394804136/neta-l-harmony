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

import java.io.File;
import java.io.FileWriter;
import java.util.ArrayList;
import java.util.List;

import io.github.netamade.aidl.vehicledata.IVehicleDataService;
import io.github.netamade.aidl.vehicledata.IVehiclePropertyCallback;
import io.github.netamade.aidl.vehicledata.IVehiclePropertyService;
import io.github.netamade.aidl.vehicledata.VehiclePropertyConfig;
import io.github.netamade.aidl.vehicledata.VehiclePropertyResult;
import io.github.netamade.aidl.vehicledata.VehiclePropertySubscription;
import io.github.netamade.aidl.vehicledata.VehiclePropertyValue;

/**
 * 验证车辆数据共享 SDK 的通用属性接口（IVehiclePropertyService，协议 1）。
 * 全程只读：getPropertyConfigs + readProperty + subscribe，不调用 writeProperty。
 */
public class ProbeSdk extends Activity {
    private static final String ACTION = "io.github.netamade.action.BIND_VEHICLE_DATA";
    private static final String PKG = "io.github.netamade";
    private final Handler h = new Handler(Looper.getMainLooper());
    private final List<VehiclePropertyConfig> cfgs = new ArrayList<VehiclePropertyConfig>();
    private IVehiclePropertyService ps;
    private ProbeCb cb;
    private int changed = 0;

    private final long RID_CFG = 101;

    private class ProbeCb extends IVehiclePropertyCallback.Stub {
        @Override
        public void onResult(VehiclePropertyResult r) {
            StringBuilder sb = new StringBuilder();
            sb.append("onResult rid=").append(r.requestId).append(" code=").append(r.resultCode)
                    .append(" hal=").append(r.halStatus).append(" prop=0x").append(Integer.toHexString(r.propId))
                    .append(" area=").append(r.areaId).append(" msg=").append(r.message);
            VehiclePropertyValue v = r.value;
            if (v != null) {
                sb.append(" val{type=").append(v.dataType).append(" st=").append(v.status)
                        .append(" src=").append(v.source).append(" ts=").append(v.timestampNanos)
                        .append(" int=").append(arr(v.int32Values)).append(" long=").append(arr(v.int64Values))
                        .append(" float=").append(arrf(v.floatValues)).append(" str=").append(v.stringValue)
                        .append(" bytes=").append(v.bytes == null ? 0 : v.bytes.length).append('}');
            }
            VdsCore.log("SDK " + sb);
        }

        @Override
        public void onPropertyConfigs(long requestId, VehiclePropertyConfig[] configs, boolean complete) {
            if (configs != null) {
                for (VehiclePropertyConfig c : configs) cfgs.add(c);
            }
            VdsCore.log("SDK configs batch n=" + (configs == null ? 0 : configs.length)
                    + " total=" + cfgs.size() + " complete=" + complete);
            if (complete) {
                dumpConfigs();
                h.postDelayed(new Runnable() { public void run() { startReads(); } }, 500);
            }
        }

        @Override
        public void onPropertyChanged(VehiclePropertyValue v) {
            changed++;
            if (changed <= 20) {
                VdsCore.log("SDK changed prop=0x" + Integer.toHexString(v.propId) + " area=" + v.areaId
                        + " int=" + arr(v.int32Values) + " long=" + arr(v.int64Values)
                        + " float=" + arrf(v.floatValues) + " src=" + v.source + " st=" + v.status);
            }
        }

        @Override
        public void onSubscriptionStateChanged(int propId, int areaId, int resultCode) {
            VdsCore.log("SDK subState prop=0x" + Integer.toHexString(propId) + " area=" + areaId
                    + " code=" + resultCode);
        }
    }

    private static String arr(int[] a) {
        if (a == null) return "null";
        StringBuilder sb = new StringBuilder("[");
        for (int i = 0; i < a.length && i < 16; i++) {
            if (i > 0) sb.append(',');
            sb.append(a[i]);
        }
        return sb.append(']').toString();
    }

    private static String arr(long[] a) {
        if (a == null) return "null";
        StringBuilder sb = new StringBuilder("[");
        for (int i = 0; i < a.length && i < 16; i++) {
            if (i > 0) sb.append(',');
            sb.append(a[i]);
        }
        return sb.append(']').toString();
    }

    private static String arrf(float[] a) {
        if (a == null) return "null";
        StringBuilder sb = new StringBuilder("[");
        for (int i = 0; i < a.length && i < 16; i++) {
            if (i > 0) sb.append(',');
            sb.append(a[i]);
        }
        return sb.append(']').toString();
    }

    private void dumpConfigs() {
        try {
            File f = new File(getExternalFilesDir(null), "sdk-configs.tsv");
            FileWriter w = new FileWriter(f, false);
            w.write("propId\thex\tname\tdataType\taccess\tchangeMode\tminRate\tmaxRate\tareas\n");
            for (VehiclePropertyConfig c : cfgs) {
                StringBuilder areas = new StringBuilder();
                if (c.areas != null) {
                    for (int i = 0; i < c.areas.length; i++) {
                        if (i > 0) areas.append(';');
                        areas.append(c.areas[i].areaId);
                    }
                }
                w.write(c.propId + "\t0x" + Integer.toHexString(c.propId) + "\t" + c.name + "\t"
                        + c.dataType + "\t" + c.access + "\t" + c.changeMode + "\t"
                        + c.minSampleRate + "\t" + c.maxSampleRate + "\t" + areas + "\n");
            }
            w.close();
            VdsCore.log("SDK configs 已写 " + f.getAbsolutePath() + " n=" + cfgs.size());
        } catch (Throwable e) {
            VdsCore.log("SDK 写 configs 失败 " + e);
        }
    }

    private int areaOf(VehiclePropertyConfig c) {
        if (c.areas != null && c.areas.length > 0) return c.areas[0].areaId;
        return 0;
    }

    private void startReads() {
        // 显式 id（配置里 name 是中文，按名匹配不到）
        int[][] reads = {
                {0x21600620, 0}, // 动力电池 SOC
                {0x21400550, 0}, // 中控锁状态
                {0x21400618, 0}, // 充电状态
                {0x21400633, 0}, // 剩余续航里程
                {0x21400551, 0}, // 引擎盖状态
                {0x2161057f, 0}, // 轮胎压力（float vec）
                {0x26400553, 1}, {0x26400553, 4}, {0x26400553, 16}, {0x26400553, 64}, // 车门状态（区域）
                {0x25400567, 1}, {0x25400567, 4}, // 座椅加热（区域）
                {0x234005c1, 16}, {0x234005c1, 64} // 语音控制车窗状态（区域）
        };
        for (int i = 0; i < reads.length; i++) {
            try {
                ps.readProperty(1000 + i, reads[i][0], reads[i][1], cb);
            } catch (Throwable e) {
                VdsCore.log("SDK read 异常 " + e);
            }
        }
        VdsCore.log("SDK 已提交 read n=" + reads.length);
        int[][] subs = {
                {0x21600620, 0}, {0x21400550, 0}, {0x21400618, 0}, {0x21400633, 0},
                {0x26400553, 1}, {0x26400553, 4}, {0x26400553, 16}, {0x26400553, 64}
        };
        VehiclePropertySubscription[] opts = new VehiclePropertySubscription[subs.length];
        for (int i = 0; i < subs.length; i++) {
            opts[i] = new VehiclePropertySubscription();
            opts[i].propId = subs[i][0];
            opts[i].areaId = subs[i][1];
            opts[i].sampleRate = 0f;
        }
        try {
            ps.subscribe(2001, opts, cb);
            VdsCore.log("SDK subscribe 已提交 n=" + opts.length);
        } catch (Throwable e) {
            VdsCore.log("SDK subscribe 异常 " + e);
        }
    }

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        VdsCore.log("=== SDK 探测开始 ===");
        Intent i = new Intent(ACTION);
        i.setPackage(PKG);
        try {
            bindService(i, new ServiceConnection() {
                @Override
                public void onServiceConnected(ComponentName name, IBinder binder) {
                    VdsCore.log("SDK 已连接 " + name.flattenToShortString());
                    h.post(new Runnable() {
                        public void run() {
                            runProbe(binder);
                        }
                    });
                }

                @Override
                public void onServiceDisconnected(ComponentName name) {
                    VdsCore.log("SDK 服务断开");
                }
            }, Context.BIND_AUTO_CREATE);
        } catch (Throwable e) {
            VdsCore.log("SDK 绑定异常 " + e);
            finish();
        }
        h.postDelayed(new Runnable() {
            public void run() {
                VdsCore.log("SDK 探测窗口结束 changed=" + changed);
                finish();
            }
        }, 15000);
    }

    private void runProbe(IBinder binder) {
        try {
            String desc = binder.getInterfaceDescriptor();
            VdsCore.log("SDK binder desc=" + desc);
            IVehicleDataService svc = IVehicleDataService.Stub.asInterface(binder);
            VdsCore.log("SDK 旧接口 protocolVersion=" + svc.getProtocolVersion());
            try {
                ps = svc.getPropertyService();
            } catch (Throwable e) {
                VdsCore.log("SDK getPropertyService 失败: " + e.getClass().getSimpleName() + " " + e.getMessage());
                return;
            }
            if (ps == null) {
                VdsCore.log("SDK getPropertyService 返回 null");
                return;
            }
            try {
                VdsCore.log("SDK 新接口 desc=" + ps.asBinder().getInterfaceDescriptor());
            } catch (Throwable ignored) {
            }
            VdsCore.log("SDK 新接口 protocolVersion=" + ps.getProtocolVersion());
            cb = new ProbeCb();
            ps.getPropertyConfigs(RID_CFG, cb);
            VdsCore.log("SDK getPropertyConfigs 已请求");
        } catch (Throwable e) {
            VdsCore.log("SDK 探测异常 " + e.getClass().getSimpleName() + ": " + e.getMessage());
        }
    }
}
