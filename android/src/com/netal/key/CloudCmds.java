package com.netal.key;

/** 云端车控指令表 —— 由鸿蒙版 core/CloudCmd.ets 直接生成，勿手改 */
public class CloudCmds {
    public static class Cmd {
        public final int id; public final String name; public final String android;
        public final int opr; public final String value; public final int tag;
        public final int timeout; public final String group; public final String params;
        Cmd(int id, String name, String android, int opr, String value, int tag,
            int timeout, String group, String params) {
            this.id = id; this.name = name; this.android = android; this.opr = opr;
            this.value = value; this.tag = tag; this.timeout = timeout;
            this.group = group; this.params = params;
        }
    }

    public static final Cmd[] ALL = {
    new Cmd(1, "解锁车门", "DOOR_UNLOCK", 1, "010101", 1, 3, "车锁", ""),
    new Cmd(2, "闭锁车门", "DOOR_LOCK", 2, "010100", 1, 3, "车锁", ""),
    new Cmd(3, "开天窗", "SKY_OPEN", 3, "", 3, 15, "天窗", ""),
    new Cmd(4, "关天窗", "SKY_CLOSE", 4, "", 3, 15, "天窗", ""),
    new Cmd(5, "天窗翘起（透风）", "SKY_WARPED", 5, "", 3, 15, "天窗", ""),
    new Cmd(6, "天窗-停止", "SKY_STOP", 6, "", 3, 10, "天窗", ""),
    new Cmd(7, "车窗-全开", "WIN_OPEN", 7, "", 7, 15, "车窗", ""),
    new Cmd(8, "车窗-全关", "WIN_CLOSE", 8, "", 7, 15, "车窗", ""),
    new Cmd(9, "车窗-停止", "WIN_STOP", 9, "", 7, 10, "车窗", ""),
    new Cmd(10, "开后备箱", "TRUNK_UNLOCK", 10, "", 9, 10, "后备箱", "[{\"percentage\":100}]"),
    new Cmd(11, "关后备箱", "TRUNK_LOCK", 11, "", 9, 10, "后备箱", "[{\"percentage\":0}]"),
    new Cmd(12, "后备箱-停止", "TRUNK_STOP", 12, "", 9, 10, "后备箱", ""),
    new Cmd(13, "车门-四门开", "DOOR_OPEN_ALL", 13, "", 13, 15, "车门", "[{\"device\":0,\"percentage\":100}]"),
    new Cmd(14, "车门-四门关", "DOOR_CLOSE_ALL", 14, "", 13, 15, "车门", "[{\"device\":0,\"percentage\":0}]"),
    new Cmd(15, "车门-停止", "DOOR_STOP_ALL", 15, "", 13, 10, "车门", ""),
    new Cmd(16, "主驾车门-开", "DOOR_OPEN_MAIN", 13, "", 13, 15, "车门", "[{\"device\":1,\"percentage\":100}]"),
    new Cmd(17, "主驾车门-关", "DOOR_CLOSE_MAIN", 14, "", 13, 15, "车门", "[{\"device\":1,\"percentage\":0}]"),
    new Cmd(18, "副驾车门-开", "DOOR_OPEN_SECOND", 13, "", 13, 15, "车门", "[{\"device\":2,\"percentage\":100}]"),
    new Cmd(19, "副驾车门-关", "DOOR_CLOSE_SECOND", 14, "", 13, 15, "车门", "[{\"device\":2,\"percentage\":0}]"),
    new Cmd(20, "左后车门-开", "DOOR_OPEN_LR", 13, "", 13, 15, "车门", "[{\"device\":3,\"percentage\":100}]"),
    new Cmd(21, "左后车门-关", "DOOR_CLOSE_LR", 14, "", 13, 15, "车门", "[{\"device\":3,\"percentage\":0}]"),
    new Cmd(22, "右后车门-开", "DOOR_OPEN_RR", 13, "", 13, 15, "车门", "[{\"device\":4,\"percentage\":100}]"),
    new Cmd(23, "右后车门-关", "DOOR_CLOSE_RR", 14, "", 13, 15, "车门", "[{\"device\":4,\"percentage\":0}]"),
    new Cmd(24, "寻车（闪灯+鸣笛）", "CAR_SEARCH", 16, "", 16, 8, "寻车", ""),
    new Cmd(25, "寻车-仅闪灯", "FIND_FLASH", 17, "", 17, 8, "寻车", ""),
    new Cmd(26, "寻车-仅鸣笛", "FIND_WHISTLE", 18, "", 18, 8, "寻车", ""),
    new Cmd(27, "车辆唤醒", "WAKEUP", 19, "", 19, 20, "其它", ""),
    new Cmd(28, "拍照", "CAMERA_PHOTO", 20, "", 20, 25, "相机", ""),
    new Cmd(29, "录像", "CAMERA_RECORD", 21, "", 21, 25, "相机", ""),
    new Cmd(30, "播放录像", "CAMERA_PLAY", 22, "", 22, 25, "相机", ""),
    new Cmd(31, "关闭录像", "CAMERA_CLOSE", 67, "", 67, 15, "相机", ""),
    new Cmd(32, "空调-开启", "AIR_CONDITIONER_OPEN", 23, "", 23, 10, "空调", ""),
    new Cmd(33, "空调-关闭", "AIR_CONDITIONER_CLOSE", 24, "", 24, 10, "空调", ""),
    new Cmd(34, "空调-温度 22℃", "AC_TEMP", 27, "", 27, 10, "空调", "[{\"percentage\":22}]"),
    new Cmd(35, "空调-模式", "AC_MODE", 30, "", 30, 10, "空调", ""),
    new Cmd(36, "空调-风量", "AC_WIND", 31, "", 31, 10, "空调", ""),
    new Cmd(37, "座椅-加热开", "SEAT_HEAT_OPEN", 28, "", 28, 10, "座椅", ""),
    new Cmd(38, "座椅-加热关", "SEAT_HEAT_CLOSE", 29, "", 29, 10, "座椅", ""),
    new Cmd(39, "座椅-通风开", "SEAT_VENT_OPEN", 34, "", 34, 10, "座椅", ""),
    new Cmd(40, "座椅-通风关", "SEAT_VENT_CLOSE", 35, "", 35, 10, "座椅", ""),
    new Cmd(41, "座椅-展开", "SEAT_UNFOLD", 57, "", 57, 15, "座椅", ""),
    new Cmd(42, "座椅-折叠", "SEAT_FOLD", 58, "", 58, 15, "座椅", ""),
    new Cmd(43, "除霜-开启", "DEFROST_OPEN", 32, "", 32, 15, "除霜", ""),
    new Cmd(44, "除霜-关闭", "DEFROST_CLOSE", 33, "", 33, 15, "除霜", ""),
    new Cmd(45, "开始充电", "CHARGE_ON", 36, "", 36, 10, "充电", ""),
    new Cmd(46, "停止充电", "CHARGE_OFF", 37, "", 37, 10, "充电", ""),
    new Cmd(47, "充电保温-自动", "CHARGE_HEAT_AUTO", 40, "", 40, 10, "充电", ""),
    new Cmd(48, "一键启动", "START", 47, "", 47, 25, "电源", ""),
    new Cmd(49, "导航下发", "NAV_SEND", 48, "", 48, 15, "其它", ""),
    new Cmd(50, "对外放电-开", "DISCHARGE_OPEN", 53, "", 53, 15, "放电", ""),
    new Cmd(51, "对外放电-关", "DISCHARGE_CLOSE", 54, "", 54, 15, "放电", ""),
    new Cmd(52, "放电 SOC 设 50%", "DISCHARGE_SOC", 59, "", 59, 15, "放电", "[{\"percentage\":50}]"),
    new Cmd(53, "灯光秀-开", "LIGHT_SHOW_OPEN", 55, "", 55, 20, "其它", ""),
    new Cmd(54, "灯光秀-关", "LIGHT_SHOW_CLOSE", 56, "", 56, 20, "其它", ""),
    new Cmd(55, "灯光秀-播放模式", "LIGHT_SHOW_PLAY", 60, "", 60, 20, "其它", ""),
    new Cmd(56, "OTA-立即升级", "OTA_NOW", 50, "", 50, 30, "OTA", ""),
    new Cmd(57, "OTA-预约升级", "OTA_SUB", 51, "", 51, 30, "OTA", ""),
    new Cmd(58, "OTA-取消", "OTA_CANCEL", 52, "", 52, 30, "OTA", ""),
    };

    public static Cmd byId(int id) {
        for (Cmd c : ALL) if (c.id == id) return c;
        return null;
    }
}
