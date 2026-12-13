package com.netal.key;

/**
 * 车型档案：决定「进哪一套界面」。
 *
 * ★ 需求（2026-10-28 22:4x 用户提出）：登录时识别车型，识别到哪款就进哪款的界面。
 * 抓到的官方字段：modelCode（EP32=哪吒L / EP40=哪吒S…）+ seriesName（「L系」「S系」）。
 * 云端还有一个 bleProtocol（OMEGA=TBOE / PEPS / PKI / PKI_JIT）、blePattern 权限位。
 *
 * 这里放「同一套组件、按车型参数化」的差异项（比复制两套页面好维护），
 * 真正影响体验的差异都收在这一个类里，界面只读 profile 决定渲染什么：
 *   title      顶栏/称号
 *   ⚠ 不要按车系写死「纯电/增程」：哪吒 S 也有混动车型（2026-10-28 22:45 用户纠正）。
 *     有没有油箱只由实车数据判定（云端/蓝牙回了有效油量就是混动），见 hasFuel()。
 *   hasTrunk   电动尾门开关（没有的车型不给尾门快捷）
 *   favDefaults 默认常用指令（各车型侧重的功能不同）
 */
public class CarProfile {

    public final String id;          // "L" / "S" / "generic"
    public final String title;       // 哪吒L / 哪吒S / 哪吒车钥匙
    public final boolean hasTrunk;   // 有电动尾门
    public final int[][] favDefaults;

    private CarProfile(String id, String title, boolean hasTrunk, int[][] favDefaults) {
        this.id = id;
        this.title = title;
        this.hasTrunk = hasTrunk;
        this.favDefaults = favDefaults;
    }

    /**
     * 这台车到底有没有油箱 —— 只认实车数据，不认车系。
     * 云端/蓝牙回过有效油量/油续航 → 混动（EV 0 值不算）；从来没回过 → 纯电。
     * Store 键 hasFuel："1" 有油箱 / "0" 纯电 / 空 = 还不知道（先按有油箱显示，免得漏掉混动车的油量）。
     */
    public static boolean hasFuel() {
        return !"0".equals(Store.str("hasFuel", ""));
    }

    /** 车况里收到油量数据时调用（valid=true 表示这次的数值有效） */
    public static void noteFuel(boolean valid, String src) {
        String cur = Store.str("hasFuel", "");
        if (valid && !"1".equals(cur)) {
            Store.setStr("hasFuel", "1");
            if (!"1".equals(cur)) {
                // 只在判定变化时打一次
            }
        } else if (!valid && cur.isEmpty()) {
            Store.setStr("hasFuel", "0");
        }
    }

    /** 哪吒 L（EP32）：增程，有油箱，有电动尾门 */
    public static final CarProfile L = new CarProfile("L", "哪吒L", true, new int[][]{
            {1, 2}, {2, 2},          // 解锁 / 闭锁（大）
            {10, 1}, {11, 1},        // 开/关后备箱（中）
            {23, 1}, {47, 1},        // 空调 / 一键启动（中）
            {16, 0}, {3, 0}          // 寻车 / 天窗（小）
    });

    /** 哪吒 S（EP40）：既有纯电也有混动 → 油量行由 CarProfile.hasFuel() 按实车数据决定，这里只管默认常用 */
    public static final CarProfile S = new CarProfile("S", "哪吒S", true, new int[][]{
            {1, 2}, {2, 2},          // 解锁 / 闭锁（大）
            {23, 1}, {47, 1},        // 空调 / 一键启动（中）—— 纯电更常用这两个
            {10, 1}, {11, 1},        // 开/关后备箱（中）
            {16, 0}, {3, 0}          // 寻车 / 天窗（小）
    });

    /** 没识别出来：通用（跟 L 一样但标题用应用名，油量按云端字段决定） */
    public static final CarProfile GENERIC = new CarProfile("generic", "哪吒车钥匙", true, new int[][]{
            {1, 2}, {2, 2},
            {10, 1}, {11, 1},
            {23, 1}, {47, 1},
            {16, 0}, {3, 0}
    });

    /** 按云端字段判车型 */
    public static CarProfile of(String modelCode, String seriesName) {
        String mc = modelCode == null ? "" : modelCode.trim().toUpperCase(java.util.Locale.US);
        String sn = seriesName == null ? "" : seriesName.trim();
        if (mc.startsWith("EP32") || sn.contains("L系")) return L;
        if (mc.startsWith("EP40") || sn.contains("S系")) return S;
        if (sn.contains("L")) return L;
        if (sn.contains("S")) return S;
        return GENERIC;
    }

    public static CarProfile byId(String id) {
        if ("L".equals(id)) return L;
        if ("S".equals(id)) return S;
        return GENERIC;
    }

    /** 当前生效的档案：默认跟随登录识别（Store 里 carProfile 记录），可被调试页覆盖 */
    public static CarProfile current() {
        String id = Store.str("carProfile", "");
        if (id.isEmpty()) return GENERIC;
        return byId(id);
    }

    /** 登录识别时写入（vehicle 只认云端给的值） */
    public static void applyDetected(String modelCode, String seriesName) {
        CarProfile p = of(modelCode, seriesName);
        Store.setStr("carProfile", p.id);
        Store.setStr("carTitle", p.title);
    }

    /** 调试页手动切换（验证两套界面长什么样） */
    public static void override(CarProfile p) {
        Store.setStr("carProfile", p.id);
        Store.setStr("carTitle", p.title);
        Store.setStr("carProfileManual", "1");
    }
}
