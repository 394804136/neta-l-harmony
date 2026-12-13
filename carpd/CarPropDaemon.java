import android.os.IBinder;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.lang.reflect.Constructor;
import java.lang.reflect.Method;
import java.net.ServerSocket;
import java.net.Socket;
import java.util.ArrayList;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * carpd：车机侧车况守护，跑在 root 进程里，用 app_process 直接从 car_service 读 VHAL。
 *
 *   app_process64 -Djava.class.path=/data/local/tmp/carpd.dex:/system/framework/android.car.jar \
 *       /system/bin CarPropDaemon 26002
 *
 * 起一个极简 HTTP 服务（单线程 accept，不依赖任何框架）：
 *   GET /props            全部白名单属性
 *   GET /props?id=soc     只取一项（name 或 0x 十六进制 id）
 *   GET /set?op=hvacPower&value=1   白名单内写入，需 P 挡且车静止
 *   GET /writelog         最近 200 条写入记录
 *
 * 为什么用反射：车机上的 android.car 是私有实现，编译期只依赖公共 android.jar，
 * 运行期再按名字找 ServiceManager / ICar / ICarProperty，换固件也不会链接失败。
 *
 * 两条轮询线程：area 0（车身/电池/座舱）200ms，area 1（温度/挡位等慢变量）2s。
 */
public class CarPropDaemon {

    /** 只读白名单：{名称, 属性 id, area} */
    private static final Object[][] PROPS = {
        new Object[]{"doorFL", 373295872, 1, 0},
        new Object[]{"doorFR", 373295872, 4, 0},
        new Object[]{"doorRL", 373295872, 16, 0},
        new Object[]{"doorRR", 373295872, 64, 0},
        new Object[]{"trunkDoor", 373295872, 536870912, 0},
        new Object[]{"lockAll", 371198722, 85, 0},
        new Object[]{"lockTrunk", 371198722, 536870912, 0},
        new Object[]{"centerLock", 557843792, 0, 0},
        new Object[]{"hood", 557843793, 0, 0},
        new Object[]{"tailgate", 557843868, 0, 0},
        new Object[]{"winFL", 322964416, 16, 0},
        new Object[]{"winFR", 322964416, 64, 0},
        new Object[]{"winRL", 322964416, 256, 0},
        new Object[]{"winRR", 322964416, 1024, 0},
        new Object[]{"alarm", 557843853, 0, 0},
        new Object[]{"hazard", 557843856, 0, 0},
        new Object[]{"chgState", 557843992, 0, 0},
        new Object[]{"chgGun", 287310603, 0, 0},
        new Object[]{"chgPortOpen", 287310602, 0, 0},
        new Object[]{"chgPower", 291504908, 0, 0},
        new Object[]{"chgAcRemain", 557844095, 0, 0},
        new Object[]{"chgDcRemain", 557844096, 0, 0},
        new Object[]{"soc", 291504905, 0, 0},
        new Object[]{"battVolt", 559941219, 0, 0},
        new Object[]{"hvacPower", 557843739, 0, 0},
        new Object[]{"hvacAc", 557843735, 0, 0},
        new Object[]{"hvacAuto", 557843733, 0, 0},
        new Object[]{"hvacCycle", 557843738, 0, 0},
        new Object[]{"hvacBlower", 557843740, 0, 0},
        new Object[]{"hvacTempL", 627049759, 1, 1},
        new Object[]{"hvacTempR", 627049759, 4, 1},
        new Object[]{"hvacDefrost", 557843967, 0, 0},
        new Object[]{"hvacHeatMax", 557843844, 0, 0},
        new Object[]{"wheelHeat", 289408269, 0, 1},
        new Object[]{"seatHeatFL", 624952679, 1, 0},
        new Object[]{"seatHeatFR", 624952679, 4, 0},
        new Object[]{"seatHeatRL", 624952679, 16, 0},
        new Object[]{"seatHeatRR", 624952679, 64, 0},
        new Object[]{"seatVentFL", 624952678, 1, 0},
        new Object[]{"seatVentFR", 624952678, 4, 0},
        new Object[]{"insideTemp", 559943563, 0, 1},
        new Object[]{"outsideTemp", 291505923, 0, 1},
        new Object[]{"rain", 557844121, 0, 1},
        new Object[]{"wiper", 557846442, 0, 1},
        new Object[]{"gear", 289408000, 0, 1},
        new Object[]{"speed", 559941197, 0, 1},
        new Object[]{"odo", 559941208, 0, 1},
        new Object[]{"tireFL", 392168201, 1, 1},
        new Object[]{"tireFR", 392168201, 2, 1},
        new Object[]{"tireRL", 392168201, 4, 1},
        new Object[]{"tireRR", 392168201, 8, 1},
        new Object[]{"buckleFL", 624952957, 1, 1},
        new Object[]{"buckleFR", 624952957, 4, 1},
        new Object[]{"seatFL", 557843954, 0, 1},
        new Object[]{"seatFR", 557843955, 0, 1},
    };

    /** 可写白名单：{名称, 属性 id, area, 类型 i=int / f=float} */
    private static final Object[][] WRITABLE = {
        new Object[]{"hvacPower", 557843739, 0, "i"},
        new Object[]{"hvacTempL", 627049759, 1, "f"},
        new Object[]{"hvacTempR", 627049759, 4, "f"},
        new Object[]{"hvacBlower", 557843740, 0, "i"},
        new Object[]{"hvacAuto", 557843733, 0, "i"},
        new Object[]{"hvacDefrost", 557843967, 0, "i"},
        new Object[]{"seatHeatFL", 624952679, 1, "i"},
        new Object[]{"seatHeatFR", 624952679, 4, "i"},
        new Object[]{"seatHeatRL", 624952679, 16, "i"},
        new Object[]{"seatHeatRR", 624952679, 64, "i"},
        new Object[]{"seatVentFL", 624952678, 1, "i"},
        new Object[]{"seatVentFR", 624952678, 4, "i"},
    };

    private static final List<String> WRITE_LOG = new ArrayList<String>();
    private static final Map<String, Object[]> LAST = new LinkedHashMap<String, Object[]>();

    private static Constructor<?> cpvCtor;
    private static Method getProperty;
    private static Method setProperty;
    private static Object iprop;

    private static volatile long lastPollAt = 0;
    private static volatile String lastErr = "";

    public static void main(String[] args) {
        int port = 26002;
        if (args.length > 0) {
            try {
                port = Integer.parseInt(args[0]);
            } catch (Throwable ignored) {
            }
        }
        try {
            if (!connect()) {
                return;
            }
            startLoop(0, 200L);
            startLoop(1, 2000L);
            serve(port);
        } catch (Throwable t) {
            System.out.println("{\"ok\":false,\"err\":\"connect " + t + "\"}");
        }
    }

    private static void startLoop(final int area, final long periodMs) {
        Thread t = new Thread(new Runnable() {
            @Override
            public void run() {
                while (true) {
                    poll(area);
                    try {
                        Thread.sleep(periodMs);
                    } catch (Throwable ignored) {
                    }
                }
            }
        });
        t.setDaemon(true);
        t.start();
    }

    private static boolean connect() throws Exception {
        IBinder binder = (IBinder) Class.forName("android.os.ServiceManager")
                .getMethod("getService", String.class).invoke(null, "car_service");
        if (binder == null) {
            System.out.println("{\"ok\":false,\"err\":\"no car_service\"}");
            return false;
        }
        Object car = Class.forName("android.car.ICar$Stub")
                .getMethod("asInterface", IBinder.class).invoke(null, binder);
        Object prop = null;
        for (Method m : car.getClass().getMethods()) {
            if (m.getName().equals("getCarService") && m.getParameterCount() == 1) {
                prop = m.invoke(car, "property");
                break;
            }
        }
        if (prop == null) {
            System.out.println("{\"ok\":false,\"err\":\"no property service\"}");
            return false;
        }
        iprop = Class.forName("android.car.hardware.property.ICarProperty$Stub")
                .getMethod("asInterface", IBinder.class).invoke(null, prop);
        for (Method m : iprop.getClass().getMethods()) {
            if (m.getName().equals("getProperty") && m.getParameterCount() == 2) {
                getProperty = m;
                break;
            }
        }
        if (getProperty == null) {
            System.out.println("{\"ok\":false,\"err\":\"no getProperty\"}");
            return false;
        }
        for (Method m : iprop.getClass().getMethods()) {
            if (m.getName().equals("setProperty")) {
                setProperty = m;
                break;
            }
        }
        try {
            cpvCtor = Class.forName("android.car.hardware.CarPropertyValue")
                    .getConstructor(Integer.TYPE, Integer.TYPE, Object.class);
        } catch (Throwable t) {
            System.out.println("{\"ok\":false,\"err\":\"no CarPropertyValue ctor\"}");
        }
        return true;
    }

    private static void poll(int area) {
        for (Object[] row : PROPS) {
            if (((Integer) row[3]).intValue() != area) {
                continue;
            }
            String name = (String) row[0];
            int id = ((Integer) row[1]).intValue();
            int propArea = ((Integer) row[2]).intValue();
            try {
                Object value = getProperty.invoke(iprop, Integer.valueOf(id), Integer.valueOf(propArea));
                if (value == null) {
                    put(name, id, null, 0L, "null");
                    continue;
                }
                Object v = value.getClass().getMethod("getValue").invoke(value);
                Object ts = value.getClass().getMethod("getTimestamp").invoke(value);
                put(name, id, v, ts instanceof Number ? ((Number) ts).longValue() : 0L, "");
                lastPollAt = System.currentTimeMillis();
                lastErr = "";
            } catch (Throwable t) {
                Throwable cause = t.getCause() != null ? t.getCause() : t;
                String msg = cause.getMessage() == null ? "" : cause.getMessage();
                if (msg.length() > 40) {
                    msg = msg.substring(0, 40);
                }
                put(name, id, null, 0L, cause.getClass().getSimpleName() + ":" + msg);
                lastErr = cause.getClass().getSimpleName();
            }
        }
    }

    /** 写入前的硬闸：必须 P 挡且车不动，避免误触真正在路上的车 */
    private static String writeGuard() {
        try {
            Object g = getProperty.invoke(iprop, 289408000, 0);
            Object s = getProperty.invoke(iprop, 559941197, 0);
            int gear = ((Number) g.getClass().getMethod("getValue").invoke(g)).intValue();
            float speed = ((Number) s.getClass().getMethod("getValue").invoke(s)).floatValue();
            if (gear != 4) {
                return "不是 P 挡（gear=" + gear + "）";
            }
            if (speed > 0.5f) {
                return "车在动（speed=" + speed + "）";
            }
            return "";
        } catch (Throwable t) {
            return "读挡位/车速失败: " + t;
        }
    }

    private static synchronized String doSet(String name, String raw) {
        Object[] row = null;
        for (Object[] r : WRITABLE) {
            if (r[0].equals(name)) {
                row = r;
                break;
            }
        }
        if (row == null) {
            return "{\"ok\":false,\"err\":\"not in whitelist\"}";
        }
        if (setProperty == null || cpvCtor == null) {
            return "{\"ok\":false,\"err\":\"write not available\"}";
        }
        String bad = writeGuard();
        if (bad.length() > 0) {
            return "{\"ok\":false,\"err\":\"" + bad + "\"}";
        }
        int id = ((Integer) row[1]).intValue();
        int area = ((Integer) row[2]).intValue();
        Object value;
        try {
            value = "i".equals(row[3]) ? (Object) Integer.valueOf(Integer.parseInt(raw.trim()))
                                        : (Object) Float.valueOf(Float.parseFloat(raw.trim()));
        } catch (Throwable t) {
            return "{\"ok\":false,\"err\":\"bad value\"}";
        }
        try {
            setProperty.invoke(iprop, cpvCtor.newInstance(Integer.valueOf(id), Integer.valueOf(area), value), null);
        } catch (Throwable t) {
            Throwable cause = t.getCause() != null ? t.getCause() : t;
            return "{\"ok\":false,\"err\":\"set failed: " + cause.getClass().getSimpleName() + "\"}";
        }
        String readback = "null";
        try {
            Thread.sleep(400L);
            Object v = getProperty.invoke(iprop, Integer.valueOf(id), Integer.valueOf(area));
            readback = String.valueOf(v.getClass().getMethod("getValue").invoke(v));
        } catch (Throwable ignored) {
        }
        synchronized (WRITE_LOG) {
            WRITE_LOG.add(System.currentTimeMillis() + " " + name + "=" + raw + " → " + readback);
            if (WRITE_LOG.size() > 200) {
                WRITE_LOG.remove(0);
            }
        }
        return "{\"ok\":true,\"name\":\"" + name + "\",\"set\":" + raw + ",\"readback\":" + readback + "}";
    }

    private static void put(String name, int id, Object v, long ts, String err) {
        LAST.put(hex(id) + "#" + name, new Object[]{name, v, Long.valueOf(ts), err, Integer.valueOf(id)});
    }

    private static String hex(int id) {
        return "0x" + Integer.toHexString(id);
    }

    private static String json(boolean all, String filter) {
        StringBuilder sb = new StringBuilder();
        sb.append("{\"ok\":").append(lastPollAt > 0)
          .append(",\"pollAt\":").append(lastPollAt)
          .append(",\"err\":\"").append(lastErr.replace("\"", "\\\"")).append("\",\"props\":{");
        boolean first = true;
        for (Iterator<Map.Entry<String, Object[]>> it = LAST.entrySet().iterator(); it.hasNext(); ) {
            Object[] v = it.next().getValue();
            String name = (String) v[0];
            int id = ((Integer) v[4]).intValue();
            if (!all && !filter.equals(name) && !filter.equals(hex(id))) {
                continue;
            }
            if (!first) {
                sb.append(',');
            }
            sb.append('"').append(name).append("\":{\"id\":\"").append(hex(id)).append("\",\"v\":");
            Object value = v[1];
            if (value == null) {
                sb.append("null");
            } else if (!(value instanceof Number) && !(value instanceof Boolean)) {
                sb.append('"').append(String.valueOf(value).replace("\"", "\\\"")).append('"');
            } else {
                sb.append(value);
            }
            sb.append(",\"ts\":").append(v[2]);
            String err = (String) v[3];
            if (err.length() > 0) {
                sb.append(",\"err\":\"").append(err.replace("\"", "\\\"")).append('"');
            }
            sb.append('}');
            first = false;
        }
        sb.append("}}");
        return sb.toString();
    }

    private static String qParam(String query, String key) {
        for (String kv : query.split("&")) {
            int eq = kv.indexOf('=');
            if (eq > 0 && kv.substring(0, eq).equals(key)) {
                return kv.substring(eq + 1);
            }
        }
        return "";
    }

    private static void serve(int port) {
        try {
            ServerSocket server = new ServerSocket(port);
            System.out.println("{\"ok\":true,\"listen\":" + port + ",\"props\":" + PROPS.length
                    + ",\"writable\":" + WRITABLE.length + "}");
            System.out.flush();
            while (true) {
                Socket socket = server.accept();
                try {
                    String line = new BufferedReader(new InputStreamReader(socket.getInputStream())).readLine();
                    String path = "/props";
                    if (line != null && line.contains(" ")) {
                        String[] parts = line.split(" ");
                        if (parts.length > 1) {
                            path = parts[1];
                        }
                    }
                    String body;
                    if (path.startsWith("/set?")) {
                        String q = path.substring(5);
                        body = doSet(qParam(q, "op"), qParam(q, "value"));
                    } else if (path.startsWith("/writelog")) {
                        StringBuilder sb = new StringBuilder("{\"ok\":true,\"lines\":[");
                        synchronized (WRITE_LOG) {
                            for (int i = 0; i < WRITE_LOG.size(); i++) {
                                if (i > 0) {
                                    sb.append(',');
                                }
                                sb.append('"').append(WRITE_LOG.get(i).replace("\"", "'")).append('"');
                            }
                        }
                        body = sb.append("]}").toString();
                    } else if (!path.contains("id=")) {
                        body = json(true, "");
                    } else {
                        String filter = path.substring(path.indexOf("id=") + 3);
                        int amp = filter.indexOf('&');
                        if (amp > 0) {
                            filter = filter.substring(0, amp);
                        }
                        body = json(false, filter);
                    }
                    byte[] bytes = body.getBytes("UTF-8");
                    OutputStream out = socket.getOutputStream();
                    out.write(("HTTP/1.1 200 OK\r\nContent-Type: application/json; charset=utf-8\r\n"
                            + "Content-Length: " + bytes.length + "\r\nConnection: close\r\n\r\n").getBytes("UTF-8"));
                    out.write(bytes);
                    out.flush();
                    socket.close();
                } catch (Throwable t) {
                    try {
                        socket.close();
                    } catch (Throwable ignored) {
                    }
                }
            }
        } catch (Throwable t) {
            System.out.println("{\"ok\":false,\"err\":\"http " + t + "\"}");
        }
    }
}
