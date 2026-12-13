package com.netal.vdsbridge;

import android.app.Activity;
import android.content.Context;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;

import java.lang.reflect.Method;

/**
 * 决定性测试：我们自己的 APK 能不能直接用 android.car 的 CarPropertyManager 读 VHAL？
 * carprop.dex 是 app_process 以 root/shell 身份跑的；如果普通应用也能读，
 * carprop 就可以整个退役（直接从车机侧 App 读，5Hz，还能订阅变化）。
 *
 * 全部用反射，避免编译期依赖 android.car.jar（各版本不一致）。
 */
public class ProbeCar extends Activity {
    private static final int[] PROPS = {0x21400618, 0x2140061a, 0x2140061b, 0x1160030c, 0x1120030b, 0x21400550};

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        VdsCore.log("=== android.car 直读测试开始 ===");
        new Handler(Looper.getMainLooper()).post(new Runnable() {
            public void run() {
                probe();
                finish();
            }
        });
    }

    private void probe() {
        Object car = null;
        try {
            Class<?> carCls = Class.forName("android.car.Car");
            Method createCar = carCls.getMethod("createCar", Context.class);
            car = createCar.invoke(null, this);
            VdsCore.log("Car.createCar 成功: " + car);
        } catch (Throwable e) {
            VdsCore.log("Car.createCar 失败: " + e);
            return;
        }
        Object pm = null;
        try {
            Method get = car.getClass().getMethod("getCarManager", String.class);
            pm = get.invoke(car, "property");
            VdsCore.log("CarPropertyManager: " + pm);
        } catch (Throwable e) {
            VdsCore.log("取 CarPropertyManager 失败: " + e);
            return;
        }
        Class<?> pmCls = pm.getClass();
        Method getProp = null;
        for (Method m : pmCls.getMethods()) {
            if (m.getName().equals("getProperty") && m.getParameterTypes().length == 3) {
                getProp = m;
                VdsCore.log("发现方法 " + m);
                break;
            }
        }
        if (getProp == null) {
            VdsCore.log("没找到 getProperty(3 参)");
            return;
        }
        for (int id : PROPS) {
            try {
                Object v = getProp.invoke(pm, Integer.class, id, 0);
                VdsCore.log("CAR 0x" + Integer.toHexString(id) + " → " + v
                        + (v instanceof Number ? (" (num=" + ((Number) v).intValue() + ")") : ""));
            } catch (Throwable e) {
                Throwable c = e.getCause() != null ? e.getCause() : e;
                VdsCore.log("CAR 0x" + Integer.toHexString(id) + " 失败 " + c.getClass().getSimpleName()
                        + ":" + c.getMessage());
            }
        }
        VdsCore.log("=== android.car 直读测试结束 ===");
    }
}
