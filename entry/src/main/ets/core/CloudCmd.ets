/**
 * 云端车控指令表 —— **opr 取自官方枚举 code（权威）**
 *
 * 来源：`哪吒汽车/哪吒6.4.4反编译/…/jadx_sources/com/hezhong/vcontrol/cmd/*Operate.java`
 * 调用链：NetCtrlCmdConverter.covertCmdBody() → new NetCmdEntity(枚举.getCode(), params)
 *         → NetRemoteExecutor → rvcAll(vin, opr, params)
 *
 * ⚠️ 之前这张表是照 assets/sdkConfig.json 的 `commandAndroid` 抄的，**编号是错的**。
 *    官方 opr 根本不取 commandAndroid，取的是枚举 code。两次实测正好印证：
 *      opr=3/4 车动的是天窗（SkyOperate.OPEN=3 / CLOSE=4）——旧表却写「开/关尾门」
 *      opr=10  车动的是后备箱（TrunkOperate.OPEN=10）——旧表却写「停止充电」
 *    2026-10-26 用未加固 6.4.4 源码把枚举全部读出，本表按枚举重建，逐条有据。
 *
 * 官方枚举 code（原样摘录，改表前先核对这些）：
 *   LockOperate    UNLOCK 1    LOCK 2
 *   SkyOperate     OPEN 3      CLOSE 4     WARPED 5    STOP 6
 *   WinOperate     OPEN 7      CLOSE 8     STOP 9
 *   TrunkOperate   OPEN 10     CLOSE 11    STOP 12
 *   DoorOperate    OPEN 13     CLOSE 14    STOP 15
 *   FindOperate    FLASH_WHISTLE 16  FLASH 17  WHISTLE 18
 *   WakeupOperate  WAKEUP 19
 *   CameraOperate  TAKE_PHOTO 20  RECORD_VIDEO 21  PLAY_VIDEO 22  CLOSE_VIDEO 67
 *   AcOperate      OPEN 23  CLOSE 24  TEMP 27  MODE 30  WIND 31
 *   SeatOperate    OPEN_HEAT 28  CLOSE_HEAT 29  OPEN_VENT 34  CLOSE_VENT 35
 *   DefrostOperate OPEN 32   CLOSE 33
 *   ChargeOperate  ON 36     OFF 37
 *   ChargeHeat     AUTO 40   CLOSE 40（官方两态同 code，照抄）
 *   StartOperate   START 47
 *   NavOperate     SEND 48
 *   Upgrade        IMMEDIATELY 50  SUB 51  CANCEL 52
 *   Discharge      OPEN 53  CLOSE 54  SOC_SET 59
 *   LightShow      OPEN 55  CLOSE 56  PLAY_MODE 60
 *   SeatFold       OPEN 57  FOLD 58
 *   Door（哪扇门）  ALL 0  MAIN 1  SECOND 2  LR 3  RR 4
 *
 * params 形状（官方 HzCmdParams 经 Gson 成 JSON 数组字符串）：
 *   车门  [{"device":<门号>,"percentage":<0|100>}]
 *   尾门/空调温度/放电 SOC  [{"percentage":<值>}]
 * 官方保留了「不带 params 的重载」，所以不需要参数的指令留空串即可。
 *
 * 旧表里这些条目**已删除**，因为官方枚举里找不到对应 code，原来那些编号来自错误的 commandAndroid：
 *   泊车开/停（27/28）、后视镜开/关（21/22）、一键通风（31/32）、A/C 控制（33/34）、
 *   远程加热（35/36）、远程风速 Level1~10（37~46）、一键车窗控制（29/30）。
 *   这些功能若要支持，得先在官方源码里找到对应入口（可能在 rvcNavigate / rvcCombined 或泊车专用接口）。
 */
export interface CloudCmd {
  /** 界面用序号（与 opr 无关，只用于列表 key） */
  id: number;
  /** 中文名（界面会用用户自定义标签覆盖） */
  name: string;
  /** 官方符号名（CmdIcon 按它取图标） */
  android: string;
  /** 下发用的 opr = 官方枚举 code */
  opr: number;
  /** 旧表遗留的 CAN 指令字；云端不带这个参数，仅留作日志对照 */
  value: string;
  /** 官方 tag（旧表遗留，仅日志） */
  tag: number;
  /** 车端执行超时（秒），用于结果轮询次数 */
  timeout: number;
  /** 界面分组 */
  group: string;
  /** rvcAll 的 params（JSON 数组字符串）；不需要参数就留空串 */
  params: string;
}

/** 车门参数：门号(0=全部 1=主驾 2=副驾 3=左后 4=右后) + 百分比 */
function doorParams(door: number, pct: number): string {
  return '[{"device":' + door + ',"percentage":' + pct + '}]';
}

/** 单百分比参数（尾门 / 空调温度 / 放电 SOC） */
function onePct(pct: number): string {
  return '[{"percentage":' + pct + '}]';
}

export const CLOUD_CMDS: CloudCmd[] = [
  // ── 车锁 ──
  { id: 1, name: '解锁车门', android: 'DOOR_UNLOCK', opr: 1, value: '010101', tag: 1, timeout: 3, group: '车锁', params: '' },
  { id: 2, name: '闭锁车门', android: 'DOOR_LOCK', opr: 2, value: '010100', tag: 1, timeout: 3, group: '车锁', params: '' },

  // ── 天窗（实测：3 开、5 翘起位）──
  { id: 3, name: '开天窗', android: 'SKY_OPEN', opr: 3, value: '', tag: 3, timeout: 15, group: '天窗', params: '' },
  { id: 4, name: '关天窗', android: 'SKY_CLOSE', opr: 4, value: '', tag: 3, timeout: 15, group: '天窗', params: '' },
  { id: 5, name: '天窗翘起（透风）', android: 'SKY_WARPED', opr: 5, value: '', tag: 3, timeout: 15, group: '天窗', params: '' },
  { id: 6, name: '天窗-停止', android: 'SKY_STOP', opr: 6, value: '', tag: 3, timeout: 10, group: '天窗', params: '' },

  // ── 魔毯座舱（虚拟条目：opr 900 只在本地拦下来开页面，不会发给云端）
  // 【2026-10-31 13:2x 用户要求】这东西应该是「常用」里可编辑的一项，不是药丸行里固定按钮。
  { id: 900, name: '魔毯座舱', android: 'MAGIC_COCKPIT', opr: 900, value: '', tag: 900, timeout: 30, group: '魔毯', params: '' },
  // 预约空调（虚拟条目：opr 901 只在本地拦下来开页面；云端预约走 core/Booking.ets）
  { id: 901, name: '预约空调', android: 'AC_RESERVE', opr: 901, value: '', tag: 901, timeout: 30, group: '魔毯', params: '' },
  // 车机屏幕/360 截图（虚拟条目：opr 904 本地拦截；走 NAS /look，不经云端）
  { id: 904, name: '车机屏幕', android: 'CAR_SCREEN', opr: 904, value: '', tag: 904, timeout: 30, group: '魔毯', params: '' },

  // ── 空调（官方 AcOperate：OPEN 23 / CLOSE 24 / TEMP 27 / MODE 30 / WIND 31）
  // params 来自 HzAcCmdBody(temp/blowVol/mode/timeLength) → HzCmdParams(length,temp,mode,blowVol)
  // 【2026-10-31 13:2x】车端码 2005 = 参数不合法：官方 AcOperate.OPEN 必须带
  // temp/mode/blowVol/timeLength（MagicCockpitActivity.sendAcStartCmd 里 acOperate==OPEN 才附这些），
  // 只有 CLOSE 才是空参数。温度合法区间 16~32（0.5 步进），风量 1~7（AcUtils 里写死的范围）。
  // 【2026-10-31 13:4x 官方 App 抓包实证】空调开真实请求：
  //   opr=23  params=[{"blowVol":240,"length":15,"modes":0,"temp":23.0}]
  // 三处和之前的猜测不同：字段名是 modes（不是 mode）、blowVol 是 240（不是 1~7 档位）、
  // length 是 15（15 分钟，不是 0）。官方开空调前还会校验：驻车 + 网络良好 + 全车车门关闭且上锁。
  { id: 23, name: '空调开', android: 'AC_OPEN', opr: 23, value: '', tag: 23, timeout: 30, group: '空调', params: '[{"blowVol":240,"length":15,"modes":0,"temp":24.0}]' },
  { id: 24, name: '空调关', android: 'AC_CLOSE', opr: 24, value: '', tag: 23, timeout: 15, group: '空调', params: '' },
  { id: 271, name: '22℃', android: 'AC_TEMP', opr: 27, value: '', tag: 23, timeout: 15, group: '空调', params: '[{"temp":22.0}]' },
  { id: 272, name: '24℃', android: 'AC_TEMP', opr: 27, value: '', tag: 23, timeout: 15, group: '空调', params: '[{"temp":24.0}]' },
  { id: 273, name: '26℃', android: 'AC_TEMP', opr: 27, value: '', tag: 23, timeout: 15, group: '空调', params: '[{"temp":26.0}]' },
  { id: 311, name: '风量1', android: 'AC_WIND', opr: 31, value: '', tag: 23, timeout: 15, group: '空调', params: '[{"blowVol":1}]' },
  { id: 312, name: '风量3', android: 'AC_WIND', opr: 31, value: '', tag: 23, timeout: 15, group: '空调', params: '[{"blowVol":3}]' },
  { id: 313, name: '风量5', android: 'AC_WIND', opr: 31, value: '', tag: 23, timeout: 15, group: '空调', params: '[{"blowVol":5}]' },

  // ── 车窗 ──
  // 【2026-10-31 12:1x 用户实车反馈】opr 7 空参数实际上只是「透气」（四窗开一条缝），
  // 不是全开。官方 WinOperate.OPEN=7 + WinArg(Window.ALL=0, percentage) 才是真正的全开，
  // 开度由 params 里的 percentage 决定 → 全开 = position 0（全车）+ 100%。
  { id: 7, name: '透气', android: 'WIN_OPEN', opr: 7, value: '', tag: 7, timeout: 15, group: '车窗', params: '' },
  { id: 71, name: '全开', android: 'WIN_OPEN', opr: 7, value: '', tag: 7, timeout: 20, group: '车窗', params: '[{"position":0,"percentage":100}]' },
  // 【2026-11-07 21:4x 实测后删除「开30%」「开70%」】
  // 云端下发 percentage=30 / 70 时，车上都只开一条缝，跟「透气」一模一样；
  // 回查官方反编译：车窗只用三个值 —— 100 全开 / 0 全关 / 10 透气（分析代码里专门判 percentage==10 → isVent），
  // 没有任何任意百分比的入口。结论：这条车车窗云端通道只有「全关 / 透气 / 全开」三档。
  { id: 74, name: '主驾开', android: 'WIN_OPEN', opr: 7, value: '', tag: 7, timeout: 20, group: '车窗', params: '[{"position":1,"percentage":100}]' },
  { id: 8, name: '全关', android: 'WIN_CLOSE', opr: 8, value: '', tag: 7, timeout: 15, group: '车窗', params: '' },
  { id: 9, name: '停止', android: 'WIN_STOP', opr: 9, value: '', tag: 7, timeout: 10, group: '车窗', params: '' },

  // ── 后备箱（10 开 / 11 关，已在用户车上实测）──
  { id: 10, name: '开后备箱', android: 'TRUNK_UNLOCK', opr: 10, value: '', tag: 9, timeout: 10, group: '后备箱', params: onePct(100) },
  { id: 11, name: '关后备箱', android: 'TRUNK_LOCK', opr: 11, value: '', tag: 9, timeout: 10, group: '后备箱', params: onePct(0) },
  { id: 12, name: '后备箱-停止', android: 'TRUNK_STOP', opr: 12, value: '', tag: 9, timeout: 10, group: '后备箱', params: '' },

  // ── 车门（四门，opr 13/14/15 + 门号参数）──
  { id: 13, name: '车门-四门开', android: 'DOOR_OPEN_ALL', opr: 13, value: '', tag: 13, timeout: 15, group: '实验', params: doorParams(0, 100) },
  { id: 14, name: '车门-四门关', android: 'DOOR_CLOSE_ALL', opr: 14, value: '', tag: 13, timeout: 15, group: '实验', params: doorParams(0, 0) },
  { id: 15, name: '车门-停止', android: 'DOOR_STOP_ALL', opr: 15, value: '', tag: 13, timeout: 10, group: '实验', params: '' },
  { id: 16, name: '主驾车门-开', android: 'DOOR_OPEN_MAIN', opr: 13, value: '', tag: 13, timeout: 15, group: '实验', params: doorParams(1, 100) },
  { id: 17, name: '主驾车门-关', android: 'DOOR_CLOSE_MAIN', opr: 14, value: '', tag: 13, timeout: 15, group: '实验', params: doorParams(1, 0) },
  { id: 18, name: '副驾车门-开', android: 'DOOR_OPEN_SECOND', opr: 13, value: '', tag: 13, timeout: 15, group: '实验', params: doorParams(2, 100) },
  { id: 19, name: '副驾车门-关', android: 'DOOR_CLOSE_SECOND', opr: 14, value: '', tag: 13, timeout: 15, group: '实验', params: doorParams(2, 0) },
  { id: 20, name: '左后车门-开', android: 'DOOR_OPEN_LR', opr: 13, value: '', tag: 13, timeout: 15, group: '实验', params: doorParams(3, 100) },
  { id: 21, name: '左后车门-关', android: 'DOOR_CLOSE_LR', opr: 14, value: '', tag: 13, timeout: 15, group: '实验', params: doorParams(3, 0) },
  { id: 22, name: '右后车门-开', android: 'DOOR_OPEN_RR', opr: 13, value: '', tag: 13, timeout: 15, group: '实验', params: doorParams(4, 100) },
  { id: 23, name: '右后车门-关', android: 'DOOR_CLOSE_RR', opr: 14, value: '', tag: 13, timeout: 15, group: '实验', params: doorParams(4, 0) },

  // ── 寻车（16 闪灯+鸣笛 / 17 闪灯 / 18 鸣笛）──
  { id: 24, name: '寻车（闪灯+鸣笛）', android: 'CAR_SEARCH', opr: 16, value: '', tag: 16, timeout: 8, group: '寻车', params: '' },
  { id: 25, name: '寻车-仅闪灯', android: 'FIND_FLASH', opr: 17, value: '', tag: 17, timeout: 8, group: '寻车', params: '' },
  { id: 26, name: '寻车-仅鸣笛', android: 'FIND_WHISTLE', opr: 18, value: '', tag: 18, timeout: 8, group: '寻车', params: '' },

  // ── 唤醒 / 相机 ──
  { id: 27, name: '车辆唤醒', android: 'WAKEUP', opr: 19, value: '', tag: 19, timeout: 20, group: '实验', params: '' },
    // 【2026-11-14】官方 HzCameraCmdBody(TAKE_PHOTO=20, PANORAMIC=1, angleOfView=2)
  // → NetCmdEntity(opr=20, params=[{device:1,angleOfView:2}])。params 不带就是空拍/被拒。
  { id: 28, name: '360环视拍照', android: 'CAMERA_PHOTO', opr: 20, value: '', tag: 20, timeout: 25, group: '实验', params: '[{"device":1,"angleOfView":2}]' },
  { id: 29, name: '录像', android: 'CAMERA_RECORD', opr: 21, value: '', tag: 21, timeout: 25, group: '实验', params: '' },
  { id: 30, name: '播放录像', android: 'CAMERA_PLAY', opr: 22, value: '', tag: 22, timeout: 25, group: '实验', params: '' },
  { id: 31, name: '关闭录像', android: 'CAMERA_CLOSE', opr: 67, value: '', tag: 67, timeout: 15, group: '实验', params: '' },

  // ── 空调 ──
  { id: 32, name: '空调-开启', android: 'AIR_CONDITIONER_OPEN', opr: 23, value: '', tag: 23, timeout: 30, group: '实验', params: '[{"blowVol":240,"length":15,"modes":0,"temp":24.0}]' },
  { id: 33, name: '空调-关闭', android: 'AIR_CONDITIONER_CLOSE', opr: 24, value: '', tag: 24, timeout: 10, group: '实验', params: '' },
  { id: 34, name: '空调-温度 22℃', android: 'AC_TEMP', opr: 27, value: '', tag: 27, timeout: 10, group: '实验', params: onePct(22) },
  { id: 35, name: '空调-模式', android: 'AC_MODE', opr: 30, value: '', tag: 30, timeout: 10, group: '实验', params: '' },
  { id: 36, name: '空调-风量', android: 'AC_WIND', opr: 31, value: '', tag: 31, timeout: 10, group: '实验', params: '' },

  // ── 座椅 ──
  { id: 37, name: '座椅-加热开', android: 'SEAT_HEAT_OPEN', opr: 28, value: '', tag: 28, timeout: 10, group: '实验', params: '' },
  { id: 38, name: '座椅-加热关', android: 'SEAT_HEAT_CLOSE', opr: 29, value: '', tag: 29, timeout: 10, group: '实验', params: '' },
  { id: 39, name: '座椅-通风开', android: 'SEAT_VENT_OPEN', opr: 34, value: '', tag: 34, timeout: 10, group: '实验', params: '' },
  { id: 40, name: '座椅-通风关', android: 'SEAT_VENT_CLOSE', opr: 35, value: '', tag: 35, timeout: 10, group: '实验', params: '' },
  { id: 41, name: '座椅-展开', android: 'SEAT_UNFOLD', opr: 57, value: '', tag: 57, timeout: 15, group: '实验', params: '' },
  { id: 42, name: '座椅-折叠', android: 'SEAT_FOLD', opr: 58, value: '', tag: 58, timeout: 15, group: '实验', params: '' },

  // ── 除霜 / 充电 ──
  { id: 43, name: '除霜-开启', android: 'DEFROST_OPEN', opr: 32, value: '', tag: 32, timeout: 15, group: '除霜', params: '' },
  { id: 44, name: '除霜-关闭', android: 'DEFROST_CLOSE', opr: 33, value: '', tag: 33, timeout: 15, group: '除霜', params: '' },
  { id: 45, name: '开始充电', android: 'CHARGE_ON', opr: 36, value: '', tag: 36, timeout: 10, group: '充电', params: '' },
  { id: 46, name: '停止充电', android: 'CHARGE_OFF', opr: 37, value: '', tag: 37, timeout: 10, group: '充电', params: '' },
  { id: 47, name: '充电保温-自动', android: 'CHARGE_HEAT_AUTO', opr: 40, value: '', tag: 40, timeout: 10, group: '实验', params: '' },

  // ── 电源 / 导航 ──
  { id: 48, name: '一键启动', android: 'START', opr: 47, value: '', tag: 47, timeout: 25, group: '电源', params: '' },
  { id: 49, name: '导航下发', android: 'NAV_SEND', opr: 48, value: '', tag: 48, timeout: 15, group: '实验', params: '' },

  // ── 对外放电 ──
  { id: 50, name: '对外放电-开', android: 'DISCHARGE_OPEN', opr: 53, value: '', tag: 53, timeout: 15, group: '实验', params: '' },
  { id: 51, name: '对外放电-关', android: 'DISCHARGE_CLOSE', opr: 54, value: '', tag: 54, timeout: 15, group: '实验', params: '' },
  { id: 52, name: '放电 SOC 设 50%', android: 'DISCHARGE_SOC', opr: 59, value: '', tag: 59, timeout: 15, group: '实验', params: onePct(50) },

  // ── 灯光秀 / OTA ──
  { id: 53, name: '灯光秀-开', android: 'LIGHT_SHOW_OPEN', opr: 55, value: '', tag: 55, timeout: 20, group: '实验', params: '' },
  { id: 54, name: '灯光秀-关', android: 'LIGHT_SHOW_CLOSE', opr: 56, value: '', tag: 56, timeout: 20, group: '实验', params: '' },
  { id: 55, name: '灯光秀-播放模式', android: 'LIGHT_SHOW_PLAY', opr: 60, value: '', tag: 60, timeout: 20, group: '实验', params: '' },
  { id: 56, name: 'OTA-立即升级', android: 'OTA_NOW', opr: 50, value: '', tag: 50, timeout: 30, group: '实验', params: '' },
  { id: 57, name: 'OTA-预约升级', android: 'OTA_SUB', opr: 51, value: '', tag: 51, timeout: 30, group: '实验', params: '' },
  { id: 58, name: 'OTA-取消', android: 'OTA_CANCEL', opr: 52, value: '', tag: 52, timeout: 30, group: '实验', params: '' },
];

/** 界面分组顺序 */
export const CLOUD_GROUPS: string[] = [
  '常用', '魔毯', '车锁', '后备箱', '天窗', '车窗', '空调', '除霜', '充电', '寻车', '电源',
  // 【2026-10-31 12:4x】以下全部是「官方本车未开放」的指令，实测来源是 5s 上官方 App 的
  // 远程车控编辑器：本车可选项只有 车门锁/启动/充电/尾门/寻车/天窗通风/天窗/车窗/除霜 九项，
  // 「其他功能」是空的。其余 30 多条我们照旧保留，但收进「实验」组，默认不打扰。
  '实验'
];

/** 分组下的指令 */
export function cmdsOfGroup(g: string): CloudCmd[] {
  const out: CloudCmd[] = [];
  for (let i = 0; i < CLOUD_CMDS.length; i++) {
    if (CLOUD_CMDS[i].group === g) {
      out.push(CLOUD_CMDS[i]);
    }
  }
  return out;
}

/** 按 opr 找指令（同一 opr 可能有多条带不同 params 的，取第一条） */
export function cmdByOpr(opr: number): CloudCmd | null {
  for (let i = 0; i < CLOUD_CMDS.length; i++) {
    if (CLOUD_CMDS[i].opr === opr) {
      return CLOUD_CMDS[i];
    }
  }
  return null;
}

/** 按 opr 找指令（兼容旧名） */
export function findCmd(opr: number): CloudCmd | null {
  return cmdByOpr(opr);
}
