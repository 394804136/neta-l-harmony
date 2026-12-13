/**
 * 云端车况字段 → 中文行
 *
 * 语义来源：官方 SDK `com.hezhong.nezha assets/sdkConfig.json` 的 vehicleStatus 规范
 * （45 个字段，含 0=Closed / 1=Secondary / 2=Open / 3=Unknown 这类取值定义），
 * 经第三方 App「哪吒L」(app.netal) 的 assets/car_config.json 提取。
 *
 * getAppVehicleData 返回 JSON（实测：vehicleBasic / doorCoverStatus …），
 * 因此这里做「字段名 → 中文标签 + 取值翻译」，遇到未登记字段就原样展示（不猜）。
 */

import { dictField, dictLabel, fieldText } from './CarDict';

// 【2026-11-18 20:5x】本次渲染里解析到的云端充电状态（-1 未知 / 0 未充 / 1 充电中 / 3 未充电）
// 字段表里 chargingStatus 排在 obcCharge* 之前，所以映射电压电流时能读到它。
let CHG_STATE_NOW: number = -1;
// 【2026-11-18 20:5x 用户要求「充电时也要实时显示」】车机真值说在充电时，
// 不再等云端那 60 秒一刷的 chargingStatus，直接把这些读数放出来。
let CHG_TRUTH_ON: boolean = false;


/** Index 侧每 2 秒把车机真值的充电状态推进来 */
export function setChargingTruth(on: boolean): void {
  CHG_TRUTH_ON = on;
}

export interface StatusRow {
  label: string;
  value: string;
  /** 打开/未上锁这类需要注意的状态（界面标红） */
  warn: boolean;
  /** 分组标题行 */
  head: boolean;
  /** 所属分组键（用于界面去重：充电信息已在「续航/充电」卡里显示时隐藏这一组） */
  g: string;
}

interface Fmt {
  text: string;
  warn: boolean;
}

/** 字段名 → 中文（节选自官方 vehicleStatus 规范 comment） */
const LABELS: string[][] = [
  ['soc', '电量'],
  ['batterySoc', '电量'],
  ['mileage', '总里程'],
  ['totalMileage', '总里程'],
  ['remainMileage', '剩余续航'],
  ['availableMileage', '剩余续航'],
  ['endurance', '剩余续航'],
  ['speed', '车速'],
  ['chargeStatus', '充电状态'],
  ['batteryChargingState', '充电状态'],
  ['remainingChargingTime', '剩余充电时长'],
  ['chargingConnectState', '充电枪'],
  ['vehicleStatus', '车辆状态'],
  ['baseState', '车辆状态'],
  ['lowVoltageMode', '电源模式'],
  ['gearState', '档位'],
  ['doorsLockState', '门锁'],
  ['doorFLStatus', '左前门'],
  ['doorFRStatus', '右前门'],
  ['doorRLStatus', '左后门'],
  ['doorRRStatus', '右后门'],
  ['drivingDoorState', '左前门'],
  ['passengerDoorState', '右前门'],
  ['leftRearDoorState', '左后门'],
  ['rightRearDoorState', '右后门'],
  ['trunkStatus', '后备箱'],
  ['trunkState', '后备箱'],
  ['hoodStatus', '前舱盖'],
  ['theHoodState', '前舱盖'],
  ['coverFrontStatus', '前舱盖'],
  ['coverRearStatus', '后备箱'],
  ['skylightState', '天窗'],
  ['flWindow', '左前车窗'],
  ['frWindow', '右前车窗'],
  ['rlWindow', '左后车窗'],
  ['rrWindow', '右后车窗'],
  ['airConditionState', '空调'],
  ['autoState', '自动空调'],
  ['airConditionWindState', '风速档'],
  ['PTCState', 'PTC加热'],
  ['indoorTemperature', '车内温度'],
  ['outdoorTemperature', '车外温度'],
  ['driverSetTemperature', '主驾设定温度'],
  ['passengerSetTemperature', '副驾设定温度'],
  ['flTirePressure', '左前胎压'],
  ['frTirePressure', '右前胎压'],
  ['rlTirePressure', '左后胎压'],
  ['rrTirePressure', '右后胎压'],
  ['flTireTemperature', '左前胎温'],
  ['frTireTemperature', '右前胎温'],
  ['rlTireTemperature', '左后胎温'],
  ['rrTireTemperature', '右后胎温'],
  ['batteryMaxTemperature', '电池最高温'],
  ['driverSeatHeatingState', '主驾座椅加热'],
  ['passengerSeatHeatingState', '副驾座椅加热'],
  ['parkingLightsState', '位置灯'],
  ['dcStatus', '直流充电状态'],
  ['totalCurrent', '总电流'],
  ['acStatus', '交流充电状态'],
  ['chargePower', '充电功率'],
  ['powerChargeTime', '剩余充电时长'],
  // 【2026-11-08 08:5x】原来写的是 remainChargeTime，云端根本没有这个键
  // （充电中导出原始 125 键里查到的是 powerChargeTime，单位=分钟，336→335 一分钟减 1）
  ['chargingStatus', '充电状态'],
  ['vehicleStatus', '车辆状态'],
  ['bmsBatteryTotalCapacity', '电池容量'],
  ['obcChargeVoltage', '充电电压（直流侧）'],
  ['obcChargeVoltageInp', '充电电压（交流输入）'],
  ['obcChargeCurrent', '充电电流']
];

/** 分组标题 */
const GROUP_TITLES: string[][] = [
  ['vehicleBasic', '基本'],
  ['doorCoverStatus', '门窗'],
  ['airConditionStatus', '空调'],
  ['tireStatus', '胎压'],
  ['windowStatus', '车窗'],
  ['seatStatus', '座椅'],
  // 【2026-11-21 13:5x】原来没登记的分组会直接显示英文键名（截图里的 enduranceStatus）
  ['enduranceStatus', '电池与续航'],
  ['batteryStatus', '电池'],
  ['chargingStatus', '充电'],
  ['drivingStatus', '行驶'],
  ['locationStatus', '位置'],
  ['powerStatus', '电源'],
  ['bodyStatus', '车身']
];

/** 字段是否登记过中文名（未登记的一律不显示，避免界面出现一堆英文） */
function known(key: string): boolean {
  if (dictField(key) !== null) {
    return true;   // 官方 vehicleStatus 规范里有的字段
  }
  for (let i = 0; i < LABELS.length; i++) {
    if (LABELS[i][0] === key) {
      return true;
    }
  }
  return false;
}

function labelOf(key: string): string {
  // 官方字典优先，界面文案与官方 App 一致
  const official = dictLabel(key);
  if (official.length > 0) {
    return official;
  }
  for (let i = 0; i < LABELS.length; i++) {
    if (LABELS[i][0] === key) {
      return LABELS[i][1];
    }
  }
  return key;
}

function groupTitle(key: string): string {
  for (let i = 0; i < GROUP_TITLES.length; i++) {
    if (GROUP_TITLES[i][0] === key) {
      return GROUP_TITLES[i][1];
    }
  }
  return key;
}

function mk(text: string, warn: boolean): Fmt {
  return { text: text, warn: warn };
}

/**
 * 需要标红的取值（打开 / 未上锁 / 故障）。
 * 走官方字典的字段也用这套判定，保证换文案不改告警语义。
 */
function isWarn(key: string, n: number): boolean {
  if (key === 'doorsLockState') {
    return n !== 1;                    // 0=Unlocked → 标红
  }
  if (key === 'theHoodState' || key === 'trunkState' || key === 'skylightState'
    || key === 'flWindow' || key === 'frWindow' || key === 'rlWindow' || key === 'rrWindow') {
    return n !== 0;                    // 非关闭 → 标红
  }
  if (key.indexOf('Door') >= 0 || key.indexOf('door') >= 0) {
    return n === 1 || n === 2;         // 半开 / 打开
  }
  if (key.indexOf('Breakdown') >= 0) {
    return n === 1;                    // Failure
  }
  return false;
}

/** 0=Closed 1=Secondary 2=Open 3=Unknown（官方规范） */
function doorText(n: number): Fmt {
  if (n === 0) {
    return mk('关闭', false);
  }
  if (n === 1) {
    return mk('半开', true);
  }
  if (n === 2) {
    return mk('打开', true);
  }
  if (n === 3) {
    return mk('未知', false);
  }
  return mk(String(n), false);
}

/** 把单个字段翻成可读文本 */
function formatValue(key: string, raw: Object): Fmt {
  const s = String(raw);
  const n = Number(s);
  const isNum: boolean = s.length > 0 && !isNaN(n);

  // ── 官方 vehicleStatus 规范优先 ──
  // 字段名在 CAR_DICT 里就用官方枚举中文 / 精度 / 偏移 / 单位，
  // 界面文案因此与官方 App 一致（trunkState 的 8 种取值全覆盖）。
  const df = dictField(key);
  if (df !== null && isNum) {
    return mk(fieldText(df, n), isWarn(key, n));
  }

  // 【2026-11-08 09:0x】用户问「基本栏的 1 / 1 / 2 / 总电流 9921 是什么」。
  // 这几个字段官方没有可查的中文枚举，所以不硬翻译，而是把「单位/性质」标出来：
  if (key === 'powerChargeTime' && isNum) {
    // 【2026-11-18 20:4x 用户反馈「没充电却显示剩余充电时长 1092 小时」】
    // 实测：没充电时云端这颗字段会给残值（1092h14m ≈ 45 天），65534/65535 也是哨兵。
    // 充电中实测是 336→335 分钟这种正常量级，所以 >12 小时一律按残值屏蔽。
    if (n <= 0 || n >= 65534 || n > 720) {
      return mk('—', false);
    }
    if (CHG_STATE_NOW !== 1 && !CHG_TRUTH_ON) {
      return mk('—', false);
    }
    const h = Math.floor(n / 60);
    const m = n % 60;
    const dur = h > 0 ? (h + ' 小时 ' + m + ' 分') : (m + ' 分钟');
    // 【2026-11-21 13:4x】用户要"预计几点充满"：这里直接算出来跟在时长后面
    const etaD = new Date(Date.now() + n * 60000);
    const hh = etaD.getHours() < 10 ? ('0' + etaD.getHours()) : String(etaD.getHours());
    const mm2 = etaD.getMinutes() < 10 ? ('0' + etaD.getMinutes()) : String(etaD.getMinutes());
    const nowD = new Date();
    const cross = etaD.getDate() !== nowD.getDate() ? '（明天）' : '';
    return mk(dur + ' · 约 ' + hh + ':' + mm2 + cross + ' 充满', false);
  }
  // 【2026-11-08 09:1x 定标完成】充电中同一时刻的原始值 + 三处独立验算：
  //   ① battery12Voltage 138 ×0.1 = 13.8 V   （12V 电池充电电压标准值）
  //   ② totalVoltage 3593 ×0.1 = 359.3 V 与 obcChargeVoltage 7175 ×0.05 = 358.8 V 相互吻合
  //      （电池包额定 341V，充电时 359V 合理）
  //   ③ 交流侧 208.8V × 15.0A = 3.13 kW、直流侧 358.8V × 7.75A = 2.78 kW，
  //      OBC 效率 89%（典型 88~92%）；且 SOC 16 分钟涨 2% ⇒ 3.02 kW，三处自洽
  //   → 电压刻度：totalVoltage/battery12Voltage = 0.1 V；obc* = 0.05 V
  //     电流刻度：obc* = 0.05 A；totalCurrent = 0.001 A
  if (key === 'totalVoltage' && isNum) {
    return mk((n * 0.1).toFixed(1) + ' V', false);
  }
  if (key === 'battery12Voltage' && isNum) {
    return mk((n * 0.1).toFixed(1) + ' V', false);
  }
  // 【2026-11-18 20:5x 用户要求：没充电就别显示】OBC 断电后仍上报残值
  // （实测 obcVoltage=7077→353.9V、obcCurrent=13→0.65A），不是真实读数。
  if (key === 'obcChargeVoltage' || key === 'obcChargeVoltageInp'
    || key === 'obcChargeCurrent' || key === 'obcChargeCurrentInp') {
    if (CHG_STATE_NOW !== 1 && !CHG_TRUTH_ON) {
      return mk('—', false);
    }
  }
  // 【b6059】总电流口径：原始值 ×0.001 A（2026-11-08 与 OBC 电压/功率三处验算过）。
  //   未充电时它不是 0（车机醒着就有 10 A 左右），实测 10.00→10.01 会小幅跳动，
  //   说明是活数据（低压/DC-DC 侧电流），不是残值 → 不做隐藏，只把口径写清楚。
  if (key === 'totalCurrent') {
    return mk((n * 0.001).toFixed(2) + ' A', false);
  }
  if (key === 'obcChargeVoltage' && isNum) {
    return mk((n * 0.05).toFixed(1) + ' V', false);
  }
  if (key === 'obcChargeVoltageInp' && isNum) {
    return mk((n * 0.05).toFixed(1) + ' V', false);
  }
  if (key === 'obcChargeCurrent' && isNum) {
    return mk((n * 0.05).toFixed(2) + ' A', false);
  }
  if (key === 'obcChargeCurrentInp' && isNum) {
    return mk((n * 0.05).toFixed(2) + ' A', false);
  }
  if (key === 'totalCurrent' && isNum) {
    return mk((n * 0.001).toFixed(2) + ' A', false);
  }
  if (key === 'chargeStatus' || key === 'chargingStatus') {
    // 【2026-11-08 09:0x】充电中实测 = 1，同一时刻车机 HZ_CHARGE_STATE 也是 1 →
    // 1 = 充电中；0 按「未充电」显示（拔枪后可复核）。
    // 【2026-11-18 20:4x】3 在「静止未插枪」和「行驶中」两次样本里都出现 → 记为未充电
    CHG_STATE_NOW = n;
    if (n === 1) {
      return mk('充电中', false);
    }
    if (n === 0 || n === 3) {
      return mk('未充电', false);
    }
    return mk(s + '（状态码）', false);
  }
  if (key === 'vehicleStatus') {
    // 【2026-11-21 13:4x 三组对照修正】原来把 2 当成"行驶"，但充电中车速 0 也报 2：
    //   11-18 20:4x  车速 8km/h  → 2
    //   11-21 13:35  充电中 0km/h → 2（截图里显示"行驶"就是这里错了）
    // 结论：2 = 上电（READY），不是行驶；行驶要看车速。
    if (n === 1) {
      return mk('驻车（下电）', false);
    }
    if (n === 2) {
      return mk('上电（READY）', false);
    }
    return mk(s + '（状态码·待定标）', false);
  }
  if (key === 'dcStatus' || key === 'acStatus') {
    // 【2026-11-21 13:5x】实测慢充中 dcStatus 也 = 1 → 1 就是"充电中"，跟交直流无关；
    // 0/其它值语义仍未标定，继续如实标注。
    if (n === 1) {
      return mk('充电中', false);
    }
    if (n === 0) {
      return mk('未充电', false);
    }
    return mk(s + '（状态码·待定标）', false);
  }
  if (key === 'bmsBatteryTotalCapacity' && isNum) {
    // 【2026-11-08 09:0x 定标】云端 11800 → 118 Ah（单位 0.01 Ah）。
    // 交叉验证：手册电池规格表里 2101TFA = 341V / 118Ah / 40.27kWh，
    // 而本车车型为「增程310闪充PRO版」，容量与之吻合。
    // kWh 按手册总成额定电压 341V 折算：118Ah × 341V ÷ 1000 ≈ 40.2 kWh。
    const ah = n / 100;
    const kwh = ah * 341 / 1000;
    return mk(ah.toFixed(0) + ' Ah（约 ' + kwh.toFixed(1) + ' kWh）', false);
  }

  if (key === 'soc' || key === 'batterySoc') {
    return mk(s + '%', false);
  }
  // 里程：云端与车端实测同一数字 183840，按 0.1km 换算
  if ((key === 'mileage' || key === 'totalMileage') && isNum) {
    return mk((n / 10).toFixed(1) + ' km', false);
  }
  if ((key === 'remainMileage' || key === 'availableMileage' || key === 'endurance') && isNum) {
    return mk(String(n) + ' km', false);
  }
  if (key === 'speed' && isNum) {
    // 车速与里程同为 0.1 单位（官方 NetV3ConditionConverter: getSpeed()/10，>=65534 无效）
    return n >= 65534 ? mk('—', false) : mk((n / 10).toFixed(0) + ' km/h', false);
  }
  if (key === 'doorsLockState' && isNum) {
    return n === 1 ? mk('已上锁', false) : mk('未上锁', true);
  }
  if (key === 'theHoodState' && isNum) {
    return n === 0 ? mk('关闭', false) : mk('打开', true);
  }
  if (key === 'trunkState' && isNum) {
    if (n === 0) {
      return mk('关闭', false);
    }
    return n === 1 ? mk('未关紧', true) : mk('打开', true);
  }
  if (key === 'skylightState' && isNum) {
    return n === 0 ? mk('关闭', false) : mk('打开', true);
  }
  if ((key.indexOf('Door') >= 0 || key.indexOf('door') >= 0 || key === 'trunkStatus'
    || key === 'hoodStatus' || key === 'coverFrontStatus' || key === 'coverRearStatus') && isNum) {
    return doorText(n);
  }
  if (key.indexOf('Window') >= 0 && isNum) {
    if (n === 0) {
      return mk('关闭', false);
    }
    return n === 1 ? mk('打开', true) : mk(s, false);
  }
  if (key === 'chargingConnectState' && isNum) {
    return n === 0 ? mk('未插枪', false) : mk('已插枪', false);
  }
  if (key === 'airConditionState' && isNum) {
    return n === 1 ? mk('开', false) : mk('关', false);
  }
  return mk(s.length > 24 ? s.substring(0, 24) : s, false);
}

/**
 * 解析 getAppVehicleData 的 data（JSON 字符串）→ 逐行展示。
 * 只翻译已知字段；未知字段原样列出（用字段名当标签），不做猜测。
 */
export function cloudRows(json: string): StatusRow[] {
  const rows: StatusRow[] = [];
  let root: Record<string, Object>;
  try {
    root = JSON.parse(json) as Record<string, Object>;
  } catch (e) {
    return rows;
  }
  const groups = Object.keys(root);
  for (let i = 0; i < groups.length; i++) {
    const gk = groups[i];
    const gv = root[gk];
    if (gv === undefined || gv === null) {
      continue;
    }
    // ★ 坑：ArkTS 里 String(对象) 得到 "[object Object]"，以前据此判断"不是对象" →
    //   所有分组都被当成标量显示成 [object Object]。改用 JSON.stringify 判定。
    let gs = '';
    try {
      gs = JSON.stringify(gv);
    } catch (e) {
      gs = '';
    }
    if (gs.length === 0 || !gs.startsWith('{')) {
      if (!known(gk)) {
        continue;   // 未登记字段不显示
      }
      const f0 = formatValue(gk, gv);
      rows.push({ label: labelOf(gk), value: f0.text, warn: f0.warn, head: false, g: gk });
      continue;
    }
    const obj = gv as Record<string, Object>;
    const keys = Object.keys(obj);
    if (keys.length === 0) {
      continue;
    }
    // 先把该组里已登记的字段收集出来，没有内容就不显示这个分组标题
    const body: StatusRow[] = [];
    for (let j = 0; j < keys.length; j++) {
      const k = keys[j];
      const val = obj[k];
      if (val === undefined || val === null || !known(k)) {
        continue;
      }
      // 【2026-11-21 13:5x 用户问"为什么有两个充电中"】
      // chargeStatus=整车充电状态、dcStatus=直流充电机状态码，同一时刻都为 1 → 界面上两行一样。
      // 有 chargeStatus 就只留它，dcStatus/acStatus 不再单独占一行。
      if ((k === 'dcStatus' || k === 'acStatus')
        && obj['chargeStatus'] !== undefined && obj['chargeStatus'] !== null) {
        continue;
      }
      const f = formatValue(k, val);
      body.push({ label: labelOf(k), value: f.text, warn: f.warn, head: false, g: gk });
    }
    if (body.length === 0) {
      continue;
    }
    rows.push({ label: groupTitle(gk), value: '', warn: false, head: true, g: gk });
    for (let j = 0; j < body.length; j++) {
      rows.push(body[j]);
    }
  }
  return rows;
}
