/**
 * 官方车况字典 —— 来源：哪吒官方 SDK assets/sdkConfig.json 的 vehicleStatus
 * （经第三方 App「哪吒L」assets/car_config.json 提取，sha256 见下）
 *
 * ⚠️ 车型/来源警告（2026-10-24 核实）：
 * - 该 car_config.json 的 meta 是 {"model":"EP30","appId":"3bdd8886a6261935"}，
 *   与 CloudCmd.ets 里那张指令表**同一份文件**，即同为 EP30 车型配置；
 *   本车自报 HZEP32（哪吒 L，VIN EXAMPLEVIN0000000）。
 *   【2026-10-24 更正】拿到官方包（com.hezhong.nezha 的 assets/sdkConfig.json，41458 B）
 *   后核对：其 data 只有 EP30 与 EP12 两个 model，且两者 vehicleStatus **完全相同**
 *   → 这张 45 字段表是**跨车型通用**的，不存在「EP30 专用、L 车型不适用」的问题。
 * - 本车云端返回的 123 个键里**缺一部分本表字段**（例如 doorsLockState 完全没有，
 *   它只存在于本表），因此界面渲染这些行时必须容忍取不到值。
 * - 文件自称 sourceSha256 = efbcd773…a706c（= 本文件 CAR_DICT_SHA256），
 *   但实际文件 sha256 = 61551bf5…c3f1f，且是单行重新序列化的派生副本。
 *   官方原件已于 2026-10-24 在一台备用机上找到：`哪吒汽车.apk`（com.hezhong.nezha，232MB，
 *   sha256 959e9c21…）的 assets/sdkConfig.json = 41458 B，可直接对照。
 * 判断：字段**名称/位宽/枚举**大概率跨车型通用（vehicleStatus.meta 声明
 * version 1.0 / length 408 / headerLength 0 / littleEndian 0），但**取值口径
 * 必须在本车实测确认**（车况页刷新后与官方 App 逐项比对），不要当作已验证事实。
 *
 * 这是**唯一权威**的字段表：字段名、位宽、单位、精度、枚举含义都在这里。
 * 关键几条：doorsLockState(0=Unlocked 1=Locked)、trunkState、四窗 flWindow…、
 * 胎压 rlTirePressure 精度 3.137、空调/座椅加热/充电状态。
 *
 * 2026-10-24：补上官方中文名 label 与语义分组 group，并让枚举翻译统一走
 * 官方 comment（ENUM_ZH），供车况界面直接渲染 —— 此前本文件只有位图解码，
 * 界面仍在用 CarStatus 里手写的字段表，与本字典并存、口径不一。
 */
export interface CarField {
  name: string;
  bits: number;
  comment: string;
  unit: string;
  factor: number;
  offset: number;
  /** 官方中文名（取自 comment 的字段名部分，界面直接显示） */
  label: string;
  /** 界面分组（按官方语义归类，非官方字段顺序） */
  group: string;
}

export const CAR_DICT: CarField[] = [
  { name: 'theHoodState', bits: 8, comment: '前舱盖开闭状态 0=Closed 1=Open', unit: '', factor: 0, offset: 0, label: '前舱盖', group: '门窗' },
  { name: 'trunkState', bits: 8, comment: '后尾门开闭状态 0=Fully Closed 1=Not Closed 2=Open to Custon Height 3=Fully Open 4=Cannot Close Area 5=Reserved1 6=Reserved2 7=Unknow', unit: '', factor: 0, offset: 0, label: '后尾门', group: '门窗' },
  { name: 'drivingDoorState', bits: 8, comment: '主驾门开闭状态 0=Closed 1=Secondary 2=Open 3=Unknow', unit: '', factor: 0, offset: 0, label: '主驾门', group: '门窗' },
  { name: 'passengerDoorState', bits: 8, comment: '副驾门开闭状态 0:Closed 1:Secondary 2:Open 3:Unknow', unit: '', factor: 0, offset: 0, label: '副驾门', group: '门窗' },
  { name: 'leftRearDoorState', bits: 8, comment: '后排主驾侧车门开闭状态 0:Closed 1:Secondary 2:Open 3:Unknow', unit: '', factor: 0, offset: 0, label: '左后门', group: '门窗' },
  { name: 'rightRearDoorState', bits: 8, comment: '后排副驾侧车门开闭状态 0:Closed 1:Secondary 2:Open 3:Unknow', unit: '', factor: 0, offset: 0, label: '右后门', group: '门窗' },
  { name: 'parkingLightsState', bits: 8, comment: '位置灯状态 0:Inactive 1:Active', unit: '', factor: 0, offset: 0, label: '位置灯', group: '底盘与电源' },
  { name: 'doorsLockState', bits: 8, comment: '门锁状态 0:Unlocked 1:Locked', unit: '', factor: 0, offset: 0, label: '门锁', group: '门窗' },
  { name: 'lowVoltageMode', bits: 8, comment: '低压电源模式 0:OFF 1:ACC 2:ON 3:Crank', unit: '', factor: 0, offset: 0, label: '电源模式', group: '底盘与电源' },
  { name: 'skylightState', bits: 8, comment: '天窗开闭状态 0:Closed 1:Opened', unit: '', factor: 0, offset: 0, label: '天窗', group: '门窗' },
  { name: 'chargingConnectState', bits: 8, comment: '充电线连接指示 0:Disconnect 1:CM Connect 2:FCM Connect 3:CMConnect 4:Unbelievable', unit: '', factor: 0, offset: 0, label: '充电枪', group: '电量与充电' },
  { name: 'gearState', bits: 8, comment: '档位显示信号 5:Flash N 6:Flash N + Sound 7:Indication 8:S 10:Flash P 11:Drive 12:Neutral 13:Reverse 14:Park 15:Invalid', unit: '', factor: 0, offset: 0, label: '档位', group: '底盘与电源' },
  { name: 'airConditionState', bits: 8, comment: '空调开启状态 0:OFF 1:ON', unit: '', factor: 0, offset: 0, label: '空调', group: '空调' },
  { name: 'autoState', bits: 8, comment: 'auto状态 0:OFF 1:ON', unit: '', factor: 0, offset: 0, label: 'AUTO', group: '空调' },
  { name: 'outdoorTemperatureAvailability', bits: 8, comment: '室外温度有效性 0:Invalid 1:Valid', unit: '', factor: 0, offset: 0, label: '室外温度有效性', group: '空调' },
  { name: 'outdoorTemperature', bits: 8, comment: '室外温度值 精度:0.5 偏移:-50 单位:℃', unit: '℃', factor: 0.5, offset: 0, label: '室外温度', group: '空调' },
  { name: 'driverSetTemperature', bits: 8, comment: '主驾设定温度 单位:℃', unit: '℃', factor: 0.5, offset: 0, label: '主驾设定温度', group: '空调' },
  { name: 'passengerSetTemperature', bits: 8, comment: '副驾设定温度 精度:0.5 偏移:-16 单位:℃', unit: '℃', factor: 0.5, offset: 0, label: '副驾设定温度', group: '空调' },
  { name: 'airConditionWindState', bits: 8, comment: '风速档位状态 0:无风档位 1:风速一档 2:风速二档 3:风速三档 4:风速四档 5:风速五档 6:风速六档 7:风速七档 14:AUTO', unit: '', factor: 0, offset: 0, label: '风速档', group: '空调' },
  { name: 'PTCState', bits: 8, comment: 'PTC 0=Off 1=Wait Fault 2=Sleep Fault 3=Operation', unit: '', factor: 0, offset: 0, label: 'PTC 加热', group: '空调' },
  { name: 'baseState', bits: 8, comment: '基本状态位 0:就绪电压正常enable之前 1:使能工作状态 2:控制电源接通电压不满足要求时 3:故障 4:诊断和标定', unit: '', factor: 0, offset: 0, label: '车辆状态', group: '底盘与电源' },
  { name: 'batteryChargingState', bits: 8, comment: '电池充电状态 0:Normal 1:Slow Charging 2:Fast Charging 3:Charge Achieved 4:Chager Fault 5:Heating 6:Charging While Heating 7:Not Ready', unit: '', factor: 0, offset: 0, label: '充电状态', group: '电量与充电' },
  { name: 'remainingChargingTime', bits: 16, comment: '交流充电完成剩余时间 精度:1 偏移:0 单位:min', unit: 'min', factor: 1, offset: 0, label: '剩余充电时长', group: '电量与充电' },
  { name: 'batterySoc', bits: 16, comment: '电池电量SOC 精度:0.01 偏移:0 单位:百分比', unit: '%', factor: 0.01, offset: 0, label: '电量', group: '电量与充电' },
  { name: 'availableMileage', bits: 16, comment: '续航里程 精度:1 偏移:0 单位:km', unit: 'km', factor: 1, offset: 0, label: '续航里程', group: '电量与充电' },
  { name: 'totalMileage', bits: 32, comment: '总计里程 精度:0.1 偏移:0 单位:km', unit: 'km', factor: 0.1, offset: 0, label: '总里程', group: '电量与充电' },
  { name: 'indoorTemperatureAvailability', bits: 8, comment: '室内温度有效性 0:Invalid 1:Valid', unit: '', factor: 0, offset: 0, label: '车内温度有效性', group: '空调' },
  { name: 'indoorTemperature', bits: 8, comment: '室内温度值 精度:0.5 偏移:-50 单位:℃', unit: '℃', factor: 0.5, offset: 0, label: '车内温度', group: '空调' },
  { name: 'flWindow', bits: 8, comment: '左前车窗开闭状态 0:Closed 1:Open', unit: '', factor: 0, offset: 0, label: '左前车窗', group: '车窗' },
  { name: 'frWindow', bits: 8, comment: '右前车窗开闭状态 0:Closed 1:Open', unit: '', factor: 0, offset: 0, label: '右前车窗', group: '车窗' },
  { name: 'rlWindow', bits: 8, comment: '左后车窗开闭状态 0:Closed 1:Open', unit: '', factor: 0, offset: 0, label: '左后车窗', group: '车窗' },
  { name: 'rrWindow', bits: 8, comment: '右后车窗开闭状态 0:Closed 1:Open', unit: '', factor: 0, offset: 0, label: '右后车窗', group: '车窗' },
  { name: 'driverSeatHeatingState', bits: 8, comment: '驾驶员座椅加热状态 0:Off 1:High 2:Med 3:Low', unit: '', factor: 0, offset: 0, label: '主驾座椅加热', group: '座椅' },
  { name: 'passengerSeatHeatingState', bits: 8, comment: '副驾座椅加热状态 0:Off 1:High 2:Med 3:Low', unit: '', factor: 0, offset: 0, label: '副驾座椅加热', group: '座椅' },
  { name: 'leftSeatHeatingBreakdown', bits: 8, comment: '左座椅加热故障 0:No failure 1:Failure', unit: '', factor: 0, offset: 0, label: '左座椅加热故障', group: '座椅' },
  { name: 'rightSeatHeatingBreakdown', bits: 8, comment: '右座椅加热故障 0:No failure 1:Failure', unit: '', factor: 0, offset: 0, label: '右座椅加热故障', group: '座椅' },
  { name: 'rlTirePressure', bits: 8, comment: '左后轮胎压力 精度:3.137 偏移:0 单位:℃', unit: '', factor: 3.137, offset: 0, label: '左后胎压', group: '轮胎' },
  { name: 'rlTireTemperature', bits: 8, comment: '左后轮胎温度 精度:1 偏移:-50 单位:℃', unit: '℃', factor: 50, offset: 0, label: '左后胎温', group: '轮胎' },
  { name: 'rrTirePressure', bits: 8, comment: '右后轮胎压力 精度:3.137 偏移:0 单位:℃', unit: '', factor: 3.137, offset: 0, label: '右后胎压', group: '轮胎' },
  { name: 'rrTireTemperature', bits: 8, comment: '右后轮胎温度 精度:1 偏移:-50 单位:℃', unit: '℃', factor: 50, offset: 0, label: '右后胎温', group: '轮胎' },
  { name: 'flTirePressure', bits: 8, comment: '左前轮胎压力 精度:3.137 偏移:0 单位:℃', unit: '', factor: 3.137, offset: 0, label: '左前胎压', group: '轮胎' },
  { name: 'flTireTemperature', bits: 8, comment: '左前轮胎温度 精度:1 偏移:-50 单位:℃', unit: '℃', factor: 50, offset: 0, label: '左前胎温', group: '轮胎' },
  { name: 'frTirePressure', bits: 8, comment: '右前轮胎压力 精度:3.137 偏移:0 单位:℃', unit: '', factor: 3.137, offset: 0, label: '右前胎压', group: '轮胎' },
  { name: 'frTireTemperature', bits: 8, comment: '右前轮胎温度 精度:1 偏移:-50 单位:℃', unit: '℃', factor: 50, offset: 0, label: '右前胎温', group: '轮胎' },
  { name: 'batteryMaxTemperature', bits: 8, comment: '电池最高温度 精度:1 偏移:-40 单位:℃', unit: '℃', factor: 40, offset: 0, label: '电池最高温', group: '电量与充电' },
];

/**
 * 官方枚举英文 → 中文。
 * 官方 comment 里的取值都是英文（Closed / Secondary / Fast Charging …），
 * 界面要中文，所以这里做统一映射；未命中的取值原样返回，不臆造。
 */
const ENUM_ZH: string[][] = [
  ['Fully Closed', '完全关闭'],
  ['Fully Open', '完全打开'],
  ['Cannot Close Area', '无法关闭区域'],
  ['Not Closed', '未关紧'],
  ['Open to Custon Height', '开启至自定义高度'],
  ['Open to Custom Height', '开启至自定义高度'],
  ['Reserved1', '保留1'],
  ['Reserved2', '保留2'],
  ['Closed', '关闭'],
  ['Opened', '打开'],
  ['Open', '打开'],
  ['Secondary', '半开'],
  ['Unknow', '未知'],
  ['Unknown', '未知'],
  ['Locked', '已上锁'],
  ['Unlocked', '未上锁'],
  ['Inactive', '关'],
  ['Active', '开'],
  ['Crank', '启动'],
  ['Disconnect', '未插枪'],
  ['CM Connect', '已插枪(慢)'],
  ['FCM Connect', '已插枪(快)'],
  ['CMConnect', '已插枪'],
  ['Unbelievable', '异常'],
  ['Flash N', '闪N'],
  ['Flash N + Sound', '闪N+提示音'],
  ['Flash P', '闪P'],
  ['Indication', '指示'],
  ['Drive', '前进挡'],
  ['Neutral', '空挡'],
  ['Reverse', '倒挡'],
  ['Park', '驻车挡'],
  ['Invalid', '无效'],
  ['Valid', '有效'],
  ['Wait Fault', '等待/故障'],
  ['Sleep Fault', '休眠/故障'],
  ['Operation', '运行中'],
  ['Normal', '正常'],
  ['Slow Charging', '慢充中'],
  ['Fast Charging', '快充中'],
  ['Charge Achieved', '充电完成'],
  ['Chager Fault', '充电故障'],
  ['Heating', '加热中'],
  ['Charging While Heating', '边充边加热'],
  ['Not Ready', '未就绪'],
  ['No failure', '正常'],
  ['Failure', '故障'],
  ['High', '高'],
  ['Med', '中'],
  ['Low', '低'],
  ['OFF', '关'],
  ['ON', '开'],
  ['Off', '关'],
  ['On', '开'],
  ['AUTO', '自动'],
];

function zhOf(en: string): string {
  for (let i = 0; i < ENUM_ZH.length; i++) {
    if (ENUM_ZH[i][0] === en) {
      return ENUM_ZH[i][1];
    }
  }
  return en;
}

/** 解析 comment 里的 "0=Closed 1=Open" / "0:Closed 1:Secondary" 取值表，返回中文 */
function enumFromComment(comment: string, raw: number): string {
  const seps: string[] = ['=', ':'];
  for (let s = 0; s < seps.length; s++) {
    const sep: string = seps[s];
    if (comment.indexOf('0' + sep) < 0) {
      continue;
    }
    // 逐段扫描，找 "<数字><sep><英文值>"，值到下一个空格后接数字为止
    let i = 0;
    while (i < comment.length) {
      const numStart = i;
      while (i < comment.length && comment.charAt(i) >= '0' && comment.charAt(i) <= '9') {
        i++;
      }
      if (i > numStart && i < comment.length && comment.charAt(i) === sep) {
        const num = Number.parseInt(comment.substring(numStart, i), 10);
        const vStart = i + 1;
        let vEnd = comment.length;
        // 值结束于「空格 + 数字 + sep」或字符串结束
        let k = vStart;
        while (k < comment.length) {
          if (comment.charAt(k) === ' ') {
            let m = k + 1;
            while (m < comment.length && comment.charAt(m) >= '0' && comment.charAt(m) <= '9') {
              m++;
            }
            if (m > k + 1 && m < comment.length && (comment.charAt(m) === '=' || comment.charAt(m) === ':')) {
              vEnd = k;
              break;
            }
          }
          k++;
        }
        const en = comment.substring(vStart, vEnd).trim();
        if (num === raw) {
          return zhOf(en);
        }
        i = vEnd;
        continue;
      }
      i++;
    }
  }
  return '';
}

/** 枚举字段翻成中文，数值字段按官方精度/偏移/单位换算 */
export function fieldText(f: CarField, raw: number): string {
  const c = f.comment;
  if (c.indexOf('0=') >= 0 || c.indexOf('0:') >= 0) {
    const e = enumFromComment(c, raw);
    if (e.length > 0) {
      return e;
    }
  }
  if (f.factor > 0) {
    const v = raw * f.factor + f.offset;
    return (Math.round(v * 100) / 100) + f.unit;
  }
  return String(raw);
}

/** 按字段名取官方中文名（找不到返回空串） */
export function dictLabel(name: string): string {
  for (let i = 0; i < CAR_DICT.length; i++) {
    if (CAR_DICT[i].name === name) {
      return CAR_DICT[i].label;
    }
  }
  return '';
}

/** 按字段名取字段定义（找不到返回 null） */
export function dictField(name: string): CarField | null {
  for (let i = 0; i < CAR_DICT.length; i++) {
    if (CAR_DICT[i].name === name) {
      return CAR_DICT[i];
    }
  }
  return null;
}

