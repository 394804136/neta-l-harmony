// 【b6133】实时画面独立成页（连续抓帧、不录像）；360 页回退到 b6131 的样子
// 【b6132】360 寻车：加「看 4 秒」实时画面（NAS 抓车机环视屏 4 秒回放）
// 【b6131】360 寻车：图取到手机后让 NAS 删掉那批，旧归档 3 天自动清
// 【b6130】360 寻车：文案改成实拍结果（行车记录仪 + 四周四宫格），重复前视图去重
// 【b6129】360 寻车：按官方协议依次下发 device=1/2/3，并把最近 5 分钟的文件全拉回来
// 【b6128】360 寻车：点击即落日志 + 全流程异常兜底（定位按钮点了没反应）
// 【b6127】360 寻车：findFileUrl 全过程落日志（eventId / 返回码 / fileList 张数）
// 【b6126】360 寻车：改走官方链路 —— 命令返回 eventId → findFileUrl 取云端四视图（不依赖车机屏幕）
// 【b6125】360 寻车：前视先出、四宫格后台补拍，页面盯着直到四宫格落盘
// 【b6124】360 寻车：缺四宫格时远程拉起车机环视自动补拍；任何旧图都注明车机原图时间
// 【b6123】360 寻车：拼接图带车机原图时间，不是本次就如实标注（车机没重拼时会把旧图递过来）
// 【b6122】远程车控页「自动」档补上蓝牙优先（原来只有云端和蓝牙两态，自动=云端）
// 【b6121】发射门槛真正生效 + 「平滑样本」不再写死 3，按面板值判
// 【b6121】发射门槛真正生效：「链路健康」通道不再按固定 -88 放行
// 【b6120】建连提前到「发送解锁门槛 −7dBm」：车端先自己解锁，到门槛还没解锁才补发帧
// 【b6118】移除星闪自检探针
// 【b6117】手机图标恢复方形（手表用独立的 wear_icon_round）
// 【b6116】星闪自检权限日志
// 【b6115】星闪自检：手机侧扫描周边星闪设备并对每台启动测距（日志 [nl]，手表侧广播 0000F100）
import { router } from '@kit.ArkUI';
import { JsonSafe } from '../core/JsonSafe';
import { common, abilityAccessCtrl, Permissions, Want, bundleManager } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { promptAction } from '@kit.ArkUI';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { DeviceKey } from '../core/Key';
import { keyIDsOf, whiteListKeyIDs, sharedKeyIDsOf, ownerKeyIDsOf } from '../core/KeyParse';
import { NearCmdDef, NEAR_MAIN, NEAR_TRUNK } from '../core/NearCmd';
import { maskLogLine } from '../core/Privacy';
import { AbilityKeeper } from '../core/AbilityKeeper';
import { CfgSync } from '../core/CfgSync';
import { Motion } from '../core/Motion';
import { KeyFixWizard } from './dialogs/KeyFixWizard';
import { ShareListDialog, ShareRec } from './dialogs/ShareListDialog';
import { ShareKeyDialog } from './dialogs/ShareKeyDialog';
import { BkPassDialog } from './dialogs/BkPassDialog';
import { UpdateDialog } from './dialogs/UpdateDialog';
import { BatteryDialog } from './dialogs/BatteryDialog';
import { ParkDialog } from './dialogs/ParkDialog';
import { MagicCockpitDialog } from './dialogs/MagicCockpitDialog';
import { AcReserveDialog } from './dialogs/AcReserveDialog';
import { fetchChgTruth, remainFromTruth, ChgTruth, ChgRemain } from '../core/ChgTruth';
import { fetchLockTruth, LockTruth } from '../core/LockTruth';
import { fetchCarTruth, tiresText, CarTruth } from '../core/CarTruth';
import { localAcPower, localSetTemp, localSet } from '../core/LocalAc';
import { Share, ShareItem } from '../core/Share';
import { Accounts, Acct } from '../core/Accounts';
import { b64encode, b64decode, utf8, sha256Hex } from '../core/Hex';
import { KeyData, parseKeyData } from '../core/KeyData';
import { Provision, VehicleLite } from '../core/Provision';
import { ApiResp } from '../core/Api';
import { NetaBle, ScannedDevice } from '../core/Ble';
import { NetaSession, SessionConfig } from '../core/Session';
import { Store } from '../core/Store';
import { Rssi } from '../core/RssiCfg';
import { geoLocationManager } from '@kit.LocationKit';
import { AutoUnlockEngine } from '../core/AutoUnlock';
import { AutoUnlockConfig, defaultConfig } from '../core/UnlockPolicy';
import { CloudCmd, CLOUD_CMDS, CLOUD_GROUPS, cmdsOfGroup, findCmd } from '../core/CloudCmd';
import { cmdIcon } from '../core/CmdIcon';
import { buildLogText } from '../core/LogWorker';
import { KeyStore } from '../core/KeyStore';
import { LogFile } from '../core/LogFile';
import { ApiCheck } from '../core/ApiCheck';

import { taskpool } from '@kit.ArkTS';
import { connection, http } from '@kit.NetworkKit';
import { connection as btConnection } from '@kit.ConnectivityKit';
import { StatusRow, cloudRows, setChargingTruth } from '../core/CarStatus';
import { AnimIcon, BlinkDot } from './components/AnimIcon';
import { StateIcon } from './components/StateIcon';
import { StatTile } from './components/StatTile';
import { CtrlTile } from './components/CtrlTile';
import { CabinTile } from './components/CabinTile';
import { Theme } from '../core/Theme';
import { CarProfileCard } from './sections/CarProfileCard';
import { AmapKeyCard } from './sections/AmapKeyCard';
import { CloudTestPage } from './sections/CloudTestPage';
import { LiveFeed } from '../core/LiveFeed';
import { ConfigurationConstant } from '@kit.AbilityKit';
import { Updater, UpdateInfo } from '../core/Updater';
import { Backup, Identity, BackupMeta, BackupNote } from '../core/Backup';
import { BleVeStatus, bleStatusSummary } from '../core/VeStatus';
import { formProvider, formBindingData } from '@kit.FormKit';
import { commonEventManager, BusinessError } from '@kit.BasicServicesKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { workScheduler } from '@kit.BackgroundTasksKit';
import { Notify } from '../core/Notify';
import { notificationManager } from '@kit.NotificationKit';
import { CarLocApi, CarLoc, PhoneLoc } from '../core/CarLoc';
import { wgs84ToGcj02, LatLon, distanceMeters } from '../core/Geo';
import { fileIo as fs } from '@kit.CoreFileKit';

/** Asset Store 里钥匙的别名 */
const KEY_ALIAS: string = 'netal.keyData';

/** 【2026-10-29 22:2x】调试日志的筛选项（按 tag / 级别过滤） */
const LOG_FILTERS: string[] = ['全部', '错误', '蓝牙', '钥匙', '云端', '定位', '地图'];

/** 桌面卡片数据（ArkTS 不允许未声明类型的对象字面量） */
interface AccountProfile {
  v: string;
  phone: string;
  userName: string;
  pri: string;
  pub: string;
  keyData: string;
  keyID: string;
  ts: string;
}

interface CardPayload {
  title: string;
  status: string;
  ok: string;
  lockOn: string;
  trunkOn: string;
  /** 电量（%）与续航（km），空串表示还没拿到 */
  soc?: string;
  range?: string;
  /** 蓝牙链路：'on' / 'off' */
  link?: string;
  /** 油量百分比（0~100，取不到为空） */
  fuel?: string;
  /** 纯电续航 / 油续航（km，已按官方 raw/10 换算） */
  evRange?: string;
  oilRange?: string;
  /** 充电中才有值，形如「78% · 2.7kW」；不充电必须为空串（卡片上整块隐藏） */
  chg?: string;
  /** 这张卡片自己的尺寸（'2*2' / '2*4'…）：大卡片走宽布局 */
  dim?: string;
  /** 上次刷新时间 HH:MM（大卡片显示） */
  upd?: string;
}

/**
 * 卡片快照：卡片要用的**全部字段**打包成一个 JSON 写进 pref 的单键 'cardSnap'。
 * 一次 flush 写完 = 原子，卡片扩展（独立进程）读到的要么是上一份、要么是这一份，
 * 不会出现"大卡新、小卡旧"这种半截状态。
 */
/**
 * 卡片按钮请求：卡片扩展收到点击后如果发现 App 还活着，就把它写进 pref 的 'cardCmd'，
 * 由 App 用**自己的**车控通道执行（App 里有完整的"云端失败→蓝牙近场"兜底，
 * 扩展进程没有蓝牙会话，只能走云端）。
 */
interface CardCmd {
  op: string;
  at: number;
}

interface CardSnapshot {
  title: string;
  status: string;
  ok: string;
  lockOn: string;
  trunkOn: string;
  soc: string;
  fuel: string;
  evRange: string;
  oilRange: string;
  range: string;
  link: string;
  upd: string;
  /** '1' = 已登录（卡片扩展据此判断要不要显示车况） */
  logged: string;
  /** 卡片按钮下发指令要用的 token */
  tk: string;
  /** '1' = 本机有数字钥匙（蓝牙通道可用，与云端是否登录无关） */
  keyOk: string;
  /** 每写一次 +1，排查用 */
  rev: number;
  /** 写入时刻（epoch ms）：扩展读缓存后用它判断新鲜度（跨进程缓存会停在旧值） */
  snapAt: number;
}

/** 卡片尺寸枚举（formInfo.FormDimension）→ '2*2' 这种字符串 */
function formDimName(dim: number): string {
  if (dim === 1) {
    return '1*2';
  }
  if (dim === 2) {
    return '2*2';
  }
  if (dim === 3) {
    return '2*4';
  }
  if (dim === 4) {
    return '4*4';
  }
  if (dim === 6) {
    return '1*1';
  }
  if (dim === 7) {
    return '6*4';
  }
  return '';
}

/**
 * 【2026-10-24 13:2x】ArkUI 的 @Builder **按值传参不会随状态刷新**（官方已知限制）：
 * 之前 tireChip('左前', this.tires[0]) 这种写法，第一次渲染时的 '—' 就被缓存住了，
 * 后来 this.tires 变成 2.48bar 界面也不更新 —— 胎压"不显示"的真正原因。
 * 改成**按引用传参**（传对象字面量），状态变化才会重新渲染。
 */
/** 常用云端按键：opr + 尺寸档（L 大 / M 中 / S 小） */
interface FavCmd {
  o: number;
  s: string;
}

interface ChipParam {
  label: string;
  value: string;
}

/** 首页「车辆详情」里的单个轮胎块 */
interface TireHomeParam {
  label: string;
  value: string;
  temp: string;
  low: boolean;
}

interface MetricParam {
  label: string;
  value: string;
  unit: string;
  /** 动效类型：spin / pulse / blink / flow / none（跟真实状态联动）——可选，没传就不做动效 */
  anim?: string;
  /** 是否正在活动——可选 */
  on?: boolean;
  /** 可选图标（resources/base/media 里的 ve_ic_*） */
  icon?: Resource;
}

/** 卡片标题的参数对象：用 $$ 按引用传递，右侧状态文字才能跟着状态刷新 */
interface TitleParam {
  title: string;
  right: string;
}

/** 指令图标参数（按引用传递，状态变了颜色才刷新） */
interface IconParam {
  android: string;
  px: number;
  on: boolean;
}

interface RowParam {
  label: string;
  value: string;
  warn: boolean;
  /** 是否是"活动量"（充电功率这类），true 时数值带呼吸高亮 */
  pulse?: boolean;
}

/** 蓝牙版面：只列已实测能用的近场动作（COMMAND + PARAMS 见 Session.sendNearCtrl） */

interface CurTruth {
  label: string;
  text: string;
}

@Entry
@Component
struct Index {
  @State curTab: number = 0;
  // ── 车辆档案 / 车机系统（2026-10-30 01:1x，官方 4 个接口实测可用）──
  @State carCfgName: string = '';        // 增程310闪充PRO版
  @State plateNo: string = '';           // 车牌（运行时从接口取）
  @State mileageKm: number = 0;
  @State useDays: number = 0;
  @State saleDate: string = '';
  @State otaVer: string = '';            // 车机固件 1.2.1
  @State otaNotes: string = '';          // 升级公告全文
  @State otaOpen: boolean = false;
  @State profileAt: string = '';
  @State authUsers: string = '';          // JSON: [{name,phone,start,end}]
  @State authOpen: boolean = false;
  @State phone: string = '';
  @State code: string = '';
  @State token: string = '';
  @State userName: string = '';
  @State vin: string = '';
  @State keyInfo: string = '未签发';
  /** 备份徽标：已备份 / 未备份（null 数据时表示未签发） */
  @State bkBadge: string = '检查中…';
  @State bkBadgeOk: boolean = false;
  /** 是否已签发数字钥匙（已签发则界面收起签发表单） */
  @State keyIssued: boolean = false;
  /** 云端在线状态：按真实请求结果刷新，不再靠「有 token 就算在线」 */
  @State cloudOnline: boolean = false;
  /** 本轮是否已探测过（未探测过显示「检测中」） */
  @State cloudChecked: boolean = false;
  /** 最后一次云端成功的时间戳（0 = 从未成功） */
  @State cloudLastOkAt: number = 0;
  /** 最后一次成功时间 HH:mm（界面展示用） */
  @State cloudOnlineAt: string = '';
  /** 服务器上记的钥匙有效期（秒，'' = 未取到）；账号侧变化以它为准 */
  @State keyEndServer: string = '';
  @State keyVerServer: string = '';
  @State keyEndServerSrc: string = '';
  /** 是否需要「作废旧车主钥匙并重签」：只有遇到 110202 或车端 钥匙 v-1 才置 true */
  @State needAbandon: boolean = false;
  // ── 自动解锁判定阈值（界面可调，存 Store，改完立即应用）──
  @State thUnlock: number = Rssi.TH_UNLOCK_DEFAULT;   // 建连门槛（多远开始连）
  @State thHold: number = Rssi.TH_HOLD_DEFAULT;     // 保持门槛（低了就主动断链 → 车端闭锁）
  @State thTicks: number = Rssi.TH_TICKS_DEFAULT;      // 抖动拍数
  @State thSamples: number = Rssi.TH_SAMPLES_DEFAULT;    // 平滑样本数
  /** 【b6091】发蓝牙解锁帧的信号门槛（走到多近才主动开锁），改完立即生效 */
  @State thSend: number = Rssi.TH_SEND_DEFAULT;
  /** 【2026-12-12】上次把阈值推到服务器的时间（节流用） */
  private cfgPushAt: number = 0;
  /** 节流窗口内的最后一改：补一次推送，否则停手那一刻的值永远上不去 */
  private cfgPushTimer: number = 0;
  /** 严格按阈值建连：打开 App / 亮屏 / 重连都先扫描，够近才建连 */
  @State strictGate: boolean = true;
  /** 「自动解锁判定」面板是否展开（默认收拢，省版面） */
  @State thOpen: boolean = false;
  /** 静默签发期间抑制 toast */
  private quietProvision: boolean = false;
  @State carInfo: string = '';
  /** 手机上报的最近位置（云端位置过期时显示「上次还车位置」） */
  /** 手机上报的位置（结构化：显示 + 本机地图打开都要用） */
  @State phoneLocText: string = '';
  @State phoneLocLat: number = 0;
  @State phoneLocLon: number = 0;
  @State phoneLocAgo: number = 0;
  @State phoneLocKind: string = '';
  @State phoneLocAcc: number = 0;   // 手机上报坐标的精度半径（米）
  @State carDoor: string = '';
  /** 云端车况逐行（官方 45 字段语义，见 core/CarStatus.ets） */
  @State cloudRowsData: StatusRow[] = [];
  /** 【2026-11-21 13:5x 用户要求融合】「续航/充电」卡已经在显示充电信息，
   *  「全字段」里同名的充电组就隐藏，避免同一屏两处说同一件事 */
  private chgDupGroups: string[] = ['chargingStatus', 'chargeInfo', 'batteryCharge'];

  private cloudRowsShown(): StatusRow[] {
    const chgShown = this.chgPower.length > 0 || this.chgVoltShow() !== '—';
    if (!chgShown || this.cloudRowsData.length === 0) {
      // 【b6072】这条早退分支原来直接返回原始行 → staleGuard 根本没执行，
      //   所以 b6055/b6072 对「车辆状态」的覆盖在「充电组还在显示」时全都无效
      //   （2026-11-28 16:22 截图仍是「上电（READY）」就是这个原因）。
      const early: StatusRow[] = [];
      for (let i = 0; i < this.cloudRowsData.length; i++) {
        // 【b6072】「电量」在顶部续航卡已有，基本栏再出现一次就是重复（16:34 截图）
        if (this.cloudRowsData[i].label === '电量') {
          continue;
        }
        early.push(this.staleGuard(this.cloudRowsData[i]));
      }
      for (let i = 0; i < this.bmsRows.length; i++) {
        early.push(this.bmsRows[i]);
      }
      return early;
    }
    const kept: StatusRow[] = [];
    for (let i = 0; i < this.cloudRowsData.length; i++) {
      const r = this.cloudRowsData[i];
      if (this.chgDupGroups.indexOf(r.g) >= 0) {
        continue;
      }
      if (r.label === '电量') {
        continue;   // 【b6072】顶部续航卡已有
      }
      kept.push(this.staleGuard(r));
    }
    // 去掉"后面没有任何内容"的分组标题
    const out: StatusRow[] = [];
    for (let i = 0; i < kept.length; i++) {
      const r = kept[i];
      if (!r.head) {
        out.push(this.staleGuard(r));
        continue;
      }
      const nxt = i + 1 < kept.length ? kept[i + 1] : null;
      if (nxt !== null && !nxt.head) {
        out.push(r);
      }
    }
    return out;
  }
  /**
   * 【b6072】2026-11-28 16:02 用户反馈「车辆状态一直是上电」：截图里车已熄火
   * （车机 mWakefulness=Asleep），界面仍显示「上电（READY）」。根因是云端 vehicleStatus
   * 是车睡前的最后快照，云端不会把它改成 1（下电），我们照抄就永远停在「上电」。
   * 规则（沿用「只显示真值/确认过的数据」）：车况超过 10 分钟没刷新 → 这一项不再装作知道。
   */
  /**
   * 【b6072】车机扩展信号 → 车况行。来自 carpd 白名单新增的 21 项（/car/status 的 bms 块）。
   * 车机下电时全为 null → 整块不显示；有告警就逐条红字列出。
   */
  private refreshBmsRows(): void {
    const rows: StatusRow[] = [];
    const b = (this.ct !== null && this.ct.ok && this.ctFresh()) ? this.ct.bms : null;
    if (b !== null) {
      const num = (k2: string): number => {
        const v = b[k2];
        if (v === undefined || v === null) {
          return -1;
        }
        const x = Number(String(v));
        return isNaN(x) ? -1 : x;
      };
      const alarms: string[] = [];
      const check = (k2: string, name: string): void => {
        if (num(k2) === 1) {
          alarms.push(name);
        }
      };
      check('thermalWarn', '热失控预警');
      check('thermalWarn2', '热扩散预警');
      check('insulFault', '绝缘故障');
      check('discWarn', '电池包断开');
      check('discWarn2', '高压断开');
      check('socWarn', 'SOC 告警');
      check('maintReq', '建议保养');
      check('motorOt', '电机过温');
      check('invOt', '逆变器过温');
      check('gcuMotorOt', '发电机过温');
      check('gcuInvOt', 'GCU 过温');
      const minT = num('minTempC');
      const dcV = num('dcLinkV');
      const outT = num('outTempC');
      const aec = num('avgAec');
      const trip = num('tripMin');
      let dtcCount = 0;
      const dtcRaw = b['dtc'];
      if (dtcRaw !== undefined && dtcRaw !== null && Array.isArray(dtcRaw)) {
        const arr = dtcRaw as Object[];
        for (let i = 0; i < arr.length; i++) {
          if (Number(String(arr[i])) !== 0) {
            dtcCount++;
          }
        }
      }
      const hasAny = alarms.length > 0 || minT >= 0 || dcV >= 0 || aec >= 0 || dtcCount > 0;
      if (hasAny) {
        rows.push({ label: '电池健康', value: '', warn: false, head: true, g: '电池健康' });
        if (alarms.length > 0) {
          for (let i = 0; i < alarms.length; i++) {
            rows.push({ label: alarms[i], value: '告警', warn: true, head: false, g: '电池健康' });
          }
        } else {
          rows.push({ label: '告警', value: '无', warn: false, head: false, g: '电池健康' });
        }
        if (dtcCount > 0) {
          rows.push({ label: '故障码', value: String(dtcCount) + ' 条', warn: true, head: false, g: '电池健康' });
        }
        if (minT >= 0) {
          rows.push({ label: '最低电池温度', value: String(minT) + ' °C', warn: false, head: false, g: '电池健康' });
        }
        if (dcV >= 0) {
          rows.push({ label: '母线电压', value: String(dcV) + ' V', warn: false, head: false, g: '电池健康' });
        }
        if (aec >= 0) {
          rows.push({ label: '平均电耗', value: String(aec) + ' kWh/100km', warn: false, head: false, g: '电池健康' });
        }
        if (trip > 0) {
          rows.push({ label: '本次行驶', value: String(Math.round(trip)) + ' 分钟', warn: false, head: false, g: '电池健康' });
        }
        if (outT > -100) {
          rows.push({ label: '车外温度', value: String(outT) + ' °C', warn: false, head: false, g: '电池健康' });
        }
      }
    }
    let sig = '';
    for (let i = 0; i < rows.length; i++) {
      sig = sig + rows[i].label + '=' + rows[i].value + '|';
    }
    if (sig !== this.bmsSig) {
      this.bmsSig = sig;
      this.bmsRows = rows;
      if (rows.length > 0) {
        this.log('[bms] 电池健康行 → ' + sig);
      }
    }
  }

  /** 【b6072】算「上电/下电」文案：90 秒内有车端真值就用真值，否则下电；变了才赋值触发重绘 */
  private refreshVehStateText(): void {
    const fresh = this.lastVdsOkAt > 0 && Date.now() - this.lastVdsOkAt < 90000;
    let want = (fresh && this.vdsPowerText.length > 0) ? this.vdsPowerText : '下电';
    // 【b6072】充电时车端报 power=false（整车没进 READY，只是插枪在充），单写「下电」容易被读成「没在干活」。
    //   判据仍是车端真值：charge.charging=true 且电源=false → 「充电中 · 未上电」。
    if (want === '下电' && fresh && this.ct !== null && this.ct.ok && this.ctFresh() && this.ct.chgOn) {
      want = '充电中 · 未上电';
    }
    if (want !== this.vehStateText) {
      this.vehStateText = want;
      this.log('[vs] 车辆状态 → ' + want + (fresh ? '（车端真值）' : '（90 秒无车端真值）'));
    }
  }

  private staleGuard(r: StatusRow): StatusRow {
    if (r.label === '总电流' && !r.head) {
      // 【b6072】用户定调：放电就显示「放电电流」、充电显示「充电电流」、为 0 直接显示 0。
      //   口径：只显示数值+单位（方向交给标签），不再写「（放电）」「（充电）」后缀。
      const s2 = this.curTruth();
      return { label: s2.label, value: s2.text, warn: false, head: false, g: r.g };
    }
    if (r.label !== '车辆状态' || r.head) {
      return r;
    }
    // 【b6072】用户定调（2026-11-28 16:1x）：「不走云端」。
    //   车辆状态只认车端真值：90 秒内本地收到过 /lock 真值 → 用它；
    //   否则一律「下电」（车机不上报就是下电，不再拿云端旧快照冒充）。
    //   用本地收信时刻而不是 NAS 的 ageMs —— 后者会冻结（16:01 与 16:13 都是 1755ms）。
    if (this.vehStateText.length > 0) {
      return { label: r.label, value: this.vehStateText, warn: false, head: false, g: r.g };
    }
    return r;
  }

  /**
   * 【b6072】总电流：云端 totalCurrent 是残值（16:16 报 10.01A，同一时刻车端 carpd 是 -2.60A）。
   * 改用**车端真值** charge.ampA：负=放电、正=充电，10 秒内有样本才显示，取不到「—」。
   * 这就是用户要的「放电和充电的实时变化」（车机 2 秒一条，界面 1 秒重算）。
   */
  private curTruth(): CurTruth {
    if (this.ct === null || !this.ct.ok || !this.ctFresh()) {
      return { label: '总电流', text: '—' };
    }
    const a = this.ct.chgAmpA;
    if (isNaN(a)) {
      return { label: '总电流', text: '—' };
    }
    const abs = Math.abs(a);
    if (abs < 0.05) {
      return { label: '总电流', text: '0 A' };     // 为 0 就直接显示 0
    }
    if (a < 0) {
      return { label: '放电电流', text: abs.toFixed(2) + ' A' };
    }
    return { label: '充电电流', text: abs.toFixed(2) + ' A' };
  }

  /** 四轮胎压：左前 / 右前 / 左后 / 右后（云端字段 fl/fr/rl/rrTirePressure） */
  @State tires: string[] = ['—', '—', '—', '—'];
  /** 四轮胎温（℃，空串 = 未上报；蓝牙 tireTempC / 云端 tireXxxTemp - 50） */
  @State tireTemp: string[] = ['', '', '', ''];
  /** 除霜状态：0 关 / 1 开 / -1 未上报（云端 airconditionStatus.defrostStatus） */
  @State defrostOn: number = -1;
  /** 「远程车控」卡片是否展开全部指令面板 */
  @State cmdAllOpen: boolean = false;
  /** 上次车况拉取时刻 + 胎压原始值（显示在界面上，区分数据没来还是没渲染） */
  @State vehAt: string = '';
  /** 【完善】云端车况距今多少分钟（-1=还没拉过）；≥30 分钟在界面上打陈旧标记 */
  @State vehStaleMin: number = -1;
  @State tiresRaw: string = '';
  /** 身份备份 */
    /** 服务端给这台车的权限配置串（分享钥匙的签名原文要用） */
  @State permConfig: string = '';
@State bkName: string = '';
  /** 换号后自动发现的备份（用于界面提示“输入口令即可换回这把钥匙”） */
  @State bkAutoHit: string = '';
  @State bkPass: string = '';
  @State bkMsg: string = '';
  /** 备份备注名（自命名，列表里显示） */
  @State bkLabel: string = '';
  /** 服务器上的备份列表 */
  @State bkList: BackupMeta[] = [];
  /** 备份是否已用「备份名 + 口令」验证通过（未通过不让看内容） */
  // ★【2026-10-28 23:1x】用户要求：只有本次「登录备份」成功后，才显示备份区账号与「退出备份登录」。
  // 所以备份登录态不跨进程保留：每次启动都清掉 Store 里的 bkAccount，进页面就是未登录状态。
  @State bkUnlocked: boolean = false;
  /** 当前车型显示（登录后自动从绑定车辆里读出来） */
  @State vehModel: string = '';
  /** 顶栏标题：按登录识别到的车型显示（哪吒L / 哪吒S …），没识别到就用应用名 */
  @State carTitle: string = '哪吒车钥匙';
  /** 验证通过后显示的这行信息（账号 / 钥匙 / 时间） */
  @State bkVerified: string = '';
  @State bkListMsg: string = '';
  @State bkBusy: boolean = false;
  /** 车辆当前位置（来自 NAS 的 Traccar 数据） */
  @State carLoc: CarLoc | null = null;
  /** 云端车况里的位置（dump 实测顶层就有 lat / lng） */
  @State cloudLat: number = 0;
  @State cloudLon: number = 0;
  @State cloudGpsStatus: string = '';
  /** 云端坐标逆地理出的地址 */
  @State cloudAddr: string = '';
  // ★【2026-10-29 09:0x】高德 Key：用户在 App 里自己填，填完所有用到定位/逆地理的功能
  // （车况地址、常停车点命名、分享位置）都走这个 key；不填也能用（服务端有免 key 的门牌级兜底）。
  @State amapKeyIn: string = '';
  @State amapKeyMsg: string = '';
  @State amapKeyBusy: boolean = false;
  /** 云端地址解析是否已结束（避免一直显示"解析中"） */
  @State cloudGeoDone: boolean = false;
  @State locLoading: boolean = false;
  /** 日志上传中 */
  @State uploading: boolean = false;
  /** 【历史优化】上传地址全冷却时的跳过日志节流（离线期间别每分钟刷一条） */
  private lastUploadSkipLogAt: number = 0;
  private lastUploadAttemptAt: number = 0;
  /** 【2026-10-24 17:2x】上传状态：显示在按钮下方，不依赖 toast（现场反馈点了没有任何提示） */
  @State uploadMsg: string = '';
  /** 云端车锁/尾门状态定时同步（每 15 秒拉一次车况） */
  private stateSyncTimer: number = -1;
  /** 桌面卡片定时刷新 */
  private formTimer: number = -1;
  /** 云端首刷的兜底定时器 + 是否已经刷过 */
  private cloudKickTimer: number = -1;
  private cloudKicked: boolean = false;
  /** 日志上传重试定时器（失败每 60 秒一次，最多 20 次） */
  private uploadRetryTimer: number = -1;
  private onlineTimer: number = -1;
  private validTimer: number = -1;
  /** 保活重挂退避定时器 */
  private keepHealTimer: number = -1;
  /** 空闲释放相关：连续计数 / 是否已主动释放过长时任务 */
  /** 接近续命：60 秒计时器 */
  /** 接近趋势续命：上次距离 / 上次续命时间 / 次数 */
  /** 车况异常提醒的节流与计时 */
  private tireNotifyAt: number = 0;
  private socNotifyAt: number = 0;
  private unlockNotifyAt: number = 0;
  private unlockedFarSince: number = 0;
  /** 链路失败计数（提示刷新钥匙） */
  private linkFailCount: number = 0;
  private linkFailWindowAt: number = 0;
  private keyNotifyAt: number = 0;
  /** 【2026-10-24 22:4x】后台定位订阅：给"定位长时任务"提供真实业务，防系统冻结 */
  /** 上次后台尝试定位的时间（2 分钟节流） */
  /** 本次运行累计被系统挂起次数（用于退避与上限） */
  private suspendCount: number = 0;
  /** 【b6074】挂起事件合并：8 秒内的连发只处理一次（一秒 4 条事件会把申请频率翻倍，招来 9800005） */
  private lastSuspendEvAt: number = 0;
  private suspendBurst: number = 0;
  /** 【留存优化】后台挂起自愈：上次尝试时间 / 冷却截止 / 连续失败次数 / 复查定时器 */
  private bgHealAt: number = 0;
  private bgHealUntil: number = 0;
  private bgHealFails: number = 0;
  private bgHealTimer: number = -1;
  /** 【分档省电】走动检测 + 扫描档位（idle 静默 / approach 接近 / full 全速） */
  private motion: Motion | null = null;
  private scanTier: string = 'idle';
  private tierDist: number = -1;
  private tierPrevDist: number = -1;
  private tierPrevAt: number = 0;
  private tierSince: number = 0;
  private tierDownCount: number = 0;
  private atCarSeen: boolean = false;
  /** 【b6074】移动触发采样的节流（走动中每 10 秒重采一次） */
  private lastMoveKick: number = 0;
  /** 走动期间的定位+扫描重采定时器（停步即清） */
  private moveLoopTimer: number = -1;
  /** 【提示音】上一次的充电状态（只在跳变时发有声音的通知） */
  /** 已提示过的充电状态（持久化）：进程被系统杀掉重启时，不能因为内存初值为 false
   *  就把"充电中"再当成一次"充电开始"重新响一遍（用户反馈"充电通知抽风"就是这个）。 */
  private chgPrevOn: boolean = false;
  /** 本次充电是否已经响过「已充满」（持久化，避免重启重放） */
  private chgFullSent: boolean = false;
  /** 本次充电是否见过 SOC < 99.5%（插枪时电就满着，不该立刻响"已充满"） */
  private chgSeenBelowFull: boolean = false;
  private lastFormAt: number = 0;
  private lastLocFetchMs: number = 0;
  private lastStateSyncAt: number = 0;
  /** 【2026-10-24 20:5x】是否在前后台：后台调 getCurrentLocation 会被拒（201），
      因为精确定位只在"应用可见"时算授权；后台用上次缓存位置 */
  private inForeground: boolean = true;
  /** 上次成功定位的坐标与时间（跨进程持久化） */
  private cfgLogged: boolean = false;
  /** lockStatus 对象的原始 JSON（变了才打日志，避免刷屏） */
  private lockObjRaw: string = '';
  /** 云端车锁真值最后一次确认的时刻（3 分钟内以云端为准，RSSI 不改磁贴） */
  private lockCloudAt: number = 0;
  /** 【2026-11-01 15:2x 用户要求「都要得到车机反馈了才通知或者改变图标，不要点了还没反应就改变图标」】
   *  下发后进入「待确认」：-1 无 / 0 期望闭锁 / 1 期望解锁。确认前锁态与图标一律不动。 */
  private cmdPendingWant: number = -1;
  private cmdPendingAt: number = 0;
  private cmdPendingTimer: number = -1;
  /** 链路刚断开的时刻（0 = 当前是连着的）：断开要稳住 5 秒才判定真的走了 */
  private linkDownAt: number = 0;
  private trunkObjRaw: string = '';
  /** 卡片更新失败计数 / 暂停截止（卡片被删后不再每 15 秒刷失败） */
  /** 车况被瞬时拒绝（67516）后的退避截止 */
  private vehBackoffUntil: number = 0;
  /** 云端车况最小请求间隔（客户端自律，防 67516 限流） */
  private vehGateUntil: number = 0;
  /** 连续被 67516 拒的次数（用于渐进退避 60s→120s→240s…封顶 10 分钟） */
  private vehFailStreak: number = 0;
  /** 【降噪】云端车况「网络类」失败次数（DNS 解析失败/超时），与 67516 限流计数器无关 */
  private vehNetFail: number = 0;
  /** 【降噪】车况异常日志节流（一夜 218 条 DNS 失败刷屏） */
  private lastVehErrMsg: string = '';
  private lastVehErrAt: number = 0;
  /** 【降噪】磁贴纠正（15 秒定时）的网络失败：连续次数 + 静默截止（同样一夜几十条刷屏） */
  private tileNetFail: number = 0;
  private tileSkipUntil: number = 0;
  /** 【降噪】云端在线探测失败的连续次数（没网时每 60 秒一条，改成第 1 次 + 每 20 次） */
  private onlineFail: number = 0;
  /** 本进程车况请求计数（日志里看频率） */
  private vehReqCount: number = 0;
  /** 到达解锁区间后的计时点 / 本次接近是否已用云端补过 */
  private nearSince: number = 0;
  /** 车锁"不采纳"这类日志只打一次，避免每 15 秒刷屏 */
  private lockLogOnce2: boolean = false;
  private nearCloudFired: boolean = false;
  /** 本次靠近已经重连了几次（车边重连重设计后使用，走远/解锁后清零） */
  private nearRetryCount: number = 0;
  /** 【2026-11-15 11:0x】最近一次下发指令的时刻：车边重连要避开指令在途 */
  private lastCmdAt: number = 0;
  /** 「因指令在途而跳过重连」的日志节流（每 10 秒最多一条） */
  private cmdSkipLogAt: number = 0;
  private stateSyncBusy: boolean = false;
  /** 最近一次整车况拉取时刻（蓝牙未连时用它限速到 30 秒） */
  private lastVehFetchMs: number = 0;
  /** 顶部胶囊提示（连接/已锁） */
  @State topPillText: string = '';
  @State topPillOk: boolean = true;
  @State topPillVisible: boolean = false;
  /** 胶囊第三态：失败（橙色点 + 橙色文字）。原来只有 ok=绿 / 灰(信息) 两态，
   *  而「车辆已解锁」这类信息提示也用 false，所以失败必须单独一个标记。 */
  @State topPillFail: boolean = false;
  /** 【2026-10-31 17:5x】胶囊动效：收拢→展开、锁车弹一下、消失时收缩淡出 */
  /** 胶囊 epoch：计时器回调只允许关掉「自己那一代」，避免旧 timer 把新胶囊关掉 */
  private topPillEpoch: number = 0;
  /** 【2026-11-01 15:2x 用户反馈「有时候弹窗不会自己关掉」】
   *  任何胶囊都有最长寿命兜底，常驻类型（autoHideMs=0）也不允许无限挂着 */
  private static readonly PILL_MAX_MS: number = 15000;
  @State topPillScale: number = 0.72;
  @State topPillOpacity: number = 0;
  @State topPillRing: boolean = false;
  @State topPillBounce: number = 1;
  private topPillTimer: number = -1;
  /** 胶囊出现时刻：给看门狗判断是否超寿命（防系统冻结定时器导致胶囊不消失） */
  private topPillShownAt: number = 0;
  /** 上一次的引擎状态，用来识别"刚连上 / 刚断开" */
  private lastEngineState: string = '';
  /** App 是否在前台（前台用应用内胶囊，后台用系统通知横幅） */
  @State appForeground: boolean = true;
  /** 新版本弹窗控制器 */
  private updateDialogCtl: CustomDialogController | null = null;
  private batteryCtl: CustomDialogController | null = null;
  private bkPassCtl: CustomDialogController | null = null;
  private shareCtl: CustomDialogController | null = null;
  private shareListCtl: CustomDialogController | null = null;
  private fixWizCtl: CustomDialogController | null = null;
  /** 已弹过提示的版本号（一次会话只弹一次） */
  private updatePrompted: string = '';
  /** 身份备份弹层是否展开（原来是一整块卡片，太占版面） */
  @State showBackupSheet: boolean = false;
  /** 【2026-10-29 22:0x】钥匙页「本版本更新内容」默认收起（低频信息，别占首屏） */
  @State showCurNotes: boolean = false;
  /** 调试日志当前筛选（全部 / 错误 / 蓝牙 …） */
  @State logFilter: string = '全部';
  /** 最近一次车况原始 JSON（用于「记录状态码」） */
  private lastVehicleJson: string = '';
  /** 电量百分比（-1 = 未知），用于进度条与配色 */
  @State socPct: number = -1;
  /** 油量百分比：-1 表示未取到（JSON 里没有该字段） */
  @State fuelPct: number = -1;
  // 【2026-10-24 16:4x】官方 App 首页能读到的续航分解 / 充电三相（我们也从同一份云端车况取）
  @State rangeEv: string = '';
  @State rangeOil: string = '';
  @State rangeTotal: string = '';
  /** 最近一次车况的电源状态 / 充电状态原文（2005 提示要用） */
  /** 最后一次「空调开/关」执行成功后的目标状态（车况里还解不出空调状态，先用它做高亮） */
  @State acOnKnown: boolean = false;
  /** 是否已经从车况里读到过空调字段（只用于打一次日志，确认字段语义） */
  private acBleSeen: boolean = false;
  private acCloudSeen: boolean = false;
  /** 云端车况里的设定温度 / 车内温度（官方口径换算后） */
  @State acTempSet: string = '';
  /**
   * 云端风量（airWindLevel，1~7；-1 = 这次车况没带）
   * 【2026-11-07 20:3x 定标】车机真值 HZ_HVAC_BLOWER_SET=1 与云端 airWindLevel=1 一致，
   * 之前只写进注释、代码里没解析，所以界面上一直看不到风量。
   */
  @State acWind: number = -1;
  @State cabinTemp: string = '';
  /** 车外温度（车况 tempOut：raw*0.5-55，与官方 NetV3ConditionConverter 一致） */
  @State outTemp: string = '';
  private lastVs: string = '';
  private lastCs: string = '';
  @State chgPower: string = '';
  @State chgVolt: string = '';
  @State chgAmp: string = '';
  @State chgLeft: string = '';
  /** 车况刷新中（界面显示 loading） */
  @State vehicleLoading: boolean = false;
  /** 应用更新 */
  @State curVerName: string = '';
  @State curVerCode: number = 0;
  @State newVerName: string = '';
  @State newVerNotes: string[] = [];
  /** 本版本（当前已安装版）的更新内容，点「检查更新」且已是最新时展示 */
  @State curVerNotes: string[] = [];
  @State curVerMeta: string = '';
  @State newVerMeta: string = '';
  @State updateMsg: string = '';
  @State updateBusy: boolean = false;
  @State dlPct: number = -1;
  @State dlSavedPath: string = '';
  private updateHost: string = '';
  private newVerFile: string = '';
  /** 最近一次云控指令的显示文本 / 是否成功 */
  // 顶栏绿色/黄色提示条：显示 4 秒后自动消失（点一下也能立刻关掉）
  @State @Watch('armLastCmdTimer') lastCmd: string = '';
  private lastCmdTimer: number = -1;
  @State lastCmdOk: boolean = false;

  /** lastCmd 一变就重新计时：4 秒后清空；失败/异常类文案留 8 秒，方便看清原因
   *  【2026-10-31 00:3x】清理时误删过一次 —— 它是 @Watch('armLastCmdTimer') 的回调，
   *  按"方法名+括号"扫引用是查不到的（@Watch 里是字符串字面量）。已恢复。 */
  armLastCmdTimer(): void {
    if (this.lastCmdTimer !== -1) {
      clearTimeout(this.lastCmdTimer);
      this.lastCmdTimer = -1;
    }
    if (this.lastCmd.length === 0) {
      return;
    }
    const keep: number = (this.lastCmdOk && !this.lastCmd.includes('失败')) ? 4000 : 8000;
    this.lastCmdTimer = setTimeout(() => {
      this.lastCmd = '';
      this.lastCmdTimer = -1;
    }, keep);
  }

  /** 车旁冷启动重连用的 RSSI 区间：≥ -72 视为站在车门边、≤ -82 或已解锁视为离开。
   *  只决定「要不要补一次连接」，不推断锁态（锁态只认车端/云端真值）。 */
  private static readonly UNLOCK_RSSI: number = Rssi.COLD_UNLOCK;
  private static readonly LOCK_RSSI: number = Rssi.COLD_LOCK;
  // ── 车边重连（纯蓝牙模式）【2026-11-15 10:4x 重设计】──
  /** 进解锁区间后先等这么久才动第一次（正常握手 2.5~3.5 秒，留足余量） */
  private static readonly NEAR_FIRST_MS: number = 6000;
  /** 两次重连之间至少隔这么久，别把车端惹毛 */
  private static readonly NEAR_GAP_MS: number = 15000;
  /** 每次靠近最多重连几次（第 1 次 6 秒、第 2 次 21 秒） */
  private static readonly NEAR_RETRY_MAX: number = 2;
  /** 指令下发后这段时间内不做车边重连（指令等确认最长约 10 秒） */
  private static readonly CMD_QUIET_MS: number = 10000;
  /** 最近 6 次 RSSI 采样（判断"持续接近/持续远离"还是"忽高忽低"） */
  /** 探测汇总（每条 opr 的影响） */
  private probeSummary: string[] = [];
  /** 云端单步测试记录（opr → 车身动作 + 车况变化） */
  @State oprRecords: string[] = [];
  /** 【2026-10-24 18:4x】云控测试专用日志（独立缓冲，不会被主日志刷掉） */
  @State cstLogs: string[] = [];
  /** 标签变更计数：oprTag() 读 Store，靠它触发按钮刷新 */
  @State tagRev: number = 0;
  /** 等待用户手动输入备注的 opr（0 = 无） */
  @State pendingOpr: number = 0;
  /** 深色模式版本号：Theme.setDark 会更新它，根节点 key 随之变化 → 整棵树重建取新色 */
  @StorageProp('darkRev') darkRev: number = 0;
  /** 状态推送（变化才推）：连上后 2 秒轮询自动让位，断开就退回轮询 */
  private feed: LiveFeed | null = null;
  private feedAliveAt: number = 0;
  private lastFeedPull: number = 0;
  /** 前台强制推卡的节流（15 秒；卡片在 App 前台时不可见，系统只记录不渲染） */
  private lastFgFormAt: number = 0;
  /** 充电状态"候选翻转"（等 15 秒稳定才认）：防止提示音反复响 */
  private chgFlipOn: boolean = false;
  private chgFlipAt: number = 0;
  /** 沉浸式：状态栏 / 底部手势条高度（EntryAbility 里测出来写进 AppStorage） */
  @StorageProp('statusBarH') statusBarH: number = 0;
  @StorageProp('navBarH') navBarH: number = 0;
  /** WS 的 ac 位与车端冲突只提示一次，避免刷日志 */
  private acAcBitWarned: boolean = false;
  /** 上一条指令还在回读窗口内（防止两条指令的变化互相串味） */
  private oprPendingUntil: number = 0;
  /** 最近一次单发的 opr（输入框备注默认指向它） */
  @State lastOpr: number = 0;
  /** 云端单步测试独立页面（点"云控测试"进入） */
  @State showCloudTest: boolean = false;
  /** 数据探针（① 2026-11-05）：把最近一次车况原始 JSON 摊平展示 */
  @State probeOpen: boolean = false;
  @State probeLines: string[] = [];
  /** 手输 opr 执行器的输入（② 2026-11-05） */
  @State oprExecOpr: string = '';
  @State oprExecParams: string = '';
  @State noteText: string = '';
  private pendingDiff: string = '';
  /** 链路刚断开的时刻（0 = 当前是连着的）：断开要稳住 5 秒才判定真的走了 */
  /** 上次弹"车辆已连接"胶囊的时间 */
  private lastConnectedPill: number = 0;
  /** 上次弹"车辆已锁"胶囊的时间 */
  private lastLockedPill: number = 0;
  /** 靠近保护窗口：刚解锁后这段时间内不主动断开（给开门留时间） */
  private presenceHoldUntil: number = 0;
  /** 自动云控补解锁的冷却（避免刷指令） */
  private lastAutoUnlockAt: number = 0;
  /**
   * 车锁状态"以指令为准"的宽限期。
   * 云端车况有 10~30 秒延迟：刚点「闭锁车门」并成功，云端回读还是旧值（未锁），
   * 会把磁贴又改回「已解锁」。这段时间内跳过云端对车锁字段的纠正。
   */
  private lockSyncPauseUntil: number = 0;
  /** 云端与本地车锁状态不一致时，连续几轮才算数（防云端延迟把图标带跑） */
  private cloudLockDisagree: number = 0;
  /** 云端与本地锁态不一致时的兜底复查定时器 */
  private lockRecheckTimer: number = 0;
  /** 【2026-10-25 12:1x】最近一次云端车况 JSON：RSSI 推断锁态前先问云端，避免打架 */
  private lastStatusJson: string = '';
  /** 云端四门锁原值签名：只有变化才写日志（现场每秒一条把日志刷满） */
  private lastLockSig: string = '';
  /** 座椅档位签名（变了才打日志） */
  private lastSeatSig: string = '';
  /** 四窗 raw→开度 签名（变了才打日志） */
  private lastWinSig: string = '';
  /** 日志降噪用的"上次值"签名（值不变就不重复记录） */
  private lastTrunkSig: string = '';
  private lastKeepSig: string = '';
  private lastNormSig: string = '';
  // 【2026-10-25 21:1x】胎压日志去重 + 卡片推送去重（内容没变就不推，系统对卡片刷新有限频）
  private lastTireSig: string = '';
  /** 云端车况最近一次成功落地的时间戳（判断"能不能走云端"） */
  private vehAtMs: number = 0;
  /** 上次推到卡片的 RSSI 与时间（dBm 要实时刷新，但要限频：系统对卡片刷新有配额） */
  private lastCardRssi: number = 0;
  private lastRssiPushAt: number = 0;
  /** 最近一次真正拿到车况（蓝牙或云端）的时间戳：离线时显示"最后 HH:MM" */
  private dataAtMs: number = 0;
  /** 卡片指令处理中（防止 2 秒轮询重入） */
  private cardCmdBusy: boolean = false;
  /** 快照文件累计写入成功次数（日志里能看出文件通道是否在跑） */
  private snapFileWrites: number = 0;
  private lastCardSig: string = '';
  /** 【卡片】轻量签名（内存字段）+ 最近一次写文件的内容，用来跳过多余的推送/写盘 */
  private lastSnapJson: string = '';
  /** 卡片「渲染内容」的轻量签名（不含 IPC）；和上次推的比，一变就立即推 */
  private lastCardCheap: string = '';
  private lastCardPushAt: number = 0;
  private lastCardAttemptAt: number = 0;
  // 【2026-10-25 21:2x】界面用：握手诊断摘要 + 车况刷新失败的常驻提示
  @State ackText: string = '';
  @State vehErr: string = '';
  /** 上次记录的扫描设备数（数量不变就不重复记录"扫描结束，共 N 个设备"） */
  private lastScanCount: number = -1;
  /** 重挂 90 秒闸的日志节流时间戳 */
  private lastHealNoise: number = 0;
  /** 尾门状态宽限期（指令后不被云端旧值覆盖） */
  /** 车锁状态是否可信（云端没这个字段、还没收到车端事件时为 false → 显示"状态未知"） */
  @State lockKnown: boolean = false;
  /** 车门锁开关（true=已解锁，图标绿） */
  @State lockOpen: boolean = false;
  /**
   * 【2026-11-08 10:4x 用户反馈「蓝牙连接下点解锁/上锁图标高亮有延迟」】
   * 在途指令的「期望态」：存的是刚点下去那个指令的 **opr**（-1 表示没有在途指令）。
   * 点下去立刻按期望态点亮图标（不等车端），车端反馈回来后以车端为准；
   * 超时未确认则撤掉期望态、图标回到真实状态（不会假装成功）。
   *
   * 覆盖范围（2026-11-08 10:5x 扩展到「其它图标」）：
   *   锁 1/2 · 后备箱 10/11/12 · 空调 23/24 · 车窗 7/8/9
   */
  /**
   * 【2026-11-08 11:4x 用户定调「信息以蓝牙+云端双向，蓝牙为主、云端为辅」】
   * 蓝牙车况最后一次到达时间。云端车况解析时会先看它：
   *   蓝牙新鲜（90 秒内）→ 电量/续航/油量/胎压/空调/充电 这些蓝牙也给得了的字段
   *   一律以蓝牙为准，云端值只记录不覆盖；蓝牙过期/断开 → 云端照旧兜底。
   */
  private bleStatusAt: number = 0;
  /** 【2026-11-08 12:3x 用户要求】「数据来源」那行要实时走秒，不能停在第一次算出来的值。
   *  ArkUI 只在本轮 build 读到的 @State 变化时重绘，所以这里放一个每秒 +1 的计数器，
  *  agoText/carLocAge/fmtEnd/keyValidText 内部读它 → 文本跟着每秒刷新。 */
  @State srcTick: number = 0;
  /** 车位置数据拿到本机的时间（carLoc.ageSec 是"拉取那一刻"的年龄，不会自己长大，
   *  要实时显示就得加上从那时到现在流逝的秒数） */
  private carLocAt: number = 0;
  private srcTickTimer: number = -1;
  /** 【2026-11-14 20:1x】12V 电瓶电压（V）。-1 = 本次没取到；来源恒为云端
   *  `battery12Voltage`（×0.1，138 → 13.8V，与 core/CarStatus.ets 同刻度）。
   *  车机侧 VHAL 也是这个字段，但手机 App 读不到，所以这里只有一条来源。 */
  @State v12V: number = -1;
  private v12AtMs: number = 0;
  @State wishOpr: number = -1;
  private wishTimer: number = -1;
  /** 后备箱开关（true=已打开，图标绿） */
  @State trunkOpen: boolean = false;
  /** 【2026-10-31 14:1x】车身部件真实状态：0 关 / 1 开 / 2 未上报（云端门盖字段 + 蓝牙车况） */
  @State doorOpen: number = 2;
  @State winOpen: number = 2;
  /**
   * 四窗开度百分比：主驾 / 副驾 / 左后 / 右后；-1 = 本次车况没带
   * 【2026-11-07 20:5x 实测定标】云端 windowStatus 编码：
   *   16        = 全关（四窗全关时实测 16/16/16/16）
   *   16 + N    = 开 N%（主驾降到底实测 113 → 113-16 = 97%）
   *   1         = 全开（官方 initWindow 里把 1 也当开）
   * 之前只汇总成「有没有窗开着」，看不出是哪扇、开了多少。
   */
  @State winPct: number[] = [-1, -1, -1, -1];
  /**
   * 四座加热档位：主驾 / 副驾 / 左后 / 右后；-1 = 本次车况没带
   * 【2026-11-07 21:1x 实测定标】云端 seatStatus.driverSeatHeatingStatus 与
   * 车机 HZ_SEAT_HEAT_SET 双向对齐：主驾 3 档时两边都是 3 → 编码 0=关 / 1~3=档位。
   * 注意：云端这份值是缓存的，实测座椅关掉后云端仍会短时报上一次的档位 → 必须配合新鲜度判断。
   */
  @State seatHeat: number[] = [-1, -1, -1, -1];
  @State skyOpen: number = 2;
  /** 是否正在充电（云端充电功率 或 蓝牙 chargingState 任一为真） */
  @State chargingOn: boolean = false;
  private chgBleSeen: boolean = false;
  /** 充电剩余时间文案（车机真值优先，拿不到用估算） */
  @State chgRemainText: string = '';
  /** 云端充电字段原值（2026-11-08 08:5x 充电中导出原始才发现的键） */
  @State chgTimeRaw: string = '';    // powerChargeTime  ← 剩余充电时间
  @State chgStateRaw: string = '';   // chargingStatus / powerChargeStatus / chargeStatus
  /** 真值来源标记：'cloud' 云端 / 'truth' 车机真值 / 'est' 估算 / '' 无 */
  @State chgRemainSrc: string = '';
  /**
   * 【2026-11-29 17:0x 用户「预计剩余一直乱跳」】车端 acRemain 是间歇字段：
   * 同一枪里这一轮报 -1、下一轮又报 17 分钟，界面就在「估算 1 小时 38 分」与「车机 17 分钟」
   * 之间来回跳（日志 16:53:28 -1 → 16:55 估算 53 分 → 16:56:29 车机 17 分，实证）。
   * 做法：车端一旦给过值就记住（sticky），字段短暂缺失时按时间本地递减、不回落估算；
   * 只有连续 30 分钟没再见过车端值，才允许估算重新接管。
   */
  private chgStickyMin: number = -1;
  private chgStickyAt: number = 0;
  /** 上次拉真值的时间（充电中每 60 秒拉一次就够，NAS 侧还有 20 秒缓存） */
  private chgTruthAt: number = 0;
  /** 真值连续失败次数（这台车 VHAL 不暴露 BMS 剩余时间，用退避避免一直去问车机） */
  private chgTruthFail: number = 0;
  /** 车机真值失败累计次数（只用于控制日志频率，不参与退避判断） */
  private chgTruthFailLog: number = 0;
  /**
   * 【离线汇总 2026-11-15】车机离线/桥接不可达以前是"一次一条"，日志里刷成一片。
   * 现在按天累计：当天第一次记一条，之后只累加，跨天打印一条汇总，
   * 形如「[off] 2026-11-15 车机离线 7 次，累计 143 分钟（首次 09:12，末次 22:40）」。
   */
  private offDay: string = '';
  private offCount: number = 0;
  private offMs: number = 0;
  private offFirst: number = 0;
  private offLast: number = 0;
  /** 当前这次离线开始时刻；0 = 此刻在线 */
  private offSince: number = 0;
  /** 当前是否处于「车机离线 / carprop 缺失」状态：界面据此把估算标注成「车机离线」 */
  @State chgTruthOffline: boolean = false;
  /** 车机真值最近一次明确说"没在充电"（chargeState=0）的时间戳；云端兜底逻辑要让位给它 */
  private chgTruthOffAt: number = 0;
  /** 蓝牙最近一次上报的原始充电状态（-1 表示这轮没带）；真值查询的触发条件之一 */
  private bleChgRaw: number = -1;
  /** 车机真值最近一次明确说"正在充电"（chargeState>0）的时间戳 */
  private chgTruthOnAt: number = 0;
  /** SOC 走势样本 'ts|soc'，用来独立判断"是不是真在充"（云端布尔值不可靠） */
  private socTrend: string[] = [];
  /** 充电常驻通知的当前状态与刷新节拍 */
  private chgNotifOn: boolean = false;
  private chgNotifAt: number = 0;
  /** 充电中 SOC 采样：'ts|soc' 字符串数组（估算充电速度用） */
  private chgSocHist: string[] = [];
  /** 上一次记录的 SOC（避免同值反复入栈） */
  private chgLastSoc: number = -1;
  /** 充电光环呼吸相位（由定时器翻转，驱动 animateTo 动画） */
  @State chgPulse: boolean = false;
  private chgPulseTimer: number = -1;

  // ── 充电状态/通知的【首选数据源】：车机哪吒美式的实时充电数据（经 NAS /neta/charge/live）
  //    【2026-11-13】用户定调：优先用车机实时数据；取不到（NAS 不通 / 车机离线 / 数据超 2 分钟）
  //    才回落到云端判定。云端那套滞后 1~5 分钟，而且 chargingState 停充后还会挂很久。
  @State chgLiveOk: boolean = false;
  /** 车机真值（carpd，经 /car/status）最近一次可用的时间：决定"车机/云端"标签 */
  private chgTruthOkAt: number = 0;
  @State chgLiveOn: boolean = false;
  @State chgLiveSoc: number = -1;
  @State chgLiveKw: string = '';
  @State chgLiveRemainMin: number = 0;
  @State chgLiveAt: number = 0;
  @State chgSrc: string = '云端';
  /** 充电标定采集的节流时间戳 */
  private lastChgCapAt: number = 0;
  /** 上一轮是否真的用了车机实时数据（用于回落云端时清掉车机来源的残留文案） */
  private chgLiveWasUsable: boolean = false;
  // 【锁态核对】锁态双确认：车端事件帧定稿后，等云端车况回来核对
  private lockBleAt: number = 0;
  /** 最近一次「确证上锁」（证据充分：车端事件/断开满 5 秒）的时刻；用于压住云端滞后旧值 */
  private strongLockAt: number = 0;
  /**
   * 【锁态真值 2026-11-15】车端快照：美式共享服务桥接（车机 200ms 轮询 → NAS /lock → 这里 1 秒轮询）。
   * 实测锁车动作后 ≤0.5 秒就能读到新值，比蓝牙断开 5 秒、carprop 2.3 秒、云端 35 秒都快。
   */
  private lockTruthTimer: number = -1;
  private lockTruthAt: number = 0;
  /** 「RSSI 让位给车端真值」这条日志的节流时刻（30 秒） */
  private lockTruthSkippedAt: number = 0;
  private lockTruthBusy: boolean = false;
  private lockTruthFail: number = 0;
  @State vdsLock: number = 0;
  @State vdsPower: number = 0;
  /** 【b6072】车端电源真值文本（NAS /lock 快照里的 powerText），新鲜时优先于云端 */
  @State vdsPowerText: string = '';
  /** 【b6072】本地最后一次成功拿到车端真值的时刻（用本地时钟，不信 NAS 的 ageMs：
   *  实测 /lock 的 ageMs 会冻结在 1755ms，12 分钟后还是 1755ms，据此判"新鲜"会被骗） */
  private lastVdsOkAt: number = 0;
  /** 【b6072】车辆状态最终文案（@State 才会触发重绘）。
   *  之前直接把判定写在 staleGuard 里、数据源是普通字段 lastVdsOkAt：
   *  ① 普通字段变化不触发重绘 ② 「90 秒到期」这种事根本没人来触发刷新
   *  → 只有关掉 App 重开（整页重建）才更新。现在由 1 秒定时器统一算、变了才赋值。 */
  @State vehStateText: string = '';
  /** 【b6072】车机扩展信号（电池安全/温度/DTC/行程）→ 追加到车况列表末尾 */
  @State bmsRows: StatusRow[] = [];
  private bmsSig: string = '';
  @State vdsAgeMs: number = -1;
  /** 【车端真值 2026-11-15】carpd 汇总（门窗/胎压/充电枪/防盗/温度/里程），只展示不控制 */
  @State ct: CarTruth | null = null;
  /** 座椅通风真值（主/副，-1 未知），从车端真值同步给座舱面板 */
  @State seatVent: number[] = [-1, -1];
  /** 【2026-11-15 17:0x】云端云控限流冷却：42500「云服务异常」时退避 5 分钟，别继续撞 */
  private cloudCooldownUntil: number = 0;
  /** 【唤醒按钮 2026-11-15】opr=19 手动唤醒：车机离线时点一下，45 秒左右上电 */
  @State wakeBusy: boolean = false;
  @State wakeText: string = '';
  private ctAt: number = 0;
  private ctBusy: boolean = false;
  private ctFail: number = 0;
  /** 「云端旧值被强信号挡回」的日志节流 */
  private lastCloudStaleLog: number = 0;
  private lockBleOpen: boolean = false;
  private lockVerifyPending: boolean = false;
  /** 【锁态核对】蓝牙最后一次有数据的时间（用于判断"刚重连"） */
  private lastBleAliveAt: number = 0;
  private lastReconnectVehAt: number = 0;
  private chgLiveBusy: boolean = false;
  private chgLiveTimer: number = -1;
  private chgLiveLastTry: number = 0;

  /** 车控页当前选中的指令分组 */
  @State cmdGroup: string = '常用';
  /** 常用云端按键（自定义，存 Store 'favCmds'） */
  @State favArr: FavCmd[] = [];
  /** 常用分组是否处于编辑态 */
  @State favEdit: boolean = false;
  /** 蓝牙侧车况（车端主动推送，断网也能有） */
  @State bleCarInfo: string = '';
  @State connState: string = '未连接';
  @State devices: ScannedDevice[] = [];
  @State logs: string[] = [];
  /** 调试日志暂停：暂停后新日志只进缓冲区不刷新界面，方便截图/翻看 */
  @State logPaused: boolean = false;
  /** 仅蓝牙解锁（云端不参与）—— 用于验证车端能否自己解锁 */
  @State bleOnly: boolean = false;
  /** 云端兜底：默认 false（纯蓝牙）。UI 直接绑定它，避免上一版"文案与逻辑相反"的坑 */
  @State cloudFallback: boolean = false;
  /** 车控通道：true = 云端；false = 蓝牙（用户 2026-10-26 要求做成一个开关） */
  @State cloudCmdOn: boolean = true;
  /** 蓝牙优先（官方 App 的策略）：车已连上蓝牙时先用蓝牙下发，蓝牙不成功再走云端 */
  @State bleFirstOn: boolean = true;
  /** 云端被服务端拒绝（67516 限流 / 67520 信息不匹配）后的冷却截止时间，避免越点越糟 */
  private cloudBlockUntil: number = 0;
  /** 车边解锁重连（纯蓝牙）：到车边满 6 秒没解锁就断开重连一次 */
  @State nearReconnectOn: boolean = false;
  /** 保活检查结果（空=正常） */
  @State keepAliveWarn: string = '';

  /** 长时任务对象（挂起后要能重挂） */
  private keeperRef: AbilityKeeper | null = null;
  /** 连续重挂失败次数（≥2 才打扰用户） */
  private keepHealTries: number = 0;
  /** 定位守护是否已开启 */
  private locWatchOn: boolean = false;
  /** 【2026-11-23 22:0x】手机位置心跳上报：原来只在车端推锁态变化时才上报，
   *  车机休眠/锁态一直不变 → /phoneloc 能空上 6~7 天（今天读到的是 560242 秒前）。 */
  private lastPhonLocAt: number = 0;
  private lastPhonLocLat: number = 0;
  private lastPhonLocLon: number = 0;
  /** 手机位置上报的状态（2026-12-04 重写）：一次用车只传一次，解锁武装、锁车上报、下一轮解锁重置 */
  private plArmed: boolean = false;
  private plPendingTs: number = 0;
  private plPendingLat: number = 0;
  private plPendingLon: number = 0;
  private plPendingAcc: number = 0;
  private plRetryAt: number = 0;
  /** 已经处理过的停车事件时间戳（避免同一次停车重复上报） */
  private parkTsDone: number = 0;
  /** 上一次「钥匙离开」上报位置的时间（连接抖动时去重） */
  private lastLeaveLocAt: number = 0;

  /** 上一次打印「距车 N 米」的时间（限流用） */
  private lastSelfLocLog: number = 0;
  /** 每 30s 巡检一次保活（引擎开着才跑） */
  private keepTimer: number = -1;
  /** 上次拉停车点的时间（15 分钟内不重复拉） */
  /** 30s 巡检计数，用来每 60 分钟拉一次停车点 */
  private keepTicks: number = 0;
  /** 30s 巡检计数，用来每 60 分钟查一次更新（后台也查） */
  private updateTicks: number = 0;
  /** 状态同步节拍计数（30 次 × 0.5s ≈ 15 秒） */
  /** 上次检查更新的时间（亮屏触发时限流 30 分钟） */
  private lastUpdateCheck: number = 0;
  /** 亮屏/解锁/插电公共事件的订阅句柄 */
  private evtSubs: commonEventManager.CommonEventSubscriber[] = [];
  /** 已写过的「只报一次」日志 key（防轮询刷屏） */
  private logOnceSeen: string[] = [];
  /** 保活问题已提示过一次，避免反复弹 */
  private keepAlivePrompted: boolean = false;
  private logBuffer: string[] = [];
  /** RPA 专用轨迹环：所有 [rpa] 行单独留存，防止被车况日志挤掉（上传时附在末尾） */
  private rpaTrace: string[] = [];
  @State busy: boolean = false;
  @State unlockOn: boolean = false;
  @State unlockState: string = 'idle';
  @State unlockRssi: number = 0;
  /** 官方排查提示的上次弹出时间（10 分钟内只提示一次） */
  private bleHelpHintAt: number = 0;
  @State unlockDev: string = '';

  private session: NetaSession = new NetaSession();
  private keyData: KeyData | null = null;
  private unlockEngine: AutoUnlockEngine | null = null;
  private statusTimer: number = -1;
  private carTimer: number = -1;

  private startChgLiveTimer(): void {
    if (this.chgLiveTimer !== -1) {
      return;
    }
    this.pollChgLive();
    this.chgLiveTimer = setInterval(() => {
      // 充电中 20 秒一次；没在充电时 60 秒一次（只为尽早发现"开始充电"）
      const gap = this.chargingOn ? 20000 : 60000;
      if (Date.now() - this.chgLiveLastTry >= gap) {
        this.pollChgLive();
      }
    }, 10000) as number;
  }

  aboutToAppear(): void {
    // 【2026-11-18 22:0x】深色模式：在首次 build 之前按系统 ColorMode 定好调色板
    // （Theme 的颜色令牌是 getter，改了之后第一次渲染就用新色；运行中切主题需重启 App）
    try {
      const ctx0 = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const dark = ctx0.config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
      Theme.setDark(dark);
      this.log('[theme] 系统色彩模式=' + (dark ? '深色' : '浅色'));
    } catch (e) {
      Theme.setDark(false);
    }
    // 【2026-11-21 15:4x】把"上次已提示的充电状态"从持久化读回来：
    // 进程被系统杀掉重启时，内存初值是 false，而车在充电 → 又当一次"开始充电"响铃。
    this.chgPrevOn = Store.str('chgPrevOn', '0') === '1';
    // 【2026-11-23 22:3x】停车事件去重：重启后不要把同一次停车再上报一遍
    this.parkTsDone = Number(Store.str('parkTsDone', '0')) || 0;
    this.chgFullSent = Store.str('chgFullSent', '0') === '1';
    // 【2026-11-19 21:4x】状态推送：连上 NAS 的 WS，变化即拉一次快照
    this.startFeed();
    // 充电状态/通知首选源：车机实时数据（取不到再走云端）
    this.startChgLiveTimer();
    // 本地钥匙分享列表（备份区已登录才有内容）
    this.refreshLocalShares();
    setTimeout(() => {
    }, 3000);
    // ★【2026-10-28 23:2x】用户要求：只要不卸载、没点「退出备份登录」，就一直保持在线。
    // 所以这里恢复上次的备份登录态，而不是清空。
    if (Store.str('bkLogged', '') === '1' && Store.str('bkAccount', '').length > 0) {
      this.bkUnlocked = true;
      this.bkVerified = Store.str('bkVerifiedLabel', Store.str('bkAccount', ''));
      this.bkListMsg = '已恢复上次的备份登录';
      // 角色每次启动都重新核对（管理员权限可能刚被改过）
      Accounts.roleOf(Store.str('bkAccount', '')).then((r: string) => {
        Store.setStr('bkRole', r);
        this.refreshBkList();
      }).catch(() => {
        this.refreshBkList();
      });
    } else {
      this.bkUnlocked = false;
      this.bkVerified = '';
      this.bkList = [];
      this.bkListMsg = '';
    }
    this.phone = Store.str('phone', '');
    this.vin = Store.str('vin', '');
    // 【2026-10-28 18:1x】先用上次云端车况填上，避免冷启动时卡片/首页电量续航一片空白
    {
      const ls = Store.str('lastSoc', '');
      const lf = Store.str('lastFuel', '');
      if (ls.length > 0) {
        this.socPct = Number(ls);
      }
      if (lf.length > 0) {
        this.fuelPct = Number(lf);
      }
      this.rangeEv = Store.str('lastRangeEv', '');
      this.rangeOil = Store.str('lastRangeOil', '');
      this.rangeTotal = Store.str('lastRangeTotal', '');
      if (ls.length > 0 || lf.length > 0 || this.rangeEv.length > 0) {
        this.log('[cache] 用上次车况填充：电量=' + (ls.length > 0 ? ls + '%' : '—')
          + ' 油量=' + (lf.length > 0 ? lf + '%' : '—')
          + ' 纯电续航=' + (this.rangeEv.length > 0 ? this.rangeEv : '—'));
      }
    }
    this.token = Store.str('token', '');
    this.userName = Store.str('userName', '');
    this.session.setLog((m: string) => this.log(m));
    // ★【2026-10-28 19:4x】token 为空但还留着 refresh_token → 开机就静默续期。
    // 以前只有"云端接口返回过期码"时才续期，而 token 为空时所有云端调用都被跳过
    // （kickCloudOnce 里 `if (this.token.length > 0)`），于是永远卡在"未登录"状态：
    // 卡片显示「点卡片登录」、云端车况也拉不到，但用户明明登录过。
    if (this.token.length === 0 && Store.str('refreshToken', '').length > 0) {
      this.log('[token] 启动时 token 为空但仍有 refresh_token → 静默续期');
      this.tryRefreshToken().then((ok: boolean) => {
        if (ok) {
          this.kickCloudOnce('续期成功');
          this.pushToForms().catch((e: Error) => this.log('[form] ' + e.message));
        }
      }).catch((e: Error) => this.log('[token] ' + e.message));
    }
    // 【2026-10-25 00:1x】把机型写进 Store：WorkScheduler 扩展要用到
    Store.setStr('deviceModel', this.deviceModel());
    this.log('设备号 ' + this.deviceId() + '，机型 ' + this.deviceModel());
    this.readVersion();
    // 【2026-10-24 16:2x】把 SDK 26 新 API 的生效状态打进日志，上传后一眼可查
    // 启动 3 秒后自动跑一次 API 体检（结果进日志，上传后直接看）
    setTimeout(() => {
      ApiCheck.run((m: string) => this.log(m)).catch((e: Error) => this.log('[api] 体检异常: ' + e.message));
    }, 15000);
    this.log('[api] appRecovery=' + (Store.str('appRecFlag', '?') === '1' ? '已启用' : '不可用')
      + ' · Asset 加密存储=启动时探测');
    // 已签发的钥匙：启动即恢复（keyData 持久化，keyInfo 不是 → 以前重启会误显示「未签发」）
    // 先按老路径读 Storage（同步，界面立刻可用），Asset 里的加密副本异步补上
    KeyStore.get(KEY_ALIAS).then((sec: string) => {
      const stored = Store.str('keyData', '');
      // 【2026-10-25 22:4x】按「钥匙版本号」取新，而不是无条件用 Asset 覆盖 Storage。
      // 以前只要 Asset 与 Storage 不同就拿 Asset 回填 —— 刷新钥匙后若 Asset 没写成功，
      // 下次启动会被悄悄回填成旧钥匙（例如刚把 2027-04-21 改成永久，结果又退回旧期限）。
      let av = -1;
      let sv = -1;
      let aid = '';
      let sid = '';
      try {
        const akd = parseKeyData(sec);
        av = akd.keyVersion;
        aid = akd.keyID;
      } catch (e) {
        av = -1;
      }
      try {
        const skd = parseKeyData(stored);
        sv = skd.keyVersion;
        sid = skd.keyID;
      } catch (e) {
        sv = -1;
      }
      // 【2026-10-28 14:4x】不同钥匙的版本号不能比大小！
      // 现场：Asset 里是副号那把（ver=80），Storage 里是主号刚签的（ver=2），
      // 按 ver 比 → 80 ≥ 2 → 旧钥匙回填覆盖了正确的，握手立刻变「钥匙 v-1」，主号又开不了门。
      const sameKey = aid.length > 0 && sid.length > 0 && aid === sid;
      const bothDifferent = aid.length > 0 && sid.length > 0 && aid !== sid;
      if (sec.length > 0 && sec === stored) {
        this.log('[key] Asset 加密存储里已有同一份钥匙（' + sec.length + ' 字符 · ver=' + av + '）');
      } else if (bothDifferent) {
        this.log('[key] ⚠ Asset 与 Storage 是两把不同的钥匙（Asset ' + aid.substring(0, 8) + '… ver=' + av
          + ' / Storage ' + sid.substring(0, 8) + '… ver=' + sv + '）→ 不按版本号回填，保留 Storage 并覆盖 Asset');
        KeyStore.put(KEY_ALIAS, stored)
          .then((err: string) => {
            if (err !== '') {
              this.log('[key] Asset 覆盖失败 → ' + err);
            } else {
              this.log('[key] Asset 已覆盖为 Storage 那把（' + sid.substring(0, 8) + '… ver=' + sv + '）');
            }
          });
        this.keyData = parseKeyData(stored);
      } else if (sec.length > 0 && av >= sv) {
        this.log('[key] Asset 里的钥匙更新（ver=' + av + ' ≥ Storage ver=' + sv + '）→ 回填 Storage');
        Store.setStr('keyData', sec);
        this.keyData = parseKeyData(sec);
      } else if (sec.length > 0 && (sameKey || sid.length === 0) && av < sv) {
        this.log('[key] Asset 里的钥匙偏旧（ver=' + av + ' < Storage ver=' + sv + '）→ 保留 Storage 并更新 Asset');
        KeyStore.put(KEY_ALIAS, stored)
          .then((err: string) => {
            if (err !== '') {
              this.log('[key] Asset 更新失败 → ' + err);
            } else {
              this.log('[key] Asset 已更新到 ver=' + sv);
            }
          })
          .catch((e: Error) => this.log('[key] Asset 更新异常: ' + e.message));
      } else if (sec.length === 0 && stored.length > 0) {
        KeyStore.put(KEY_ALIAS, stored).then((err: string) => {
          if (err === '') {
            this.log('[key] 已把钥匙迁移进 Asset 加密存储');
          } else {
            this.log('[key] Asset 迁移失败 → ' + err);
          }
        }).catch((e: Error) => this.log('[key] 迁移异常: ' + e.message));
      }
    }).catch((e: Error) => this.log('[key] Asset 读取异常: ' + e.message));
    const savedKey = Store.str('keyData', '');
    if (savedKey.length > 0) {
      try {
        const kd = parseKeyData(savedKey);
        this.keyData = kd;
        this.keyIssued = true;
        this.keyInfo = 'keyID=' + kd.keyID + ' · ver=' + kd.keyVersion;
        this.log('[key] 已有钥匙: ' + this.keyInfo);
        this.refreshBackupBadge();
        this.refreshKeyEndFromAccount();
        const vt0 = this.keyValidText();
        if (vt0.length > 0) {
          this.log('[key] 有效期: ' + vt0);
        }
      } catch (e) {
        this.log('[key] 已存钥匙解析失败: ' + (e as Error).message);
      }
    }
    this.restoreTileState();
    // 启动 4 秒后刷新一次桌面卡片状态
    setTimeout(() => {
      this.pushToForms().catch((e: Error) => this.log('[form] ' + e.message));
    }, 4000);
    // 启动 12 秒后：已登录但还没钥匙 → 自动签发一次（静默）
    setTimeout(() => {
      // 先看本地这把钥匙是不是当前账号的（换号后会不一致），再考虑签发
      this.fixKeyForAccount('启动自检')
        .catch((e: Error) => this.log('[key] 自检失败: ' + e.message))
        .then(() => this.autoProvision('启动自检'))
        .catch((e: Error) => this.log('[auto] ' + e.message));
    }, 12000);
    this.ensurePermissions();
    Notify.ensurePermission(this.getUIContext().getHostContext() as common.UIAbilityContext)
      .catch((e: Error) => this.log('[notify] ' + e.message));
    setTimeout(() => {
      this.checkNotifyPermission().catch((e: Error) => this.log('[notify] ' + e.message));
    }, 1000);   // 【2026-10-28 10:5x】10 秒 → 1 秒：没授权要早点知道（后台解锁提醒靠它）
    // 【2026-10-24 17:3x】自动上传 + 失败按次数退避重试（永不整天停）。
    // 现场出现「App 在跑但服务端一条请求都没收到」，所以要有持续重试的通道：
    // 手机一旦能连上（换网络/回家），第一次成功的日志会带上之前失败次数。
    setTimeout(() => {
      const last = Number(Store.str('lastLogUpload', '0'));
      if (Date.now() - last > 3 * 60 * 1000) {
        this.uploadDebugLogs().catch((e: Error) => this.log('[upload] ' + e.message));
      }
    }, 40000);
    this.onlineTimer = setInterval(() => {
      if (this.token.length > 0) {
        this.checkCloudOnline();
      }
    }, 60000);
    // 有效期以服务端为准：每 5 分钟同步一次
    this.validTimer = setInterval(() => {
      if (this.token.length > 0) {
        this.refreshKeyEndFromAccount();
      }
    }, 300000);
    if (this.token.length > 0) {
      this.checkCloudOnline();
    }

    this.uploadRetryTimer = setInterval(() => {
      // 【2026-10-25 21:0x】重试计数按天重置：原来攒满 20 次就永久停止自动上传，
      // 长时间没网（外出 / 地下车库）会让这条通道彻底失效。
      // 注意：重置必须在读取 tries 之前，否则读到的是旧值。
      const today = new Date().toDateString();
      if (Store.str('uploadRetriesDay', '') !== today) {
        Store.setStr('uploadRetriesDay', today);
        Store.setStr('uploadRetries', '0');
      }
      const last2 = Number(Store.str('lastLogUpload', '0'));
      const tries = Number(Store.str('uploadRetries', '0'));
      if (this.uploading) {
        return;
      }
      // 失败退避，不封死：1~5 次每分钟，6~10 次每 5 分钟，11~20 次每 30 分钟，
      // 20 次以上每 2 小时再试。原来满 20 次当天停手，白天断一次网就整天没日志。
      if (Date.now() - this.lastUploadAttemptAt < this.uploadBackoffMs(tries)) {
        return;
      }
      if (Date.now() - last2 > 10 * 60 * 1000) {
        // 【历史优化】离线时三个上传地址都在冷却 → 这轮不试、也不消耗当日 20 次额度，
        // 网络一回来冷却到期就会照常重试（原来 26 分钟断网能烧掉 15 次额度）
        if (Backup.uploadCoolingDown()) {
          if (Date.now() - this.lastUploadSkipLogAt > 10 * 60 * 1000) {
            this.lastUploadSkipLogAt = Date.now();
            this.log('[upload] 上传地址全部冷却中（疑似离线）→ 跳过本轮，不消耗重试次数');
          }
          return;
        }
        // 【2026-11-11】这里原来先把 uploadRetries+1 再上传，成功后又清零 →
        // 每次正常自动上传都会在成功那行带上「之前失败 1 次」，日志里看着像上传一直在失败。
        // 计数只该记真失败：+1 挪到 uploadDebugLogs() 三次都失败的分支里。
        this.lastUploadAttemptAt = Date.now();
        this.log('[upload] 自动上传触发（上次成功: '
          + (last2 === 0 ? '从未' : Math.round((Date.now() - last2) / 60000) + ' 分钟前')
          + '，今日已失败 ' + tries + ' 次）');
        this.uploadDebugLogs().catch((e: Error) => this.log('[upload] ' + e.message));
      }
    }, 60000) as number;
    this.subscribeWakeEvents().catch((e: Error) => this.log('[wake] ' + e.message));
    // 【2026-10-25 12:3x】每次启动报一次各唤醒源的成功/总次数，跑几天就知道哪条链有效
    // 【2026-10-24 19:5x】记一次手机已配对的蓝牙设备（含官方 App 用的那把车钥匙设备），
    // 只写日志，便于排查"车端到底认哪个蓝牙"。结果会落进 app.log，可 hdc 直接拉。
    // 【2026-10-28 10:5x】原来 6 秒，正好撞在等挑战码的窗口；查已配对设备会走蓝牙栈，
    // 有干扰首连的嫌疑，挪到 30 秒后
    setTimeout(() => { this.dumpPairedBt(); }, 30000);
    this.registerWakeWork();
    this.registerChargingWork();

    this.unlockEngine = new AutoUnlockEngine((t: string, m: string) => {
      this.log('[' + t + '] ' + m);
      if (t === 'state') {
        this.reportPhoneLink();
      }
      if (t === 'warn' || t === 'log') {
        this.noteLinkFailure(m);
      }
      // 引擎目前不发 hint 事件（全靠蓝牙，没有可执行的唤醒手段，给提示反而误导）
    });
    // 记住的车辆 MAC：冷启动直连靠它（第一次认出车时写回）
    const savedMac = Store.str('carMac', '');
    if (savedMac.length > 0) {
      this.unlockEngine.setCarMac(savedMac);
      this.log('[scan] 已加载车辆 MAC：' + savedMac);
    }
    // 【车边信号】扫到车 → 立刻升全速档；5 分钟没扫到 → 交回距离/走动判定
    this.unlockEngine.onAtCar = (v: boolean) => {
      this.atCarSeen = v;
      if (v) {
        this.applyTier('full', '扫到车（人在附近）');
      } else {
        this.updateScanTier(this.tierDist, Date.now());
      }
    };
    this.unlockEngine.onTargetSeen = (id: string) => {
      Store.setStr('carMac', id);
    };
    // 车端推送的车况（蓝牙来源）→ 车况页
    this.unlockEngine.onCarStatus = (summary: string) => {
      this.bleCarInfo = summary;
      this.onBleAlive();
    };
    // 【2026-10-28 18:4x】车端结构化车况：电量/续航/胎压/位置，蓝牙直接给，不依赖云端
    this.unlockEngine.onVeStatus = (vs: BleVeStatus) => {
      this.applyBleStatus(vs);
      this.onBleAlive();
    };
    // 【2026-10-25 12:2x 纯蓝牙锁态】车端 cat8=上锁 / cat9=解锁，主动推送比云端快
    this.unlockEngine.onBleLock = (open: boolean, cat: number) => {
      this.applyBleLock(open, cat);
    };
    // 【2026-10-26 19:2x】车端连续拒绝握手 → 自动换回上一把能用的钥匙
    this.unlockEngine.onKeyRejected = (why: string) => {
      if (!this.tryRollbackKey(why)) {
        this.log('[key] 没有可回滚的旧钥匙，只能等刷新/重新分享');
      }
    };
    // 靠近/走远时用云端车控兜底（BLE 解锁码尚未确定）
    this.unlockEngine.setCloudHooks(async (): Promise<void> => { await this.doCloud(1); },
      async (): Promise<void> => { await this.doCloud(2); });
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    if (ctx !== undefined && ctx !== null) {
      const keeper = new AbilityKeeper(ctx);
      this.keeperRef = keeper;
      keeper.onLog = (m2: string) => this.log(m2);
      keeper.onSuspend = (reason: string) => {
        // 【b6074】系统会在一瞬间连发多条「挂起 + 取消」（实测 12-05 08:13:58 一秒 4 条），
        // 每条都走一轮申请 → 直接招来 9800005 滥用判定（08:13:59 被封 20 分钟，
        // 08:16→10:01 冻了 105 分钟）。8 秒窗口内合并成一次处理。
        const nowEv = Date.now();
        if (nowEv - this.lastSuspendEvAt < 8000) {
          this.suspendBurst++;
          this.log('[keep] 挂起事件合并（8 秒内第 ' + this.suspendBurst + ' 条）：' + reason + '，不重复申请');
          return;
        }
        this.lastSuspendEvAt = nowEv;
        this.suspendBurst = 1;
        this.keepAliveWarn = reason;
        this.log('[keep] ⚠ ' + reason + '（' + this.suspendCount + ' 次/本次运行）');
        this.suspendCount++;
        // 【2026-10-27 23:3x】官方文档给的正解：注册 continuousTaskSuspend 监听 +
        // 主动发起 BLE 扫描/重连，系统检测到蓝牙业务恢复后会「重新激活」被挂起的任务，
        // 不需要（也不应该）重新申请一条新的。优先走这条，只有它失效才退回重挂。
        if (this.unlockEngine !== null) {
          this.log('[keep] 挂起后优先恢复真实蓝牙业务（扫描/重连），让系统重新激活任务');
          this.unlockEngine.kick('keep挂起');
        }
        // 【留存优化】后台被挂起时先用真实蓝牙业务让系统「重新激活」，再复查；还挂着才真正重挂。
        if (!this.inForeground) {
          // 【b6072】挂起当口先补「定位长时任务」这条独立腿。
          // 车远/周边无蓝牙广播时蓝牙业务量为 0，kick 扫描唤不醒任务；
          // 定位任务只要真在取位置就算真实业务，进程不会进 freezer。
          // 【b6074】beginLocation 自带 2 分钟闸 + 含挂起任务去重，同一轮挂起不会重复申请。
          if (this.keeperRef !== null) {
            this.keeperRef.beginLocation().then((ok: boolean) => {
              if (ok) {
                this.startLocWatch().catch((e: Error) => this.log('[keep] 定位订阅启动失败: ' + e.message));
              }
            }).catch((e: Error) => this.log('[keep] 补定位长时任务异常: ' + e.message));
          }
          if (this.unlockEngine !== null) {
            this.unlockEngine.kick('keep挂起-后台');
          }
          const nowBg = Date.now();
          if (nowBg < this.bgHealUntil) {
            this.log('[keep] 后台挂起（冷静期内，还剩 '
              + Math.max(1, Math.round((this.bgHealUntil - nowBg) / 60000)) + ' 分钟；定位腿已补）');
            return;
          }
          // 【b6074】重挂退避 1 → 2 → 5 → 10 分钟。原来固定 60 秒，
          // 12-05 一天重挂了 25 次以上（id 4646→4676），正是 9800005 的来路。
          const steps: number[] = [60000, 120000, 300000, 600000];
          const wait = steps[Math.min(this.bgHealFails, steps.length - 1)];
          if (nowBg - this.bgHealAt < wait) {
            this.log('[keep] 后台挂起（重挂退避中，' + Math.max(1, Math.round((this.bgHealAt + wait - nowBg) / 1000))
              + ' 秒后再试；定位腿已补）');
            return;
          }
          this.bgHealAt = nowBg;
          this.log('[keep] 后台挂起 → 定位腿已补，复查车钥匙任务');
          this.healKeepAliveBackground().catch((e: Error) => this.log('[keep] 后台自愈异常: ' + e.message));
          return;
        }

        if (this.suspendCount > 4) {
          this.log('[keep] 挂起次数已超 4 次/小时 → 停止自动重挂，等你下次打开 App 或回到前台再试');
          return;
        }
        const waits: number[] = [120000, 300000, 600000, 1200000];
        const wait = waits[Math.min(this.suspendCount - 1, waits.length - 1)];
        this.log('[keep] ' + Math.round(wait / 60000) + ' 分钟后再尝试重挂');
        if (this.keepHealTimer >= 0) {
          clearTimeout(this.keepHealTimer);
        }
        this.keepHealTimer = setTimeout(() => {
          this.keepHealTimer = -1;
          this.healKeepAlive().catch((e: Error) => this.log('[keep] 自愈异常: ' + e.message));
        }, wait) as number;
      };
      this.unlockEngine.setKeeper(keeper);
      // 【分档省电】走动检测：只做「档位开关」，不是唤起源（进程冻结时传感器回调不会来）
      this.motion = new Motion();
      this.motion.onLog = (m3: string) => this.log(m3);
      this.motion.onWalkChange = (w: boolean) => this.onWalkChanged(w);
      this.motion.start();
      this.log('[motion] 运动检测启动 传感器=' + this.motion.activeMode()
        + '（静默/接近/全速三档由 定位距离 + 走动 + 接近速度 共同决定）');
    }
    // 【2026-10-25 21:2x】1 秒一轮纯属浪费：界面只在状态/信号变化时才需要重绘，
    // 2 秒完全够（状态变化本身有事件回调即时刷新）。
    // 数据来源时间戳每秒刷新（1 秒粒度，只改一个 @State，代价可忽略）
    this.srcTickTimer = setInterval(() => {
      this.srcTick = this.srcTick + 1;
      if (this.srcTick > 1000000) {
        this.srcTick = 0;
      }
    }, 1000) as number;
    this.statusTimer = setInterval(() => {
      // 推送通道健康 → 2 秒轮询没必要跑，交给 setInterval 里的低频兜底
      if (this.feedHealthy() && Date.now() - this.lastFeedPull > 30000) {
        this.lastFeedPull = Date.now();
        this.refreshCarTruth().catch((e: Error) => this.log('[feed] 兜底拉取失败: ' + e.message));
      }
      this.refreshUnlockStatus();
      this.pillWatchdog();
      this.syncChgPulse();
      this.updateChgEstimate();
      this.noteSocTrend();
      this.syncChgNotification();
      this.refreshChgTruth();
      this.crossCheckAc();
      if (!this.feedHealthy()) {
        this.refreshCarTruth();
      }
      // 【卡片实时推送】内容一变立刻推；没变就什么都不做（定时兜底仍由 formTimer 负责）
      // 【2026-11-20 23:0x 用户反馈「App 在前台卡片迟迟不刷新」】
      // 根因：卡片在 App 前台时对桌面不可见，HarmonyOS 对不可见卡片只记录不渲染，
      // 等回到桌面才统一刷新 —— 而我们的推送不密集，回来时看到的就是旧值。
      // 对策：前台每 15 秒强推一次（带新的 upd），外加 onPageHide 时立刻推一次，
      // 这样「退出 App 的一瞬间」卡片拿到的就是刚刷新过的数据。
      if (this.inForeground && Date.now() - this.lastFgFormAt > 15000) {
        this.lastFgFormAt = Date.now();
        this.pushToForms(true).catch((e: Error) => this.log('[form] 前台定时推送失败: ' + e.message));
      }
      const cs = this.cardCheapSig();
      if (cs !== this.lastCardCheap && Date.now() - this.lastCardPushAt > 1500
          && Date.now() - this.lastCardAttemptAt > 4000) {
        // 这里不写 lastCardCheap：推送成功才写（在 pushToForms 里），
        // 失败的那一轮下一轮继续重试；4 秒的 attempt 间隔防打成死循环。
        this.log('[form] 卡片内容变动 → 立即推送');
        this.pushToForms(true).catch((e: Error) => this.log('[form] ' + e.message));
      }
      // 【离线汇总】跨天就把昨天的离线统计打成一条
      if (this.offDay.length > 0 && this.offDay !== this.dayKey()) {
        this.flushCarOffline();
        this.offDay = this.dayKey();
      }
      // 卡片按钮的请求：扩展发现 App 活着就写进 cardCmd，这里 2 秒内接手，
      // 走和 App 内按钮完全一样的通道（云端 → 失败自动蓝牙近场）
      this.pickCardCmd().catch((e: Error) => this.log('[card] ' + e.message));
    }, 2000) as number;
    // 【锁态真值】车端快照 1 秒轮询：美式共享服务桥接（NAS /lock 转发，车机侧 200ms）
    if (this.lockTruthTimer < 0) {
      this.lockTruthTimer = setInterval(() => {
        // 推送健康时不再每秒拉 /lock；变化会由 feed 立刻触发一次。
        // 【2026-11-21 15:2x 审计】WS 实际没连上 → 后台仍每秒拉一次（10 分钟 475 次）。
        // 改成：前台 1 秒，后台 5 秒；锁态本身变化不频繁，5 秒足够。
        if (!this.feedHealthy()) {
          const bg = !this.inForeground;
          if (!bg || Date.now() - this.lockTruthAt > 5000) {
            this.refreshLockTruth();
          }
        } else if (Date.now() - this.lockTruthAt > 15000) {
          // 【b6072】推送只在「有变化」时来，车静止时十几分钟一条都没有 →
          //   真值就断了，90 秒后被我自己的新鲜度规则判成「下电」（20:57:46 实测就是这样）。
          //   推送健康时也每 15 秒补拉一次快照，保持 lastVdsOkAt 不断线。
          this.refreshLockTruth();
        }
        this.refreshVehStateText();   // 【b6072】1 秒一次：90 秒到期/真值到达都能实时反映
        this.refreshBmsRows();        // 【b6072】车机扩展信号（电池健康/告警/温度/DTC）
      }, 1000) as number;
    }
    // 【2026-10-28 10:5x 用户定调：连蓝牙是第一目标，无关蓝牙的一律延后】
    // 车况/位置/停车点改成「握手成功后立刻发」；8 秒兜底，避免没连上时一直没车况。
    this.cloudKickTimer = setTimeout(() => {
      this.kickCloudOnce('启动兜底 8 秒');
    }, 8000) as number;
    // 车况每 60 秒自动刷一次（没登录就跳过，避免刷出 1104xx）
      // 卡片刷新：以「事件驱动」为主（锁态/电量/链路一变，业务代码里直接调 pushToForms），
      // 这里只做兜底 —— 5 分钟一次（静默档 10 分钟）。原来 60 秒一跳，实测 13 分钟里
      // 算了 37 次卡片内容、写了 37 次快照文件，其中大部分内容根本没变。
      this.formTimer = setInterval(() => {
        const gap = this.scanTier === 'idle' ? 10 * 60 * 1000 : 5 * 60 * 1000;
        if (Date.now() - this.lastFormAt < gap) {
          return;
        }
        this.lastFormAt = Date.now();
        this.pushToForms().catch((e: Error) => this.log('[form] ' + e.message));
      }, 60000) as number;
    this.carTimer = setInterval(() => {
      const nowT = Date.now();
      // 【完善】数据年龄跟着 30 秒节拍算一次，超过 30 分钟界面上标陈旧
      this.vehStaleMin = this.vehAtMs > 0 ? Math.floor((nowT - this.vehAtMs) / 60000) : -1;
      const idle = this.scanTier === 'idle';
      // 【分档省电】静默档：车况/位置都压到 5 分钟一次（原来各 60 秒，实测位置 338 次/小时、
      // 车况 144 次/小时，是后台耗电的大头）；接近/全速档保持 60 秒。
      const gapMs = idle ? 5 * 60 * 1000 : 60 * 1000;
      const backoffMs = this.vehNetFail >= 3 ? 5 * 60 * 1000 : gapMs;
      if (this.token.length > 0 && nowT - this.lastVehFetchMs >= backoffMs) {
        this.lastVehFetchMs = nowT;
        this.doVehicle();
      }
      // ★【2026-10-30 10:1x 用户反馈「当前位置不自动刷新」】原来这里只刷车况，
      // 位置只有「首刷」和「手动点刷新」两条路 → 界面上的位置/地址会一直停在旧值。
      // 位置不走 token（NAS 的 Traccar），未登录也该刷：
      // 而且 onSelfLocation 的"距车多远"分档、<60 米踢扫描都依赖它，位置旧了自动解锁也会变钝。
      if (nowT - this.lastLocFetchMs >= gapMs) {
        this.lastLocFetchMs = nowT;
        this.doCarLoc().catch((e: Error) => this.log('[loc] 定时刷新异常: ' + e.message));
      }
    }, 30000) as number;
    // 每 15 秒把云端车锁/尾门状态同步到图标
    // 【2026-10-23 20:3x 修】原来把节拍挂在 keepTimer 上，但 keepTimer 是 30 秒一跳，
    // 30 跳 = 15 分钟，用户看到的就是"永远不刷新"。这里单独开一个 15 秒的定时器。
    this.stateSyncTimer = setInterval(() => {
      // 【分档省电】静默档不跑 15 秒同步（人不在车边时车锁/尾门状态没人看）：
      // 降到 5 分钟一次；接近/全速档恢复 15 秒。
      const syncGap = this.scanTier === 'idle' ? 5 * 60 * 1000 : 15000;
      if (Date.now() - this.lastStateSyncAt < syncGap) {
        return;
      }
      this.lastStateSyncAt = Date.now();
      // 【2026-11-01 15:2x】蓝牙没连上 → 云端就是唯一来源：
      //   除了 15 秒的锁/尾门同步，每 30 秒把整车况（空调/车窗/车门/电量）也拉一次，
      //   这样别的手机操作完，我们这台不用等 60 秒
      // 【云端车况分档】云端车况同步原来固定 30 秒，绕过了 tier 分档（实测日志 07:40~08:09 全是 30 秒一条）。
      // 现在跟档位走：静默 5 分钟 / 接近与全速 60 秒。
      const vehSyncGap = this.scanTier === 'idle' ? 5 * 60 * 1000 : 60 * 1000;
      if (this.unlockState !== 'armed' && this.token.length > 0
        && Date.now() - this.lastVehFetchMs > vehSyncGap) {
        this.lastVehFetchMs = Date.now();
        this.log('[sync] 蓝牙未连 → 走云端同步车况');
        this.doVehicle().catch((e: Error) => this.log('[sync] 云端同步失败: ' + e.message));
      }
      if (this.stateSyncBusy || this.token.length === 0) {
        return;
      }
      this.stateSyncBusy = true;
      this.refreshVehicleTiles(true)
        .then(() => { this.stateSyncBusy = false; })
        .catch((e: Error) => {
          this.stateSyncBusy = false;
          this.log('[tile] 定时同步失败: ' + e.message);
        });
    }, 15000) as number;
    // 30s 巡检保活：挂起回调不一定触发（进程被冻时收不到），巡检能兜住并自动重挂
    this.keepTimer = setInterval(() => {
      // 心跳：WorkScheduler 巡检靠它判断主进程是否还活着
      Store.setNum('lastAlive', Date.now());
      // 每 60 分钟顺便拉一次停车点：服务端 04:30 重算后，App 不用等重开就能跟上
      this.keepTicks++;
      if (this.keepTicks >= 120) {
        this.keepTicks = 0;
      }
      // 每 60 分钟查一次更新：App 在后台也查，发现新版本走通知栏
      this.updateTicks++;
      if (this.updateTicks >= 120) {
        this.updateTicks = 0;
        this.lastUpdateCheck = Date.now();
        this.checkUpdate(false).catch((e: Error) => this.log('[update] ' + e.message));
      }
      // 手机位置补传：锁车那次没传上去（信号不好）就在这里补，成功一次即清账，2 分钟内不重复试
      this.flushPending().catch((e: Error) => this.log('[phoneloc] 补传异常: ' + e.message));
      if (this.unlockOn) {
        this.checkKeepAlive(false).catch((e: Error) => this.log('[keep] 巡检异常: ' + e.message));
      }
    }, 30000) as number;
    // 【2026-10-23 07:16】打开 App 即进入工作状态：默认自动开启「接近自动解锁（纯蓝牙）」。
    // 用户在车控页手动关掉会持久化（autoUnlock='0'），下次启动就不再自动开。
    // 延迟 2s 是为了让权限申请/存储读取先完成。
    // 【2026-10-23 07:22】打开 App 即无条件进入工作状态：
    // 不再读存储里的开关值（之前手动关过会持久化 '0'，导致此后每次启动都被跳过）。
    // 用户当场关掉只影响本次运行，下次打开 App 仍然自动开启。
    // 【2026-10-24 18:1x】原来是 2000ms，实测日志里 18:07:13 界面就绪、18:07:15 才启动引擎
    // —— 白白多等 2 秒才开始扫蓝牙。权限在装好后的首次运行已授予，直接 400ms 起。
    // 若权限没给，扫描会报错并由引擎的重试逻辑兜底。
    setTimeout(() => {
      if (!this.unlockOn && this.unlockEngine !== null) {
        this.log('[state] App 启动 → 自动开启接近自动解锁（纯蓝牙模式）');
        this.unlockOn = true;
      this.pushToForms().catch((e: Error) => this.log('[form] ' + e.message));
        this.toggleUnlock(true).catch((e: Error) => {
          this.log('[warn] 自动开启失败: ' + e.message);
          this.unlockOn = false;
        });
        // 【2026-10-27 23:4x】同时在启动时开定位守护：远距离靠定位维持真实业务，
        // 距离 <60 米自动踢扫描，实现「后台走到车边就解锁」。
        this.startLocWatch().catch((e: Error) => this.log('[loc2] ' + e.message));
        // 开启 5 秒后自动检查保活（任务起来才准），有问题自动跳设置
        setTimeout(() => {
          this.checkKeepAlive(true).catch((e: Error) => this.log('[keep] 检查异常: ' + e.message));
        }, 5000);
        // 启动 8 秒后自动查一次更新（静默，有新版才提示）
        setTimeout(() => {
          this.checkUpdate(false).catch((e: Error) => this.log('[update] 检查异常: ' + e.message));
        }, 20000);
      }
    }, 0);
  }

  /** 回到前台：收掉后台那条常驻通知（应用内胶囊接管），避免重复提醒 */
  onPageShow(): void {
    // 每次回到前台再对一次系统色彩模式（系统可能在后台期间被切换）
    try {
      const c = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const d = c.config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
      if (d !== Theme.isDark()) {
        Theme.setDark(d);
        this.log('[theme] 回到前台检测到色彩模式变化 → ' + (d ? '深色' : '浅色'));
      }
    } catch (e) {
    }
    this.inForeground = true;
    // 回到前台时把推送通道状态打出来（aboutToAppear 太早，日志还没就绪）
    this.log('[feed] 回到前台 · connected=' + (this.feed !== null && this.feed.connected)
      + ' 最近消息=' + (this.feedAliveAt > 0 ? (Math.round((Date.now() - this.feedAliveAt) / 1000) + 's前') : '从未'));
    // 【2026-11-19 23:1x】打开 App 就补一次卡片：卡片扩展在 App 被冻结超过 2 分钟时
    // 会自己标「App 未同步」，这里强制推一次（force=true 绕过签名节流），立刻抹掉那行字。
    this.pushToForms(true).catch((e: Error) => this.log('[form] 回到前台补推失败: ' + e.message));
    // 【2026-10-24 20:4x】回到前台立刻给保活一次机会：后台被 SYSTEM_CANCEL 后，
    // 前台重挂成功率明显更高（日志里 20:36:21 那次就是在前台成功的）
    if (this.keeperRef !== null) {
      const tries = this.keepHealTries;
      this.keepHealTries = 0;
      this.healKeepAlive().then((ok: boolean) => {
        if (ok) {
          this.log('[keep] 回到前台，保活已重挂成功');
        } else {
          this.keepHealTries = tries;
        }
      }).catch((e: Error) => this.log('[keep] 前台重挂异常: ' + e.message));
    }
    // 【2026-10-25 13:4x 现场】后台回来"一直连不上"：残留的 GATT 句柄没释放，
    // 车端以为我们还在连着 → 新连接被拒。回前台先彻底复位一次再连。
    // 【2026-10-25 14:0x 现场】这条在 14:00:25 把刚刚握手成功的链路掐掉了
    // （14:00:07 握手完成 → 14:00:25 reset → 之后一路 2900099 连不上）。
    // 只有链路确实不健康时才复位，健康的链路一律不动。
    if (this.unlockEngine !== null) {
      if (this.unlockEngine.isHealthy()) {
        this.log('[wake] 回前台：链路健康，不做复位');
      } else {
        this.unlockEngine.resetLink('回到前台');
      }
    }
    this.appForeground = true;
    // 回前台立刻刷位置（后台期间定时器会被系统冻结）
    this.doCarLoc().catch((e: Error) => this.log('[loc] 前台刷新异常: ' + e.message));
    // 【2026-11-07 20:1x】回前台一律清掉后台常驻通知：
    // 原来只在「胶囊存在且是成功态」时清，失败态/已消失的胶囊会把通知留在通知栏里。
    Notify.clear().catch((e: Error) => this.log('[notify] ' + e.message));
  }

  /** 退到后台：恢复常驻通知，让顶部胶囊继续存在 */
  onPageHide(): void {
    // 【2026-10-31 10:5x】切后台/离开页面：直进直出必须先停，绝不留在「按住」状态
    this.parkMoveStop();
    // 【2026-11-20 23:0x】离开 App 的这一刻卡片刚好变可见：先推一次再走，
    // 保证桌面上看到的是最新值，不用等下一轮 15 秒。
    this.pushToForms(true).catch((e: Error) => this.log('[form] 退回桌面补推失败: ' + e.message));
    this.inForeground = false;
    this.appForeground = false;
    // 胶囊已自动消失（超过 6 秒）就不再补发通知，避免变成常驻
    if (this.topPillVisible && this.unlockState === 'armed' && this.unlockOn) {
      const rssi = this.unlockRssi;
      const detail = rssi < 0 ? (' · ' + rssi + 'dBm') : '';
      Notify.show('车辆已连接', '数字钥匙已就绪，走近即可解锁' + detail)
        .catch((e: Error) => this.log('[notify] ' + e.message));
      this.log('[pill] 退后台 → 恢复常驻通知（车辆已连接）');
    }
  }

  aboutToDisappear(): void {
    this.flushCarOffline();
    this.stopMoveLoop();
    // 【降噪】1 秒的界面计时器原来没清（小泄漏）
    if (this.srcTickTimer >= 0) {
      clearInterval(this.srcTickTimer);
      this.srcTickTimer = -1;
    }
    if (this.chgLiveTimer !== -1) {
      clearInterval(this.chgLiveTimer);
      this.chgLiveTimer = -1;
    }
    if (this.chgPulseTimer !== -1) {
      clearInterval(this.chgPulseTimer);
      this.chgPulseTimer = -1;
    }
    if (this.lockTruthTimer >= 0) {
      clearInterval(this.lockTruthTimer);
      this.lockTruthTimer = -1;
    }
    if (this.statusTimer >= 0) {
      clearInterval(this.statusTimer);
      if (this.onlineTimer > 0) { clearInterval(this.onlineTimer); this.onlineTimer = -1; }
      if (this.validTimer > 0) { clearInterval(this.validTimer); this.validTimer = -1; }
      this.statusTimer = -1;
    }
    if (this.keepHealTimer >= 0) {
      clearTimeout(this.keepHealTimer);
      this.keepHealTimer = -1;
    }
    if (this.uploadRetryTimer >= 0) {
      clearInterval(this.uploadRetryTimer);
      this.uploadRetryTimer = -1;
    }
    if (this.formTimer >= 0) {
      clearInterval(this.formTimer);
      this.formTimer = -1;
    }
    if (this.carTimer >= 0) {
      clearInterval(this.carTimer);
      this.carTimer = -1;
    }
    if (this.stateSyncTimer >= 0) {
      clearInterval(this.stateSyncTimer);
      this.stateSyncTimer = -1;
    }
    if (this.keepTimer >= 0) {
      clearInterval(this.keepTimer);
      this.keepTimer = -1;
    }
    for (let i = 0; i < this.evtSubs.length; i++) {
      try {
        commonEventManager.unsubscribe(this.evtSubs[i]);
      } catch (e) {
        // 忽略
      }
    }
    this.evtSubs = [];
    // 【2026-10-23 08:42】页面退出**不再停引擎**：
    // 数字钥匙要在后台常驻（长时任务已申请 BLUETOOTH_INTERACTION），
    // 用户从后台划掉界面不应导致走近不解锁。要停请点车控页的开关。
    // 进程真被系统回收时引擎自然消失，无需在此处理。
  }

  /** 自动同步：启动 / 每小时 / 亮屏解锁时都会来一趟 */
  /**
   * 【保活做厚·第 5 层】订阅系统公共事件（公开事件，无需权限）。
   * 你走到车边通常会：掏出手机 → 亮屏 → 解锁。这些时刻进程若还活着，
   * 就立刻重挂长时任务 + 立即扫一轮，不用等 30 秒巡检。
   */
  private async subscribeWakeEvents(): Promise<void> {
    const events: string[] = ['usual.event.SCREEN_ON', 'usual.event.SCREEN_OFF',
      'usual.event.USER_PRESENT', 'usual.event.POWER_CONNECTED', 'usual.event.CHARGING',
      // 【2026-10-25 00:2x】补充两个唤起点：拔电 / 停止充电 = 人要从车上下来了
      'usual.event.POWER_DISCONNECTED', 'usual.event.DISCHARGING',
      // 【2026-10-25 12:3x 唤醒链】手机连上车机蓝牙（HFP）= 车机已通电、人就在车门边，
      // 这是目前最贴近"要上车"的系统信号
      'usual.event.bluetooth.handsfree.ag.CONNECT_STATE_UPDATE'];
    for (let i = 0; i < events.length; i++) {
      const ev = events[i];
      try {
        const sub = await commonEventManager.createSubscriber({ events: [ev] });
        commonEventManager.subscribe(sub,
          (err: BusinessError, data: commonEventManager.CommonEventData) => {
            if (err !== undefined && err !== null && err.code !== 0) {
              this.log('[wake] 事件回调异常: ' + err.message);
              return;
            }
            this.onWakeEvent(ev);
          });
        this.evtSubs.push(sub);
      } catch (e) {
        this.log('[wake] 订阅 ' + ev + ' 失败: ' + (e as Error).message);
      }
    }
    this.log('[wake] 已订阅 ' + this.evtSubs.length + ' 个唤醒事件（亮屏/解锁/插电）');
  }

  /**
   * 空闲释放 / 重挂长时任务：
   *  · 离车 > 300m 且未连接，连续 3 次（15 分钟）→ 主动 end()
   *  · 离车 ≤ 80m → 若之前释放过则重新申请（有真实蓝牙业务，不会被判无业务）
   */
  /**
   * 【2026-10-25 09:0x】车况异常提醒（数据早就有了，之前只展示不提醒）
   *  · 胎压 < 1.8 bar
   *  · 电量 < 15% 且没在充电
   *  · 车是解锁状态 + 人离车 > 300m 且持续 10 分钟（忘锁车）
   */
  private checkCarAbnormal(): void {
    const now = Date.now();
    // 胎压
    let lowTire = '';
    for (let i = 0; i < this.tires.length; i++) {
      const v = parseFloat(this.tires[i]);
      if (!isNaN(v) && v > 0 && v < 1.8) {
        lowTire += (lowTire.length > 0 ? ' / ' : '') + this.tires[i];
      }
    }
    if (lowTire.length > 0 && now - this.tireNotifyAt > 6 * 60 * 60 * 1000) {
      this.tireNotifyAt = now;
      Notify.showWithId(2003, '胎压偏低', '检测到胎压 ' + lowTire + ' bar，建议尽快检查')
        .catch((e: Error) => this.log('[notify] ' + e.message));
      this.log('[alert] 胎压偏低 ' + lowTire);
    }
    // 低电量（充电中不提醒）
    // 【2026-10-25 21:0x】原来靠"功率字符串里有没有破折号"判断充电，格式一变就误判。
    // 改成解析数值：> 0.1kW 算在充电；解析不出来才退回原逻辑。
    const pw = parseFloat(this.chgPower.replace(/[^0-9.]/g, ''));
    const charging = (!isNaN(pw) && pw > 0.1) || this.socPct >= 100
      || (!isNaN(pw) ? false : !this.chgPower.includes('—'));
    if (this.socPct >= 0 && this.socPct < 15 && !charging && now - this.socNotifyAt > 6 * 60 * 60 * 1000) {
      this.socNotifyAt = now;
      Notify.showWithId(2003, '电量偏低', '车辆电量 ' + this.socPct + '%，建议尽快充电')
        .catch((e: Error) => this.log('[notify] ' + e.message));
      this.log('[alert] 电量偏低 ' + this.socPct + '%');
    }
    // 【2026-10-25 15:2x 用户要求加回】忘锁车提醒。
    // 精简版里定位相关能力已删除，没法按距离判断，改成更稳的语义：
    //   车端/云端报「解锁」+ 我们自己的蓝牙已经断开（人不在车边）+ 持续 10 分钟
    //   → 说明这车就这么开着没人管，提醒一次。
    const linked = this.unlockEngine !== null && this.unlockEngine.isHealthy();
    if (this.lockKnown && this.lockOpen && !linked) {
      if (this.unlockedFarSince === 0) {
        this.unlockedFarSince = now;
      } else if (now - this.unlockedFarSince > 10 * 60 * 1000
        && now - this.unlockNotifyAt > 30 * 60 * 1000) {
        const mins = Math.round((now - this.unlockedFarSince) / 60000);
        this.unlockNotifyAt = now;
        Notify.showWithId(2004, '车辆未锁',
          '车还是解锁状态，蓝牙已断开 ' + mins + ' 分钟，建议确认一下')
          .catch((e: Error) => this.log('[notify] ' + e.message));
        this.log('[alert] 忘锁车（解锁且蓝牙断开 ' + mins + ' 分钟）');
      }
    } else {
      this.unlockedFarSince = 0;
    }
  }

  /**
   * 【2026-10-25 09:5x】"接近趋势"续命：
   * 长时任务被系统挂起后进程会冻结，口袋里走到车边就没动作。
   * 允许每 3 分钟重新申请一次（比系统 60 秒挂起慢得多，不至于被判恶意申请）。
   * 生效与否我会用日志 + 9800005 出现次数来验证。
   */
  /** 握手/链路连续失败 → 提示刷新钥匙（0x1000 / 2900099 这些症状） */
  private noteLinkFailure(msg: string): void {
    if (msg.indexOf('连接/握手失败') < 0 && msg.indexOf('订阅通知失败') < 0) {
      return;
    }
    const now = Date.now();
    // 【2026-11-27 13:3x 用户反馈「老是弹」】原来的口径是 10 分钟窗口 + 每小时最多弹一次，
    // 车机在受限态下一天能失败五百多次，等于每小时都来一条。改成：
    //   统计窗口 30 分钟（零散的单次抖动不再凑成 3 次），提醒最多 24 小时一次。
    if (now - this.linkFailWindowAt > 30 * 60 * 1000) {
      this.linkFailWindowAt = now;
      this.linkFailCount = 0;
    }
    this.linkFailCount++;
    // 【2026-11-27 13:4x 用户定调】「车端拒连是因为我离得远但是有信号」：
    // 离车十几米时 BLE 广播还扫得到，车端会按距离/权限拒连（2900099 / GATT 超时），
    // 这种失败不是钥匙坏了，提醒用户也没用。只有最近一次扫到的 RSSI 够近（≥ -80dBm）才弹提醒。
    const st = this.unlockEngine !== null ? this.unlockEngine.status() : null;
    // 读数未知（0）时按「在车边」处理，保持原行为；只有明确扫到远处信号才抑制。
    let rssi = st !== null ? st.rssi : 0;
    // 【b6072】status().rssi 只在「看到车且够强」的分支里赋值；弱信号试连失败时是 0，
    // 于是 2026-11-27 在 -92/-96/-99/-101dBm 四次弹了「刷新钥匙」。补上最近一次扫描读数，
    // 两个读数取更强的一个（都不高于 -80 才判定为「人不在车边」）。
    const scanRssi = this.unlockEngine !== null ? this.unlockEngine.recentScanRssi(5 * 60 * 1000) : 0;
    if (scanRssi !== 0 && (rssi === 0 || scanRssi > rssi)) {
      rssi = scanRssi;
    }
    const near = rssi === 0 || rssi >= Rssi.NEAR;
    if (!near) {
      if (this.linkFailCount >= 3) {
        this.log('[alert] 链路连续失败 ' + this.linkFailCount + ' 次但人在远处（rssi='
          + rssi + 'dBm）→ 不弹提醒');
      }
      return;
    }
    if (this.linkFailCount >= 3 && now - this.keyNotifyAt > 24 * 60 * 60 * 1000) {
      this.keyNotifyAt = now;
      Notify.showWithId(2004, '数字钥匙可能需要刷新',
        '连续 ' + this.linkFailCount + ' 次握手/订阅失败，可到 App「钥匙」页点「刷新钥匙」')
        .catch((e: Error) => this.log('[notify] ' + e.message));
      this.log('[alert] 连续 ' + this.linkFailCount + ' 次链路失败 → 提示刷新钥匙');
    }
  }

  private onWakeEvent(ev: string): void {
    const name = ev.replace('usual.event.', '');
    // 【2026-10-25 12:3x 唤醒链】把系统事件归到"链"的粒度，便于统计哪条链真有用
    let src = 'screen';
    if (name.indexOf('USER_PRESENT') >= 0) {
      src = 'unlock';
    } else if (name.indexOf('CHARG') >= 0 || name.indexOf('POWER_') >= 0) {
      src = 'charge';
    } else if (name.indexOf('bluetooth') >= 0) {
      src = 'hfp';
    }
    if (name === 'SCREEN_OFF') {
      if (this.unlockEngine !== null) {
        this.unlockEngine.setScreenOn(false);
      }
      return;
    }
    if (name === 'SCREEN_ON' && this.unlockEngine !== null) {
      this.unlockEngine.setScreenOn(true);
    }
    if (!this.unlockOn) {
      return;
    }
    // 亮屏顺便查更新（30 分钟内不重复）
    if (Date.now() - this.lastUpdateCheck > 30 * 60 * 1000) {
      this.lastUpdateCheck = Date.now();
      this.checkUpdate(false).catch((e: Error) => this.log('[update] ' + e.message));
    }
    // 【2026-10-25 09:3x 现场反馈】"掏出手机解锁后要过几秒才开" → 亮屏时不再等扫描，
    // 直接用最近记住的车端地址抢先直连（连不上再退回扫描）
    this.log('[wake] ' + name + ' → 抢先直连（保活异步补）');
    // 【2026-10-25 10:4x】顺序颠倒：先把 BLE 连上，保活异步做，
    // 避免"重挂长时任务"这一步拖慢到车解锁
    if (this.unlockEngine !== null) {
      this.unlockEngine.fastDirect(name).catch((e: Error) => this.log('[wake] ' + e.message));
    }
    this.healKeepAlive().catch((e: Error) => this.log('[keep] ' + e.message));
  }

  /**
   * 【保活做厚·第 6 层】登记跨重启的巡检任务：
   * isPersisted=true 会被系统保存，重启后仍在；每 30 分钟唤起 NetaWorkAbility，
   * 由它判断主进程心跳是否过期，过期就发通知 + 把卡片标成"钥匙休眠"。
   */
  /**
   * 【2026-10-25 00:2x】第二个延迟任务：只在**充电中**才触发（isCharging=true）。
   * 语义贴合"上车插电"——插上就由系统唤起扩展，扩展里做一次无界面 BLE 尝试。
   */
  private registerChargingWork(): void {
    try {
      const info: workScheduler.WorkInfo = {
        workId: 1002,
        bundleName: 'app.netal.hm',
        abilityName: 'NetaWorkAbility',
        isPersisted: true,
        isRepeat: true,
        repeatCycleTime: 20 * 60 * 1000,
        isCharging: true
      };
      workScheduler.startWork(info);
      this.log('[keep] 已登记充电触发的巡检任务（workId 1002）');
    } catch (e) {
      // 【2026-10-25 20:5x】任务已存在时会报 9700005（The work has been already added），
      // 这是正常状态，以前每次打开 App 都记一条"失败"（一天 7 条噪音）。
      const msg = (e as Error).message;
      if (msg.indexOf('9700005') < 0) {
        this.log('[keep] 充电巡检登记失败: ' + msg);
      }
    }
  }

  private registerWakeWork(): void {
    try {
      const info: workScheduler.WorkInfo = {
        workId: 1001,
        bundleName: 'app.netal.hm',
        abilityName: 'NetaWorkAbility',
        isPersisted: true,
        isRepeat: true,
        repeatCycleTime: 20 * 60 * 1000,   // 系统允许的最小周期：清理后最多 20 分钟内尝试拉起
      };
      workScheduler.startWork(info);
      this.log('[work] 已登记保活巡检任务（30 分钟一次，跨重启保留）');
    } catch (e) {
      const wm = (e as Error).message;
        // 9700005 = The work has been already added：已经登记过，属正常，不是失败
        this.log(wm.indexOf('9700005') >= 0 ? '[work] 巡检任务已存在（正常）' : ('[work] 登记巡检失败: ' + wm));
    }
  }

  /**
   * 长时任务被挂起/消失时自动重挂。
   * 鸿蒙对 BLUETOOTH_INTERACTION 的判断是"蓝牙是否真在用"：车不在附近没有数据往来就会被挂起
   * （reason 9/14），重挂是唯一可靠的自愈手段。
   */
  private async healKeepAlive(): Promise<boolean> {
    if (this.keeperRef === null) {
      return false;
    }
    try {
      // 【保活日志】区分「真的重挂了」和「90 秒闸内查了一下、任务本来就在」。
      // 实测 上一版 期间 81 分钟出现 105 条「已自动重挂」，全部是亮屏/插电/充电这类
      // 唤醒事件触发的自查（每次唤醒都调一次本函数），任务其实一直在 —— 纯日志噪音，
      // 而且会让人误以为长时任务被反复回收（误判成后台存活率下降）。
      const tHeal = Date.now();
      const ok = await this.keeperRef.restart();
      if (ok) {
        this.keepHealTries = 0;
        this.bgHealFails = 0;
        this.keepAliveWarn = '';
        const reallyRestarted = this.keeperRef.lastApplyAt >= tHeal;
        if (reallyRestarted) {
          this.log('[keep] ✅ 已自动重挂长时任务');
        } else if (Date.now() - this.lastHealNoise > 5 * 60 * 1000) {
          this.lastHealNoise = Date.now();
          this.log('[keep] 长时任务健在（唤醒事件自查，无需重挂）');
        }
        return true;
      }
    } catch (e) {
      this.log('[keep] 重挂异常: ' + (e as Error).message);
    }
    this.keepHealTries++;
    // 【2026-10-25 13:5x】"90 秒内已申请过"这类失败以前一次能刷 9 行，纯噪音 → 5 分钟一条
    const errTxt = this.keeperRef !== null ? this.keeperRef.lastStartErr : '';
    if (errTxt.indexOf('90 秒内已申请过') >= 0) {
      if (Date.now() - this.lastHealNoise > 5 * 60 * 1000) {
        this.lastHealNoise = Date.now();
        this.log('[keep] 重挂在 90 秒闸内，本次跳过（5 分钟内不再重复记录）');
      }
      return false;
    }
    this.log('[keep] ✗ 重挂失败（第 ' + this.keepHealTries + ' 次）'
      + (this.keeperRef.lastStartErr.length > 0 ? ' 原因: ' + this.keeperRef.lastStartErr : ''));
    // 【2026-10-24 20:4x】原来失败后 1 秒内连着再试，系统连续拒绝；
    // 改成 5s → 15s → 45s 退避，期间不再打扰，给系统留恢复时间
    const wait = this.keepHealTries <= 1 ? 5000 : (this.keepHealTries === 2 ? 15000 : 45000);
    if (this.keepHealTimer < 0) {
      this.keepHealTimer = setTimeout(() => {
        this.keepHealTimer = -1;
        this.healKeepAlive().catch((e: Error) => this.log('[keep] 自愈异常: ' + e.message));
      }, wait) as number;
      this.log('[keep] ' + (wait / 1000) + ' 秒后再试一次');
    }
    return false;
  }

  /**
   * 【留存优化】后台挂起后的自愈：先看系统有没有因为"真实蓝牙业务"把任务重新激活，
   * 没有才真正重挂。连续失败就冷却，避免被判定滥用（9800005）。
   */
  private async healKeepAliveBackground(): Promise<void> {
    if (this.keeperRef === null) {
      return;
    }
    try {
      const running = await this.keeperRef.hasRunningBluetoothTask();
      if (running) {
        this.bgHealFails = 0;
        this.keepAliveWarn = '';
        this.log('[keep] 系统已重新激活长时任务，不改任务（后台）');
        return;
      }
      const ok = await this.keeperRef.restart();
      if (ok) {
        this.bgHealFails = 0;
        this.keepAliveWarn = '';
        this.log('[keep] ✅ 后台自愈重挂成功');
        return;
      }
      this.bgHealFails++;
      // 【b6074】连续失败 3 次就冷静 30 分钟：系统一旦判 9800005 滥用，
      // 之后 20 分钟内任何申请都会失败，越试越糟（12-05 08:13 就是这么冻的）。
      if (this.bgHealFails >= 3) {
        this.bgHealUntil = Date.now() + 30 * 60 * 1000;
        this.bgHealFails = 0;
        this.log('[keep] ⛔ 连续 3 次重挂失败 → 30 分钟内不再申请'
          + (this.keeperRef.lastStartErr.length > 0 ? '，原因: ' + this.keeperRef.lastStartErr : ''));
        return;
      }
      this.log('[keep] ✗ 后台重挂失败（第 ' + this.bgHealFails + ' 次）→ 按退避等下一轮'
        + (this.keeperRef.lastStartErr.length > 0 ? '，原因: ' + this.keeperRef.lastStartErr : ''));
    } catch (e) {
      this.log('[keep] 后台自愈异常: ' + (e as Error).message);
    }
  }

  /**
   * 检查后台保活是否生效。
   * 鸿蒙不开放"电池优化白名单"的读取，但可以查长时任务状态：
   *   getAllContinuousTasks(ctx, true) 含被挂起的，false 只含正常的 → 数量差即为被挂起数量。
   */

  private async checkKeepAlive(autoJump: boolean): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    if (ctx === undefined || ctx === null) {
      return;
    }
    let msg = '';
    try {
      const all = await backgroundTaskManager.getAllContinuousTasks(ctx, true);
      const alive = await backgroundTaskManager.getAllContinuousTasks(ctx, false);
      if (all.length === 0) {
        // 【2026-10-25 10:5x】改成"按需申请"后，空闲时本来就没有任务，这是设计不是故障。
        // 只有"接近窗口内 / 已连接 / 正在扫描找车"这些该有任务的时候缺任务才算异常。
        // 【2026-10-25 15:0x 修误报】原来这里写着 `this.keepAliveWarn === ''`，
        // 而「warn 为空」本来就代表"之前没报过"，条件恒真 → 15:02:56 明明
        // 15:02:31 刚打印过"长时任务运行正常"，却又报"接近/连接中却没有长时任务（异常）"。
        // 现在只按真实业务场景判断：接近窗口内 / 已连接 / 人车 ≤100m。
        const linked = this.unlockEngine !== null && this.unlockEngine.isHealthy();
        const need = linked;      // 只在"已连接却没长时任务"时才算异常
        msg = need ? '接近/连接中却没有长时任务（异常）' : '';
      } else if (all.length > alive.length) {
        msg = '有 ' + (all.length - alive.length) + ' 个长时任务被系统挂起';
      } else {
        msg = '';
      }
    } catch (e) {
      msg = '无法查询长时任务状态: ' + (e as Error).message;
    }
    if (msg.length > 0) {
      this.log('[keep] ⚠ ' + msg);
      // 先自愈（重挂长时任务），成功就不打扰用户
      const healed = await this.healKeepAlive();
      if (healed) {
        msg = '';
      } else if (this.keepHealTries >= 2 && !this.keepAlivePrompted) {
        this.keepHealTries = 0;
        this.keepAlivePrompted = true;
        this.keepAliveWarn = msg + '（已自动重挂 2 次未成功，需手动放开后台限制）';
        this.log('[keep] ⚠ 自愈两次仍失败，提示用户改电池策略');
        this.toast('后台保活被系统限制，走近可能不解锁 → 点「保活检查」去设置');
        if (autoJump) {
          await this.openBatterySettings();
        }
        return;
      }
    }
    this.keepAliveWarn = msg;
    if (msg.length === 0) {
      Store.setStr('keepAliveOn', '1');
      // 只在状态变化时记录（原来每次巡检都打，一天 40 行）
      if (this.lastKeepSig !== 'ok') {
        this.lastKeepSig = 'ok';
        this.log('[keep] ✅ 长时任务运行正常（BLUETOOTH_INTERACTION）');
      }
    }
  }

  /** 跳到系统设置里本应用的详情/电池页（多套 Want 依次尝试，兼容不同版本） */
  private async openBatterySettings(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    if (ctx === undefined || ctx === null) {
      return;
    }
    const tries: Want[] = [
      { action: 'action.settings.app.info', parameters: { settingsParamBundleName: 'app.netal.hm' } },
      {
        bundleName: 'com.huawei.hmos.settings',
        abilityName: 'com.huawei.hmos.settings.MainAbility',
        uri: 'application_info_entry',
        parameters: { pushParams: 'app.netal.hm' }
      },
      { action: 'ohos.settings.action.SETTINGS' },
      { action: 'action.settings' }
    ];
    for (let i = 0; i < tries.length; i++) {
      try {
        await ctx.startAbility(tries[i]);
        this.log('[keep] 已跳转系统设置（方案 ' + (i + 1) + '）');
        this.toast('把「哪吒 L」的启动管理设为手动，三个开关全开');
        return;
      } catch (e) {
        this.log('[keep] 跳转方案 ' + (i + 1) + ' 失败: ' + (e as Error).message);
      }
    }
    this.toast('跳转失败，请手动：设置 → 电池 → 应用启动管理 → 哪吒 L');
  }

  /**
   * 云端返回哪些码代表「会话失效 / 账号在别处登录」。
   * 110516 = userName 最后一次登录不是在该 deviceID 上
   *          （即同一个账号在另一台设备/另一端登录过）—— 唯一有实测证据的码。
   * 其余码只记日志、不擅自退出，避免误踢。
   */
  /**
   * 会话是否已失效（必须退出登录）。
   *
   * 按官方 6.4.4 对齐（RefreshTokenInterceptor.Companion + HzTboeResultCodeProvider）：
   *   登录失效   41141 / 30229 / 110514
   *   多设备登录 30600（主 App）/ 110216（数字钥匙侧）/ 110516（deviceID 与登录 seriesNo 不一致）
   *   token 过期 30219 / 405 / 406 / 416 / 401
   * 官方对「多设备登录」和「token 过期」给的是不同提示，这里一并区分。
   */
  private isSessionInvalid(code: number): boolean {
    if (code === 41141 || code === 30229 || code === 110514) {
      return true;
    }
    if (code === 30600 || code === 110216 || code === 110516) {
      return true;
    }
    if (code === 30219 || code === 405 || code === 406 || code === 416 || code === 401) {
      return true;
    }
    return false;
  }

  /**
   * 静默续期：用登录时存下的 refresh_token 换新 token（官方 refreshApiToken）。
   * 成功返回 true，并把新 token / 新 refresh_token 写回 Store 与内存。
   */
  private async tryRefreshToken(): Promise<boolean> {
    const rt = Store.str('refreshToken', '');
    if (rt.length === 0) {
      this.log('[token] 没有 refresh_token，无法续期');
      return false;
    }
    try {
      const r = await Provision.refreshToken(rt, this.serialNo());
      this.log('[token] 续期: code=' + r.code + ' ' + r.message + ' data=' + r.data.substring(0, 120));
      if (!r.ok) {
        return false;
      }
      let tk: Record<string, Object> = {};
      const obj = JsonSafe.obj(r.data);
      const inner = obj['token'];
      if (inner !== undefined && inner !== null) {
        tk = inner as Record<string, Object>;
      } else {
        tk = obj;
      }
      const nt = tk['access_token'] !== undefined ? String(tk['access_token']) : String(tk['token']);
      const nrt = tk['refresh_token'] !== undefined ? String(tk['refresh_token']) : '';
      if (nt.length < 20) {
        this.log('[token] 续期返回里没拿到新 token');
        return false;
      }
      this.token = nt;
      Store.setStr('token', nt);
      if (nrt.length > 20) {
        Store.setStr('refreshToken', nrt);
      }
      this.log('[token] 续期成功，新 token ' + nt.length + ' 字符（用户无感）');
      return true;
    } catch (e) {
      this.log('[token] 续期异常: ' + (e as Error).message);
      return false;
    }
  }

  /** 这些错误码属于「token 过期」，值得先续期再重试 */
  private isTokenOverdue(code: number): boolean {
    return code === 30219 || code === 405 || code === 406 || code === 416 || code === 401;
  }

  private sessionInvalidText(code: number): string {
    if (code === 30600 || code === 110216 || code === 110516) {
      return '账号已在其他手机登录';
    }
    if (code === 30219 || code === 405 || code === 406 || code === 416 || code === 401) {
      return '登录已过期';
    }
    return '登录已失效';
  }

  /** 检查一次接口响应，命中会话失效就自动退出登录；返回 true 表示已退出 */
  private checkSession(r: ApiResp, where: string): boolean {
    if (r.ok) {
      return false;
    }
    if (this.isSessionInvalid(r.code)) {
      const why = this.sessionInvalidText(r.code);
      this.log('[' + where + '] code=' + r.code + ' → ' + why + '，自动退出');
      this.clearLogin(why, true);
      return true;
    }
    const m = r.message;
    if (m.indexOf('登录') >= 0 || m.indexOf('token') >= 0 || m.indexOf('Token') >= 0) {
      this.log('[' + where + '] 可疑会话错误 code=' + r.code + ' ' + m + '（未自动退出，待确认）');
    }
    return false;
  }

  /** 清登录态（保留数字钥匙与 VIN，蓝牙解锁不受影响） */
  private clearLogin(reason: string, auto: boolean): void {
    // 主账号退出不影响备份区登录，但分享栏显示的钥匙跟着备份名走，这里先清掉再按现状重拉
    this.clearShareState('主账号退出');
    this.refreshLocalShares();
    this.token = '';
    this.userName = '';
    this.code = '';
    this.phone = '';
    Store.setStr('token', '');
    Store.setStr('userName', '');
    Store.setStr('phone', '');
    Store.setStr('refreshToken', '');
    // 备份区是独立登录，主账号退出**不影响**备份区；要退备份区请点弹层里的「退出备份登录」
    this.cloudRowsData = [];
    this.carInfo = '';
    this.keyInfo = this.keyInfo.length > 0 ? this.keyInfo : '未签发';
    this.toast(auto ? (reason + '，已自动退出登录') : reason);
    this.log('[logout] ' + reason + '（数字钥匙保留，蓝牙解锁继续可用）');
  }

  /**
   * 【2026-10-26 19:2x】车端连续拒绝握手（status_code=13）时的自动回滚。
   * 起因：换账号后云端给的钥匙车端白名单里没有，越试越糟。
   * 只要还存着上一把钥匙，就换回去并重启引擎，避免用户被锁在车外。
   */
  private tryRollbackKey(why: string): boolean {
    const prev = Store.str('keyDataPrev', '');
    const prevId = Store.str('keyIDPrev', '');
    if (prev.length === 0) {
      return false;
    }
    const cur = Store.str('keyData', '');
    if (cur === prev) {
      return false;
    }
    this.log('[key] 自动回滚钥匙：' + why + ' → 换回 ' + prevId);
    Store.setStr('keyData', prev);
    Store.setStr('keyID', prevId);
    Store.setStr('keyDataPrev', '');
    Store.setStr('keyIDPrev', '');
    try {
      this.keyData = parseKeyData(prev);
      this.keyIssued = true;
      this.keyInfo = 'keyID=' + this.keyData.keyID + ' · ver=' + this.keyData.keyVersion;
    } catch (e) {
      this.log('[key] 回滚后解析失败: ' + (e as Error).message);
    }
    KeyStore.put(KEY_ALIAS, prev).catch((e: Error) => this.log('[key] 回滚写 Asset 异常: ' + e.message));
    this.toast('车端不认这把钥匙，已自动换回上一把');
    // 重启引擎让它用旧钥匙重新握手：先停，再走现有的 toggleUnlock(true)（它负责建配置与启动）
    try {
      this.unlockEngine?.stop('钥匙回滚');
      this.unlockOn = false;
      this.toggleUnlock(true).catch((e: Error) => this.log('[key] 回滚后重启引擎异常: ' + e.message));
      this.log('[key] 已用旧钥匙重启引擎');
    } catch (e) {
      this.log('[key] 回滚重启异常: ' + (e as Error).message);
    }
    return true;
  }

  /** 读本机已安装包的版本 */
  private readVersion(): void {
    try {
      const bi = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      this.curVerName = bi.versionName;
      this.curVerCode = bi.versionCode;
    Store.setNum('curVerCode', this.curVerCode);   // WorkScheduler 巡检用（进程活着时写入）
      this.log('[update] 本机版本 ' + bi.versionName + ' (versionCode ' + bi.versionCode + ')');
    } catch (e) {
      this.log('[update] 读版本失败: ' + (e as Error).message);
    }
  }

  /** 检查更新（manual=true 时无论结果都给反馈） */
  private async checkUpdate(manual: boolean): Promise<void> {
    if (this.updateBusy) {
      return;
    }
    this.updateBusy = true;
    this.updateMsg = '正在检查…';
    try {
      const r = await Updater.check(this.curVerCode, (m: string) => this.log('[update] ' + m));
      this.updateHost = r.host;
      if (r.info !== null) {
        const info: UpdateInfo = r.info;
        this.newVerName = info.versionName;
        this.newVerNotes = info.notes;
        this.newVerFile = info.fileName;
        this.newVerMeta = info.date + ' · ' + Math.round(info.size / 1024) + ' KB';
        this.updateMsg = '发现新版本 ' + info.versionName;
        this.log('[update] 发现新版本 ' + info.versionName + '，说明 ' + info.notes.length + ' 条');
        // 前台 → 居中弹窗；后台 → 通知栏提醒（点通知打开 App）
        if (this.updatePrompted !== info.versionName) {
          this.updatePrompted = info.versionName;
          if (this.appForeground) {
            this.openUpdateDialog();
          } else {
            Notify.showUpdate(info.versionName, info.notes)
              .catch((e: Error) => this.log('[update] 通知发送失败: ' + e.message));
            this.log('[update] 后台发现新版本 ' + info.versionName + ' → 已发通知栏提醒');
          }
        } else if (manual) {
          this.toast('发现新版本 ' + info.versionName);
        }
      } else if (r.reachable) {
        this.newVerName = '';
        this.updateMsg = '已是最新版本（' + this.curVerName + '）';
        // 手动点「检查更新」且已是最新 → 弹出本版本的更新内容
        if (r.current !== null) {
          this.curVerNotes = r.current.notes;
          this.curVerMeta = r.current.date + ' · ' + Math.round(r.current.size / 1024) + ' KB';
        } else {
          this.curVerNotes = [];
          this.curVerMeta = '';
        }
        if (manual) {
          // 【2026-11-14 20:2x】先给一个必现的可见反馈：顶部胶囊走的是已经验证可用的通道，
          // 不再只靠弹窗（弹窗被同一次手势 dismiss 时用户看到的就是「点了一点反应都没有」）。
          this.resultPill('已是最新版本 ' + this.curVerName, true);
          this.openUpdateDialog(true);
        }
      } else {
        this.updateMsg = '连不上更新服务器（需要在家里 WiFi 或 EasyTier 下）';
        if (manual) {
          this.toast('连不上更新服务器');
        }
      }
    } catch (e) {
      this.updateMsg = '检查失败: ' + (e as Error).message;
      this.log('[update] 检查失败: ' + (e as Error).message);
    } finally {
      this.updateBusy = false;
    }
  }

  /**
   * 从云端车况 JSON 里取位置。
   * dump 实测：顶层就有 lat=30.716727 / lng=104.014413 / gpsStatus / positionStatus
   */
  private pickCloudPosition(json: string): void {
    const la = this.findKeyDeep(json, 'lat');
    const lo = this.findKeyDeep(json, 'lng');
    const gps = this.findKeyDeep(json, 'gpsStatus');
    if (la !== null) {
      this.cloudLat = this.normCoord(Number(la), 90);
    }
    if (lo !== null) {
      this.cloudLon = this.normCoord(Number(lo), 180);
    }
    if (gps !== null) {
      this.cloudGpsStatus = gps;
    }
    if (this.cloudLat > 0 && this.cloudLon > 0) {
      this.log('[loc] 云端坐标: ' + this.cloudLat.toFixed(6) + ', ' + this.cloudLon.toFixed(6)
        + '（gpsStatus=' + this.cloudGpsStatus + '）');
      this.geocodeCloudPos().catch((e: Error) => this.log('[loc] ' + e.message));
    } else {
      this.log('[loc] 云端没有位置字段');
    }
  }

  /**
   * 云端返回的经纬度是放大 1e6 的整数（30716727 / 104014413），
   * 超出合法范围就一直除以 1e6，直到落进 ±limit。
   */
  private normCoord(v: number, limit: number): number {
    let x = v;
    let guard = 0;
    while ((x > limit || x < -limit) && guard < 4) {
      x = x / 1000000;
      guard++;
    }
    if (x !== v) {
      // 同一个值只记一次（原来每次刷车况都打，一天 44 行）
      const locSig = String(x);
      if (locSig !== this.lastNormSig) {
        this.lastNormSig = locSig;
        this.log('[loc] 坐标归一化 ' + v + ' → ' + x.toFixed(6));
      }
    }
    return x;
  }

  /** 拿云端坐标去 NAS 逆地理出地址 */
    private async geocodeCloudPos(): Promise<void> {
      if (this.cloudLat <= 0 || this.cloudLon <= 0) {
        return;
      }
      // 本地缓存：同一格坐标 6 小时内不再请求（逆地理最慢 6 秒，别每次刷新都等）
      // 【2026-10-29 08:5x】缓存键加版本号：服务端地址已从“道路+区县”升级到“门牌/小区”，
      // 旧缓存（geo:）直接作废，否则 6 小时内还显示老地址。
      const ck = 'geo6:' + this.cloudLat.toFixed(4) + ',' + this.cloudLon.toFixed(4);
      const saved = Store.str(ck, '');
      if (saved.length > 0) {
        const parts = saved.split('|');
        if (parts.length === 2 && Date.now() - Number(parts[0]) < 6 * 3600 * 1000) {
          // 【2026-10-28 12:5x】旧缓存是短地址（没有省/市），遇到这种重新问服务端拿详细地址
          const cachedAddr = parts[1];
          if (cachedAddr.indexOf('省') >= 0 || cachedAddr.indexOf('市') >= 0) {
            this.cloudAddr = cachedAddr;
            this.cloudGeoDone = true;
            this.log('[loc] 云端地址(缓存): ' + this.cloudAddr);
            return;
          }
          this.log('[loc] 缓存是旧格式短地址 → 重新解析详细地址');
        }
      }
      const order = CarLocApi.hostOrder();
      for (let oi = 0; oi < order.length; oi++) {
        const hi = order[oi];
        try {
          const _ak: string = Store.str('amapKey', '');
          const url = CarLocApi.HOSTS[hi] + "/geocode?lat=" + this.cloudLat.toFixed(6)
            + "&lon=" + this.cloudLon.toFixed(6)
            + (_ak.length > 0 ? ('&ak=' + encodeURIComponent(_ak)) : '');
          // 服务端冷启动最坏 ~6 秒（Nominatim 走代理），给足 15 秒读超时
          const txt = await CarLocApi.getTextRaw(url, 4000, 15000);
          const obj = JSON.parse(txt) as Record<string, Object>;
           // 【2026-10-28 12:5x】服务端已能给 detail（省市区+小区+街道+门牌），优先用它；
           // 老服务端没有 detail 时自动回落到 address
           const det = obj["detail"];
           const addr = (det !== undefined && det !== null && String(det).length > 0)
             ? det : obj["address"];
          if (addr !== undefined && addr !== null && String(addr).length > 0) {
            this.cloudAddr = String(addr);
            this.cloudGeoDone = true;
            CarLocApi.lastOkHost = hi;
            Store.setStr(ck, Date.now() + '|' + this.cloudAddr);
            this.log('[loc] 云端地址(来自 ' + CarLocApi.HOSTS[hi] + '): ' + this.cloudAddr);
            return;
          }
        } catch (e) {
          this.log('[loc] 逆地理失败(' + CarLocApi.HOSTS[hi] + '): ' + (e as Error).message);
        }
      }
      this.cloudGeoDone = true;
      this.log('[loc] 云端地址解析无结果');
    }

  /**
   * 车位置数据的实时年龄（秒）。
   * carLoc.ageSec 只是"服务端算的那一秒"，界面若直接用它，数字会一直不动；
   * 这里加上从拉取到现在的流逝时间，再读 srcTick 建立每秒重绘依赖。
   */
  private carLocAge(): number {
    if (this.srcTick < 0 || this.carLoc === null) {
      return 0;
    }
    const base = this.carLoc.ageSec;
    const extra = this.carLocAt > 0 ? Math.floor((Date.now() - this.carLocAt) / 1000) : 0;
    return base + extra;
  }

  /** 多久以前上报的（秒级实时） */
  private locAgoText(): string {
    if (this.carLoc === null) {
      return '';
    }
    const sec = this.carLocAge();
    if (sec < 10) {
      return '刚刚';
    }
    if (sec < 60) {
      return sec + ' 秒前';
    }
    if (sec < 3600) {
      return Math.floor(sec / 60) + ' 分钟前';
    }
    if (sec < 86400) {
      return Math.floor(sec / 3600) + ' 小时前';
    }
    return Math.floor(sec / 86400) + ' 天前';
  }

  /** 拉一次车辆当前位置 */
  private async doCarLoc(): Promise<void> {
    if (this.locLoading) {
      return;
    }
    this.locLoading = true;
    try {
      const loc = await CarLocApi.fetch((m: string) => this.log(m));
      if (loc !== null) {
        this.carLoc = loc;
      this.carLocAt = Date.now();
      }
    } catch (e) {
      this.log('[loc] 异常: ' + (e as Error).message);
    } finally {
      this.locLoading = false;
    }
    // 【b6100】手机上报的位置不再只在云端位置过期时才显示。
    //   原来门槛是「云端 >30 分钟」——车刚停、云端还是 2 分钟前的数据时，
    //   刚传上来的停车位置反而不显示（用户找不到车）。现在：云端旧了显示任意一条，
    //   云端新鲜时也显示「停车位置」那一条（park/lock），别的种类不占地方。
    const needPhone = this.carLoc === null || this.carLocAge() > 1800;
    if (needPhone || Date.now() - this.phoneLocFetchAt > 60000) {
      this.phoneLocFetchAt = Date.now();
      CarLocApi.getPhoneLocInfo()
        .then((info: PhoneLoc) => {
          const fresh = info.ok && info.lat !== 0 && info.ageSec >= 0 && info.ageSec < 24 * 3600;
          const showable = fresh
            && (needPhone || info.kind === 'park' || info.kind === 'lock' || info.kind === 'car');
          if (showable) {
            this.phoneLocLat = info.lat;
            this.phoneLocLon = info.lon;
            this.phoneLocText = (info.detail.length > 0 ? info.detail : info.address);
            this.phoneLocAgo = info.ageSec;
            this.phoneLocKind = info.kind;
            this.phoneLocAcc = info.acc;
            this.log('[phoneloc] 手机上报位置: ' + this.phoneLocText
              + '（' + info.kind + ' · ' + info.ageSec + 's 前）');
          } else if (this.phoneLocText.length > 0) {
            this.phoneLocText = '';
          }
        })
        .catch((e: Error) => this.log('[phoneloc] 读取失败: ' + e.message));
    }
  }

  /** 【b6098】手机上报位置的来源标签：停车位置最常用（下车就走，回头找车） */
  private phoneLocKindText(): string {
    const k = this.phoneLocKind;
    if (k === 'car') { return '车机上报'; }
    if (k === 'park') { return '停车位置'; }
    if (k === 'near') { return '到车旁'; }
    if (k === 'unlock') { return '开锁'; }
    if (k === 'lock') { return '上锁'; }
    return '位置';
  }

  /** 在地图里打开（系统浏览器） */
  private openCarLocMap(): void {
    // 用车况页当前显示的那套坐标（优先 Traccar，没有则用云端）
    let lat = 0;
    let lon = 0;
    if (this.carLoc !== null && this.carLoc.lat !== 0) {
      lat = this.carLoc.lat;
      lon = this.carLoc.lon;
    } else if (this.cloudLat !== 0) {
      lat = this.cloudLat;
      lon = this.cloudLon;
    }
    if (lat === 0 && lon === 0) {
      this.toast('还没有位置可打开');
      return;
    }
    const label = this.cloudAddr.length > 0 ? this.cloudAddr : '车辆位置';
    // ★ 云端/采集坐标是 GPS 原始 WGS-84，高德只认 GCJ-02 —— 必须转一次。
    // 【2026-10-29 20:0x】上一版试过"原样传"，用户确认那样反而偏：高德把原样值读成
    // 某地点西北 359 米的另一处，而转过的值正好落在车辆实际位置上。
    const gcj: LatLon = wgs84ToGcj02(lat, lon);
    const shift = distanceMeters(lat, lon, gcj.lat, gcj.lon);
    this.log('[map] 车辆位置 WGS84 ' + lat.toFixed(6) + ',' + lon.toFixed(6)
      + ' → GCJ02 ' + gcj.lat.toFixed(6) + ',' + gcj.lon.toFixed(6)
      + '（纠偏 ' + Math.round(shift) + ' 米）');
    this.openNavigation(gcj.lat, gcj.lon, label, lat, lon);
  }

  /** ② 兜底：geo: 通用意图（系统同样会列出能处理的地图软件） */
  /** 秒数 → 「刚刚 / x 分钟前 / x 小时前 / x 天前」 */
  private locAgoTextOf(sec: number): string {
    if (sec < 60) {
      return '刚刚';
    }
    if (sec < 3600) {
      return Math.floor(sec / 60) + ' 分钟前';
    }
    if (sec < 86400) {
      return Math.floor(sec / 3600) + ' 小时前';
    }
    return Math.floor(sec / 86400) + ' 天前';
  }

  /**
   * 【2026-10-28 13:6x】统一的「打开地图」：云端位置和手机上报位置都走这一条。
   * 用鸿蒙的 startAbilityByType('navigation') —— 它会弹出**系统原生选择器**，
   * 把手机上所有支持导航的地图 App 列出来（带图标），由你选。
   * 失败才退到 geo: 通用意图，再失败退浏览器。
   *
   * 【2026-10-29 19:3x】入参是**GCJ-02 原样坐标**（云端/手机上报本来就是 GCJ-02），
   * wgsLat/wgsLon 只为最后的 OSM 兜底准备。
   */
  private openNavigation(lat: number, lon: number, label: string,
      wgsLat: number, wgsLon: number): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.log('[map] 打开地图「' + label + '」GCJ02 ' + lat.toFixed(6) + ', ' + lon.toFixed(6));
    const params: Record<string, Object> = {
      'destinationLatitude': lat,
      'destinationLongitude': lon,
      'destinationName': label
    };
    const cb: common.AbilityStartCallback = {
      onError: (code: number, n: string, msg: string) => {
        this.log('[map] navigation 类型不可用(' + code + ' ' + n + ')，改用 geo: 通用意图');
        this.openCarLocMapGeo(lat, lon, label, wgsLat, wgsLon);
      }
    };
    ctx.startAbilityByType('navigation', params, cb).then(() => {
      this.log('[map] 已交给系统地图选择器（navigation 类型）');
    }).catch((e: Error) => {
      this.log('[map] startAbilityByType 异常: ' + e.message);
      this.openCarLocMapGeo(lat, lon, label, wgsLat, wgsLon);
    });
  }

  /** ② 兜底：geo: 通用意图（系统同样会列出能处理的地图软件） */
  private openCarLocMapGeo(lat: number, lon: number, name: string,
      wgsLat: number, wgsLon: number): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const geo = 'geo:' + lat.toFixed(6) + ',' + lon.toFixed(6)
      + '?q=' + lat.toFixed(6) + ',' + lon.toFixed(6) + '(' + encodeURIComponent(name) + ')';
    this.log('[map] geo: 兜底 ' + geo);
    const want: Want = {
      action: 'ohos.want.action.viewData',
      entities: ['entity.system.browsable'],
      uri: geo
    };
    ctx.startAbility(want).catch((e: Error) => {
      this.log('[map] geo: 也失败(' + e.message + ')，最后退到浏览器');
      this.openCarLocMapWeb(wgsLat, wgsLon);
    });
  }

  /** 用任意坐标打开本机地图（坐标是 WGS-84，交给国内地图前转 GCJ-02） */
  private openMapAt(lat: number, lon: number, name: string): void {
    if (lat === 0 && lon === 0) {
      this.toast('还没有坐标可打开');
      return;
    }
    const gcj: LatLon = wgs84ToGcj02(lat, lon);
    this.log('[map] 「' + name + '」WGS84 ' + lat.toFixed(6) + ',' + lon.toFixed(6)
      + ' → GCJ02 ' + gcj.lat.toFixed(6) + ',' + gcj.lon.toFixed(6));
    // 和云端位置完全同一条路：系统原生选择器（startAbilityByType('navigation')）
    this.openNavigation(gcj.lat, gcj.lon, name, lat, lon);
  }

  /** ③ 最后兜底：浏览器打开 OSM（OSM 用 WGS-84，入参已经是 WGS） */
  private openCarLocMapWeb(lat: number, lon: number): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const uri = 'https://www.openstreetmap.org/?mlat=' + lat.toFixed(6)
      + '&mlon=' + lon.toFixed(6) + '&zoom=17';
    const want: Want = { action: 'ohos.want.action.viewData', uri: uri };
    ctx.startAbility(want).catch((e: Error) => this.toast('打开地图失败: ' + e.message));
  }

  /** 启动时确认通知权限状态（后台提醒靠它） */
  private async checkNotifyPermission(): Promise<void> {
    try {
      const enabled = await notificationManager.isNotificationEnabled();
      this.log('[notify] 通知权限: ' + (enabled ? '已开启' : '未开启（后台新版本提醒会看不到）'));
    } catch (e) {
      this.log('[notify] 查询通知权限失败: ' + (e as Error).message);
    }
  }

  /** 弹出「发现新版本」居中弹窗 */
  private openUpdateDialog(isLatest: boolean = false): void {
    if (!isLatest && this.newVerName.length === 0) {
      return;
    }
    this.updateDialogCtl = new CustomDialogController({
      builder: UpdateDialog({
        version: isLatest ? this.curVerName : this.newVerName,
        meta: isLatest ? this.curVerMeta : this.newVerMeta,
        notes: isLatest ? this.curVerNotes : this.newVerNotes,
        isLatest: isLatest,
        onInstall: () => {
          this.downloadUpdate().catch((e: Error) => this.log('[update] 下载异常: ' + e.message));
        }
      }),
      autoCancel: true,
      alignment: DialogAlignment.Center,
      customStyle: true
    });
    // 【2026-11-14 20:2x】现场：连点「检查更新」5 次，日志里 5 条「已弹出提示窗」，
    // 屏幕上一次都没出现 —— 同步 open() 会被同一次点击的手势顺带 dismiss 掉。
    // 改成延后一拍再开（点击手势先结束），打开失败也留日志 + 胶囊兜底。
    const ctl = this.updateDialogCtl;
    const label = isLatest ? this.curVerName : this.newVerName;
    setTimeout(() => {
      try {
        if (ctl !== null) {
          ctl.open();
          this.log('[update] 弹窗已打开（' + (isLatest ? '已是最新 ' : '') + label + '）');
        }
      } catch (e) {
        this.log('[update] 弹窗打开失败: ' + (e as Error).message);
        this.resultPill('提示窗打不开，但检查已成功（' + label + '）', false);
      }
    }, 200);
  }

  /** 下载新版本 HAP 并保存到系统「下载」目录 */
  private async downloadUpdate(): Promise<void> {
    if (this.updateBusy || this.newVerName.length === 0) {
      return;
    }
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    if (ctx === undefined || ctx === null) {
      return;
    }
    this.updateBusy = true;
    this.dlPct = 0;
    this.dlSavedPath = '';
    try {
      const info = await Updater.check(this.curVerCode, (m: string) => this.log('[update] ' + m));
      if (info.info === null || this.updateHost.length === 0) {
        throw new Error('新版本信息已失效，请重新检查');
      }
      const path = await Updater.download(ctx, this.updateHost, info.info,
        ctx.cacheDir, (p: number) => { this.dlPct = p; },
        (m: string) => this.log('[update] ' + m));
      this.dlPct = 100;
      this.dlSavedPath = path;   // 沙箱里的包（不再强制存到下载目录）
      this.updateMsg = '下载完成，正在弹出安装…';
      // ① 主路径：直接把沙箱文件交给系统「打开方式」（不经 picker，最稳）
      try {
        const u = await Updater.openSandboxFile(ctx, path);
        this.updateMsg = '已弹出「选择打开方式」→ 选 HoKit 或 小白调试助手 安装';
        this.log('[update] 已共享沙箱文件: ' + u);
        this.toast('更新包已就绪');
        return;
      } catch (e) {
        this.log('[update] 共享沙箱文件失败: ' + (e as Error).message);
      }
      // ② 备选：存到「下载」目录再打开
      try {
        const saved = await Updater.saveToDownload(ctx, path, info.info.fileName,
          info.info.size, info.info.sha256, (m: string) => this.log('[update] ' + m));
        this.dlSavedPath = saved;
        await Updater.openWith(ctx, saved);
        this.updateMsg = '已保存到下载目录并弹出「选择打开方式」→ 选 HoKit 安装';
        this.toast('更新包已就绪');
      } catch (e) {
        const m2 = (e as Error).message;
        this.updateMsg = '自动安装失败（' + m2 + '）—— 可浏览器打开 '
          + this.updateHost + '/' + this.newVerFile;
        this.log('[update] 两条路都失败: ' + m2);
      }
    } catch (e) {
      const m = (e as Error).message;
      // 失败时把直链一并显示出来，用户可以直接在浏览器里下载（不依赖 App 的保存流程）
      const link = this.updateHost.length > 0 && this.newVerFile.length > 0
        ? (' —— 可浏览器打开 ' + this.updateHost + '/' + this.newVerFile) : '';
      this.updateMsg = '更新失败: ' + m + link;
      this.log('[update] 失败: ' + m);
      this.log('[update] 直链: ' + this.updateHost + '/' + this.newVerFile);
      this.resultPill('更新失败：' + m, false, 6000);
      this.dlPct = -1;
    } finally {
      this.updateBusy = false;
    }
  }

  /**
   * 把当前车况里的状态码记进调试日志（用于反推每个数字的含义）。
   * 用法：在不同车辆状态下（驻车/慢充/快充/上电）各点一次，把日志发回来对齐。
   */
  private recordStatusCode(): void {
    if (this.lastVehicleJson.length === 0) {
      this.toast('先点「刷新」读取一次车况');
      return;
    }
    const keys: string[] = ['dcStatus', 'chargeStatus', 'vehicleStatus', 'totalCurrent',
      'soc', 'speed', 'mileage'];
    const out: string[] = [];
    for (let i = 0; i < keys.length; i++) {
      const v = this.findKeyDeep(this.lastVehicleJson, keys[i]);
      out.push(keys[i] + '=' + (v === null ? '?' : v));
    }
    const d = new Date();
    const hh = d.getHours() < 10 ? ('0' + d.getHours()) : String(d.getHours());
    const mm = d.getMinutes() < 10 ? ('0' + d.getMinutes()) : String(d.getMinutes());
    const ss = d.getSeconds() < 10 ? ('0' + d.getSeconds()) : String(d.getSeconds());
    this.log('[状态码] ' + hh + ':' + mm + ':' + ss + '  ' + out.join('  '));
    this.toast('已记到调试日志: ' + hh + ':' + mm);
  }

  /** 把钥匙状态推给桌面卡片（卡片由 NetaFormAbility 添加时登记了 formId） */
  /** 首次云端拉取（车况 + 位置）：握手成功后立刻触发，或 8 秒兜底触发，只跑一次 */
  private kickCloudOnce(why: string): void {
    if (this.cloudKicked) {
      return;
    }
    this.cloudKicked = true;
    if (this.cloudKickTimer >= 0) {
      clearTimeout(this.cloudKickTimer);
      this.cloudKickTimer = -1;
    }
    this.log('[perf] 云端首刷（' + why + '）：车况 + 位置 + 停车点');
    if (this.token.length > 0) {
      this.doVehicle();
    }
    this.doCarLoc().catch((e: Error) => this.log('[loc] ' + e.message));
  }

  /** 卡片快照文件（跨进程唯一可靠通道）：临时文件写完再改名，避免读到半截 */
  private writeSnapFile(json: string): void {
    const dir = Store.filesDir();
    if (dir.length === 0) {
      return;
    }
    try {
      const tmp = dir + '/card_snap.json.tmp';
      const dst = dir + '/card_snap.json';
      const f = fs.openSync(tmp, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fs.writeSync(f.fd, json);
      fs.closeSync(f);
      try {
        fs.unlinkSync(dst);
      } catch (e) {
        // 目标不存在就算了
      }
      fs.renameSync(tmp, dst);
      this.snapFileWrites++;
    } catch (e) {
      this.log('[form] 快照写文件失败: ' + (e as Error).message);
    }
  }

  /** 读卡片指令文件（扩展写，App 消费后删掉） */
  private readCardCmdFile(): string {
    const dir = Store.filesDir();
    if (dir.length === 0) {
      return '';
    }
    const p = dir + '/card_cmd.json';
    try {
      if (!fs.accessSync(p)) {
        return '';
      }
      return fs.readTextSync(p);
    } catch (e) {
      return '';
    }
  }

  /**
   * 【2026-11-15 15:1x】卡片实时推送：把「卡片上真正会显示的东西」拼成一个轻量签名，
   * 2 秒巡检一次；签名一变立刻推，没变就交给原来的 5 分钟兜底。
   *
   * 为什么不用 pushToForms 自己的 q 签名：那个要读盘 + 查系统卡片清单（跨进程 IPC），
   * 2 秒一次太重。这个只用内存字段，纯计算。
   *
   * 【2026-11-15 15:3x】dBm 已整体移出卡片（连 App 的 3dB 量化也一起去掉）：
   * 信号抖动会把 updateForm 配额吃光，锁态翻转反而被限流延迟十几秒。
   * 「云端/离线」用新鲜度布尔代替具体时间：时间每分钟都变，会把门控打穿。
   */
  private cardView(): CardPayload {
    // 锁态以 App 自己手里的真值为准（lockKnown 时），卡片只是它的投影——
    // 这样 App 上写着「已解锁」时卡片不可能还显示「已闭锁」。
    const lockBool = this.lockKnown ? this.lockOpen : (Store.str('cardLockOpen', '0') === '1');
    const lockTxt = lockBool ? '已解锁' : '已闭锁';
    const linked = this.unlockState === 'armed';
    const cloudFresh = this.vehAtMs > 0 && (Date.now() - this.vehAtMs) < 10 * 60 * 1000;
    const carFresh = this.ct !== null && this.ct.ok && this.ct.at > 0
      && (Date.now() - this.ct.at) < 60000;
    const lastAt = this.dataAtMs > 0 ? this.hhmm(this.dataAtMs) : '';
    let status = '未签发钥匙';
    let ok = '0';
    if (linked) {
      status = lockTxt + ' · 蓝牙';
      ok = '1';
    } else if (cloudFresh) {
      status = lockTxt + ' · 云端';
      ok = '2';
    } else if (carFresh) {
      status = lockTxt + ' · 车机';
      ok = '2';
    } else if (lastAt.length > 0) {
      status = lockTxt + ' · 数据停在 ' + lastAt;
      ok = '0';
    } else if (this.keyIssued) {
      status = '钥匙就绪 · 未连接';
      ok = '2';
    }
    return {
      title: this.carTitle.length > 0 ? this.carTitle : '哪吒车钥匙',
      status: status,
      ok: ok,
      lockOn: lockBool ? '1' : '0',
      trunkOn: Store.str('cardTrunkOpen', '0'),
      soc: this.socPct >= 0 ? String(this.socPct) : '',
      range: this.rangeTotal.length > 0 ? this.rangeTotal : this.rangeEv,
      link: linked ? 'on' : 'off',
      fuel: this.fuelPct >= 0 ? String(this.fuelPct) : '',
      evRange: this.rangeEv,
      oilRange: this.rangeOil,
      chg: this.chargingOn ? this.cardChgText() : ''
    };
  }

  /**
   * 卡片内容签名＝cardView 的序列化。
   * 以前这里另写一份字段清单，和 cardView / cardSig 三份对不齐：
   * 状态行从「· 云端」变「· 车机」、标题、总续航变化都不在任何一份里，
   * 这类变化只能等 5~10 分钟兜底 —— 用户看到的就是「App 变了卡片没变」。
   * 现在推送、快照、「有没有变」共用同一份字段，不会再漏。
   */
  private cardCheapSig(): string {
    return JSON.stringify(this.cardView());
  }

  /**
   * 【我们的座舱 2026-11-15】座椅加热 / 通风按预设档位逐座下发。
   * 云端 SeatOperate：加热 28 开 / 29 关，通风 34 开 / 35 关；
   * params 是数组 [{position, gear}]（官方抓包口径），position 1 主 / 2 副 / 3 左后 / 4 右后。
   */
  /**
   * 【2026-11-15 20:2x 截图实证】云端受理成功（20000）之后，车端返回
   *   3002「车端BDCS执行失败」——空调 23 和座椅 28 都中过。
   * BDCS 是车身域控制器：整车没上电（闭锁下电）时它不接受座舱类指令。
   * 所以发指令前先确认「远程稳定上电」，没上电就先发 opr=19 唤醒。
   */
  private async ensureCabinPower(): Promise<boolean> {
    try {
      const lt: LockTruth = await fetchLockTruth();
      if (lt.ok && lt.power === 2) {
        this.log('[power] 整车已上电 → 可以直接发座舱指令');
        return true;
      }
    } catch (e) {
      // 读不到就当没上电，继续尝试唤醒
    }
    this.log('[power] 整车未上电 → 先发 opr=19 唤醒（约 45 秒）');
    this.toast('车辆未上电，先唤醒…');
    await this.magicCmd(19, '', '车辆唤醒');
    // 【2026-11-15 20:3x 实测】唤醒 20000 成功后，车机/桥接要 1~5 分钟才重新上线
    // （20:32 唤醒成功，90 秒窗口内桥接始终不可达 → 直接放弃，白等）。放宽到 6 分钟。
    for (let i = 0; i < 120; i++) {
      await new Promise<void>((r) => setTimeout(() => r(), 3000));
      try {
        const lt2: LockTruth = await fetchLockTruth();
        if (lt2.ok && lt2.power === 2) {
          this.log('[power] 已上电（第 ' + (i + 1) + ' 次探测 · 约 ' + (i + 1) * 3 + ' 秒）→ 继续发指令');
          return true;
        }
        if (i % 10 === 0) {
          this.log('[power] 等待上电 ' + (i + 1) * 3 + ' 秒：桥接可达但 power=' + (lt2.ok ? lt2.power : -1));
        }
      } catch (e) {
        if (i % 10 === 0) {
          this.log('[power] 等待上电 ' + (i + 1) * 3 + ' 秒：桥接还不可达（车机在唤醒）');
        }
      }
    }
    this.log('[power] 6 分钟内没等到上电 → 放弃本次座舱指令');
    this.toast('车辆 6 分钟内未上电，座椅加热等指令发不出去');
    return false;
  }

  private async applySeatPresets(kind: string, levels: number[]): Promise<void> {
    const isHeat = kind === 'heat';
    const open = isHeat ? 28 : 34;
    const close = isHeat ? 29 : 35;
    const zones: number[] = isHeat ? [1, 2, 3, 4] : [1, 2];
    const names: string[] = ['主驾', '副驾', '左后', '右后'];
    this.log('[seat] 应用' + (isHeat ? '加热' : '通风') + '预设: ' + levels.join('/'));
    // 【2026-11-15 20:4x 实证】官方面板直接发 28+heatVol 就能成功，不需要先等整车上电；
    // 我加的 ensureCabinPower 会一直等到 power=2（等不到就放弃）→ 表现就是「点了没反应」。
    // 这里不再阻塞：直接发，车端真拒绝会回 3002/其它码，如实记日志即可。
    this.log('[seat] 直接下发（不再等上电）');
    // 只发改过的座：一次操作 4 条云控很容易触发云端限流，没变化的跳过
    const cur: number[] = isHeat ? this.seatHeat : this.seatVent;
    for (let i = 0; i < zones.length; i++) {
      const lv = i < levels.length ? levels[i] : 0;
      const seat = zones[i];
      const old = i < cur.length ? cur[i] : -1;
      if (old >= 0 && old === lv) {
        this.log('[seat] ' + names[seat - 1] + ' 未变化（' + lv + ' 档），跳过');
        continue;
      }
      if (lv > 0) {
        // 【2026-11-15 20:2x 官方反编译定论】SeatArg.gear 在 HzCmdParams 里落在 heatVol 字段
        //   （NetCtrlCmdConverter：position=椅位码，heatVol=档位），我们之前发 "gear" → 车端 BDCS 回 3002
        await this.magicCmd(open, '[{"position":' + seat + ',"heatVol":' + lv + '}]',
          names[seat - 1] + (isHeat ? '加热 ' : '通风 ') + lv + ' 档');
      } else {
        await this.magicCmd(close, '[{"position":' + seat + '}]',
          names[seat - 1] + (isHeat ? '加热关' : '通风关'));
      }
    }
    this.toast((isHeat ? '座椅加热' : '座椅通风') + '已按预设下发');
  }

  /**
   * 【我们的座舱 2026-11-15 17:0x】用户先在面板里预选好档位，点开空调后按顺序应用：
   *   ① 等车端确认空调已开（hvacPower=1，最多 90 秒）
   *   ② 温度 → ③ 风量 → ④ 座椅加热四区（每步回读，失败只记日志不中断后续）
   * 之所以要等：云端 opr=23 要 5~45 秒，车没上电时属性写不进去。
   */
  /**
   * 【2026-11-15 19:25 实测定论】空调「开着」的时候所有 HVAC 属性写都不生效
   * （hvacAuto=0→回读1、hvacBlower=4→回读2、hvacPower=0→回读1，三条全被忽略）；
   * 而「关着」的时候写全部生效：
   *   auto=0 → 回读 0 ✔   blower=4 → 回读 4 ✔   power=1 → ac=1 auto=0 blower=4 ✔
   * 所以正确顺序是：先关 → 写 AUTO/温度/风量/座椅 → 再开。0.5 秒就能拿到精确档位。
   */
  private async applyAcExact(temp: number, wind: number, seats: number[]): Promise<boolean> {
    this.log('[ac] 本地精确设定: 温度 ' + temp.toFixed(1) + '℃ · 风量 ' + wind);
    const off = await localSet('hvacPower', '0');
    this.log('[ac] ⓪ 先关空调 → ' + (off.ok ? 'OK' : 'FAIL') + ' readback=' + off.readback);
    await new Promise<void>((r) => setTimeout(() => r(), 1500));
    const ra = await localSet('hvacAuto', '0');
    this.log('[ac] ① AUTO 关 → ' + (ra.ok ? 'OK' : 'FAIL') + ' readback=' + ra.readback);
    await new Promise<void>((r) => setTimeout(() => r(), 600));
    const t1 = await localSetTemp(temp, false, temp);
    this.log('[ac] ② 温度 → ' + (t1 ? 'OK' : 'FAIL'));
    await new Promise<void>((r) => setTimeout(() => r(), 400));
    let rb = '';
    if (wind > 0) {
      const r2 = await localSet('hvacBlower', String(wind));
      rb = r2.readback;
      this.log('[ac] ③ 风量 ' + wind + ' 档 → ' + (r2.ok ? 'OK' : 'FAIL') + ' readback=' + rb);
      await new Promise<void>((r) => setTimeout(() => r(), 400));
    }
    // 【2026-11-15 20:0x 用户确认】开空调不再顺带写座椅：
    //   空调运行中车端会忽略属性写，写了也可能白写，还容易让人以为座椅开了。
    //   座椅加热/通风统一走「座椅加热」「座椅通风」按钮（云端 28/29 · 34/35）。
    if (seats.length > 0) {
      this.log('[ac] ④ 座椅改由「座椅加热」按钮下发（云端 28/29），此处不写属性');
    }
    const on = await localSet('hvacPower', '1');
    this.log('[ac] ⑤ 开空调 → ' + (on.ok ? 'OK' : 'FAIL') + ' readback=' + on.readback);
    await new Promise<void>((r) => setTimeout(() => r(), 1500));
    const chk: CarTruth = await fetchCarTruth();
    if (!chk.ok) {
      this.toast('已写入；车端暂不可达，稍后自动核对');
      return true;
    }
    const okAuto = chk.hvacAuto === 0;
    const okBlow = wind <= 0 || chk.hvacBlower === wind;
    this.log('[ac] ⑥ 核对：ac=' + chk.hvacAc + ' auto=' + chk.hvacAuto + ' blower=' + chk.hvacBlower
      + ' → ' + ((okAuto && okBlow) ? '通过' : '不符'));
    this.toast(okAuto && okBlow
      ? ('已开：' + temp.toFixed(1) + '℃ · 风量 ' + wind + ' 档')
      : '已下发，但车端回读不一致（auto=' + chk.hvacAuto + ' blower=' + chk.hvacBlower + '）');
    return okAuto && okBlow;
  }

  /**
   * 【2026-11-15 21:0x】空调走 NAS 的 /car/ac：它会先用 adb 点亮车机屏幕（这台车 224 唤不醒，
   * 要用 26），再按「关 → AUTO=0 → 风量 → 温度 → 开」写属性。屏幕灭时属性写只记设定不出风，
   * 所以点屏这一步是必须的。
   */
  private async nasAc(on: boolean, temp: number, wind: number): Promise<boolean> {
    try {
      const url = 'https://neta.example.com:10845/car/ac?on=' + (on ? '1' : '0')
        + '&temp=' + temp.toFixed(1) + '&wind=' + wind;
      const req = http.createHttp();
      const resp = await req.request(url, {
        method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 8000,
        readTimeout: 60000
      });
      req.destroy();
      if (resp.responseCode !== 200) {
        this.log('[ac] NAS /car/ac HTTP ' + resp.responseCode);
        return false;
      }
      const o = JSON.parse(resp.result as string) as Record<string, Object>;
      const ok = o['ok'] === true;
      if (!ok) {
        // 【2026-11-21 19:5x】车机睡眠时 NAS 现在 2 秒就返回不可达，这里必须把原因弹出来，
        // 否则用户只看到开关回弹，不知道是"车机没醒"而不是"功能坏了"。
        const err = o['err'] !== undefined ? String(o['err']) : '未知原因';
        this.log('[ac] NAS 拒绝: ' + err);
        promptAction.showToast({ message: '空调未执行：' + err, duration: 3000 });
      }
      const st = o['state'] as Record<string, Object>;
      if (st !== null && st !== undefined) {
        this.log('[ac] NAS /car/ac → ac=' + st['ac'] + ' auto=' + st['auto']
          + ' blower=' + st['blower'] + ' temp=' + st['tempL']);
      }
      return ok;
    } catch (e) {
      this.log('[ac] NAS /car/ac 异常: ' + (e as Error).message);
      return false;
    }
  }

  private async applyAcPreferences(temp: number, wind: number, seats: number[]): Promise<void> {
    this.log('[ac] 预选值: 温度 ' + temp.toFixed(1) + '℃ · 风量 ' + wind + ' · 座椅 '
      + seats.join('/'));
    // 先走 NAS /car/ac（自带点屏 + 精确序列），失败再退回本地/云端
    const nasOk = await this.nasAc(true, temp, wind);
    if (nasOk) {
      this.log('[ac] 已通过 NAS 精确设定（含点亮屏幕）');
      return;
    }
    // 车机在线且【没在充电】就别绕云端：本地「关→写AUTO/温度/风量→开」0.5 秒，档位精确
    const now0: CarTruth = await fetchCarTruth();
    const chargingNow = now0.ok && now0.chgGun;
    if (chargingNow) {
      // 【2026-11-15 19:3x 用户要求：充电中也要能用】充电时车端空调由充电策略接管，
      // 属性写容易被忽略；先走云端官方开空调（充电时官方也是这条路），再用本地精调，
      // 精调失败也不影响“能开空调”这个结果。
      this.log('[ac] 正在充电 → 先走云端开空调，再尝试本地精调档位');
    }
    if (now0.ok && !chargingNow) {
      this.ct = now0;
      const got = await this.applyAcExact(temp, wind, seats);
      if (got) {
        return;
      }
      this.log('[ac] 本地精确设定没通过核对 → 再走云端兜底');
    }
    let ready = false;
    for (let i = 0; i < 30; i++) {
      const st: CarTruth = await fetchCarTruth();
      // 【2026-11-15 19:1x 实测】hvacPower(HZ_HVAC_POWER_ON) 回读一直是 0，但空调确实开了
      // （hvacAc=1 · blower=2 · auto=1）。只等 hvacPower==1 会 90 秒超时 → 整段精调被跳过，
      // 于是用户看到「选了 4 档却停在 2 档、AUTO 也没关」。改成 ac 或 power 任一为 1 就算跑起来了。
      if (st.ok && (st.hvacAc === 1 || st.hvacPower === 1)) {
        this.ct = st;
        ready = true;
        break;
      }
      await new Promise<void>((r) => setTimeout(() => r(), 3000));
    }
    if (!ready) {
      this.log('[ac] 90 秒内车端没确认空调已开 → 跳过精调（云端可能还在唤醒）');
      this.toast('空调还没确认开启，档位等下次再应用');
      return;
    }
    // 【2026-11-15 19:25 实测定论】空调跑起来之后，车端忽略所有 HVAC 属性写
    //   （auto/blower/power 三条全部回读不变）；只有「关着」的时候写才生效。
    //   所以云端把车叫醒开空调之后，统一用本地序列重新设一次：关 → 写 → 开。
    const seqOk = await this.applyAcExact(temp, wind, seats);
    this.log('[ac] 云端开启后本地序列 → ' + (seqOk ? '通过' : '未通过'));
    if (!seqOk && chargingNow) {
      this.toast('充电中：空调已由云端开启，档位以车端 AUTO 为准（充电策略接管中）');
    }
    return;
    // ①.5 先关 AUTO：实测 AUTO_ON=1 时车端自动逻辑会把风量压回 2 档，
    //     写 hvacAuto=0 之后立刻写 hvacBlower=5 → 回读 5，风量才留得住。
    let ra = await localSet('hvacAuto', '0');
    await new Promise<void>((r) => setTimeout(() => r(), 900));
    if (!ra.ok) {
      // 车端偶尔第一次不接受，隔 700ms 再写一次
      ra = await localSet('hvacAuto', '0');
      await new Promise<void>((r) => setTimeout(() => r(), 700));
    }
    this.log('[ac] ① AUTO 关 → ' + (ra.ok ? 'OK' : 'FAIL') + ' readback=' + ra.readback
      + (ra.reason.length > 0 ? (' reason=' + ra.reason) : ''));
    // ② 温度
    const t1 = await localSetTemp(temp, false, temp);
    this.log('[ac] ② 温度 ' + temp.toFixed(1) + '℃ → ' + (t1 ? 'OK' : 'FAIL'));
    await new Promise<void>((r) => setTimeout(() => r(), 600));
    // ③ 风量（0 = 不动）
    if (wind > 0) {
      const r2 = await localSet('hvacBlower', String(wind));
      // readback 不等于目标值 = 车端没接受（区分于网络/白名单问题）
      this.log('[ac] ③ 风量 ' + wind + ' 档 → ' + (r2.ok ? 'OK' : 'FAIL')
        + ' readback=' + r2.readback + (r2.reason.length > 0 ? (' reason=' + r2.reason) : ''));
      await new Promise<void>((r) => setTimeout(() => r(), 600));
    }
    // ④ 座椅加热四区（0 也写，确保是关）
    // 【2026-11-15 22:2x】seats 为空 = 面板上「座椅加热」总开关关着 → 这一步整个跳过（不动座椅）
    if (seats.length > 0) {
      const zones: string[] = ['seatHeatFL', 'seatHeatFR', 'seatHeatRL', 'seatHeatRR'];
      const names: string[] = ['主驾', '副驾', '左后', '右后'];
      for (let i = 0; i < zones.length; i++) {
        const lv = i < seats.length ? seats[i] : 0;
        const r3 = await localSet(zones[i], String(lv));
        this.log('[ac] ④ 座椅加热 ' + names[i] + ' ' + lv + ' 档 → ' + (r3.ok ? 'OK' : 'FAIL'));
        await new Promise<void>((r) => setTimeout(() => r(), 300));
      }
      await this.verifyAcApplied(wind);
    } else {
      this.log('[ac] ④ 座椅加热总开关关着 → 跳过座椅');
      await this.verifyAcApplied(wind);
    }
  }

  /**
   * 【2026-11-15 19:2x】收尾核对：云端指令还在往车上落，可能把 AUTO 又打开（那时风量被压回去）。
   * 1.2 秒后读一次车端真值：AUTO 回弹就再关一次并补写风量；一切正常就只记一行日志。
   */
  private async verifyAcApplied(wind: number): Promise<void> {
    await new Promise<void>((r) => setTimeout(() => r(), 1200));
    const chk: CarTruth = await fetchCarTruth();
    if (!chk.ok) {
      this.toast('已应用；车端暂不可达，稍后自动核对');
      return;
    }
    if (chk.hvacAuto === 1) {
      this.log('[ac] ⑤ 收尾核对：AUTO 回弹 → 再关一次并补写风量');
      const ra2 = await localSet('hvacAuto', '0');
      await new Promise<void>((r) => setTimeout(() => r(), 800));
      let rb2 = '';
      if (wind > 0) {
        const r3 = await localSet('hvacBlower', String(wind));
        rb2 = r3.readback;
      }
      this.log('[ac] ⑤ AUTO readback=' + ra2.readback + ' 风量 readback=' + rb2);
      this.toast('已应用；AUTO 回弹已补关一次');
      return;
    }
    this.log('[ac] ⑤ 收尾核对：AUTO=0 未回弹 · 风量目标 ' + wind);
    this.toast('已按顺序应用：温度 → 风量 → 座椅');
  }

  /**
   * 【我们的座舱 2026-11-15 18:4x 用户要求】用「车机真值」核对，不一致就改成面板设置的档位。
   *   数据源：NAS /car/status（车机 root 守护 carpd 汇总：climate.power / tempL / blower / seatHeat / seatVent）
   *   写入：NAS /car/set → carpd（白名单 + 回读，0.2 秒生效）
   * 为什么要这一步：云端 opr=23 只是「请求开空调」，车端到底开没开、档位对不对，只有车机真值说了算。
   *   车机连不上（下电/离线）时无法核对 —— 只如实记日志，不假装成功。
   */
  private async reconcileCockpit(wantOn: boolean, temp: number, wind: number, heat: number[],
    vent: number[], msAc: boolean, msHeat: boolean, msVent: boolean, mode: number,
    auto: boolean): Promise<void> {
    const heatZones: string[] = ['seatHeatFL', 'seatHeatFR', 'seatHeatRL', 'seatHeatRR'];
    const heatNames: string[] = ['主驾', '副驾', '左后', '右后'];
    const ventZones: string[] = ['seatVentFL', 'seatVentFR'];
    this.log('[sync] 核对车机真值：期望 空调=' + (wantOn ? '开' : '关')
      + ' 温度=' + temp.toFixed(1) + '℃ '
      + (auto ? '风量=AUTO' : ('风量=' + wind))
      + ' 加热=' + heat.join('/') + ' 通风=' + vent.join('/'));
    let reachable = false;
    let powerFails = 0;
    let blowerFails = 0;
    let autoTried = false;
    for (let round = 1; round <= 12; round++) {
      // 空闲（后台且没充电）用 15 秒长轮询，忙时立即返回
      const waitSec = (this.inForeground || this.chargingOn) ? 0 : 15;
      const t: CarTruth = await fetchCarTruth(waitSec);
      if (!t.ok || t.hvacPower < 0) {
        this.log('[sync] 第' + round + '轮：车机没连通（'
          + (t.reason.length > 0 ? t.reason : '下电或离线') + '）→ 这次没法核对');
        if (!reachable && round >= 3) {
          break;
        }
        await new Promise<void>((r) => setTimeout(() => r(), 5000));
        continue;
      }
      reachable = true;
      this.ct = t;
      const wantPower = wantOn ? 1 : 0;
      const diffs: string[] = [];
      if (msAc || !wantOn) {
        if (t.hvacPower !== wantPower) {
          diffs.push('空调 ' + t.hvacPower + '→' + wantPower);
        }
      }
      if (wantOn && msAc) {
        if (t.tempLeft >= 0 && Math.abs(t.tempLeft - temp) > 0.55) {
          diffs.push('温度 ' + t.tempLeft + '→' + temp.toFixed(1));
        }
        // 【2026-11-15 19:1x】面板选 AUTO 就不管风量；选手动则要求车端退出 AUTO 再对档位
        if (!auto && t.hvacAuto === 1) {
          diffs.push('AUTO 开→关（手动档位）');
        }
        if (!auto && wind > 0 && t.hvacAuto !== 1 && t.hvacBlower !== wind) {
          diffs.push('风量 ' + t.hvacBlower + '→' + wind);
        }
      }
      if (msHeat || !wantOn) {
        for (let i = 0; i < heatZones.length; i++) {
          const want = (wantOn && i < heat.length) ? heat[i] : 0;
          const cur = i < t.seatHeat.length ? t.seatHeat[i] : -1;
          if (cur >= 0 && cur !== want) {
            diffs.push(heatNames[i] + '加热 ' + cur + '→' + want);
          }
        }
      }
      if (msVent || !wantOn) {
        for (let i = 0; i < ventZones.length; i++) {
          const want = (wantOn && i < vent.length) ? vent[i] : 0;
          const cur = i < t.seatVent.length ? t.seatVent[i] : -1;
          if (cur >= 0 && cur !== want) {
            diffs.push(heatNames[i] + '通风 ' + cur + '→' + want);
          }
        }
      }
      if (diffs.length === 0) {
        this.log('[sync] ✅ 第' + round + '轮：车机真值已与面板设置一致');
        this.toast('车机确认：与面板设置一致');
        return;
      }
      this.log('[sync] 第' + round + '轮不一致 → ' + diffs.join(' · ') + '（开始纠正）');
      if ((msAc || !wantOn) && t.hvacPower !== wantPower && powerFails < 2) {
        const pOk = await localAcPower(wantOn);
        if (!pOk) {
          powerFails++;
        }
        this.log('[sync] 写 空调电源=' + wantPower + ' → ' + (pOk ? 'OK' : 'FAIL')
          + (powerFails >= 2 ? '（连续失败：车已闭锁时本地写会被回滚，只有云端 23/24 才算数）' : ''));
        await new Promise<void>((r) => setTimeout(() => r(), 800));
      }
      if (wantOn && msAc) {
        if (t.tempLeft >= 0 && Math.abs(t.tempLeft - temp) > 0.55) {
          const tOk = await localSetTemp(temp, false, temp);
          this.log('[sync] 写 温度=' + temp.toFixed(1) + ' → ' + (tOk ? 'OK' : 'FAIL'));
          await new Promise<void>((r) => setTimeout(() => r(), 500));
        }
        // ① 先让车端退出 AUTO（面板选的是手动档位）
        if (t.hvacAuto === 1 && !autoTried) {
          // 【2026-11-15 19:25 实测定论】空调【运行中】写 hvacAuto/blower 全被车端忽略，
          //   官方 MODE(30) 也一直被拒（65535）。唯一有效路径：关掉空调 → 写 → 再开。
          autoTried = true;
          this.log('[sync] 车端在 AUTO：改用「关→写→开」序列（运行中写入会被车端忽略）');
          const seqOk = await this.applyAcExact(temp, wind > 0 ? wind : 0, []);
          if (seqOk) {
            this.log('[sync] 序列核对通过，本轮结束');
            this.toast('已重新设定：AUTO 关 · 风量 ' + wind);
            return;
          }
          this.log('[sync] 序列没通过 → 本轮放弃，不再每 4 秒重试');
          this.toast('车端不接受设定，稍后再试一次');
          return;
        }
        if (!auto && t.hvacAuto !== 1 && wind > 0 && t.hvacBlower !== wind && blowerFails < 3) {
          const wOk = await localSet('hvacBlower', String(wind));
          const rb = wOk.readback.length > 0 ? Number(wOk.readback) : -1;
          const stuck = wOk.ok && rb >= 0 && rb !== wind;
          if (!wOk.ok || stuck) {
            blowerFails++;
          }
          this.log('[sync] 写 风量=' + wind + ' → ' + (wOk.ok ? 'OK' : 'FAIL')
            + (rb >= 0 ? '（回读 ' + rb + '）' : '')
            + (stuck ? '（车端不接受）' : '')
            + (blowerFails >= 3 ? ' → 本项停手' : ''));
          await new Promise<void>((r) => setTimeout(() => r(), 500));
        }
      }
      if (msHeat || !wantOn) {
        for (let i = 0; i < heatZones.length; i++) {
          const want = (wantOn && i < heat.length) ? heat[i] : 0;
          const cur = i < t.seatHeat.length ? t.seatHeat[i] : -1;
          if (cur >= 0 && cur !== want) {
            const r = await localSet(heatZones[i], String(want));
            this.log('[sync] 写 ' + heatNames[i] + '加热=' + want + ' → ' + (r.ok ? 'OK' : 'FAIL'));
            await new Promise<void>((r2) => setTimeout(() => r2(), 300));
          }
        }
      }
      if (msVent || !wantOn) {
        for (let i = 0; i < ventZones.length; i++) {
          const want = (wantOn && i < vent.length) ? vent[i] : 0;
          const cur = i < t.seatVent.length ? t.seatVent[i] : -1;
          if (cur >= 0 && cur !== want) {
            const r = await localSet(ventZones[i], String(want));
            this.log('[sync] 写 ' + heatNames[i] + '通风=' + want + ' → ' + (r.ok ? 'OK' : 'FAIL'));
            await new Promise<void>((r2) => setTimeout(() => r2(), 300));
          }
        }
      }
      await new Promise<void>((r) => setTimeout(() => r(), 4000));
    }
    if (!reachable) {
      this.toast('车机没连通（下电/离线），这次没法核对真值');
    } else {
      this.toast('车机真值 1 分钟内没对齐，日志里有每轮差异');
    }
  }

  /**
   * 【我们的座舱 2026-11-15】云端把空调开起来之后，用属性直写把温度/风量改成用户要的值。
   * 只写白名单里的 hvacTempL / hvacBlower，写完回读；不一致就如实提示，不假装成功。
   */
  private async refineAcByProps(temp: number, wind: number): Promise<void> {
    this.log('[ac] 属性精调: ' + temp.toFixed(1) + '℃ · 风量 ' + (wind > 0 ? String(wind) : '不变'));
    const tOk = await localSetTemp(temp, false, temp);
    let wOk = true;
    if (wind > 0) {
      const r = await localSet('hvacBlower', String(wind));
      wOk = r.ok;
    }
    if (tOk && wOk) {
      this.toast('已精调 ' + temp.toFixed(1) + '℃' + (wind > 0 ? (' · 风量 ' + wind + ' 档') : ''));
    } else {
      this.toast('车端未确认（可能已闭锁或下电）');
    }
  }

  /** 锁态翻转后的补推：系统限流偶尔吞掉紧邻的一次，1.8 秒后再推一次兜住 */
  private pushToFormsRetry(why: string): void {
    setTimeout(() => {
      this.log('[form] 锁态补推（' + why + '）');
      this.pushToForms(true).catch((e: Error) => this.log('[form] ' + e.message));
    }, 1800);
  }

  private async pushToForms(force: boolean = false): Promise<void> {
    // 轻量早退：卡片内容（cardView 的序列化）没变且 10 分钟内推过 → 直接返回，
    // 不做 Store.refresh、不查系统卡片清单（IPC）、不写快照文件、也不写日志。
    // 内容变了就必须走下去；force=true（2 秒巡检 / 关键翻转 / 回前台）跳过这层。
    const preSig = this.cardCheapSig();
    if (!force && preSig === this.lastCardSig && Date.now() - this.lastCardPushAt < 10 * 60 * 1000) {
      return;
    }
    this.lastCardAttemptAt = Date.now();
    // 【2026-10-28 18:5x】卡片清单改成「以系统为准」。
    // 旧实现只认 Store 里自维护的 formIds：某张卡片一旦没被记进这份清单（或者被下面
    // 「剔除失效卡片」逻辑删掉），它就永远收不到推送 —— 桌面上那张 2*4 大卡片长期停在
    // 「点卡片打开 App 登录 · 电量 — · 油量 —」就是这个原因：小卡片在清单里，大卡片不在。
    // getPublishedRunningFormInfos() 把系统里真实存在的卡片连同尺寸一起报上来（API 20+）。
    try {
      // 卡片扩展是独立进程，它会写 cardLockOpen/cardTrunkOpen —— 先把本进程缓存丢掉重读，
      // 否则这里读到的还是旧的锁态，刚被卡片按钮改过的状态会被这条推送盖回去
      Store.refresh();
      const fids: string[] = [];
      const fdims: string[] = [];
      let fromSystem = true;
      try {
        const rf = await formProvider.getPublishedRunningFormInfos();
        for (let i = 0; i < rf.length; i++) {
          fids.push(rf[i].formId);
          fdims.push(formDimName(rf[i].dimension));
        }
      } catch (e) {
        fromSystem = false;   // 系统低于 API20，没有这个接口 → 退回偏好里的清单
      }
      if (fids.length === 0) {
        if (fromSystem) {
          // 系统明确说桌面没有本应用的卡片：别再拿偏好里的旧 id 去碰运气（会一直报错刷日志）。
          // 偏好清单本身保留 —— 万一系统接口返回空但卡片还在，扩展的 onUpdateForm 会重新登记。
          return;
        }
        const arr0 = Store.str('formIds', '').split(',');
        for (let i = 0; i < arr0.length; i++) {
          const fid = arr0[i].trim();
          // 防御：formIds 里曾混进过错误码（如 900668353），它不是合法卡片 id
          if (fid.length >= 6 && fid !== '900668353') {
            fids.push(fid);
            fdims.push(Store.str('dim:' + fid, ''));
          }
        }
      }
      if (fids.length === 0) {
        return;
      }
      // 用系统结果回写清单（自愈：已删的卡片会消失，漏记的卡片会补回来）
      Store.setStr('formIds', fids.join(','));
      for (let i = 0; i < fids.length; i++) {
        if (fdims[i].length > 0) {
          Store.setStr('dim:' + fids[i], fdims[i]);
        }
      }
      // 卡片内容统一由 cardView 生成（与 2 秒巡检用的是同一份字段）
      const view = this.cardView();
      const status = view.status;
      const ok = view.ok;
      const upd = this.hhmm(Date.now());
      // 快照留给卡片扩展：App 不在前台时，onUpdateForm / onAddForm 也能把真实车况画上去
      // ★ 单一快照：卡片全部字段写进 'cardSnap' 一个键（JSON），扩展所有推送都从它派生。
      // 之前扩展和 App 各读各的跨进程缓存 → 大卡/小卡不同步；现在只有一个数据源。
      const snap: CardSnapshot = {
        title: view.title,
        status: status,
        ok: ok,
        lockOn: view.lockOn,
        trunkOn: view.trunkOn,
        soc: view.soc ?? '',
        fuel: view.fuel ?? '',
        evRange: view.evRange ?? '',
        oilRange: view.oilRange ?? '',
        range: view.range ?? '',
        link: view.link ?? 'off',
        upd: upd,
        logged: this.token.length > 0 ? '1' : '0',
        tk: this.token,
        keyOk: Store.str('keyData', '').length > 0 ? '1' : '0',
        rev: Store.num('cardRev', 0) + 1,
        snapAt: Date.now()
      };
      Store.setStr('cardSnap', JSON.stringify(snap));
      // ★ 快照同时写一份文件：卡片扩展是独立进程，它的 preferences 缓存会停在启动那一刻
      // （日志实测：扩展读到的 rev 三分钟不变、snapAt 直接 NaN）→ 跨进程只能靠文件。
      const snapJson = JSON.stringify(snap);
      if (snapJson !== this.lastSnapJson) {
        this.lastSnapJson = snapJson;
        this.writeSnapFile(snapJson);
      }
      Store.setNum('cardRev', snap.rev);
      // 旧键保留一份（排查/兼容）
      Store.setStr('cardStatus', status);
      Store.setStr('cardOk', ok);
      Store.setStr('cardUpd', upd);
      const base: CardPayload = view;
      // 内容签名＝cardView 的序列化；卡片集合（id+尺寸）只进「这一轮要不要推」的判断，
      // 不进内容签名本身。新加/改了尺寸的卡片也必须立刻拿到一份完整数据。
      const contentSig = JSON.stringify(view);
      const cardSig = contentSig + '|' + fids.join(',') + '|' + fdims.join(',');
      this.log('[form] 卡片内容: ' + status
        + ' | 电量=' + (this.socPct >= 0 ? String(this.socPct) + '%' : '空')
        + ' 油量=' + (this.fuelPct >= 0 ? String(this.fuelPct) + '%' : '空')
        + ' 纯电=' + (this.rangeEv.length > 0 ? this.rangeEv : '空')
        + ' 油=' + (this.rangeOil.length > 0 ? this.rangeOil : '空')
        + ' 链路=' + view.link
        + ' 来源=' + status
        + ' 卡片=' + fids.length + '张[' + fdims.join(',') + ']'
        + ' 快照rev=' + String(snap.rev) + ' 文件写入=' + String(this.snapFileWrites) + '次'
        + ' 锁=' + snap.lockOn + ' 尾门=' + snap.trunkOn);
      // 【2026-11-17 00:1x】去掉 Store 里的 extEvt（"扩展=21:26 rev=… age=2730s"）：
      // 那是启动时写死、之后永不更新的值，排查时被误读成"卡片数据 45 分钟没更新"。
      if (cardSig === this.lastCardSig + '|' + fids.join(',') + '|' + fdims.join(',')
          && Date.now() - this.lastCardPushAt < 10 * 60 * 1000) {
        return;
      }
      // 注意：lastCardSig / lastCardPushAt 只在真的推成功之后才赋值（见下面 sent>0 分支），
      // 推送全失败时不能占掉这 10 分钟的名额，否则接下来的变化会一直被挡。
      let sent = 0;
      const dead: string[] = [];
      for (let i = 0; i < fids.length; i++) {
        // 每张卡片单独构造：尺寸（dim）是逐卡的，不能一张数据喂所有卡片
        const one: CardPayload = {
          title: base.title,
          status: base.status,
          ok: base.ok,
          lockOn: base.lockOn,
          trunkOn: base.trunkOn,
          soc: base.soc,
          range: base.range,
          link: base.link,
          fuel: base.fuel,
          evRange: base.evRange,
          oilRange: base.oilRange,
          chg: base.chg,
          dim: fdims[i],
          upd: upd
        };
        try {
          await formProvider.updateForm(fids[i], formBindingData.createFormBindingData(one));
          sent++;
        } catch (e) {
          const be = e as BusinessError;
          const msg: string = be.message === undefined ? "" : be.message;
          const isMissing = msg.indexOf("does not exist") >= 0 || msg.indexOf("not exist") >= 0
            || msg.indexOf("no such form") >= 0 || be.code === 16501001 || be.code === 900668353;
          if (isMissing) {
            dead.push(fids[i]);
          } else {
            this.log('[form] 更新卡片失败 ' + fids[i] + '（' + fdims[i] + '）: ' + msg);
          }
        }
      }
      if (dead.length > 0) {
        if (fromSystem) {
          // 系统清单里有、updateForm 却说没有：多半是系统侧还没就绪。
          // 旧逻辑在这里直接把 id 从清单里删掉 → 那张卡片永久失效（2*4 大卡片就是这么被踢掉的），
          // 现在保留，下一轮系统清单会自己纠正。
          this.log('[form] 本轮未刷新 ' + dead.join(',') + '（系统清单里有该卡片，保留待下轮）');
        } else {
          const keep: string[] = [];
          for (let i = 0; i < fids.length; i++) {
            if (dead.indexOf(fids[i]) < 0) {
              keep.push(fids[i]);
            }
          }
          Store.setStr('formIds', keep.join(','));
          this.log('[form] 剔除失效卡片 ' + dead.join(',') + '（剩余 ' + keep.length + ' 张）'
            + (keep.length === 0 ? ' —— 桌面没有卡片了，重新添加即可' : ''));
        }
      }
      if (sent > 0) {
        this.lastCardSig = contentSig;
        this.lastCardPushAt = Date.now();
        this.lastCardCheap = contentSig;
        this.log('[form] 已刷新 ' + sent + ' 张卡片: ' + status);
        if (sent < fids.length - dead.length) {
          // 有卡片没推成（限流 / 系统侧未就绪）：1.2 秒后整批补推一次
          this.log('[form] 部分卡片未推成（' + sent + '/' + fids.length + '）→ 1.2 秒后补推');
          setTimeout(() => {
            this.pushToForms(true).catch((e: Error) => this.log('[form] ' + e.message));
          }, 1200);
        }
      } else if (fids.length > 0) {
        // 【2026-11-20 23:1x】一张都没推成（卡片清单拿到了、updateForm 全失败）时，
        // 不能把这次当"已推送"占掉 10 分钟名额 —— 否则接下来 10 分钟的内容变化都会被挡掉。
        this.lastCardSig = '';
      }
    } catch (e) {
      this.log('[form] 推送异常: ' + (e as Error).message);
    }
  }

  /** 备份名只保留安全字符 */
  private bkSlug(name: string): string {
    let out = '';
    for (let i = 0; i < name.length; i++) {
      const c = name.charAt(i);
      if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')
        || c === '-' || c === '_' || c === '.') {
        out += c;
      }
    }
    return out.length > 0 ? out : 'neta';
  }

  /** 三档预设：[建连, 保持, 拍数] */
  private presetOf(name: string): number[] {
    if (name === '近') {
      return [-78, -85, 3];
    }
    if (name === '中') {
      return [-88, -95, 4];
    }
    if (name === '远') {
      return [-100, -105, 6];
    }
    return [];
  }

  /** 当前设置属于哪一档（对不上就是自定义） */
  private presetName(): string {
    const names: string[] = ['近', '中', '远'];
    for (let i = 0; i < names.length; i++) {
      const p = this.presetOf(names[i]);
      if (p.length === 3 && this.thUnlock === p[0] && this.thHold === p[1] && this.thTicks === p[2]) {
        return names[i];
      }
    }
    return '自定义';
  }

  /** 应用某一档预设 */
  private applyPreset(name: string): void {
    const p = this.presetOf(name);
    if (p.length !== 3) {
      return;   // 自定义：不动数值
    }
    this.thUnlock = p[0];
    this.thHold = p[1];
    this.thTicks = p[2];
    this.applyTh();
    this.log('[cfg] 预设已切换：' + name + ' → 建连 ' + p[0] + ' / 保持 ' + p[1] + ' / ' + p[2] + ' 拍');
  }

  /** 【b6091】发送解锁门槛：±1dBm 点按 / 拖动都走这里 */
  private setSendDb(v: number): void {
    let c: number = Math.round(v);
    if (c < -100) {
      c = -100;
    } else if (c > -50) {
      c = -50;
    }
    if (c === this.thSend) {
      return;
    }
    this.thSend = c;
    this.applyTh();
    this.log('[cfg] 蓝牙解锁发射门槛 = ' + c + 'dBm');
  }

  /** 首装/重装时从服务器恢复阈值；没有存档就把当前值推上去 */
  private async bootstrapCfg(): Promise<void> {
    if (Store.str('phone', '').length === 0) {
      return;   // 还没绑定手机号，键会是 default，拉谁都不是自己的
    }
    const txt: string = await CfgSync.pull();
    if (txt.length === 0) {
      this.log('[cfg] 服务器副本拉取失败，下次启动再试（本地阈值不动，也不覆盖服务器）');
      return;
    }
    const cfg = CfgSync.parse(txt);
    if (cfg !== null) {
      const n = (k: string, d: number): number => {
        const v = cfg[k];
        return typeof v === 'number' ? v as number : d;
      };
      this.thUnlock = n('thUnlock', this.thUnlock);
      this.thHold = n('thHold', this.thHold);
      this.thTicks = n('thTicks', this.thTicks);
      this.thSamples = n('thSamples', this.thSamples);
      this.thSend = n('thSend', this.thSend);
      const sg = cfg['strictGate'];
      if (typeof sg === 'string') {
        this.strictGate = (sg as string) !== '0';
      }
      const op = cfg['thOpen'];
      if (typeof op === 'string') {
        this.thOpen = (op as string) === '1';
      }
      Store.setNum('thUnlock', this.thUnlock);
      Store.setNum('thHold', this.thHold);
      Store.setNum('thTicks', this.thTicks);
      Store.setNum('thSamples', this.thSamples);
      Store.setNum('thSend', this.thSend);
      Store.setStr('strictGate', this.strictGate ? '1' : '0');
      Store.setStr('thOpen', this.thOpen ? '1' : '0');
      this.applyTh();
      this.log('[cfg] 已从服务器恢复阈值：发送 ' + this.thSend + ' / 建连 ' + this.thUnlock
        + ' / 保持 ' + this.thHold);
    }
    Store.setNum('cfgSynced', 1);
    if (cfg === null) {
      // 服务器上确实没有这个账号的存档 → 把当前这套登记上去
      CfgSync.push();
    }
  }

  /** 阈值改动：立即应用 + 存盘（下次启动沿用） */
  private applyTh(): void {
    // 兜底保护：保持门槛比建连门槛高 10dB 以上必然自我振荡（连上→4 拍偏弱→断链→重连）
    if (this.thHold > this.thUnlock + 10) {
      const fixed: number = Math.max(this.thUnlock - 5, -115);
      this.log('[cfg] 保持门槛 ' + this.thHold + ' 比建连门槛 ' + this.thUnlock
        + ' 高太多 → 自动对齐到 ' + fixed);
      this.thHold = fixed;
    }
    Store.setNum('thUnlock', this.thUnlock);
    Store.setNum('thHold', this.thHold);
    Store.setNum('thTicks', this.thTicks);
    Store.setNum('thSamples', this.thSamples);
    Store.setNum('thSend', this.thSend);
    // 【2026-12-12】改完顺手同步到服务器，重装后能拉回来
    const now: number = Date.now();
    if (now - this.cfgPushAt > 2000) {
      this.cfgPushAt = now;
      CfgSync.push();
    } else if (this.cfgPushTimer === 0) {
      this.cfgPushTimer = setTimeout(() => {
        this.cfgPushTimer = 0;
        this.cfgPushAt = Date.now();
        CfgSync.push();
      }, 2200);
    }
    if (this.unlockEngine !== null) {
      this.unlockEngine.applyThresholds(this.thUnlock, this.thHold, this.thTicks,
        this.thSamples);
      this.unlockEngine.setUnlockSendRssi(this.thSend);
    }
  }

  // ───────── 常用云端按键（自定义） ─────────

  /** 内置默认：解锁/闭锁排最前并放大 */
  private favDefault(): FavCmd[] {
    return [
      { o: 1, s: 'L' }, { o: 2, s: 'L' },
      { o: 10, s: 'M' }, { o: 11, s: 'M' },
      { o: 23, s: 'M' }, { o: 47, s: 'M' },
      { o: 16, s: 'S' }, { o: 3, s: 'S' }
    ];
  }

  private loadFav(): void {
    const raw = Store.str('favCmds', '');
    if (raw.length === 0) {
      this.favArr = this.favDefault();
    try {
      this.acOnKnown = Store.str('acOnKnown', '0') === '1';
    } catch (e) {
      this.acOnKnown = false;
    }
      return;
    }
    try {
      const arr = JSON.parse(raw) as Object[];
      const out: FavCmd[] = [];
      for (let i = 0; i < arr.length; i++) {
        const e = arr[i] as Record<string, Object>;
        const o = Number(e['o']);
        const sz = String(e['s']);
        if (isFinite(o) && o > 0 && findCmd(o) !== null) {
          out.push({ o: o, s: (sz === 'L' || sz === 'M' || sz === 'S') ? sz : 'M' });
        }
      }
      this.favArr = out.length > 0 ? out : this.favDefault();
    } catch (e) {
      this.favArr = this.favDefault();
    }
  }

  private saveFav(next: FavCmd[]): void {
    this.favArr = next;
    Store.setStr('favCmds', JSON.stringify(next));
  }

  private favHas(opr: number): boolean {
    for (let i = 0; i < this.favArr.length; i++) {
      if (this.favArr[i].o === opr) {
        return true;
      }
    }
    return false;
  }

  private favToggle(opr: number): void {
    const out: FavCmd[] = [];
    let removed = false;
    for (let i = 0; i < this.favArr.length; i++) {
      if (this.favArr[i].o === opr) {
        removed = true;
      } else {
        out.push(this.favArr[i]);
      }
    }
    if (!removed) {
      out.push({ o: opr, s: 'M' });
    }
    this.saveFav(out);
    this.log('[fav] ' + (removed ? '移出' : '加入') + '常用 opr=' + opr + '，共 ' + out.length + ' 个');
  }

  private favSetSize(opr: number, sz: string): void {
    const out: FavCmd[] = [];
    for (let i = 0; i < this.favArr.length; i++) {
      out.push(this.favArr[i].o === opr ? { o: opr, s: sz } : this.favArr[i]);
    }
    this.saveFav(out);
  }

  private favMove(opr: number, dir: number): void {
    const out: FavCmd[] = [];
    for (let i = 0; i < this.favArr.length; i++) {
      out.push(this.favArr[i]);
    }
    let idx = -1;
    for (let i = 0; i < out.length; i++) {
      if (out[i].o === opr) {
        idx = i;
        break;
      }
    }
    const j = idx + dir;
    if (idx < 0 || j < 0 || j >= out.length) {
      return;
    }
    const t = out[idx];
    out[idx] = out[j];
    out[j] = t;
    this.saveFav(out);
  }

  /** 常用卡片的宽度/高度/图标/字号，按大中小三档 */
  private favW(sz: string): string {
    return sz === 'L' ? '100%' : (sz === 'M' ? '48.5%' : '31.5%');
  }

  private favH(sz: string): number {
    return sz === 'L' ? 92 : (sz === 'M' ? 88 : 78);
  }

  private favIcon(sz: string): number {
    return sz === 'L' ? 40 : (sz === 'M' ? 34 : 30);
  }

  private favFont(sz: string): number {
    return sz === 'L' ? 16 : (sz === 'M' ? 14 : 12);
  }

  /**
   * 【2026-10-28 15:4x】清空数字钥匙（用户要求）：把本地钥匙全部抹掉，
   * 板块回到「未签发」状态，方便点刷新看新钥匙有没有下发下来。
   * 清的内容：Storage 的 keyData/keyID + Asset 里的加密副本 + 回滚副本（不清的话下次启动会被回填）。
   * 不清的：设备密钥、VIN、登录态、备份文件。
   */
  private async clearLocalKey(): Promise<void> {
    try {
      this.log('[key] ===== 手动清除本地钥匙 =====');
      this.log('[key] 清除前: ' + (this.keyInfo.length > 0 ? this.keyInfo : '(无)'));
      Store.setStr('keyData', '');
      Store.setStr('keyID', '');
      Store.setStr('keyDataPrev', '');
      Store.setStr('keyIDPrev', '');
      try {
        await KeyStore.del(KEY_ALIAS);
        this.log('[key] Asset 里的加密副本已删除');
      } catch (e) {
        this.log('[key] Asset 删除失败（忽略）: ' + (e as Error).message);
      }
      this.keyData = null;
      this.keyIssued = false;
      this.keyInfo = '未签发';
      this.needAbandon = false;
      this.bkBadge = '';
      this.bkBadgeOk = false;
      this.log('[key] 已清空本地钥匙 → 板块回到「未签发」，可点「刷新钥匙」查看新钥匙是否下发成功');
      this.toast('已清空本地钥匙');
      this.refreshBackupBadge();
      this.pushToForms().catch((e: Error) => this.log('[form] ' + e.message));
    } catch (e) {
      this.log('[key] 清除失败: ' + (e as Error).message);
      this.resultPill('清除失败', false);
    }
  }

  /**
   * 【2026-10-28 15:5x】把车分享给另一个手机号（车主侧，走官方 SDK 的 sharedKeyRequest）。
   * 用途：副号那把钥匙绑的是旧公钥时，撤回旧的重新分享一次，服务端才会按当前公钥签新钥匙。
   */
  private async shareKeyTo(phone: string, days: number, nick: string): Promise<void> {
    if (this.token.length === 0) {
      this.toast('请先登录车主账号');
      return;
    }
    if (phone.length < 11) {
      this.toast('手机号不对');
      return;
    }
    const un = this.userName.length > 0 ? this.userName : this.phone;
    const serial = this.serialNo();
    const pri = Store.str('devicePriDer', '');
    const pub = Store.str('devicePubDer', '');
    if (pri.length === 0 || pub.length === 0) {
      this.toast('本机没有设备密钥，先签发一次钥匙');
      return;
    }
    const nowSec = Math.floor(Date.now() / 1000);
    const endSec = nowSec + Math.max(1, days) * 86400;
    const perm = this.permConfig;
    // ★ 服务端 110561 报错直接给了字段顺序：userName, deviceID, VIN, shareToMobileNo,
    //   sharedKeyType, startTime, endTime, permissionConfig —— 之前把 VIN 与手机号顺序写反了
    const origin = un + this.deviceId() + this.vin + phone + '2'
      + String(nowSec) + String(endSec) + perm;
    let sig = '';
    try {
      // 鸿蒙的 convertKey 拿不到「只给私钥」的情况 → 必须公私钥一起还原（与签发流程一致）
      const devKey = await DeviceKey.loadPair(b64decode(pri), b64decode(pub));
      sig = b64encode(await devKey.signDer(utf8(origin)));
    } catch (e) {
      this.log('[share] 签名失败: ' + (e as Error).message);
      this.resultPill('签名失败', false);
      return;
    }
    this.log('[share] ===== 分享钥匙开始 =====');
    this.log('[share] 对方=' + phone + ' VIN=' + this.vin + ' 期限=' + days + ' 天'
      + ' 权限串=' + (perm.length > 0 ? perm.substring(0, 60) : '(空)'));
    this.log('[share] 签名原文=' + origin.substring(0, 120) + '… sig=' + sig.substring(0, 24) + '…');
    let r = await Provision.sharedKeyRequest(this.token, un, this.deviceId(), phone, this.vin,
      nowSec, endSec, nick, perm, sig, serial);
    this.log('[share] sharedKeyRequest → ' + r.code + ' ' + r.message + ' | ' + r.data.substring(0, 200));
    if (!r.ok) {
      // 服务端说已有分享 / 或共享钥匙已存在 → 先撤回再重试一次
      this.log('[share] 首次失败 → 先撤回旧分享（withdrawSharedKeyByVIN）再重试');
      const w = await Provision.withdrawSharedKeyByVIN(this.token, un, this.deviceId(), this.vin, phone, serial);
      this.log('[share] withdraw → ' + w.code + ' ' + w.message + ' | ' + w.data.substring(0, 160));
      r = await Provision.sharedKeyRequest(this.token, un, this.deviceId(), phone, this.vin,
        nowSec, endSec, nick, perm, sig, serial);
      this.log('[share] 重试 sharedKeyRequest → ' + r.code + ' ' + r.message + ' | ' + r.data.substring(0, 200));
    }
    if (r.ok) {
      // 记录里优先用服务端返回的 keyID/endTime（改期限要用 keyID）
      let kid = '';
      let endGot = endSec;
      try {
        const o = JSON.parse(r.data) as Record<string, Object>;
        const bo = o['businessObj'] !== undefined ? o['businessObj'] : o;
        if (bo !== null && bo !== undefined) {
          const b = bo as Record<string, Object>;
          if (b['keyID'] !== undefined && b['keyID'] !== null) {
            kid = String(b['keyID']);
          }
          if (b['endTime'] !== undefined && b['endTime'] !== null) {
            endGot = Number(b['endTime']);
          }
        }
      } catch (e) {
        this.log('[share] 响应解析失败（不影响分享）: ' + (e as Error).message);
      }
      this.saveShareRec({
        phone: phone,
        nick: nick,
        keyID: kid,
        startTime: nowSec,
        endTime: endGot,
        ts: Math.floor(Date.now() / 1000)
      });
      this.log('[share] ✅ 已分享给 ' + phone + '（' + days + ' 天）keyID='
        + (kid.length > 8 ? kid.substring(0, 8) + '…' : kid) + ' 到期=' + endGot);
      this.resultPill('已分享，对方登录后点刷新钥匙', true, 6000);
    } else {
      this.resultPill('分享失败：' + r.code + ' ' + r.message, false, 6000);
    }
  }

  // ── 分享记录（本地保存在 preferences，用于「已分享的人」列表）──
  private shareRecs(): ShareRec[] {
    const raw = Store.str('shareRecs', '');
    if (raw.length === 0) {
      return [];
    }
    try {
      const arr = JSON.parse(raw) as ShareRec[];
      return arr instanceof Array ? arr : [];
    } catch (e) {
      this.log('[share] 记录解析失败: ' + (e as Error).message);
      return [];
    }
  }

  private saveShareRec(r: ShareRec): void {
    const list = this.shareRecs();
    const out: ShareRec[] = [];
    for (let i = 0; i < list.length; i++) {
      if (list[i].phone !== r.phone) {
        out.push(list[i]);      // 同一手机号只保留最新一条
      }
    }
    out.push(r);
    Store.setStr('shareRecs', JSON.stringify(out));
  }

  private updateShareRec(phone: string, endTime: number): void {
    const list = this.shareRecs();
    for (let i = 0; i < list.length; i++) {
      if (list[i].phone === phone) {
        list[i].endTime = endTime;
      }
    }
    Store.setStr('shareRecs', JSON.stringify(list));
  }

  private dropShareRec(phone: string): void {
    const list = this.shareRecs();
    const out: ShareRec[] = [];
    for (let i = 0; i < list.length; i++) {
      if (list[i].phone !== phone) {
        out.push(list[i]);
      }
    }
    Store.setStr('shareRecs', JSON.stringify(out));
  }

  /** 向导第④步：把「走近自动开锁」打开（刷新钥匙会把它关掉） */
  private enableAutoUnlock(): void {
    this.unlockOn = true;
    Store.setStr('autoUnlock', '1');
    this.toggleUnlock(true);
    this.log('[wizard] 自动解锁已打开');
    this.toast('自动解锁已打开');
  }

  /** 打开钥匙修复向导（角色按钥匙 keyType 判断：1=车主 2=被分享） */
  private async openKeyFixWizard(): Promise<void> {
    const kd = this.keyData;
    const role = (kd !== null && kd.type === '2') ? 'sharee' : 'owner';
    let curFp = '';
    const pub = Store.str('devicePubDer', '');
    if (pub.length > 0) {
      curFp = (await sha256Hex(b64decode(pub))).substring(0, 16);
    }
    let keyFp = '';
    if (kd !== null && kd.mobilePubkey.length > 0) {
      keyFp = (await sha256Hex(b64decode(kd.mobilePubkey))).substring(0, 16);
    }
    this.log('[wizard] 打开修复向导 角色=' + role + ' 本机指纹=' + curFp
      + ' 钥匙指纹=' + keyFp + (curFp === keyFp ? '（一致）' : '（不一致）'));
    this.fixWizCtl = new CustomDialogController({
      builder: KeyFixWizard({
        role: role,
        phone: this.phone,
        curFp: curFp,
        keyFp: keyFp,
        needAbandon: this.needAbandon,
        onClear: () => { this.confirmClearKey(); },
        onRotate: () => { this.confirmRotateDeviceKey(); },
        onAbandon: () => { this.confirmAbandonOwnerKey(); },
        onShare: () => { this.openShareKey(); },
        onShareList: () => { this.openShareList(); },
        onRefresh: () => { this.refreshKeyFlow().catch((e: Error) => this.log('[key] ' + e.message)); },
        onEnableAuto: () => { this.enableAutoUnlock(); }
      }),
      autoCancel: true,
      alignment: DialogAlignment.Center,
      customStyle: true
    });
    this.fixWizCtl.open();
  }

  /** 打开「已分享的人」列表 */
  private openShareList(): void {
    if (this.token.length === 0) {
      this.toast('需要先登录车主账号');
      return;
    }
    this.shareListCtl = new CustomDialogController({
      builder: ShareListDialog({
        recs: this.shareRecs(),
        onChange: (phone: string, days: number, forever: boolean) => {
          this.changeSharePeriod(phone, days, forever)
            .catch((e: Error) => this.log('[share] ' + e.message));
        },
        onWithdraw: (phone: string) => {
          this.withdrawShare(phone).catch((e: Error) => this.log('[share] ' + e.message));
        }
      }),
      autoCancel: true,
      alignment: DialogAlignment.Center,
      customStyle: true
    });
    this.shareListCtl.open();
  }

  /** 改授权期限：forever=true 用官方永久时间戳 */
  private async changeSharePeriod(phone: string, days: number, forever: boolean): Promise<void> {
    const recs = this.shareRecs();
    let keyID = '';
    let oldEnd = 0;
    for (let i = 0; i < recs.length; i++) {
      if (recs[i].phone === phone) {
        keyID = recs[i].keyID;
        oldEnd = recs[i].endTime;
      }
    }
    if (keyID.length === 0) {
      this.toast('这条记录没有钥匙ID，先重新分享一次');
      return;
    }
    const endSec = forever ? Provision.FOREVER_END_TIME : Math.floor(Date.now() / 1000) + days * 86400;
    const un = this.userName.length > 0 ? this.userName : this.phone;
    this.log('[share] 改期限 ' + phone + ' keyID=' + keyID.substring(0, 8)
      + '… endTime=' + endSec + (forever ? '（永久）' : '（' + days + ' 天）') + ' 原到期=' + oldEnd);
    const r = await Provision.updateSharedKeyPeriod(this.token, un, this.deviceId(),
      keyID, endSec, this.permConfig, this.serialNo());
    this.log('[share] updateSharedKeyPeriod → ' + r.code + ' ' + r.message + ' | ' + r.data.substring(0, 160));
    if (r.ok) {
      this.updateShareRec(phone, endSec);
      this.toast(forever ? '已设为永久授权' : ('已改为 ' + days + ' 天'));
    } else {
      this.resultPill('改期限失败：' + r.code + ' ' + r.message, false, 6000);
    }
  }

  /** 撤回分享（按 VIN + 手机号），成功后删本地记录 */
  private async withdrawShare(phone: string): Promise<void> {
    const un = this.userName.length > 0 ? this.userName : this.phone;
    this.log('[share] 撤回 ' + phone + ' VIN=' + this.vin);
    const r = await Provision.withdrawSharedKeyByVIN(this.token, un, this.deviceId(),
      this.vin, phone, this.serialNo());
    this.log('[share] withdraw → ' + r.code + ' ' + r.message + ' | ' + r.data.substring(0, 160));
    if (r.ok) {
      this.dropShareRec(phone);
      this.resultPill('已撤回对 ' + phone + ' 的授权', true, 5000);
    } else {
      this.resultPill('撤回失败：' + r.code + ' ' + r.message, false, 6000);
    }
  }

  /** 打开分享面板 */
  private openShareKey(): void {
    if (this.token.length === 0) {
      this.toast('分享需要先登录车主账号');
      return;
    }
    this.shareCtl = new CustomDialogController({
      builder: ShareKeyDialog({
        vin: this.vin,
        onOk: (phone: string, days: number, nick: string) => {
          this.shareKeyTo(phone, days, nick)
            .catch((e: Error) => this.log('[share] ' + e.message));
        }
      }),
      autoCancel: true,
      alignment: DialogAlignment.Center,
      customStyle: true
    });
    this.shareCtl.open();
  }

  /** 清除前二次确认（防误触） */
  private confirmClearKey(): void {
    this.getUIContext().getPromptAction().showDialog({
      title: '清除本地数字钥匙？',
      message: '会把本机存着的钥匙（含加密副本与回滚副本）全部清掉，数字钥匙板块回到「未签发」。\n\n'
        + '设备密钥、登录态、VIN、服务器上的备份都不受影响。\n'
        + '清除后点「刷新钥匙」可以重新下载服务器上的钥匙，用来确认新钥匙是否下发成功。',
      buttons: [
        { text: '取消', color: Theme.text2 },
        { text: '清除', color: Theme.dangerText }
      ]
    }).then((r: promptAction.ShowDialogSuccessResponse) => {
      if (r.index === 1) {
        this.clearLocalKey().catch((e: Error) => this.log('[key] ' + e.message));
      }
    }).catch((e: Error) => this.log('[key] 确认框取消: ' + e.message));
  }

  /** 数字钥匙是否真的在手（keyData 有 keyID 才算，不能只信 keyIssued 标志） */
  private hasKeyData(): boolean {
    const kd = this.keyData;
    return kd !== null && kd.keyID.length > 0;
  }

  /**
   * 云端在线探测：打一次轻量的车况接口，按真实结果更新「在线/离线」。
   * 网络异常 / 401 类 / token 失效 → 离线；code 20000 → 在线。
   */
  private async checkCloudOnline(): Promise<void> {
    if (this.token.length === 0) {
      this.cloudChecked = true;
      this.cloudOnline = false;
      this.cloudOnlineAt = '';
      return;
    }
    try {
      const r = await Provision.vehicleData(this.token, this.vin, this.serialNo());
      if (r.code === 20000 || r.code === 200) {
        this.cloudOnline = true;
        this.onlineFail = 0;
        this.cloudLastOkAt = Date.now();
        this.cloudOnlineAt = this.hhmm(Date.now());
      } else if (this.isSessionInvalid(r.code)) {
        this.cloudOnline = false;
        this.cloudChecked = true;
        this.log('[online] 探测发现登录失效 code=' + r.code);
        return;
      } else {
        // 其他业务码（如无权限 110405）说明网络与鉴权都通 → 算在线
        this.cloudOnline = true;
        this.onlineFail = 0;
        this.cloudLastOkAt = Date.now();
        this.cloudOnlineAt = this.hhmm(Date.now());
      }
    } catch (e) {
      this.cloudOnline = false;
      // 【降噪】手机没网时每 60 秒撞一次同一个错（11-10~11-12 每天 82~100 条 [online] 探测失败）
      // → 第 1 次 + 之后每 20 次记一条，成功一次清零。行为不变，只压日志。
      this.onlineFail++;
      if (this.onlineFail === 1 || this.onlineFail % 20 === 0) {
        this.log('[online] 探测失败（网络不可达，连续 ' + this.onlineFail + ' 次）: ' + (e as Error).message);
      }
    }
    this.cloudChecked = true;
  }

  /**
   * 刷新「钥匙备份」徽标：拿服务器备份列表（只有明文旁注，无密钥），按当前 keyID 判断有没有备份。
   * 未签发 → 提示无需备份；查不到 → 未备份；查到 → 已备份（显示备份名与时间）。
   */
  private async refreshBackupBadge(): Promise<void> {
    const kd = this.keyData;
    if (kd === null) {
      this.bkBadge = '未签发钥匙，无需备份';
      this.bkBadgeOk = false;
      return;
    }
    this.bkBadge = '检查中…';
    try {
      const list = await Backup.listBackups(this.bkHost(), (m: string) => { });
      let hit: BackupMeta | null = null;
      for (let i = 0; i < list.length; i++) {
        if (list[i].keyID === kd.keyID) {
          hit = list[i];
          break;
        }
      }
      if (hit !== null) {
        // 备份名默认就是备份时的手机号 → 换号后看起来像"没变"，这里标明是备份名并带上当前账号
        const cur = this.phone.length > 0 ? this.phone : '';
        const isOld = cur.length > 0 && hit.name !== cur;
        this.bkBadge = '钥匙已备份 · 备份名 ' + hit.name + ' · ' + hit.ts
          + (isOld ? ('（当前账号 ' + cur + '，如需换绑请重新备份）') : '');
        this.bkBadgeOk = true;
      } else {
        this.bkBadge = '钥匙未备份（建议现在备份一次）';
        this.bkBadgeOk = false;
      }
      this.log('[backup] 徽标: ' + this.bkBadge);
    } catch (e) {
      this.bkBadge = '备份状态未知（离线或服务器不可达）';
      this.bkBadgeOk = false;
      this.log('[backup] 查询备份状态失败: ' + (e as Error).message);
    }
  }

  private bkHost(): string {
    return this.updateHost.length > 0 ? this.updateHost : 'https://neta.example.com:10845';
  }

  /**
   * 备份登录：用「备份名 + 口令」从服务器取回并解密，
   * 解密成功才算验证通过，之后才允许查看备份详情 / 列表 / 恢复。
   */
  private async doBackupLogin(): Promise<void> {
    if (this.bkBusy) {
      return;
    }
    if (this.bkPass.length < 6) {
      this.toast('口令至少 6 位');
      return;
    }
    const raw = this.bkName.length > 0 ? this.bkName : this.defaultBkName();
    if (raw.length === 0) {
      this.toast('先填备份名');
      return;
    }
    const name = this.bkSlug(raw);
    this.bkBusy = true;
    this.bkMsg = '验证中…';
    try {
      // ① 备份名必须在服务器登记过（只有管理员能添加）
      let role: string = '';
      try {
        role = await Accounts.roleOf(name);
      } catch (e) {
        this.log('[backup] 备份名校验跳过（网络）: ' + (e as Error).message);
      }
      if (role.length === 0) {
        this.bkUnlocked = false;
        this.bkVerified = '';
        this.bkMsg = '备份名错误，请联系管理员';
        this.log('[backup] 备份名未登记: ' + name);
        this.getUIContext().getPromptAction().showDialog({
          title: '备份名错误',
          message: '备份名错误，请联系管理员。\n\n备份名必须由管理员在服务器上添加后才能登录。',
          buttons: [{ text: '知道了', color: Theme.brand }]
        }).catch(() => {});
        return;
      }
      Store.setStr('bkRole', role);
      const id: Identity = await Backup.restoreFrom(this.bkHost(), name, this.bkPass,
        (m: string) => this.log('[backup] ' + m));
      // 备份区独立登录：这里的账号跟主登录无关，只由这份备份决定
      // 备份区账号以**备份名**为准（这一栏独立，不跟账号栏联动）
      const bakPhone: string = name;
      Store.setStr('bkAccount', bakPhone);
      Store.setStr('bkLogged', '1');
      Store.setStr('bkNameUsed', name);
      this.log('[backup] 备份区账号绑定 → ' + bakPhone);
      this.bkUnlocked = true;
      const kd = id.keyData.length > 0 ? parseKeyData(id.keyData) : null;
      // ★【2026-10-29 00:0x】用户反馈：用 A 账号登录，界面上显示的却是另一个账号。
      // 真相：备份名只是**标签**，里面的账号是备份当时的登录账号。以前只显示账号，看着像串号。
      // 现在把「备份名 + 账号」一起显示；名字像手机号但与账号不一致时给出明确警告。
      this.bkVerified = name
        + (id.phone.length > 0 ? ' · 里面是 ' + id.phone + ' 的钥匙' : '')
        + (kd !== null ? ' · 钥匙 ' + kd.keyID.substring(0, 8) : ' · 无钥匙')
        + (id.createdAt.length > 0 ? ' · ' + id.createdAt : '');
      this.log('[backup] 备份区账号=' + name + '（里面的登录账号 ' + id.phone + '）');
      Store.setStr('bkVerifiedLabel', this.bkVerified);
      // 换（或换回）备份名 → 分享栏必须换成这个账号的，先把上一个的清掉再拉
      this.clearShareState('备份登录切换到 ' + name);
      this.bkMsg = '✅ 验证通过';
      this.log('[backup] 登录成功 name=' + name + ' → ' + this.bkVerified);
      this.refreshLocalShares();
      this.refreshBkList();
    } catch (e) {
      this.bkUnlocked = false;
      this.bkVerified = '';
      this.bkMsg = '备份名或口令不对';
      this.log('[backup] 登录失败: ' + (e as Error).message);
    } finally {
      this.bkBusy = false;
    }
  }

  /** 备份身份到服务器（加密后上传，带自检 + 回读校验） */
  private async doBackup(): Promise<void> {
    if (this.bkBusy) {
      return;
    }
    // ★【2026-10-29 00:0x 用户明确】身份备份这一栏是**独立的**，不受账号栏管理：
    // 新建 / 覆盖备份只要求「备份名 + 口令」（这就是备份区自己的登录），不需要主账号登录。
    if (this.bkPass.length < 6) {
      this.toast('口令至少 6 位');
      return;
    }
    const raw = this.bkName.length > 0 ? this.bkName : this.defaultBkName();
    if (raw.length === 0) {
      this.toast('先填手机号或备份名');
      return;
    }
    const name = this.bkSlug(raw);

    this.bkBusy = true;
    this.bkMsg = '备份中…';
    try {
      const id = Backup.collect(this.userName, this.phone, this.vin);
      const note: BackupNote = {
        label: this.bkLabel.length > 0 ? this.bkLabel : name,
        phone: this.phone,
        userName: this.userName,
        keyID: this.keyData === null ? '' : this.keyData.keyID,
        vin: this.vin,
        createdAt: id.createdAt,
        serialNo: id.serialNo
      };
      this.log('[backup] 开始备份 名称=' + name + ' 备注=' + note.label + ' 设备ID=' + id.serialNo
        + ' 有密钥=' + (id.devicePriDer.length > 0) + ' 有钥匙=' + (id.keyData.length > 0));
      await Backup.backupTo(this.bkHost(), name, this.bkPass, id, note,
        (m: string) => this.log('[backup] ' + m));
      this.bkMsg = '✅ 备份完成（名称 ' + name + '，同名旧备份已由服务器删除，口令务必记牢）';
      this.refreshBackupBadge();
      this.toast('身份已备份');
      this.refreshBkList();
    } catch (e) {
      this.bkMsg = '备份失败: ' + (e as Error).message;
      this.log('[backup] 失败: ' + (e as Error).message);
      this.resultPill('备份失败', false);
    } finally {
      this.bkBusy = false;
    }
  }

  // ── 备份口令本机缓存（换号后自动恢复要用；用设备相关的本地口令再加密一层，不落明文）──
  private async cacheBkPass(pass: string): Promise<void> {
    try {
      const enc = await Backup.encrypt(this.deviceId() + '|' + this.serialNo(), pass);
      Store.setStr('bkPassCacheEnc', enc);
      this.log('[restore] 已在本机缓存备份口令（AES 加密，用于换号后自动恢复）');
    } catch (e) {
      this.log('[restore] 缓存口令失败: ' + (e as Error).message);
    }
  }

  private async cachedBkPass(): Promise<string> {
    const enc = Store.str('bkPassCacheEnc', '');
    if (enc.length === 0) {
      return '';
    }
    try {
      return await Backup.decrypt(this.deviceId() + '|' + this.serialNo(), enc);
    } catch (e) {
      this.log('[restore] 缓存口令解不开（设备身份变了）: ' + (e as Error).message);
      return '';
    }
  }

  /**
   * 【2026-10-28 15:0x】弹口令框 → 输入后恢复（不再静默）。
   * 若本机已缓存口令，框里会提示"已缓存，请输入同一个口令确认"。
   */
  private async promptPassAndRestore(bkName: string, reason: string): Promise<void> {
    // ★ 硬闸门：只有设备码一致才允许弹口令框。任何调用路径漏判都在这里拦住。
    let target: BackupMeta | null = null;
    try {
      const list = await Backup.listBackups(this.bkHost(), (m: string) => { });
      for (let i = 0; i < list.length; i++) {
        if (list[i].name === bkName) {
          target = list[i];
          break;
        }
      }
    } catch (e) {
      this.log('[restore] 取备份信息失败: ' + (e as Error).message);
    }
    if (target !== null) {
      const mine = this.serialNo();
      const bak = (target as BackupMeta).serialNo;
      if (!(bak.length > 0 && bak === mine)) {
        this.log('[restore] ' + reason + '：设备码不一致（本机 '
          + (mine.length > 0 ? mine.substring(0, 8) + '…' : '无') + ' / 备份 '
          + (bak.length > 0 ? bak.substring(0, 8) + '…' : '未记录')
          + '）→ 只提示，不弹口令框');
        await this.bkSameDevice(target as BackupMeta, reason);
        return;
      }
    }
    const hasCache = (await this.cachedBkPass()).length >= 6;
    this.log('[restore] ' + reason + '：弹口令框恢复备份「' + bkName + '」（本机缓存口令='
      + (hasCache ? '有' : '无') + '）');
    this.bkPassCtl = new CustomDialogController({
      builder: BkPassDialog({
        account: this.phone,
        bkName: bkName,
        hasCache: hasCache,
        onOk: (pass: string) => {
          if (pass.length < 6) {
            this.toast('口令至少 6 位');
            return;
          }
          this.restoreAndApply(bkName, pass, true).catch((e: Error) => this.log('[restore] ' + e.message));
        }
      }),
      autoCancel: true,
      alignment: DialogAlignment.Center,
      customStyle: true
    });
    this.bkPassCtl.open();
  }

  /** 恢复并落地（doRestore 与自动恢复共用） */
  private async restoreAndApply(name: string, pass: string, auto: boolean): Promise<boolean> {
    this.bkBusy = true;
    this.bkMsg = '恢复中…';
    try {
      const id: Identity = await Backup.restoreFrom(this.bkHost(), name, pass,
        (m: string) => this.log('[backup] ' + m));
      Backup.apply(id);
      this.reloadIdentity();
      // 登录态一起恢复（不然云端车控用不了、车开不走）；token 可能过期 → 静默续期
      if (this.token.length > 0) {
        const okTk: boolean = await this.tryRefreshToken();
        this.log('[restore] 恢复的登录态续期' + (okTk ? '成功' : '失败（若云端报 401 再手动登录）'));
        this.reloadIdentity();
      }
      this.bkMsg = (auto ? '✅ 已自动恢复' : '✅ 已恢复') + '设备身份与数字钥匙（设备ID ' + this.deviceId() + '）'
        + (id.phone.length > 0 ? '\n钥匙与登录态都已恢复（' + id.phone + '）' : '');
      this.log('[restore] 恢复完成（' + (auto ? '自动' : '手动') + '）: ' + this.keyInfo);
      this.toast('身份已恢复');
      await this.cacheBkPass(pass);
      this.refreshBackupBadge();
      // 恢复出来的身份/钥匙可能对应另一套公钥 → 重新握手一次，让车端立刻认新身份
      if (this.unlockEngine !== null) {
        this.unlockEngine.kick('恢复身份后重连');
      }
      this.kickCloudOnce('恢复身份后');
      return true;
    } catch (e) {
      this.bkMsg = '恢复失败: ' + (e as Error).message;
      this.log('[restore] 恢复失败: ' + (e as Error).message);
      if (!auto) {
        this.resultPill('恢复失败', false);
      }
      return false;
    } finally {
      this.bkBusy = false;
    }
  }

  /**
   * 【2026-10-28 14:5x】用户要求：登录后先比「本机设备码」与「该账号备份里的设备码」。
   * 不一样（或备份没记设备码）→ 弹窗提醒，**不自动恢复**，避免把设备身份换成另一台的、把车弄成开不了。
   * 返回 true = 可以自动恢复（设备码一致）；false = 已弹窗/跳过。
   */
  /** 备份是不是「当前登录账号自己的」——只认备份名等于本机登录账号（别用旁注手机号，见 10:3x 的坑） */

  private async bkSameDevice(hit: BackupMeta, ctxName: string): Promise<boolean> {
    const mine = this.serialNo();
    const bak = hit.serialNo;
    if (bak.length > 0 && bak === mine) {
      this.log('[backup] 设备码一致（' + mine.substring(0, 8) + '…）→ 可用该备份');
      return true;
    }
    const why = bak.length === 0
      ? '这份备份是旧版本做的，没有记录设备码，无法确认是不是本机'
      : '备份里的设备码与本机不同';
    this.log('[backup] ⚠ ' + ctxName + '：' + why
      + '（本机 ' + (mine.length > 0 ? mine.substring(0, 8) + '…' : '无')
      + ' / 备份 ' + (bak.length > 0 ? bak.substring(0, 8) + '…' : '未记录') + '）→ 不自动恢复');
    const msg = '账号 ' + this.phone + ' 有一份备份「' + hit.name + '」（' + hit.ts + '），\n'
      + '但设备码与本机不一致，已停止自动恢复。\n\n'
      + '本机设备码  ' + (mine.length > 0 ? mine.substring(0, 16) + '…' : '（无）') + '\n'
      + '备份设备码  ' + (bak.length > 0 ? bak.substring(0, 16) + '…' : '（旧版本未记录）') + '\n\n'
      + '恢复它会把这台手机的身份换成另一台的，可能导致两边都用不了。\n\n'
      + '已停止自动恢复，不会弹出恢复口令框。\n'
      + '如果确信是同一台手机（或确定要换），请到「身份备份」手动恢复。';
    this.getUIContext().getPromptAction().showDialog({
      title: '设备码不一致，已停止自动恢复',
      message: msg,
      buttons: [{ text: '知道了', color: Theme.brand }]
    }).catch((e: Error) => this.log('[backup] 弹窗失败: ' + e.message));
    this.bkAutoHit = hit.name;
    this.bkName = hit.name;
    this.bkMsg = '⚠ ' + why + '，已停止自动恢复；确认无误可手动恢复。';
    return false;
  }

  // ══════════════════════════════════════════════════════════════════
  // 【2026-10-28 16:1x】每账号一套独立身份（设备密钥 + 钥匙）
  // 服务端「账号 → 公钥」的登记一旦写死就不再更新（上传公钥回 110201），
  // 所以同一台手机要让多个号都能用，只能每个号各留一套身份，切号时自动换。
  // 存的是：公钥、私钥、钥匙原文、keyID（都是本地 preferences，不上传）。
  // ══════════════════════════════════════════════════════════════════

  private profKey(phone: string): string {
    return 'prof.' + phone;
  }

  /** 把当前这套身份存到该账号名下（切走之前调用） */
  private saveAccountProfile(phone: string): void {
    if (phone.length === 0) {
      return;
    }
    const pri = Store.str('devicePriDer', '');
    const pub = Store.str('devicePubDer', '');
    const kd = Store.str('keyData', '');
    if (pri.length === 0) {
      this.log('[prof] 账号 ' + phone + '：本机没有设备密钥，跳过保存');
      return;
    }
    const kid = Store.str('keyID', '');
    const obj: AccountProfile = {
      v: '1',
      phone: phone,
      userName: this.userName,
      pri: pri,
      pub: pub,
      keyData: kd,
      keyID: kid,
      ts: String(Math.floor(Date.now() / 1000))
    };
    Store.setStr(this.profKey(phone), JSON.stringify(obj));
    this.log('[prof] 已保存账号 ' + phone + ' 的身份（钥匙 ' + (kid.length > 8
      ? kid.substring(0, 8) + '…' : kid) + ' · 有私钥=' + (pri.length > 0)
      + ' · 有钥匙=' + (kd.length > 0) + '）');
  }

  /** 该账号在本机有没有存过身份 */

  /** 恢复该账号的身份（设备密钥 + 钥匙），返回是否成功 */
  private async restoreAccountProfile(phone: string): Promise<boolean> {
    const raw = Store.str(this.profKey(phone), '');
    if (raw.length === 0) {
      this.log('[prof] 账号 ' + phone + ' 没有本机身份档案');
      return false;
    }
    try {
      const o = JSON.parse(raw) as Record<string, string>;
      const pri = o['pri'] !== undefined ? o['pri'] : '';
      const pub = o['pub'] !== undefined ? o['pub'] : '';
      const kd = o['keyData'] !== undefined ? o['keyData'] : '';
      if (pri.length === 0 || pub.length === 0) {
        this.log('[prof] 账号 ' + phone + ' 的档案不完整（缺密钥对）→ 放弃');
        return false;
      }
      Store.setStr('devicePriDer', pri);
      Store.setStr('devicePubDer', pub);
      Store.setStr('keyData', kd);
      Store.setStr('keyID', o['keyID'] !== undefined ? o['keyID'] : '');
      Store.setStr('keyDataPrev', '');
      Store.setStr('keyIDPrev', '');
      if (kd.length > 0) {
        this.keyData = parseKeyData(kd);
        this.keyIssued = true;
        this.keyInfo = 'keyID=' + this.keyData.keyID + ' · ver=' + this.keyData.keyVersion;
        KeyStore.put(KEY_ALIAS, kd)
          .then((err: string) => {
            if (err !== '') {
              this.log('[prof] Asset 写入失败 → ' + err);
            }
          })
          .catch((e: Error) => this.log('[prof] Asset 写入异常: ' + e.message));
      } else {
        this.keyData = null;
        this.keyIssued = false;
        this.keyInfo = '未签发';
      }
      const fp = pub.length > 0 ? (await sha256Hex(b64decode(pub))).substring(0, 16) : '';
      this.log('[prof] ✅ 已恢复账号 ' + phone + ' 的身份（' + this.keyInfo
        + ' · 公钥指纹=' + fp + '）');
      this.needAbandon = false;
      this.refreshBackupBadge();
      this.pushToForms().catch((e: Error) => this.log('[form] ' + e.message));
      if (this.unlockEngine !== null) {
        this.unlockEngine.kick('切号恢复身份后重连');
      }
      return true;
    } catch (e) {
      this.log('[prof] 恢复账号 ' + phone + ' 身份失败: ' + (e as Error).message);
      return false;
    }
  }

  /**
   * 【2026-10-28 14:2x】钥匙与账号不匹配时的修复（主号开不了车门那个问题）。
   * 现象：换号登录后本地 keyData 还是上一个号的钥匙（如副号 ver=80），
   *       握手应答「钥匙 v-1」= 车端白名单里没这把 → 蓝牙指令发出去车端不执行。
   * 处理：按当前账号找备份 → 有就恢复（有缓存口令则全自动）。
   */
  private keyFixTried: boolean = false;

  private async fixKeyForAccount(reason: string): Promise<void> {
    if (this.keyFixTried) {
      this.log('[key] ' + reason + '：本次运行已处理过一次钥匙不匹配，跳过（避免反复重签）');
      return;
    }
    if (this.phone.length === 0) {
      return;
    }
    this.keyFixTried = true;
    let list: BackupMeta[] = [];
    try {
      list = await Backup.listBackups(this.bkHost(), (m: string) => this.log('[backup] ' + m));
    } catch (e) {
      this.log('[key] 备份列表取不到: ' + (e as Error).message);
      return;
    }
    // ★【2026-10-29 10:3x】这里原来也有 `m.phone === this.phone` —— 和自动恢复那条路是同一个坑：
    // 「用同一手机号创建、备份名却是别的号码」的老备份会被当成当前账号的，
    // 于是登录 13800000000 弹出口令框却写着「备份 1000000000」。
    // 现在只认「备份名 == 当前登录账号」，别的一律不碰。
    let hit: BackupMeta | null = null;
    const want: string = this.bkSlug(this.phone);
    for (let i = 0; i < list.length; i++) {
      const m = list[i];
      if (m.name === want || m.name === this.phone) {
        hit = m;
        break;
      }
    }
    if (hit === null) {
      this.log('[key] ' + reason + '：账号 ' + this.phone + ' 没有备份，无法自动换钥匙');
      return;
    }
    const kd = this.keyData;
    if (kd !== null && hit.keyID.length > 0 && hit.keyID === kd.keyID) {
      // 【2026-10-28 14:5x】本地钥匙与该账号备份一致，但车端仍然 v-1（现场：恢复了副号旧备份，
      // 这份备份绑的公钥车端早作废）→ 备份换不回来，只能让服务端重签一把。
      if (reason.indexOf('车端不认识') >= 0) {
        this.log('[key] ' + reason + '：本地这把（' + hit.keyID.substring(0, 8) + '…）就是该账号的备份，'
          + '但车端判为 v-1 —— 这份备份的钥匙在车端已作废 → 改为重新签发');
        this.needAbandon = false;
        this.toast('这份备份车端已作废，正在重新签发');
        await this.refreshKeyFlow();
        return;
      }
      this.log('[key] ' + reason + '：本地钥匙就是该账号的（' + hit.keyID.substring(0, 8) + '…）→ 无需处理');
      return;
    }
    const sameDev = await this.bkSameDevice(hit, reason);
    if (!sameDev) {
      return;
    }
    // 同样不静默：弹口令框
    this.bkName = hit.name;
    this.bkAutoHit = hit.name;
    this.bkMsg = '当前账号 ' + this.phone + ' 的钥匙在备份「' + hit.name + '」（' + hit.ts + '）里，\n'
      + '本机现在装的是另一把（车端不认）。下面输入该账号的备份口令即可换回来。';
    this.log('[key] ' + reason + '：本地钥匙(keyID=' + (kd === null ? '无' : kd.keyID.substring(0, 8))
      + '…) 不是账号 ' + this.phone + ' 的 → 弹口令框恢复「' + hit.name + '」');
    this.toast('请输入该账号的备份口令以恢复钥匙');
    await this.promptPassAndRestore(hit.name, reason);
  }

  /**
   * 【2026-10-28 14:1x】换号后的自动处理（用户要求）：
   *   ① 服务器上有「当前号码」的备份 → 自动恢复这把钥匙（口令有缓存就静默完成）
   *   ② 没有备份 → 自动签发一把新钥匙
   * 匹配依据：备份旁注的 phone / 备份名（默认就是手机号）。
   */
  private async autoRestoreOrIssue(reason: string): Promise<void> {
    const phone = this.phone;
    if (phone.length === 0 || this.token.length === 0) {
      return;
    }
    let list: BackupMeta[] = [];
    try {
      list = await Backup.listBackups(this.bkHost(), (m: string) => this.log('[backup] ' + m));
    } catch (e) {
      this.log('[restore] 备份列表取不到（' + (e as Error).message + '）→ 直接按无备份处理');
    }
    // ★【2026-10-29 10:3x】只认「备份名 = 本机登录账号」的那一份。
    // 以前的判断里还有 `m.phone === phone`，会把「用同一手机号创建、但备份名是别的号码」的
    // 老备份也当成自己的 → 登录 13800000000 却弹出「备份 1000000000」的口令框。
    // 用户要求：登录哪个账号就只弹哪个账号（同名）的备份，别的一律不打扰。
    let hit: BackupMeta | null = null;
    const want: string = this.bkSlug(phone);
    let otherHit: string = '';
    for (let i = 0; i < list.length; i++) {
      const m = list[i];
      if (m.name === want || m.name === phone) {
        hit = m;
        break;
      }
      if (m.phone === phone && otherHit.length === 0) {
        otherHit = m.name;
      }
    }
    if (hit === null && otherHit.length > 0) {
      this.log('[restore] 服务器上还有同手机号但别的备份名的备份「' + otherHit
        + '」→ 不是本账号的备份名，不自动提示恢复');
    }
    const kd = this.keyData;
    if (hit === null) {
      // 没有本账号（同名）的备份时：本机已有钥匙就别再自动签发，也别弹任何框
      if (kd !== null) {
        this.log('[restore] ' + reason + '：没有本账号同名的备份，但本机已有钥匙（keyID '
          + kd.keyID.substring(0, Math.min(8, kd.keyID.length)) + '…）→ 不签发、不弹窗');
        return;
      }
      this.log('[restore] ' + reason + '：没有 ' + phone + ' 的备份 → 自动签发数字钥匙');
      await this.autoProvision(reason + '·无备份');
      return;
    }
    if (kd !== null && hit.keyID.length > 0 && hit.keyID === kd.keyID) {
      this.log('[restore] ' + reason + '：本地钥匙与备份一致（' + hit.keyID.substring(0, 8)
        + '…）→ 无需恢复');
      this.bkAutoHit = '';
      this.refreshBackupBadge();
      return;
    }
    // 设备码不一致 → 弹窗提醒并停止自动恢复（用户 2026-10-28 要求）
    const same = await this.bkSameDevice(hit, reason);
    if (!same) {
      this.toast('设备码与备份不一样，已停止自动恢复');
      return;
    }
    // 用户 2026-10-28 15:0x 要求：不再静默恢复，一律弹口令框（缓存口令只用来提示"请输同一个"）
    this.bkAutoHit = hit.name;
    this.bkName = hit.name;
    this.log('[restore] ' + reason + '：发现备份「' + hit.name + '」（' + hit.ts + '）→ 弹口令框等确认');
    this.toast('检测到本账号的备份，输入口令即可恢复');
    await this.promptPassAndRestore(hit.name, reason);
  }

  /** 从服务器恢复身份（重装/换机后用） */
  private async doRestore(): Promise<void> {
    if (this.bkBusy) {
      return;
    }
    if (!this.bkUnlocked) {
      this.toast('请先用「备份名 + 口令」登录备份');
      return;
    }
    if (this.bkPass.length < 6) {
      this.toast('口令至少 6 位');
      return;
    }
    const raw = this.bkName.length > 0 ? this.bkName : this.phone;
    if (raw.length === 0) {
      this.toast('先填手机号或备份名');
      return;
    }
    const name = this.bkSlug(raw);
    const ok = await this.restoreAndApply(name, this.bkPass, false);
    if (ok) {
      this.bkAutoHit = '';
    }
  }

  /** 默认备份名：手机号 + 钥匙前 6 位（一眼看出是哪个号的哪把钥匙） */
  private defaultBkName(): string {
    const p = this.phone.length > 0 ? this.phone : 'noid';
    const kd = this.keyData;
    let k = 'nokey';
    if (kd !== null && kd.keyID.length >= 6) {
      k = kd.keyID.substring(0, 6);
    }
    return p + '-' + k;
  }

  /**
   * 服务端车型名 → 界面标题。
   * 实测 listBindVehicle 里 seriesName 是「L系」这种、modelCode 是 EP32；
   * 映射成用户认得的「哪吒L / 哪吒S」，其它车型按 seriesName 加「哪吒」前缀。
   */
  private friendlyCarName(seriesName: string, modelCode: string): string {
    const mc = modelCode.toUpperCase();
    if (mc === 'EP32' || seriesName.indexOf('L系') >= 0) {
      return '哪吒L';
    }
    if (mc === 'EP40' || seriesName.indexOf('S系') >= 0) {
      return '哪吒S';
    }
    const nm = seriesName.replace('系', '').trim();
    if (nm.length === 0) {
      return '哪吒车钥匙';
    }
    return nm.indexOf('哪吒') === 0 ? nm : ('哪吒' + nm);
  }

  /** 协议名是否属于有蓝牙的通道（官方：OMEGA=TBOE / PEPS / PKI / PKI_JIT） */
  private bleProtoSupported(proto: string): boolean {
    const p = proto.toUpperCase();
    return p === 'OMEGA' || p === 'PEPS' || p === 'PKI' || p === 'PKI_JIT';
  }

  /**
   * 备份区绑定的账号：已登录以登录账号为准，未登录以「登录备份」解出来的账号为准。
   * 整个备份区只认这一个账号。
   */
  // ── 本地钥匙分享 ──
  @State shareTargetName: string = '';
  @State shareDaysText: string = '';
  @State shareOutMsg: string = '';
  @State shareBusy: boolean = false;
  /** 分享栏是否展开（点标题行切换；默认收起，省版面） */
  @State shareOpen: boolean = false;
  /** 当前分享列表是给哪个备份名拉的（竞态保护） */
  @State shareLoadOwner: string = '';
  // ── 管理员：备份名管理 ──
  @State acctOpen: boolean = false;
  @State acctList: Acct[] = [];
  @State acctNewName: string = '';
  @State acctMsg: string = '';
  @State shareOut: ShareItem[] = [];
  /** 改天数时沿用原来的 createdAt（派生密钥才不变，否则对方解不开） */
  private shareEditCreatedAt: string = '';
  private shareEditTarget: string = '';
  @State shareIn: ShareItem[] = [];

  /** 我的备份名（本地分享里的「我」）：优先用本次登录备份用的名字 */
  private myShareName(): string {
    const n: string = Store.str('bkNameUsed', '');
    if (n.length > 0) {
      return n;
    }
    return Store.str('bkAccount', '');
  }

  private async doLocalShare(): Promise<void> {
    if (this.shareBusy) {
      return;
    }
    const owner: string = this.myShareName();
    if (owner.length === 0) {
      this.toast('先在「身份备份 / 恢复」里用备份名 + 口令登录一次');
      return;
    }
    if (this.token.length === 0) {
      this.toast('先登录账号（分享的是当前账号的这把钥匙）');
      return;
    }
    const target: string = this.shareTargetName.trim();
    if (target.length === 0) {
      this.toast('填对方的备份名');
      return;
    }
    let days: number = 0;
    if (this.shareDaysText.trim().length > 0) {
      days = parseInt(this.shareDaysText.trim());
      if (isNaN(days) || days < 0) {
        days = 0;
      }
    }
    this.shareBusy = true;
    this.shareOutMsg = '分享中…';
    // 改天数时沿用原记录的创建时间，新分享才用当前时间
    let createdAt: string = new Date().toISOString();
    if (this.shareEditTarget.length > 0 && this.shareEditTarget === target
      && this.shareEditCreatedAt.length > 0) {
      createdAt = this.shareEditCreatedAt;
    }
    try {
      await Share.share(owner, target, days, createdAt, (m: string) => this.log('[share] ' + m));
      this.shareOutMsg = '✅ 已分享给 ' + target + (days <= 0 ? '（永久）' : '（' + days + ' 天）');
      this.log('[share] 已分享 ' + owner + ' → ' + target + ' · ' + days + ' 天');
      this.resultPill('已分享', true);
      await this.refreshLocalShares();
    } catch (e) {
      this.shareOutMsg = '分享失败: ' + (e as Error).message;
      this.log('[share] 分享失败: ' + (e as Error).message);
    } finally {
      this.shareBusy = false;
    }
  }

  private async refreshLocalShares(): Promise<void> {
    const me: string = this.myShareName();
    if (me.length === 0) {
      this.shareOut = [];
      this.shareIn = [];
      this.shareOutMsg = '未登录备份：先用「备份名 + 口令」登录，才能用本地钥匙分享';
      return;
    }
    // ★【2026-10-29 10:4x】切号后分享栏还留着上一个账号的分享 ——
    // 原因是换账号时没刷新这份状态，而且请求飞在路上的时候没人核对“现在是哪个账号”。
    // 这里用一个 owner 快照做竞态保护：回来时账号已经变了就整份丢掉。
    this.shareLoadOwner = me;
    try {
      const out = await Share.listMine(me);
      const inn = await Share.listToMe(me);
      if (this.shareLoadOwner !== me || this.myShareName() !== me) {
        this.log('[share] 请求期间账号已切到「' + this.myShareName() + '」→ 丢弃这次「' + me + '」的列表');
        return;
      }
      // 再按字段兜一层：别人的分享一律不进来
      this.shareOut = out.filter((it: ShareItem) => it.owner === me);
      this.shareIn = inn.filter((it: ShareItem) => it.target === me);
      this.shareOutMsg = '我的备份名：' + me;
      this.log('[share] 账号「' + me + '」列表：发出 ' + this.shareOut.length + ' 份 / 收到 '
        + this.shareIn.length + ' 份');
    } catch (e) {
      this.shareOutMsg = '读取失败: ' + (e as Error).message;
    }
  }

  /** 换账号/退出备份登录时把分享栏清干净（不等服务器回来就先不显示别人的） */
  private clearShareState(reason: string): void {
    this.shareOut = [];
    this.shareIn = [];
    this.shareLoadOwner = '';
    this.shareEditTarget = '';
    this.shareEditCreatedAt = '';
    this.log('[share] 清空分享栏（' + reason + '）');
  }

  private editShareDays(it: ShareItem): void {
    const me: string = this.myShareName();
    this.getUIContext().getPromptAction().showDialog({
      title: '改分享天数 · ' + it.target,
      message: '当前 ' + (it.days <= 0 ? '永久' : it.days + ' 天') + '。请输入新的天数（0 = 永久）',
      buttons: [{ text: '取消', color: Theme.text2 }]
    }).catch(() => {});
    this.shareDaysText = String(it.days);
    this.shareTargetName = it.target;
    this.shareEditTarget = it.target;
    this.shareEditCreatedAt = it.createdAt;
    this.shareOutMsg = '天数已填好，改成你要的天数后点「分享当前钥匙」即更新（沿用原创建时间，对方还能解）';
  }

  private revokeShare(it: ShareItem): void {
    const me: string = this.myShareName();
    this.getUIContext().getPromptAction().showDialog({
      title: '撤销分享？',
      message: '撤销后 ' + it.target + ' 那边就不能再恢复这把钥匙了',
      buttons: [{ text: '取消', color: Theme.text2 }, { text: '确认撤销', color: Theme.danger }]
    }).then((r: promptAction.ShowDialogSuccessResponse) => {
      if (r.index === 1) {
        Share.revoke(me, it.target).then(() => {
          this.log('[share] 已撤销 → ' + it.target);
          this.toast('已撤销');
          this.refreshLocalShares();
        }).catch((e: Error) => {
          this.resultPill('撤销失败：' + e.message, false, 6000);
        });
      }
    }).catch(() => {});
  }

  /** 用别人分享给我的钥匙：解出来 → 落盘 → 重建蓝牙身份 */
  private async useSharedKey(it: ShareItem): Promise<void> {
    const me: string = this.myShareName();
    try {
      const id = await Share.fetch(it.owner, me, it.createdAt);
      Backup.apply(id);
      this.reloadIdentity();
      this.toast('已应用分享的钥匙');
      this.log('[share] 已应用 ' + it.owner + ' 分享的钥匙（剩余 ' + Share.leftText(it.expireAt) + '）');
      if (this.unlockEngine !== null) {
        this.unlockEngine.kick('应用分享钥匙后重连');
      }
      this.kickCloudOnce('应用分享钥匙后');
    } catch (e) {
      this.resultPill('恢复失败：' + (e as Error).message, false, 6000);
      this.log('[share] 应用失败: ' + (e as Error).message);
    }
  }

  // ═══════════ 管理员：备份名管理 ═══════════

  private async openAcctAdmin(): Promise<void> {
    this.acctOpen = true;
    this.acctMsg = '读取中…';
    try {
      this.acctList = await Accounts.list();
      this.acctMsg = '共 ' + this.acctList.length + ' 个备份名';
    } catch (e) {
      this.acctMsg = '读取失败: ' + (e as Error).message;
    }
  }

  private acctAdd(): void {
    const me: string = this.bkAcct();
    const n: string = this.acctNewName.trim();
    if (n.length === 0) {
      this.toast('填备份名');
      return;
    }
    Accounts.add(n, me).then(() => {
      this.log('[acct] 管理员 ' + me + ' 添加备份名 ' + n);
      this.acctNewName = '';
      this.toast('已添加 ' + n);
      this.openAcctAdmin();
      this.refreshBkList();
    }).catch((e: Error) => {
      this.resultPill('添加失败：' + e.message, false);
    });
  }

  private acctDel(name: string): void {
    const me: string = this.bkAcct();
    // ★【2026-10-29 00:4x】删除账号会连带删掉它名下所有备份（不可恢复），
    // 先查它有几份备份，弹窗把后果写清楚，再点一次「删除」才真正删。
    Accounts.backupCount(name).then((cnt: number) => {
      const detail: string = cnt > 0
        ? ('该账号名下的 ' + cnt + ' 份备份会被一起删除，')
        : '该账号名下目前没有备份，';
      this.getUIContext().getPromptAction().showDialog({
        title: '删除账号「' + name + '」？',
        message: '⚠ 此操作不可恢复\n\n'
          + detail + '删除后 ' + name + ' 将无法再登录备份区，'
          + '已分享给它的钥匙也会失效。\n\n确认要删除吗？',
        buttons: [{ text: '取消', color: Theme.text2 }, { text: '删除', color: Theme.danger }]
      }).then((r: promptAction.ShowDialogSuccessResponse) => {
        if (r.index === 1) {
          Accounts.del(name, me).then(() => {
            this.resultPill('已删除 ' + name + '（含 ' + cnt + ' 份备份）', true, 5000);
            this.log('[acct] 删除账号 ' + name + '，连带 ' + cnt + ' 份备份');
            this.openAcctAdmin();
            this.refreshBkList();
          }).catch((e: Error) => {
            this.resultPill('删除失败：' + e.message, false, 6000);
          });
        }
      }).catch(() => {});
    }).catch(() => {
      // 查份数失败也别挡住删除，但把话说重一点
      this.getUIContext().getPromptAction().showDialog({
        title: '删除账号「' + name + '」？',
        message: '⚠ 此操作不可恢复：该账号名下的所有备份会被一起删除，删除后无法登录。',
        buttons: [{ text: '取消', color: Theme.text2 }, { text: '删除', color: Theme.danger }]
      }).then((r: promptAction.ShowDialogSuccessResponse) => {
        if (r.index === 1) {
          Accounts.del(name, me).then(() => {
            this.resultPill('已删除 ' + name, true);
            this.openAcctAdmin();
            this.refreshBkList();
          }).catch((e: Error) => {
            this.resultPill('删除失败：' + e.message, false, 6000);
          });
        }
      }).catch(() => {});
    });
  }

  private acctPromote(name: string): void {
    const me: string = this.bkAcct();
    Accounts.promote(name, me).then(() => {
      this.toast(name + ' 已升级为管理员');
      this.openAcctAdmin();          // 面板列表重读
      this.refreshBkList();          // 备份列表也重读（权限变了影响可见范围）
      this.log('[acct] ' + name + ' 升级为管理员（列表已刷新）');
    }).catch((e: Error) => {
      this.resultPill('升级失败：' + e.message, false, 6000);
    });
  }

  /** 退出备份登录：只清备份区账号，主账号/设备身份/钥匙/蓝牙都不动 */
  private doBkLogout(): void {
    Store.setStr('bkRole', '');      // 退出后不再带管理员视角
    Store.setStr('bkLogged', '');
    Store.setStr('bkVerifiedLabel', '');
    Store.setStr('bkAccount', '');
    Store.setStr('bkPassCacheEnc', '');
    this.bkUnlocked = false;
    this.bkVerified = '';
    this.bkPass = '';
    this.bkList = [];
    this.bkListMsg = '已退出备份登录（下次用「备份名 + 口令」重新登录）';
    this.clearShareState('退出备份登录');   // 分享栏跟着清空，不能留着上个账号的
    this.toast('已退出备份登录');
    this.log('[backup] 退出备份登录（主账号与设备身份未动）');
  }

  private bkAcct(): string {
    // ★【2026-10-28 23:0x】用户要求：备份区的登录是和账号区分开的独立登录，
    // 只认「登录备份」解出来的账号，不跟主登录 phone 联动。
    return Store.str('bkAccount', '');
  }

  /** 拉取服务器上的备份列表 */
  private async refreshBkList(): Promise<void> {
    if (!this.bkUnlocked) {
      this.bkListMsg = '先登录备份才能查看';
      return;
    }
    this.bkListMsg = '读取中…';
    try {
      const list = await Backup.listBackups(this.bkHost(),
        (m: string) => this.log('[backup] ' + m));
      // 【2026-10-28 15:0x】用户要求：每个账号的备份互相独立，只显示自己账号下的。
      // 匹配依据：备份旁注的 phone 或 userName 与当前登录账号相同（两者都有一个对上就算）。
      const acct: string = this.bkAcct();
      // ★【2026-10-29 00:3x 用户明确】这个页面**任何角色都只显示自己这份备份**；
      // 管理员的权力只在「管理备份名」面板里体现（添加/删除/升级），不在这里看别人的备份。
      const mine: BackupMeta[] = [];
      if (acct.length > 0) {
        for (let i = 0; i < list.length; i++) {
          const m = list[i];
          if (m.name === acct || (m.label !== undefined && m.label === acct)) {
            mine.push(m);
          }
        }
      }
      const hidden = list.length - mine.length;
      this.bkList = mine;
      this.bkListMsg = acct.length === 0
        ? '还没有登录备份：先用「备份名 + 口令」登录'
        : (mine.length === 0
          ? ('账号 ' + acct + ' 还没有备份' + (hidden > 0 ? '（其它账号的 ' + hidden + ' 份已隐藏）' : ''))
          : ('账号 ' + acct + ' 共 ' + mine.length + ' 份备份'
            + (hidden > 0 ? '（其它账号的 ' + hidden + ' 份已隐藏）' : '')));
      this.log('[backup] 列表 ' + list.length + ' 份');
    } catch (e) {
      this.bkListMsg = '读取列表失败: ' + (e as Error).message;
      this.log('[backup] 列表失败: ' + (e as Error).message);
    }
  }

  /**
   * 登录后自动确定 VIN。
   *
   * 之前 VIN 靠云端车况回填或沿用上次的值；换账号/换车（比如哪吒 S）时会拿错 VIN
   * → ownerKeyRequest 报 110405「userName 和 VIN 不具备车主关系」。
   * 现在登录成功即拉 listBindVehicle，优先 isCurrent、否则第一台，落库并打印车型。
   */
  private async autoPickVin(): Promise<void> {
    if (this.token.length === 0) {
      return;
    }
    const serial = this.serialNo();
    const r = await Provision.listVehicles(this.token, serial);
    this.log('[车] 车辆列表 → ' + r.code + ' ' + r.message);
    if (!r.ok) {
      return;
    }
    const list: VehicleLite[] = Provision.parseVehicles(r.data);
    if (list.length === 0) {
      this.log('[车] 这个账号下没有绑定的车（可能未实名或未绑定）');
      return;
    }
    let pick: VehicleLite = list[0];
    for (let i = 0; i < list.length; i++) {
      if (list[i].isCurrent) {
        pick = list[i];
        break;
      }
    }
    let inList = false;
    for (let i = 0; i < list.length; i++) {
      if (list[i].vin === this.vin) {
        inList = true;
      }
    }
    if (!inList || this.vin.length === 0) {
      this.log('[车] 当前 VIN「' + this.vin + '」不在绑定列表 → 自动切到 '
        + pick.seriesName + '（' + pick.modelCode + '）VIN=' + pick.vin);
      this.vin = pick.vin;
      Store.setStr('vin', pick.vin);
    } else {
      this.log('[车] 当前 VIN 有效：' + this.vin);
    }
    // 【2026-10-27】顶栏标题按识别到的车型显示（seriesName 形如「L系」→「哪吒L」）
    this.permConfig = pick.permissionConfig;
    this.log('[车] permissionConfig ' + (pick.permissionConfig.length > 0
      ? '= ' + pick.permissionConfig.substring(0, 60) : '为空（分享钥匙时会用空串）'));
    this.carTitle = this.friendlyCarName(pick.seriesName, pick.modelCode);
    Store.setStr('carTitle', this.carTitle);
    this.log('[车] 顶栏标题 → ' + this.carTitle + '（seriesName=' + pick.seriesName
      + ' modelCode=' + pick.modelCode + '）');
    // 【2026-10-27】蓝牙能不能用看 bleProtocol，不看 blePattern：
    //   官方 ControlUtilKt：OMEGA=TBOE / PEPS / PKI / PKI_JIT 都带蓝牙；
    //   blePattern 只是服务端权限位，副号(被分享账号)常见 false，
    //   但车端白名单里有钥匙照样能解锁（实测每天在用）。
    const bleByProto = this.bleProtoSupported(pick.bleProtocol);
    const bleOk = bleByProto || pick.blePattern;
    this.vehModel = pick.seriesName + ' · ' + pick.modelCode + (bleOk ? ' · 蓝牙支持' : ' · 仅云端');
    this.log('[车] 车型 ' + pick.modelCode + '（' + pick.seriesName + '）· 蓝牙钥匙 '
      + (bleOk ? '支持' : '不支持') + ' · 协议 '
      + (pick.bleProtocol.length > 0 ? pick.bleProtocol : '?')
      + ' · blePattern=' + pick.blePattern + ' · 共 ' + list.length + ' 台');
    if (bleByProto && !pick.blePattern) {
      this.log('[车] blePattern=false 但协议是 ' + pick.bleProtocol
        + ' → 蓝牙照常可用（那个标记只是服务端权限位）');
    } else if (!bleOk) {
      this.log('[车] 这台车没有蓝牙通道（协议为空/未知），只能用云端车控/车况');
    }
  }

  /** 恢复后把内存状态重新读一遍 */
  private reloadIdentity(): void {
    this.phone = Store.str('phone', '');
    this.vin = Store.str('vin', '');
    this.token = Store.str('token', '');
    this.userName = Store.str('userName', '');
    const savedKey = Store.str('keyData', '');
    if (savedKey.length > 0) {
      try {
        const kd = parseKeyData(savedKey);
        this.keyData = kd;
        this.keyIssued = true;
        this.keyInfo = 'keyID=' + kd.keyID + ' · ver=' + kd.keyVersion;
      } catch (e) {
        this.log('[backup] 恢复的钥匙解析失败: ' + (e as Error).message);
      }
    }
  }

  /** 只取数值部分（去掉单位/百分号） */
  private carNum(i: number): string {
    const v = this.carPart(i);
    const sp = v.indexOf(' ');
    const t = sp > 0 ? v.substring(0, sp) : v;
    return t.replace('%', '');
  }
  /** 车端 HZ_CHARGE_STATE：1 慢充 / 2 快充 / 4 边充边加热 都算在充电（3 加热、5 保温不算） */
  private chgStateOn(st: number): boolean {
    return st === 1 || st === 2 || st === 4;
  }

  /**
   * 【2026-11-15 19:0x 用户实测：开空调后显示「充电中 0.45kW」】
   * 车机在线且明确说充电枪没插 → 不可能在充电。空调吃电时车端
   * EV_BATTERY_INSTANTANEOUS_CHARGE_RATE 会给出 0.4~0.5 这类小值，
   * 旧逻辑按「功率>0.4kW 就算充电」把它当成了充电功率。
   */
  private gunSaysNotCharging(): boolean {
    const c = this.ct;
    if (c === null || !c.ok) {
      return false;
    }
    if (c.chgGun) {
      return false;
    }
    // 【2026-11-21 11:0x 修「充电提醒反复跳动」】实测 52% 慢充中，车端同时报
    // charge.state=1 / charging=true / gun=false —— gun 位在充电时并不可靠。
    // 车端自己都说 charging=true，就以它为准，不用 gun 位否决。
    if (c.chgOn) {
      return false;
    }
    // 【b6072】充电中仍收到「充电结束」：车端 charge 字段自相矛盾——
    //   state=1（充电中）但 charging=false、gun 未知。旧逻辑把 gun=false 当「没插枪」，
    //   于是每 20 秒「未充电 → 清空」一次，蓝牙那边又说充电中 → 开始/结束提示音来回响。
    //   规则：state=1 或 gun 未知（-1）都不许拿枪位否决充电。
    if (this.chgStateOn(c.chgState)) {
      return false;
    }
    if (!c.gunKnown) {
      return false;
    }
    return true;
  }

  /** 车锁两态：0 关 / 1 开 / 2 未知（靠 lockKnown 判断这次有没有真实数据） */
  private lockStateNum(): number {
    if (!this.lockKnown) {
      return 2;
    }
    return this.lockOpen ? 1 : 0;
  }

  /** 后备箱两态：拿到过车况才认为"关"可信，否则未知 */
  private trunkStateNum(): number {
    if (this.carInfo.length === 0 && !this.lockKnown) {
      return 2;
    }
    return this.trunkOpen ? 1 : 0;
  }

  /** 当前车速数值（车况页「车速」指标的动效开关：>0 就让图标转起来） */
  private carSpeedNum(): number {
    const n = Number(this.carNum(2));
    return isNaN(n) ? 0 : n;
  }

  /** 电量进度条宽度 */
  private socWidth(): string {
    const v = this.socPct < 0 ? 0 : (this.socPct > 100 ? 100 : this.socPct);
    return v + '%';
  }

  /** 电量配色：充足绿 / 偏低橙 / 危险红 */
  private socColor(): string {
    if (this.socPct < 0) {
      return Theme.text3;
    }
    if (this.socPct >= 50) {
      return Theme.ok;
    }
    if (this.socPct >= 20) {
      return Theme.warn;
    }
    return Theme.danger;
  }

  /**
   * 在云端车况 JSON 里任意层级找某个字段（找到返回值，找不到 null）
   *
   * 【2026-10-24 08:3x 修正】原来是"只找两层"（root → 分组 → 字段），
   * 而车锁字段（lockStatus / carBoarLockStatus）在第三层，
   * 所以之前一直报"车况里没找到车锁字段"——云端其实一直有，是我们没找到。
   * 现在改成最多递归 5 层。
   */
  private findKeyDeep(json: string, key: string): string | null {
    let root: Record<string, Object>;
    try {
      root = JSON.parse(json) as Record<string, Object>;
    } catch (e) {
      return null;
    }
    return Index.searchKey(root, key, 0);
  }

  /** 递归查找：广度优先不管，深度优先，命中即返回 */
  private static searchKey(node: Record<string, Object>, key: string, depth: number): string | null {
    if (depth > 5) {
      return null;
    }
    const ks = Object.keys(node);
    for (let i = 0; i < ks.length; i++) {
      if (ks[i] === key) {
        const v = node[ks[i]];
        if (v !== undefined && v !== null) {
          return String(v);
        }
      }
    }
    for (let i = 0; i < ks.length; i++) {
      const v = node[ks[i]];
      let gs = '';
      try {
        gs = JSON.stringify(v);
      } catch (e) {
        gs = '';
      }
      if (gs.length > 1 && gs.startsWith('{')) {
        const r = Index.searchKey(v as Record<string, Object>, key, depth + 1);
        if (r !== null) {
          return r;
        }
      }
    }
    return null;
  }

  /** 从 carInfo（'电量 47% · 里程 183840 · 车速 0 …'）里取第 i 项的值，去掉中文标签 */
  private carPart(i: number): string {
    const parts = this.carInfo.split(' · ');
    if (i >= parts.length) {
      return '—';
    }
    const p = parts[i];
    const sp = p.indexOf(' ');
    const v = sp > 0 ? p.substring(sp + 1) : p;
    if (p.startsWith('里程 ')) {
      const n = Number(v);
      // 云端里程单位 0.1km（与车端同值 183840 实测吻合）
      return isNaN(n) ? v : (n / 10).toFixed(0) + ' km';
    }
    return v;
  }

  private headConnOk(): boolean {
    return this.unlockState === 'armed' || this.connState.indexOf('已连接') === 0;
  }

  /**
   * 顶部胶囊提示。
   *   autoHideMs > 0 → 到时间自动收起；0 → 常驻直到被下一条顶掉
   * 同时发一条同 id 的系统通知（App 在后台时也能在屏幕顶部看到）。
   */
  private showTopPill(text: string, ok: boolean, autoHideMs: number, fail: boolean = false): void {
    const isNew = !this.topPillVisible;
    this.topPillEpoch++;
    const epoch = this.topPillEpoch;
    this.topPillText = text;
    this.topPillOk = ok;
    this.topPillFail = fail;
    this.topPillRing = ok && !fail;
    this.topPillVisible = true;
    if (isNew) {
      // 首次出现：从中间收拢状态展开（灵动岛那种"弹出来"的感觉）
      this.topPillScale = 0.72;
      this.topPillOpacity = 0;
      animateTo({ duration: 260, curve: Curve.Friction }, () => {
        this.topPillScale = 1;
        this.topPillOpacity = 1;
      });
    } else {
      // 被下一条顶掉：横向轻轻回弹一下，提示内容换了
      animateTo({ duration: 140, curve: Curve.Friction }, () => {
        this.topPillBounce = 1.06;
      });
      animateTo({ duration: 220, delay: 140, curve: Curve.Friction }, () => {
        this.topPillBounce = 1;
      });
    }
    if (this.topPillTimer >= 0) {
      clearTimeout(this.topPillTimer);
      this.topPillTimer = -1;
    }
    this.topPillShownAt = Date.now();   // 看门狗的时间基准
    // 不管是常驻还是限时，都设一个「最长寿命」兜底 —— 这样胶囊绝不会一直挂在顶部
    const life = autoHideMs > 0 ? Math.min(autoHideMs, Index.PILL_MAX_MS) : Index.PILL_MAX_MS;
    this.topPillTimer = setTimeout(() => {
      if (epoch !== this.topPillEpoch) {
        return;                    // 已经被更新的胶囊顶掉了，旧 timer 不许动手
      }
      animateTo({ duration: 240, curve: Curve.EaseIn }, () => {
        this.topPillScale = 0.8;
        this.topPillOpacity = 0;
      });
      setTimeout(() => {
        if (epoch !== this.topPillEpoch) {
          return;
        }
        this.topPillVisible = false;
        this.topPillBounce = 1;
        this.topPillShownAt = 0;
        this.log('[pill] 到点收起：' + text);
      }, 240);
      this.topPillTimer = -1;
      Notify.clear().catch((e: Error) => this.log('[notify] ' + e.message));
    }, life) as number;
    this.log('[pill] ' + text);
  }

  /**
   * 【2026-11-08 11:0x 用户要求】功能的执行成功/失败提示不再用系统 toast，
   * 统一用 App 自己的顶部胶囊（鸿蒙风格的半透明实底 + 模糊 + 状态点）。
   *   ok=true  → 绿点「绿灯」成功
   *   ok=false → 橙点 失败（带原因）
   * 同时仍然写一行日志，方便上传日志后复盘。
   */
  /**
   * 车况数据来源：蓝牙优先、云端兜底。返回 [来源, 颜色, 说明]。
   * 判定：蓝牙车况 90 秒内到过 → 蓝牙；否则看云端最近一次成功时间 → 云端；都没有 → 无数据。
   */
  /** 距今多久（秒级文案，配合每秒 tick 实时走动） */
  private agoText(atMs: number): string {
    // 读 srcTick 建立依赖，否则文本不会跟着时间刷新
    if (this.srcTick < 0 || atMs <= 0) {
      return '—';
    }
    const sec = Math.max(0, Math.floor((Date.now() - atMs) / 1000));
    if (sec < 60) {
      return sec + ' 秒前';
    }
    if (sec < 3600) {
      const m = Math.floor(sec / 60);
      const s2 = sec % 60;
      return s2 === 0 ? (m + ' 分钟前') : (m + ' 分 ' + s2 + ' 秒前');
    }
    return Math.floor(sec / 3600) + ' 小时前';
  }

  private resultPill(text: string, ok: boolean, ms: number = 4000): void {
    this.log('[pill] ' + (ok ? '成功' : '失败') + ' · ' + text);
    this.showTopPill(text, ok, ms, !ok);
  }

  /**
   * 胶囊看门狗（2 秒一次的 tick 里调用）
   *
   * 【2026-11-07 20:1x】用户反馈"有时候弹窗不会自己关掉"。
   * 根因是胶囊靠 setTimeout 收起，而 App 退后台/系统省电时 JS 定时器会被冻结或延后，
   * 冻结期间的到点回调不执行 → 胶囊（以及它对应的常驻通知）就一直挂着。
   * 这里用「出现时刻 + 系统时间」独立判一次，超寿命一律强收，不依赖定时器是否跑过。
   */
  /**
   * 充电脉冲：只有充电中才跑定时器，0.9 秒翻一次相位；不充电就停掉（省电）。
   * 【2026-11-08 08:4x】用户要求「充电时车模型要有明显的充电提示」。
   */
  /**
   * 充电剩余时间估算。
   *
   * 【2026-11-08 08:5x】为什么是「估算」而不是真值：
   *   · 车机 VHAL 有两个准确字段 HZ_PWRSYS_BMS_AC_CHARGE_REMAIN_TIME(0x2140061a)
   *     和 HZ_PWRSYS_BMS_DC_CHARGE_REMAIN_TIME(0x2140061b)，但那是车机侧属性，
   *     手机 App 读不到（要经车机通道中转），官方手机 App 里也完全没有这个显示。
   *   · 这里用「SOC 变化率」外推：攒到至少 10 分钟、且 SOC 真的涨过的两笔样本后，
   *     剩余时间 = (100 - 当前SOC) / 每小时涨的百分比。
   *   · 电量是用「%」整数上报的，所以样本间隔越短误差越大 —— 界面上一律标「估算」。
   */
  /**
   * 拉车机真值（剩余充电时间）。
   * 车机在线时这是准确值；不在线/没装 carprop 就返回 ok=false，界面自动退回估算。
   */
  /**
   * 车机真值是否足以否掉"充电中"。
   * 【2026-11-08 17:0x】只用真值 chargeState 不可靠：这台车 VHAL 的 HZ_CHARGE_STATE
   * 语义没定死（实测充电时也可能是 0）。所以要求"真值说没充 + 功率只有残值水平"两条同时成立，
   * 才敢把界面改成未充电；功率 2.7kW 这种明显在充的情况真值说什么都不采纳。
   */
  /** 卡片上那行充电文案：不充电返回空串（卡片整块不显示） */
  private cardChgText(): string {
    if (!this.chargingOn) {
      return '';
    }
    const soc = this.socPct >= 0 ? (String(this.socPct) + '%') : '';
    let power = '';
    if (this.chgPower.length > 0 && this.chgPower.indexOf('—') < 0) {
      power = this.chgPower + 'kW';
    }
    const parts: string[] = [];
    if (soc.length > 0) {
      parts.push(soc);
    }
    if (power.length > 0) {
      parts.push(power);
    }
    return parts.join(' · ');
  }

  /**
   * 充电中 → 状态栏常驻通知（不充电就彻底收掉）。
   * 【2026-11-08 19:0x】用户要求"没充电时要隐藏"，所以离开充电状态必须 cancel，不能留着。
   */
  /** 车机实时数据是否可用：拉取成功，且最新样本在 2 分钟内 */
  /** 【2026-11-21 13:2x 用户定调】真值能用就别显示云端：
   *  车机真值（carpd 的 /car/status）新鲜 + 带充电字段，就算"可用"；
   *  与 /neta/charge/live 那条老通道互为补充，不再让它一抖动就把来源标签打成"云端"。 */
  private chgTruthUsable(): boolean {
    if (this.ct === null || !this.ct.ok || !this.ctFresh()) {
      return false;
    }
    return this.ct.chgOn || this.ct.chgKw >= 0 || this.ct.chgAcRemain > 0;
  }

  private chgLiveUsable(): boolean {
    return this.chgLiveOk && this.chgLiveAt > 0 && (Date.now() - this.chgLiveAt < 120000);
  }

  /** 拉一次车机实时充电数据（NAS /neta/charge/live，响应约 1~2KB） */
  /** 实时充电通道是否已判定为不存在（404）—— 判定后不再轮询，省流量也避免旧值干扰 */
  private chgLiveDead: boolean = false;

  private async pollChgLive(): Promise<void> {
    if (this.chgLiveDead || this.chgLiveBusy) {
      return;
    }
    this.chgLiveBusy = true;
    this.chgLiveLastTry = Date.now();
    try {
      const url = 'https://neta.example.com:10845/neta/charge/live?limit=1';
      const req = http.createHttp();
      const opts: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 6000,
        readTimeout: 8000
      };
      const resp = await req.request(url, opts);
      req.destroy();
      if (resp.responseCode !== 200) {
        this.chgLiveOk = false;
        if (resp.responseCode === 404) {
          this.chgLiveDead = true;   // 通道不存在：彻底停掉，别再每 20 秒撞一次
          this.logOnce('chgLive404', '[chg] 实时充电通道已不存在（404）→ 停用，改用真值+云端');
        }
        this.applyChgSource('http ' + resp.responseCode);
      } else {
        const o = JSON.parse(resp.result as string) as Record<string, Object>;
        const fresh = (o['fresh_sec'] === undefined || o['fresh_sec'] === null) ? -1 : Number(o['fresh_sec']);
        const latest = o['latest'] as Record<string, Object>;
        const charging = o['charging'] === true;
        if (latest !== null && latest !== undefined) {
          this.chgLiveAt = Number(latest['timestamp']);
          this.chgLiveSoc = Number(latest['soc']);
          const kw = latest['power_kw'];
          this.chgLiveKw = (kw === null || kw === undefined) ? '' : Number(kw).toFixed(2);
          const acR = latest['ac_remain_min'];
          const dcR = latest['dc_remain_min'];
          const r = (dcR !== null && dcR !== undefined && Number(dcR) > 0) ? Number(dcR)
            : ((acR === null || acR === undefined) ? 0 : Number(acR));
          this.chgLiveRemainMin = r;
        }
        // 数据太旧（NAS 拉不到车机 / 车机离线）也算不可用，让位给云端
        this.chgLiveOk = (fresh >= 0 && fresh <= 120);
        this.chgLiveOn = charging;
        this.applyChgSource(fresh < 0 ? '无样本' : ('延迟 ' + fresh + ' 秒'));
      }
    } catch (e) {
      this.chgLiveOk = false;
      this.applyChgSource('异常 ' + (e as Error).message);
    } finally {
      this.chgLiveBusy = false;
    }
  }

  /** 剩余分钟 → 完成时刻文案（今天 02:00 / 明天 02:00） */
  /** 充电电压：车机真值（VHAL 实算）× 优先，取不到才用云端原值 */
  private chgVoltShow(): string {
    if (this.ct !== null && this.ct.ok && this.ctFresh() && this.ct.chgVoltV > 50) {
      return this.ct.chgVoltV.toFixed(1) + ' V';
    }
    return this.chgVolt.length > 0 ? (this.chgVolt + '（单位待定）') : '—';
  }

  private chgAmpShow(): string {
    if (this.ct !== null && this.ct.ok && this.ctFresh() && this.ct.chgAmpA >= 0) {
      return this.ct.chgAmpA.toFixed(1) + ' A';
    }
    return this.chgAmp.length > 0 ? (this.chgAmp + ' A') : '—';
  }

  /** 统一成「约 HH:MM 充满 · 预计还需 X 小时 Y 分（来源）」 */
  private remainLineText(totalMin: number, label: string): string {
    if (totalMin <= 0) {
      return '';
    }
    const eta = this.etaText(totalMin);
    const dur = totalMin < 60 ? (totalMin + ' 分钟')
      : (Math.floor(totalMin / 60) + ' 小时 ' + (totalMin % 60) + ' 分');
    const head = eta.length > 0 ? ('约 ' + eta + ' 充满 · ') : '';
    // 文案压短，避免在「预计剩余」那行折成两行
    const short = label.replace(' · 车机真值', '').replace('车机离线 · 估算', '估算');
    return head + dur + (short.length > 0 ? ('（' + short + '）') : '');
  }

  private etaText(min: number): string {
    if (min <= 0) {
      return '';
    }
    const d = new Date(Date.now() + min * 60000);
    const hh = d.getHours() < 10 ? ('0' + d.getHours()) : String(d.getHours());
    const mm = d.getMinutes() < 10 ? ('0' + d.getMinutes()) : String(d.getMinutes());
    const now = new Date();
    const sameDay = d.getFullYear() === now.getFullYear() && d.getMonth() === now.getMonth()
      && d.getDate() === now.getDate();
    const tomorrow = new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1);
    const isTomorrow = d.getFullYear() === tomorrow.getFullYear() && d.getMonth() === tomorrow.getMonth()
      && d.getDate() === tomorrow.getDate();
    const day = sameDay ? '' : (isTomorrow ? '明天 ' : (String(d.getMonth() + 1) + '/' + String(d.getDate()) + ' '));
    return day + hh + ':' + mm;
  }

  /**
   * 源优先级裁决：车机实时数据可用 → 用它（充电状态 / 电量 / 功率 / 剩余时间 全用它）；
   * 不可用 → 不动云端判定的结果（chargingOn 保留云端值）。
   */
  private applyChgSource(why: string): void {
    // 枪没插就别谈充电（见 gunSaysNotCharging 注释）
    if (this.gunSaysNotCharging()) {
      if (this.chargingOn) {
        const cg = this.ct;
        this.log('[chg] 车机真值：充电枪明确未插（枪=' + (cg !== null ? String(cg.chgGun) : '?')
          + ' 状态=' + (cg !== null ? cg.chgState : -1) + '）→ 强制未充电（' + why + '）');
        this.chargingOn = false;
        this.applyChgPower('');
      }
      this.chgSrc = '车机';
      return;
    }
    const truthOk = this.chgTruthUsable();
    if (truthOk) {
      this.chgTruthOkAt = Date.now();
    }
    // 【2026-11-21 15:4x 用户反馈"还在反转"】
    // 根因：实时通道（/neta/charge/live）在公网是 404，数据早就停了，
    // 但它的旧值仍然被判成"可用"，于是每 60 秒用它（未充电）把真值的"充电中"覆盖掉。
    // 现在必须"实时通道新鲜"才允许它说话；只有真值可用时，以真值的 chgOn 为准。
    const liveFresh = this.chgLiveUsable();
    const usable = liveFresh || truthOk;
    const prev = this.chargingOn;
    if (usable) {
      this.chgSrc = '车机';
      const onNow = liveFresh ? this.chgLiveOn
        : (this.ct !== null ? this.ct.chgOn : this.chargingOn);
      if (onNow !== this.chargingOn) {
        this.log('[chg] 充电状态判定 → ' + (onNow ? '充电中' : '未充电')
          + '（' + why + '，来源=' + (liveFresh ? '实时' : '真值') + '）');
        this.chargingOn = onNow;
      }
      if (liveFresh && this.chgLiveSoc > 0) {
        this.socPct = Math.round(this.chgLiveSoc * 10) / 10;
      }
      if (liveFresh && this.chgLiveKw.length > 0) {
        this.applyChgPower(this.chgLiveKw);
      }
      // 剩余时长：优先实时通道，其次 carpd 真值里的 acRemain（分钟）
      const remainMin = this.chgLiveRemainMin > 0 ? this.chgLiveRemainMin
        : (truthOk && this.ct !== null && this.ct.chgAcRemain > 0 ? this.ct.chgAcRemain : -1);
      if (remainMin > 0) {
        this.chgStickyMin = remainMin;
        this.chgStickyAt = Date.now();
        this.chgRemainText = this.remainLineText(remainMin, '车机');
        this.chgRemainSrc = 'live';
        this.chgStickySeen = true;
        this.chgRemainAt = Date.now();
      } else if (this.chgStickyMin > 0 && Date.now() - this.chgStickyAt < 30 * 60 * 1000) {
        // 车端这一轮没报剩余时间（-1）：沿用上次的车端值本地递减，绝不用估算把它顶掉。
        const el = Math.floor((Date.now() - this.chgStickyAt) / 60000);
        const left = this.chgStickyMin - el;
        if (left >= 1) {
          this.chgRemainText = this.remainLineText(left, '车机');
          this.chgRemainSrc = 'live';
          this.chgRemainAt = Date.now();
        } else {
          // 车端那点数剩下的时间已经数到 0，但电还没满（车端 acRemain 偏小）：
          // 交还给估算，别在界面上挂一个「还需 1 分钟」二十分钟。
          this.chgStickyMin = -1;
          this.chgStickyAt = 0;
          this.chgRemainSrc = '';
        }
      }
      this.chgLiveWasUsable = true;
    } else {
      // 真值刚失效 2 分钟内不急着把标签改成"云端"——车端字段本来就是间歇性缺数据，
      // 来回切会让界面文字闪（用户明确不要"真值能用时显示云端"）。
      if (Date.now() - this.chgTruthOkAt > 120000) {
        this.chgSrc = '云端';
      }
      if (this.chgLiveWasUsable) {
        // ★ 2026-11-14 04:24 实测：车机数据过期后回落云端，但「约 03:44 充满 · 还需 3 小时 28 分（车机）」
        // 这段车机来源的文案没清 → 通知里出现「74%（云端旧值）+ 车机文案」自相矛盾。
        // 回落时清掉它，让云端/估算那条通道重新填，宁可不显示也不显示错的。
        this.log('[chg] 车机数据已过期（' + why + '）→ 回落云端，清掉车机来源的剩余时间文案');
        this.chgRemainText = '';
        this.chgRemainSrc = '';
        this.chgLiveWasUsable = false;
      }
      if (prev !== this.chargingOn) {
        this.log('[chg] 车机数据不可用（' + why + '）→ 充电状态改由云端判定');
      }
    }
    this.syncChgNotification();
  }

  /** 充满只响一次（落盘去重）：车端/云端谁先到 99.5% 都走这里 */
  private notifyFullOnce(): void {
    if (this.chgFullSent || this.socPct < 99.5 || !this.chgSeenBelowFull) {
      return;
    }
    this.chgFullSent = true;
    Store.setStr('chgFullSent', '1');
    const socNow = String(this.socPct) + '%';
    Notify.chargingFull(socNow, '电量 ' + socNow + ' · 可以拔枪了')
      .catch((e: Error) => this.log('[notif] 充满通知失败: ' + e.message));
    this.log('[notif] 已充满 → 发提示音（本次充电唯一一次）');
  }

  private syncChgNotification(): void {
    if (this.socPct >= 0 && this.socPct < 99.5) {
      this.chgSeenBelowFull = true;
    }
    // 【提示音收敛】只有「开始 / 结束」这两次跳变发有声音的通知；
    // 进行中的进度刷新走静默通道（原来每 60 秒 publish 一次，用的还是有声音的通道 → 一直响）
    const socNow = this.socPct >= 0 ? (String(this.socPct) + '%') : '—';
    // 【2026-11-21 11:0x】状态必须稳 15 秒才算「真的开始/结束」：
    // 传感器抖动、双源打架都会让 chargingOn 秒级翻动，直接发提示音就是"一直响"。
    if (this.chargingOn !== this.chgPrevOn) {
      const nowFlip = Date.now();
      if (this.chgFlipOn !== this.chargingOn) {
        // 候选状态换了 → 重新计时，什么都不发（抖动期间就是不响）
        this.chgFlipOn = this.chargingOn;
        this.chgFlipAt = nowFlip;
        return;
      }
      if (nowFlip - this.chgFlipAt < 15000) {
        // 候选出现了但还没稳住 15 秒 → 继续等，常驻通知也先别动
        return;
      }
      // 每轮「开始充电」重置充满提示标记，保证每次充电只响一次「已充满」
      if (this.chargingOn) {
        this.chgFullSent = false;
        this.chgSeenBelowFull = false;
        Store.setStr('chgFullSent', '0');
      }
      // 稳住 15 秒 → 认下来，发这一次提示音（并把状态持久化，重启后不再重放）
      this.chgPrevOn = this.chargingOn;
      Store.setStr('chgPrevOn', this.chargingOn ? '1' : '0');
      let evDetail = '';
      if (this.chargingOn && this.chgPower.length > 0 && this.chgPower.indexOf('—') < 0) {
        evDetail = '功率 ' + this.chgPower + ' kW';
      }
      if (this.socPct >= 99.5) {
        // 满电时的状态翻转只是「枪还插着」的表现，不再响开始/结束
        this.log('[notif] 满电状态翻转（' + (this.chargingOn ? '充电中' : '未充电') + '）→ 不发声');
      } else {
        Notify.chargingEvent(this.chargingOn, socNow, evDetail)
          .catch((e: Error) => this.log('[notif] 充电事件通知失败: ' + e.message));
        this.log('[notif] 充电' + (this.chargingOn ? '开始' : '结束') + ' → 发提示音');
      }
    }
    // 【2026-11-21 19:3x 用户要求】充满也响一声：每次充电只响一次，重启不重放
    if (this.chargingOn && this.socPct >= 99.5) {
      this.notifyFullOnce();
    }
    if (this.chgPrevOn) {
      const now = Date.now();
      if (!this.chgNotifOn || now - this.chgNotifAt > 60000) {
        this.chgNotifOn = true;
        this.chgNotifAt = now;
        const soc = this.socPct >= 0 ? (String(this.socPct) + '%') : '—';
        let detail = '';
        if (this.chgPower.length > 0 && this.chgPower.indexOf('—') < 0) {
          detail = '功率 ' + this.chgPower + ' kW';
        }
        // 【2026-11-21 19:2x】SOC 到 100% 时剩余时长没有意义（旧值会一直算"约 19:19 充满 · 1 分钟"），
        // 直接写"已充满"，不再跟倒计时。
        const remainTxt = this.socPct >= 99.5 ? '已充满' : this.chgRemainText;
        if (remainTxt.length > 0) {
          detail = detail.length > 0 ? (detail + ' · ' + remainTxt) : remainTxt;
        }
        // 标注数据来源：车机（美式实时库）优先，云端兜底
        // 【2026-11-21 16:4x 审计】原来这里固定写 chgSrc（只要有车机真值就写"车机"），
        // 但剩余时间常常来自云端 powerChargeTime → 通知里明明是云端算的时间却标"车机"。
        // 改成按"剩余时间实际来源"标注，没有剩余时间时才回落到整体来源。
        const rl = this.chgRemainSrcLabel();
        detail = (detail.length > 0 ? (detail + ' · ') : '') + (rl.length > 0 ? rl : this.chgSrc);
        // 【2026-11-21 15:5x】"车机 1545秒前"是拿已停用的实时通道时间戳算的，纯属误导。
        // 改用真值自己的拉取时间（ct.at），拿不到就不写这个后缀（超过 5 分钟也不写）。
        if (this.chgSrc === '车机') {
          const truthAt = (this.ct !== null && this.ct.ok && this.ct.at > 0) ? this.ct.at : 0;
          if (truthAt > 0) {
            const ago = Math.round((Date.now() - truthAt) / 1000);
            if (ago <= 300) {
              detail = detail + ' ' + ago + '秒前';
            }
          }
        }
        if (this.socPct >= 98) {
          detail = detail.length > 0 ? ('已到 ' + soc + ' · ' + detail) : ('已到 ' + soc);
        }
        // 通知只保留文字（用户要的）：真进度条只有实况窗内容类型才给，字符条太土，去掉
        Notify.showCharging(soc, detail, this.socPct);
        this.log('[notif] 充电常驻通知：' + soc + ' ' + detail);
      }
    } else if (this.chgNotifOn) {
      this.chgNotifOn = false;
      this.chgNotifAt = 0;
      Notify.clearCharging();
      this.log('[notif] 已停止充电 → 收掉常驻通知');
    }
  }

  /** 【2026-11-21 13:3x 用户反馈「正在采集和时间来回跳」】
   *  剩余时间做成"粘滞"：任何一次拿到有效值就记住 15 分钟，期间各条通道没数据也不清空，
   *  只有真正停止充电、或超过 15 分钟仍无新值时，才回到占位文案。 */
  private chgRemainAt: number = 0;
  private chgStickySeen: boolean = false;

  /** 拿到有效剩余分钟：记住 + 更新文案（带 ETA 和来源标签） */
 
  /** 没数据时别急着写占位：15 分钟内有值就保持原样 */
  private keepRemainOr(placeholder: string): void {
    const fresh = this.chgStickySeen && Date.now() - this.chgRemainAt < 15 * 60 * 1000;
    if (!fresh) {
      this.chgRemainText = placeholder;
    }
  }

  /** 【2026-11-21 13:3x】充电功率防抖：车端常给 0，别把已有有效值覆盖成 0/空 */
  private chgPwAt: number = 0;

  private applyChgPower(v: string): void {
    const num = Number(v);
    const invalid = (v.length === 0) || !isFinite(num) || num <= 0.05;
    if (this.chargingOn && invalid && this.chgPower.length > 0
      && Date.now() - this.chgPwAt < 180000) {
      return;                        // 3 分钟内保住上一次有效值
    }
    this.chgPower = v;
    this.chgPwAt = Date.now();
  }

  /** 剩余时间文案的真实来源（truth=车机真值 / cloud=云端 / est=估算 / live|car=车机） */
  private chgRemainSrcLabel(): string {
    if (this.chgRemainSrc === 'truth' || this.chgRemainSrc === 'live' || this.chgRemainSrc === 'car') {
      return '车机';
    }
    if (this.chgRemainSrc === 'cloud') {
      return '云端';
    }
    if (this.chgRemainSrc === 'est') {
      return '估算';
    }
    return '';
  }

  /** 【2026-11-21 13:1x 用户定调】展示口径：车机真值优先，取不到才退回云端 */
  private acWindShow(): number {
    if (this.ct !== null && this.ct.ok && this.ctFresh() && this.ct.hvacBlower >= 0) {
      return this.ct.hvacBlower;
    }
    return this.acWind;
  }

  /** 空调开关：车机真值优先，取不到才用云端判定 */
  private acOnShow(): boolean {
    if (this.ct !== null && this.ct.ok && this.ctFresh()) {
      return this.ct.hvacPower === 1 || this.ct.hvacBlower > 0;
    }
    return this.acOnKnown;
  }

  private acTempShow(): number {
    if (this.ct !== null && this.ct.ok && this.ctFresh() && this.ct.hvacTempL > 0) {
      return this.ct.hvacTempL;
    }
    const v = Number(this.acTempSet.replace('℃', ''));
    return (this.acTempSet.length > 0 && !isNaN(v)) ? v : -1;
  }

  private acTempShowText(): string {
    const v = this.acTempShow();
    return v > 0 ? (v.toFixed(1) + '℃') : '';
  }

  /** 空调两源交叉校验：车机真值（carpd）vs 云端（airStatus/airWindLevel/airTemp） */
  private xcAt: number = 0;
  private xcLast: string = '';

  private crossCheckAc(): void {
    if (this.ct === null || !this.ct.ok || !this.ctFresh()) {
      return;                       // 只认新鲜的车机真值
    }
    if (this.vehAtMs <= 0 || Date.now() - this.vehAtMs > 10 * 60 * 1000) {
      return;                       // 云端超过 10 分钟就不比（会误报）
    }
    const carOn = this.ct.hvacPower === 1 || this.ct.hvacBlower > 0;
    const diffs: string[] = [];
    if (carOn !== this.acOnKnown) {
      diffs.push('开关 车机=' + (carOn ? '开' : '关') + ' 云端=' + (this.acOnKnown ? '开' : '关'));
    }
    if (this.ct.hvacBlower >= 0 && this.acWind >= 0 && this.ct.hvacBlower !== this.acWind) {
      diffs.push('风量 车机=' + this.ct.hvacBlower + ' 云端=' + this.acWind);
    }
    if (this.ct.hvacTempL > 0 && this.acTempSet.length > 0) {
      const cv = Number(this.acTempSet.replace('℃', ''));
      if (!isNaN(cv) && Math.abs(this.ct.hvacTempL - cv) > 0.55) {
        diffs.push('温度 车机=' + this.ct.hvacTempL + ' 云端=' + cv);
      }
    }
    if (diffs.length === 0) {
      return;
    }
    const sig = diffs.join('; ');
    if (sig === this.xcLast && Date.now() - this.xcAt < 5 * 60 * 1000) {
      return;                       // 同一差异 5 分钟内只记一条
    }
    this.xcLast = sig;
    this.xcAt = Date.now();
    this.log('[xc] 空调两源不一致（展示以车机真值为准）: ' + sig);
  }

  /**
   * 订阅 NAS 状态推送。
   * 两个地址互为备份：局域网 192.168.1.10、组网 10.0.0.1（手机在外也能连）
   */
  private startFeed(): void {
    if (this.feed !== null) {
      return;
    }
    const f = new LiveFeed();
    this.feed = f;
    // 手表亮屏/刚连上时会经 /ws 发 watch_wake：手机这边立刻踢一脚扫描，
    // 谁先连上车的钥匙模块就算谁的（车端只接受一条连接）。
    f.onWatchWake = () => {
      if (this.unlockEngine !== null) {
        this.unlockEngine.kick('手表叫醒');
      }
    };
    // 30 秒一次心跳：连着车就保持 on=1（服务器 90 秒没心跳当作断开，手表会自己接管）
    setInterval(() => {
      this.reportPhoneLink();
    }, 30000);
    // 【2026-11-21 14:3x 用户给的新入口】cjdt 这条公网域名整端口转到 2999，
    // 实测 wss 握手成功（/ws 返回 state 快照）→ 优先走它，局域网/组网地址留作备份。
    f.start(['wss://neta.example.com:10845/ws', 'ws://10.0.0.1:2998/', 'ws://192.168.1.10:2998/'],
      (groups: string) => {
        // 变化到了：立刻拉一次快照（比等下一个轮询点快）。
        // 推送本身只有 51 字节（轻量通知），这里再限一下节奏：2 秒内最多拉一次，
        // 避免车机状态高频变（充电中 SOC/功率每几秒一动）时把流量又吃回去。
        this.feedAliveAt = Date.now();
        if (Date.now() - this.lastFeedPull < 2000) {
          return;
        }
        this.lastFeedPull = Date.now();
        this.refreshLockTruth();
        this.refreshCarTruth().catch((e: Error) => this.log('[feed] ' + e.message));
      },
      () => {
        this.feedAliveAt = Date.now();
      },
      (m: string) => {
        this.log(m);
      });
  }

  private phoneLinkOn: boolean = false;
  private phoneLinkAt: number = 0;

  /** 把「手机是否连着车」报到 NAS：手表据此决定要不要给手机让位（车端只有一条连接） */
  private reportPhoneLink(): void {
    const eng = this.unlockEngine;
    if (eng === null) {
      return;
    }
    const on = eng.status().state === 'armed';
    const now = Date.now();
    // 5 秒一条：手表被让位时用它显示信号，30 秒太旧
    if (on === this.phoneLinkOn && now - this.phoneLinkAt < 5000) {
      return;
    }
    this.phoneLinkOn = on;
    this.phoneLinkAt = now;
    const req = http.createHttp();
    const myRssi = this.unlockRssi;
    req.request('https://neta.example.com:10845/phonelink?on=' + (on ? '1' : '0')
      + '&rssi=' + (myRssi < 0 ? myRssi : 0), {
      method: http.RequestMethod.GET,
      connectTimeout: 4000,
      readTimeout: 6000,
      addressFamily: http.AddressFamily.ONLY_V4
    }).then(() => {
      req.destroy();
    }).catch(() => {
      req.destroy();
    });
  }

  /** 推送通道是否可用（30 秒内有消息）。可用时轮询降频，不可用就保持原节奏 */
  private feedHealthy(): boolean {
    return this.feedAliveAt > 0 && Date.now() - this.feedAliveAt < 30000;
  }

  /** 记一次 SOC 样本（每 60 秒最多一条，只留 30 分钟） */
  /** 每 10 分钟打一条可解析的健康快照（NAS 采样器据此补 12V / 胎压趋势） */
  private lastHealthLogAt: number = 0;

  private noteHealthLog(): void {
    const now = Date.now();
    if (now - this.lastHealthLogAt < 600000) {
      return;
    }
    this.lastHealthLogAt = now;
    let t = '';
    if (this.tires.length >= 4) {
      t = this.tires.join('/');
    }
    this.log('[health] v12=' + (this.v12V > 0 ? String(this.v12V) : '')
      + ' soc=' + (this.socPct >= 0 ? String(this.socPct) : '')
      + ' tires=' + t
      + ' odo=' + (this.rangeTotal.length > 0 ? this.rangeTotal : '')
      + ' out=' + (this.outTemp.length > 0 ? this.outTemp : '')
      + ' chg=' + (this.chargingOn ? '1' : '0'));
  }

  private noteSocTrend(): void {
    this.noteHealthLog();
    if (this.socPct < 0) {
      return;
    }
    const now = Date.now();
    let lastTs = 0;
    if (this.socTrend.length > 0) {
      const p = this.socTrend[this.socTrend.length - 1].split('|');
      lastTs = Number(p[0]);
    }
    if (now - lastTs < 60000) {
      return;
    }
    this.socTrend.push(String(now) + '|' + String(this.socPct));
    while (this.socTrend.length > 0) {
      const p0 = this.socTrend[0].split('|');
      if (now - Number(p0[0]) > 1800000) {
        this.socTrend.shift();
      } else {
        break;
      }
    }
  }

  /**
   * 最近 10 分钟 SOC 涨过 → 真的在充电（比云端那个布尔值可靠得多）。
   * 窗口卡 10 分钟：停充后样本还留着，窗口太长会多显示十来分钟"充电中"。
   */
  private socRoseRecent(): boolean {
    const now = Date.now();
    const recent: number[] = [];
    for (let i = 0; i < this.socTrend.length; i++) {
      const p = this.socTrend[i].split('|');
      if (now - Number(p[0]) <= 600000) {
        recent.push(Number(p[1]));
      }
    }
    if (recent.length < 2) {
      return false;
    }
    return recent[recent.length - 1] > recent[0];
  }

  private truthVetoCharging(): boolean {
    // 【2026-11-08 17:3x 定标】日志实证：HZ_CHARGE_STATE 充电期间报 1（12:18~15:22 全是 1），
    // 停止后报 0（15:54 起全是 0）。所以「真值=0」就是可靠的反证，不需要再看功率（
    // 云端功率字段断电后常常直接没有值，之前挂功率条件导致判据永远不成立）。
    return this.chgTruthOffAt > 0 && (Date.now() - this.chgTruthOffAt) < 180000;
  }

  /** 当天日期键（本地时区），用于跨天判断 */
  private dayKey(): string {
    const d = new Date();
    return d.getFullYear() + '-' + ('0' + (d.getMonth() + 1)).slice(-2) + '-' + ('0' + d.getDate()).slice(-2);
  }

  /** 记一次「车机不可达」；同一天只在首次写一行，其余只累加 */
  private noteCarOffline(why: string): void {
    const today = this.dayKey();
    if (this.offDay !== today) {
      this.flushCarOffline();
      this.offDay = today;
    }
    if (this.offSince === 0) {
      this.offSince = Date.now();
      this.offCount++;
      this.offFirst = this.offFirst === 0 ? this.offSince : this.offFirst;
      if (this.offCount === 1) {
        this.log('[off] 车机离线（' + why + '）→ 今日开始累计，之后只写每日汇总');
      }
    }
    this.offLast = Date.now();
  }

  /** 车机恢复：结束当前这次离线，累加时长 */
  private noteCarOnline(): void {
    if (this.offSince > 0) {
      this.offMs += Date.now() - this.offSince;
      this.offSince = 0;
    }
  }

  /** 打印当天离线汇总（跨天或退出页面时调用） */
  private flushCarOffline(): void {
    if (this.offCount === 0) {
      return;
    }
    if (this.offSince > 0) {
      this.offMs += Date.now() - this.offSince;
      this.offSince = 0;
    }
    const f = new Date(this.offFirst);
    const l = new Date(this.offLast);
    const hm = (x: Date): string => ('0' + x.getHours()).slice(-2) + ':' + ('0' + x.getMinutes()).slice(-2);
    this.log('[off] ' + this.offDay + ' 车机离线 ' + this.offCount + ' 次，累计 '
      + Math.round(this.offMs / 60000) + ' 分钟（首次 ' + hm(f) + '，末次 ' + hm(l) + '）');
    this.offCount = 0;
    this.offMs = 0;
    this.offFirst = 0;
    this.offLast = 0;
  }

  /**
   * 【唤醒车辆 2026-11-15】云端 opr=19：把整车叫醒（约 45 秒进入远程稳定上电）。
   * 用途：车机下电后想用本地直写（例如开空调 0.2 秒生效），得先把车机叫起来。
   */
  private async wakeVehicle(): Promise<void> {
    if (this.wakeBusy) {
      return;
    }
    if (this.token.length === 0) {
      this.toast('请先登录');
      return;
    }
    this.wakeBusy = true;
    this.wakeText = '唤醒中…';
    this.log('[wake] 手动唤醒（opr=19）');
    try {
      await this.magicCmd(19, '', '车辆唤醒');
      const t0 = Date.now();
      let up = false;
      while (Date.now() - t0 < 90000) {
        await new Promise<void>((r) => setTimeout(() => r(), 3000));
        const st: CarTruth = await fetchCarTruth();
        if (st.ok) {
          this.ct = st;
          this.ctFail = 0;
          up = true;
          break;
        }
        this.wakeText = '等待上线 ' + Math.round((Date.now() - t0) / 1000) + 's';
      }
      if (up) {
        this.wakeText = '车机已上线';
        this.toast('车辆已唤醒，车机在线');
      } else {
        this.wakeText = '90 秒未见上线';
        this.toast('云端已受理，但车机 90 秒内没上线');
      }
    } catch (e) {
      this.wakeText = '唤醒失败';
      this.log('[wake] 异常: ' + (e as Error).message);
    } finally {
      this.wakeBusy = false;
      setTimeout(() => {
        if (!this.wakeBusy) {
          this.wakeText = '';
        }
      }, 5000);
    }
  }

  /** 【车端真值 2026-11-15】2 秒拉一次 /car/status；失败 5 次后降到 10 秒一轮 */
  private async refreshCarTruth(): Promise<void> {
    if (this.ctBusy) {
      return;
    }
    // 【2026-11-21 14:0x 实测：WS 推送根本没连上（error code=200，NAS 侧 0 连接）】
    // 既然只能靠 HTTPS 轮询，就按"忙/闲"分档：前台或在充电 2 秒，其余 8 秒。
    const busyNow = this.inForeground || this.chargingOn;
    const gap = this.ctFail >= 5 ? 10000 : (busyNow ? 2000 : 8000);
    if (Date.now() - this.ctAt < gap) {
      return;
    }
    this.ctAt = Date.now();
    this.ctBusy = true;
    try {
      const t: CarTruth = await fetchCarTruth();
      if (!t.ok) {
        this.ctFail++;
        if (this.ctFail === 1) {
          this.log('[truth] 车端真值不可用: ' + t.reason);
        }
        return;
      }
      this.ctFail = 0;
      this.ct = t;
      // 【b6166】电量：车机真值（/car/status soc）2 秒一条，比云端 60 秒新，直接用它；
      //   真值不新鲜（车机离线，ageMs 大）就跳过，保留云端/蓝牙的值，别拿旧数盖回去。
      if (t.soc >= 0 && (Date.now() - t.at) < 60000) {
        const socNow = Math.round(t.soc);
        if (socNow !== this.socPct) {
          this.socPct = socNow;
        }
      }
      // 【b6099】车机挡位 D/R → P → NAS 记 parkTs → 这里立刻上报一次停车位置。
      //   以前这里是 flushPending（只在补之前失败的那一条），停车瞬间的新坐标根本不取；
      //   现在现取一次，车位就是挂 P 那一刻的地方。顺手压掉「断链」那条的去重窗口，
      //   同一趟停车不会传两次。
      // 【b6101】挡位自己判：D/R(8/2) → P(4) 就上报，不等 NAS 的 parkTs。
      //   20:36 那次 NAS 已经记了 parkTs=1796646961，但 App 侧这条分支没进来
      //   （parkTsDone 比对没过），停车位置一直没传上去。改成两边都能触发。
      if (t.gear > 0 && t.gear !== this.lastGear) {
        const wasDrive = this.lastGear === 8 || this.lastGear === 2;
        this.lastGear = t.gear;
        if (wasDrive && t.gear === 4 && Date.now() - this.plParkAt > 60000) {
          this.plParkAt = Date.now();
          this.captureAndSend('park').catch((e: Error) => this.log('[phoneloc] ' + e.message));
        }
      }
      // 【b6103】NAS 把最近一次停车位置塞进了 /car/status（parkLoc），
      //   拉到新的就立刻补一次详情（地址/精度，走 /phoneloc 那一条，带逆地理），
      //   不用等 60 秒节流，也不用手机自己上报过。
      if (t.parkLocTs > 0 && t.parkLocTs !== this.parkLocSeen) {
        this.parkLocSeen = t.parkLocTs;
        this.phoneLocFetchAt = 0;
        this.doCarLoc().catch((e: Error) => this.log('[phoneloc] 刷新失败: ' + e.message));
      }
      if (t.parkTs > 0 && this.parkTsSeen === 0) {
        this.parkTsSeen = 1;
        this.log('[park] 车况 parkTs=' + t.parkTs + ' · 已处理=' + this.parkTsDone);
      }
      if (t.parkTs > 0 && t.parkTs > this.parkTsDone) {
        this.parkTsDone = t.parkTs;
        Store.setStr('parkTsDone', String(t.parkTs));
        this.plParkAt = Date.now();
        this.captureAndSend('park').catch((e: Error) => this.log('[phoneloc] ' + e.message));
      }
      if (t.seatVent.length >= 2) {
        this.seatVent = t.seatVent;
      }
      // 【2026-11-18 20:0x】车身部件的高亮以前只跟云端 60 秒节拍走，图标慢半拍。
      // 车机 WS 的数据 2 秒就到 ct 了，这里把它接到同一批图标上（只覆盖"已知"的字段）。
      this.applyCtHighlights(t);
      this.applyChgTruth(t);
    } catch (e) {
      this.ctFail++;
    } finally {
      this.ctBusy = false;
    }
  }

  /**
   * 真值是否新鲜（10 秒内）。
   * 【2026-11-18 20:1x 用户定调：状态只认「车端真值 + 云端」】
   * 真值新鲜时，云端那 60 秒一次的解析结果**不允许**再覆盖这些字段，
   * 否则每 60 秒会出现一次「用旧云端值把图标刷回去」的抖动。
   */
  private ctFresh(): boolean {
    return this.ct !== null && this.ct.ok && (Date.now() - this.ctAt) < 10000;
  }

  /**
   * 【2026-11-18 20:2x】充电相关全部走车机真值（carpd 直读 VHAL，2 秒一条）。
   * 云端的 OBC 残值会算出 0.23kW 这种假功率（352V×0.65A），车机这边 chgPower 直接是 0.0。
   * 规则：车机说在充电 → 功率/剩余时长用车机；车机说没充 → 立刻清空，不再等云端 60 秒纠正。
   */
  private applyChgTruth(t: CarTruth): void {
    if (!t.ok) {
      return;
    }
    const fresh = (Date.now() - this.ctAt) < 10000;
    if (!fresh) {
      return;
    }
    // 【2026-11-21 19:3x 用户反馈"还是一直在提醒"】
    // 充满后车端依旧报 chgState=1（枪还插着，功率 0），旧逻辑当作"充电中"；
    // 云端 meanwhile 报 chargingStatus=0 → 两者每 60 秒对打一轮，每轮都响"开始充电+已充满"。
    // 满电且无功率 = 已充满：只响一次充满，之后按未充电处理，不再参与开始/结束判定。
    const atFull = this.socPct >= 99.5 && (t.chgKw < 0 || t.chgKw <= 0.3);
    if (atFull) {
      this.notifyFullOnce();
      if (this.chargingOn) {
        this.log('[chg] 满电且无功率（SOC ' + this.socPct + '% · ' + t.chgKw + 'kW）→ 按已充满处理，结束充电态');
        this.chargingOn = false;
      }
      this.chgRemainText = '已充满';
      this.chgRemainSrc = '';
      this.chgSrc = '车机';
      return;
    }
    if (t.chgOn) {
      if (!this.chargingOn) {
        this.log('[chg] 车机真值：充电中（state=' + t.chgText + ' · 枪=' + t.chgGun + '）');
      }
      this.chargingOn = true;
      this.chgSrc = '车机';
      setChargingTruth(true);
      if (t.chgKw >= 0) {
        this.applyChgPower(t.chgKw.toFixed(2));
      }
      const mins = t.chgAcRemain > 0 ? t.chgAcRemain : (t.chgDcRemain > 0 ? t.chgDcRemain : -1);
      if (mins > 0) {
        this.chgRemainText = this.remainLineText(mins, '车机');
        this.chgStickySeen = true;
        this.chgRemainAt = Date.now();
        this.chgRemainSrc = 'car';
      }
    } else if (!t.chgGun && t.gunKnown && !this.chgStateOn(t.chgState) && t.chgAcRemain <= 0 && t.chgDcRemain <= 0) {
      // 车机明确：没插枪、没剩余时长 → 不是充电状态
      if (this.chargingOn) {
        this.log('[chg] 车机真值：未充电 → 清空充电显示');
      }
      this.chargingOn = false;
      this.applyChgPower('');
      this.chgVolt = '';
      this.chgAmp = '';
      setChargingTruth(false);
    }
  }

  /**
   * 把车机实时状态（ct，2 秒一条）接到「车身部件」的高亮上。
   * 原则：只覆盖车端明确上报的字段（>=0），没上报的一律不动，避免把图标刷成假状态。
   */
  private applyCtHighlights(t: CarTruth): void {
    if (!t.ok) {
      return;
    }
    // 车门
    if (t.doorsOpen >= 0) {
      this.doorOpen = t.doorsOpen > 0 ? 1 : 0;
    }
    // 车窗：四窗开度（0~100），≥3% 算开；同时把开度写进 winPct 供「主驾 30%」这类文案用
    let wKnown = false;
    let wOpen = 0;
    for (let i = 0; i < t.windows.length && i < 4; i++) {
      const v = t.windows[i];
      if (v < 0) {
        continue;
      }
      wKnown = true;
      this.winPct[i] = v;
      if (v >= 3) {
        wOpen = 1;
      }
    }
    if (wKnown) {
      this.winOpen = wOpen;
    }
    // 天窗
    if (t.sunroofClosed >= 0) {
      this.skyOpen = t.sunroofClosed === 0 ? 1 : 0;
    }
    // 后备箱（doors.trunk：0 关 / 1 开）
    if (t.trunk >= 0) {
      this.trunkOpen = t.trunk === 1;
    }
    // 【2026-11-18 20:0x 实测纠错】美式 WS 的 climate.ac 不可信：用户空调明明是关的，
    // WS 给 ac=1，而同一时刻 carpd 直读 hvacAc=0 / power=0 / blower=0。
    // 判据改成「风量 > 0 或 power=1」——这两个在开机/关机两种实测样本里都对得上。
    const acOn = (t.hvacPower === 1) || (t.hvacBlower > 0);
    if (t.hvacPower >= 0 || t.hvacBlower >= 0) {
      this.acOnKnown = acOn;
    }
    if (t.hvacAc === 1 && !acOn && !this.acAcBitWarned) {
      this.acAcBitWarned = true;
      this.log('[ac] WS 的 ac 位与车端不一致（ac=1 但 power=0/blower=0）→ 高亮改用 power/blower');
    }
    // 座椅加热四区
    for (let j = 0; j < t.seatHeat.length && j < 4; j++) {
      if (t.seatHeat[j] >= 0) {
        this.seatHeat[j] = t.seatHeat[j];
      }
    }
  }

  /** 打开「充电与电池」（延迟建控制器，避免启动时就构造对话框） */
  private openBattery(): void {
    if (this.batteryCtl === null) {
      this.batteryCtl = new CustomDialogController({
        builder: BatteryDialog({}),
        autoCancel: true,
        alignment: DialogAlignment.Center,
        customStyle: true
      });
    }
    this.batteryCtl.open();
  }

  /**
   * 【锁态真值 2026-11-15】用车端快照纠正锁态/电源。
   * 只做「状态翻转」这一件事：锁态与当前界面不一致才动手，一致就什么都不做，
   * 所以不会和蓝牙/云端的两条老逻辑互相打架（它俩还是原来的优先级，只是慢）。
   */
  private async refreshLockTruth(): Promise<void> {
    if (this.lockTruthBusy) {
      return;
    }
    // 【2026-11-16 20:3x 用户要实时】在线时从 1 秒提到 0.5 秒；NAS 缓存同步降到 0.3 秒，
    // 端到端从「最多 1.8 秒」压到「最多 0.8 秒」。失败退避不变。
    const gap = this.lockTruthFail >= 5 ? 10000 : 500;
    if (Date.now() - this.lockTruthAt < gap) {
      return;
    }
    this.lockTruthAt = Date.now();
    this.lockTruthBusy = true;
    try {
      const t: LockTruth = await fetchLockTruth();
      if (!t.ok) {
        this.lockTruthFail++;
        this.noteCarOffline('锁态桥接：' + t.reason);   // 归入当日离线汇总，不再一次一条
        return;
      }
      this.lockTruthFail = 0;
      // 车一锁就下电、车机网络随之消失，NAS 会带上最后一次有效值（stale）。
      // 只有 3 分钟内的旧值才当真值用，更旧的只记录不动作。
      // 【2026-11-16 20:2x 实测】车已上锁、车机下电，/lock 返回
      //   stale=true locked=2(已解锁) ageMs=973134(16 分钟前) staleMs=88924(1.5 分钟)
      // 原判据用 staleMs（NAS 多久没读到车机）→ 只要 1.5 分钟就"不算过期"，
      // 于是拿 16 分钟前的"已解锁"当真值，图标一直停在解锁。
      // 正确判据是 ageMs：那条车端快照本身有多旧。
      // 【2026-11-17 06:4x 实测】stale 时 ageMs 可能是 NAS 上一轮成功轮询的残值（车机下电后
      // 冻结在 2454ms，而 staleMs 已经 22,214,557ms＝6.2 小时），只比 ageMs 会让「>90 秒」判据永不成立。
      // 两者取大，才是这条快照真实的年龄。
      const snapAge = t.stale ? Math.max(t.ageMs, t.staleMs) : t.ageMs;
      if (t.stale && snapAge > 90000) {
        // 判死时把内部年龄也作废：否则 vdsAgeMs 会一直留着上一轮的 2454，
        // truthFresh（vdsAgeMs < 15000）永远为真，日志还会继续打「车端锁态新鲜」。
        this.vdsAgeMs = snapAge;
        // 【b6085】车一锁就下电，下电后车机断网 —— 桥接只剩最后一次值，于是「锁着的车」永远
        //   拿不到新鲜锁态，主动近场解锁一次都发不出去（09:21–10:15 握手 33 次、解锁 0 次）。
        //   但「下电 + 已闭锁」这条老快照本身仍成立：解锁必然让车机上电、快照随之刷新。
        //   它不当界面真值（界面保持未知/上次值），只用来武装主动解锁。
        if (this.unlockEngine !== null && t.locked === 1 && t.power === 1) {
          this.unlockEngine.noteCarLock(true);
        }
        this.noteCarOffline('车端快照已 ' + Math.round(snapAge / 1000) + ' 秒前，不能当锁态依据');
        return;
      }
      this.noteCarOnline();
      const lockChanged = t.locked !== this.vdsLock;
      const powerChanged = t.power !== this.vdsPower;
      this.vdsLock = t.locked;
      this.vdsPower = t.power;
      this.vdsPowerText = t.powerText;
      this.lastVdsOkAt = Date.now();   // 【b6072】本地收信时刻
      this.vdsAgeMs = snapAge;
      // 【b6079】车端快照的锁态也喂给解锁引擎：b6077 只认 BLE cat8，而 cat8 被"仅记录"，
      //   16:44:59 快照的「已闭锁」进不了引擎 → 站车前 10 秒没发过一次主动解锁。
      if (this.unlockEngine !== null && (t.locked === 1 || t.locked === 2)) {
        this.unlockEngine.noteCarLock(t.locked === 1);
      }
      if (lockChanged || powerChanged) {
        this.log('[lock] 车端快照: ' + t.lockText + ' · 电源' + t.powerText
          + (t.stale ? ('（车机离线，最后一次有效值 ' + Math.round(t.staleMs / 1000) + ' 秒前）')
                     : ('（数据龄 ' + t.ageMs + 'ms）')));
      }
      if (t.locked === 1 && this.lockOpen) {
        // 车端说已闭锁 → 以真值为准（强信号：作废云端旧值，90 秒内不接受云端「已解锁」）
        if (Date.now() - this.lastLockedPill < 20000) {
          this.lastLockedPill = 0;    // 真值不受「20 秒防刷屏」节流限制
        }
        this.onCarLocked('车端快照 ' + t.lockText + '（桥接 0.2 秒）', true, true);
      } else if (t.locked === 2 && !this.lockOpen) {
        this.lockCloudAt = 0;         // 真值优先，作废「云端 3 分钟护栏」
        this.onCarUnlocked('车端快照 ' + t.lockText + '（桥接 0.2 秒）', false);
      }
    } catch (e) {
      this.lockTruthFail++;
    } finally {
      this.lockTruthBusy = false;
    }
  }

  private async refreshChgTruth(): Promise<void> {
    // 一直查（60 秒节流）：反证有 3 分钟有效期，停查就会过期，云端/蓝牙又会把界面点亮，来回跳

    // 控制节奏：正常 60 秒一次；只有「读不到」（车机离线/未装 carprop）连续 3 次才退避到 10 分钟
    const gap = this.chgTruthFail >= 3 ? 600000 : 60000;
    if (Date.now() - this.chgTruthAt < gap) {
      return;
    }
    this.chgTruthAt = Date.now();
    const t: ChgTruth = await fetchChgTruth();
    if (!t.ok) {
      this.chgTruthFail++;
      // 【2026-11-15 08:1x】按 cause 分开：以前一律写「车机不在线或未装 carprop」，
      // 实测 carprop 一直在、也能跑，失败真因是车机下电。离线/缺 dex 直接退到 10 分钟，
      // 不再每轮打一条看起来像"装漏了"的错误。
      if (t.cause === 'offline') {
        this.chgTruthFail = 3;                    // 复用已有退避：>=3 → 10 分钟一轮
        this.noteCarOffline('充电真值：' + t.detail);
      } else if (t.cause === 'nocarprop') {
        this.chgTruthFail = 3;
        this.log('[chg] 车机在线但 carprop 缺失（' + t.detail + '）→ NAS 会自动重推，10 分钟后再试');
      } else {
        this.log('[chg] 车机真值不可用（第 ' + this.chgTruthFail + ' 次 · '
          + (t.cause.length > 0 ? t.cause : 'unknown') + '）: ' + t.reason
          + (t.detail.length > 0 ? (' / ' + t.detail) : ''));
      }
      this.chgTruthOffline = (t.cause === 'offline' || t.cause === 'nocarprop');
      this.chgTruthFailLog++;
      return;
    }
    this.chgTruthOffline = false;
    this.noteCarOnline();
    // 【2026-11-11】读成功就清零退避计数。原来「没有剩余时间字段」也 +1，
    // 3 次后间隔退到 10 分钟；但这台车 VHAL 本来就不给剩余时间，而充电否决窗只有
    // 3 分钟（truthVetoCharging 判 180000），10 分钟一读 → 窗口大部分时间过期，
    // 云端残值有空档把「充电中」翻回来。退避只该用于真的读不到（车机离线）。
    this.chgTruthFail = 0;
    // 【2026-11-08 16:5x】车机真值说"没在充电"（状态=0）时以它为准：
    // 界面立刻回到未充电，并把云端那条"还要 18 小时"的剩余时间清掉（那是断电后的残值）。
    // 真值=1 只当"没有反证"用，不主动点亮：实测停充后状态还会挂 1 很久（15:22 仍为 1）
    if (t.chargeState > 0) {
      this.chgTruthOffAt = 0;
      this.chgTruthOnAt = Date.now();
    }
    if (t.chargeState === 0) {
      // 【2026-11-21 15:5x】真值也可能抖：状态=0 必须连续 8 秒才认（一次读到 0 不改界面），
      // 否则和蓝牙/云端的判定互相拉扯，又变成"反复充电/停止"。
      if (this.chgTruthOffAt === 0) {
        this.chgTruthOffAt = Date.now();
      }
      const offFor = Date.now() - this.chgTruthOffAt;
      if (offFor < 8000) {
        return;
      }
      if (this.chargingOn) {
        this.log('[chg] 车机真值说已停止充电（状态=0 已 ' + Math.round(offFor / 1000) + ' 秒，枪='
          + t.portConnected + '）→ 界面改回未充电');
        this.chargingOn = false;
      }
      this.chgRemainText = '';
      this.chgRemainSrc = '';
      this.chgSocHist = [];
      this.chgLastSoc = -1;
      return;
    }
    const r: ChgRemain = remainFromTruth(t);
    // 这台车（HZEP32）VHAL 里 AC/DC 剩余时间、SOC、功率全是 null 或 ts=0，
    // 只有 HZ_CHARGE_STATE / HZ_CHARGE_CONNECT_STATUS 是活的 → 没有剩余时间字段属正常，
    // 不再计入失败（否则会把 60 秒轮询退避成 10 分钟，充电否决窗就续不上）。
    this.log('[chg] 车机真值: 枪=' + t.portConnected + ' 状态=' + t.chargeState
      + ' 交流剩余=' + t.acRemain + ' 直流剩余=' + t.dcRemain + ' 功率=' + t.powerKw
      + ' → ' + (r.text.length > 0 ? (r.kind + ' ' + r.text) : '无剩余时间字段'));
    if (r.text.length > 0) {
      this.chgRemainText = this.remainLineText(r.minutes, r.kind + ' · 车机真值');
      this.chgRemainSrc = 'truth';
      this.chgStickySeen = true;
      this.chgRemainAt = Date.now();
    } else if (this.chgRemainSrc === 'truth'
      && Date.now() - this.chgRemainAt > 15 * 60 * 1000) {
      this.chgRemainText = '';
      this.chgRemainSrc = '';
    }
  }

  /** powerChargeTime 原值 → 分钟（已定标：单位就是分钟；>1440 仍按秒兜底防异常） */
  private cloudChgMinutes(): number {
    const v = Number(this.chgTimeRaw);
    if (isNaN(v) || v <= 0) {
      return -1;
    }
    return v <= 1440 ? Math.round(v) : Math.round(v / 60);
  }

  private updateChgEstimate(): void {
    if (!this.chargingOn) {
      if (this.chgRemainText.length > 0) {
        this.chgRemainText = '';
      }
      this.chgRemainSrc = '';
      this.chgSocHist = [];
      this.chgLastSoc = -1;
      this.chgStickyMin = -1;
      this.chgStickyAt = 0;
      return;
    }
    if (this.chgRemainSrc === 'cloud' || this.chgRemainSrc === 'truth') {
      return;   // 云端/车机已经有准确值，别用估算盖掉
    }
    // 车端给过剩余时间、且 30 分钟内还新鲜：继续按它本地递减，估算不得覆盖（防文字跳）。
    if (this.chgStickyMin > 0 && Date.now() - this.chgStickyAt < 30 * 60 * 1000) {
      return;
    }
    if (this.socPct < 0) {
      if (this.chgRemainText.length > 0) {
        this.chgRemainText = '';
      }
      this.chgSocHist = [];
      this.chgLastSoc = -1;
      return;
    }
    const now = Date.now();
    // SOC 变了才采样
    if (this.socPct !== this.chgLastSoc) {
      this.chgLastSoc = this.socPct;
      this.chgSocHist.push(String(now) + '|' + String(this.socPct));
      if (this.chgSocHist.length > 48) {
        this.chgSocHist.shift();
      }
    }
    if (this.chgSocHist.length < 2) {
      this.keepRemainOr('正在采集充电数据…');
      return;
    }
    // 找最早一笔「至少 10 分钟前」的样本
    let baseTs = 0;
    let baseSoc = -1;
    for (let i = 0; i < this.chgSocHist.length; i++) {
      const parts = this.chgSocHist[i].split('|');
      const ts = Number(parts[0]);
      const soc = Number(parts[1]);
      if (isNaN(ts) || isNaN(soc)) {
        continue;
      }
      if (now - ts >= 10 * 60 * 1000) {
        baseTs = ts;
        baseSoc = soc;
        break;
      }
    }
    if (baseTs === 0 || baseSoc < 0) {
      this.keepRemainOr('正在采集充电数据…');
      return;
    }
    const hours = (now - baseTs) / 3600000.0;
    const gained = this.socPct - baseSoc;
    if (hours <= 0 || gained <= 0) {
      this.keepRemainOr('估算中（电量还没涨）');
      return;
    }
    const ratePerHour = gained / hours;        // 每小时涨百分之几
    const left = (100 - this.socPct) / ratePerHour;
    if (left <= 0 || left > 24) {
      this.keepRemainOr('');
      return;
    }
    const totalMin = Math.round(left * 60);
    this.chgStickySeen = true;
    this.chgRemainAt = Date.now();
    this.chgRemainText = this.remainLineText(totalMin,
      (this.chgTruthOffline ? '车机离线 · 估算' : '估算')
        + ' · ' + gained.toFixed(1) + '%／' + Math.round(hours * 60) + ' 分');
    this.chgRemainSrc = 'est';
  }

  private syncChgPulse(): void {
    if (this.chargingOn && this.chgPulseTimer === -1) {
      this.chgPulseTimer = setInterval(() => {
        animateTo({ duration: 900, curve: Curve.EaseInOut }, () => {
          this.chgPulse = !this.chgPulse;
        });
      }, 900) as number;
    } else if (!this.chargingOn && this.chgPulseTimer !== -1) {
      clearInterval(this.chgPulseTimer);
      this.chgPulseTimer = -1;
      this.chgPulse = false;
    }
  }

  private pillWatchdog(): void {
    if (!this.topPillVisible || this.topPillShownAt <= 0) {
      return;
    }
    const age = Date.now() - this.topPillShownAt;
    if (age <= Index.PILL_MAX_MS + 2000) {
      return;
    }
    this.log('[pill] 看门狗强收（已挂 ' + age + 'ms，定时器被冻结过）');
    this.topPillEpoch++;          // 让所有在途的旧 timer 失效
    this.topPillTimer = -1;
    this.topPillShownAt = 0;
    this.topPillVisible = false;
    this.topPillScale = 0.8;
    this.topPillOpacity = 0;
    this.topPillBounce = 1;
    Notify.clear().catch((e: Error) => this.log('[notify] ' + e.message));
  }

  /**
   * 【2026-10-31 17:5x 用户定规则】"有蓝牙走蓝牙，云端如果请求解锁或者上锁就走云端返回的结果"
   *   ① 常态：有蓝牙用蓝牙（车端 cat8/cat9 推送优先）
   *   ② 但如果是我们从云端发的解锁/上锁：这段窗口期内以云端结果为准，
   *      车端推送/信号推断的相反结论不覆盖它（避免刚用云端锁完，图标被 RSSI 改回去）
   *   ③ 车端推送若与云端一致 → 视为车端已确认，窗口立刻结束
   */
  private noteCloudLockCmd(opr: number): void {
    // 只登记「期望状态」，不改 lockOpen / 不弹胶囊 —— 一切等车端确认
    this.cmdPendingWant = (opr === 1) ? 1 : 0;
    this.cmdPendingAt = Date.now();
    if (this.cmdPendingTimer >= 0) {
      clearTimeout(this.cmdPendingTimer);
    }
    this.cmdPendingTimer = setTimeout(() => {
      this.onLockConfirmTimeout();
    }, 20000) as number;
    this.log('[lock] 已下发「' + (opr === 1 ? '解锁' : '上锁') + '」→ 等车端确认（20 秒内没确认就不改图标）');
  }

  /** 20 秒没等到车端确认：保持原状态，明确提示，不做“假装成功” */
  private onLockConfirmTimeout(): void {
    if (this.cmdPendingWant < 0) {
      return;
    }
    const want = this.cmdPendingWant;
    this.cmdPendingWant = -1;
    this.cmdPendingTimer = -1;
    this.clearWish('锁指令 20 秒未确认');
    this.log('[lock] 车端 20 秒未确认「' + (want === 1 ? '解锁' : '上锁') + '」→ 不改变锁态');
    this.resultPill('车端未确认，锁态未变，可重试', false, 6000);
    this.lastCmd = '「' + (want === 1 ? '解锁' : '上锁') + '」车端未确认';
    this.lastCmdOk = false;
  }

  /** 车端（蓝牙推送 / 云端车况）确认锁态 → 这时才更新图标并弹胶囊 */
  /**
   * 【锁态核对】核对：车端事件帧已定稿的锁态，与随后到达的云端车况比一次。
   * 一致 → 标记已核对；相反 → 记冲突日志并保持车端结论（云端这段数据是旧的）。
   */
  /**
   * 【锁态核对】② 重连补偿：蓝牙数据中断超过 5 分钟又来了 → 判定"刚重连"，
   * 立刻补拉一次云端车况，避免图标停在断连前的旧值（最长要等 5 分钟）。
   * 注意：只加在 Index 的回调侧，没动 AutoUnlock 的连接/解锁逻辑。
   */
  private onBleAlive(): void {
    const now = Date.now();
    const prev = this.lastBleAliveAt;
    this.lastBleAliveAt = now;
    if (prev === 0) {
      return;   // 第一次收到数据，不算重连
    }
    const gapSec = Math.round((now - prev) / 1000);
    if (gapSec < 300) {
      return;
    }
    if (now - this.lastReconnectVehAt < 60 * 1000) {
      return;
    }
    this.lastReconnectVehAt = now;
    this.log('[lock] 蓝牙刚重连（断流 ' + gapSec + ' 秒）→ 立刻补拉一次云端车况，刷新锁态');
    this.doVehicle().catch((e: Error) => this.log('[lock] 重连补查失败: ' + e.message));
  }

  private crossCheckLock(cloudOpen: boolean, cloudAt: number): void {
    if (!this.lockVerifyPending) {
      return;
    }
    this.lockVerifyPending = false;
    const bleTxt = this.lockBleOpen ? '已解锁' : '已闭锁';
    if (cloudOpen === this.lockBleOpen) {
      this.log('[lock] 双确认一致：车端事件=' + bleTxt + ' · 云端也=' + bleTxt);
    } else {
      const age = cloudAt > 0 ? Math.round((Date.now() - cloudAt) / 1000) : -1;
      this.log('[lock] 冲突：车端事件=' + bleTxt + '，云端=' + (cloudOpen ? '已解锁' : '已闭锁')
        + (age >= 0 ? ('（云端数据 ' + age + ' 秒前）') : '') + ' → 采用车端事件');
    }
  }

  /** 【锁态核对】远程锁指令下发后，反复用云端车况确认锁态（最多 3 次，间隔 3 秒） */
  private verifyLockAfterCmd(n: number): void {
    this.doVehicle()
      .catch((e: Error) => this.log('[lock] 确认车况失败: ' + e.message))
      .finally(() => {
        setTimeout(() => {
          const want = this.cmdPendingWant;
          if (want < 0) {
            return;   // 已被别的通道确认掉，或已超时处理
          }
          const wantOpen = (want === 1);
          if (this.lockKnown && this.lockOpen === wantOpen) {
            this.log('[lock] 第 ' + n + ' 次确认成功（' + (wantOpen ? '已解锁' : '已闭锁') + '）');
            return;
          }
          if (n < 3) {
            this.log('[lock] 第 ' + n + ' 次确认仍未对上 → 3 秒后再查（' + (n + 1) + '/3）');
            setTimeout(() => {
              this.verifyLockAfterCmd(n + 1);
            }, 3000);
          } else {
            this.log('[lock] 连续 3 次云端车况都没确认 → 图标保持原态（不假装成功）');
            this.resultPill('车端未确认，锁态未变，可重试', false, 6000);
          }
        }, 2000);
      });
  }

  private confirmLockState(open: boolean, src: string): void {
    // 锁态结果到了：
    //   · 与在途期望一致 → 撤期望，用真值（正常路径）
    //   · 相反 + 来源是蓝牙推送(cat8/cat9) → 车端说了算，照样撤期望、显示真值
    //   · 相反 + 来源是云端车况 → 可能是这条指令发出前的旧数据，别拿它改图标（否则就是三段跳）
    const wishIsLock: boolean = (this.wishOpr === 1 || this.wishOpr === 2);
    const matched: boolean = (this.wishOpr === 1) === open;
    const fromBle: boolean = src.indexOf('ble') >= 0 || src.indexOf('cat') >= 0;
    if (wishIsLock && !matched && !fromBle) {
      this.log('[wish] 云端锁态=' + (open ? '已解锁' : '已闭锁') + '（来自 ' + src
        + '）与在途期望相反 → 判为旧数据，图标不动，等车端/CAT 推送');
      return;
    }
    this.clearWish('锁 → ' + (open ? '已解锁' : '已闭锁') + ' via ' + src);
    const changed = !this.lockKnown || this.lockOpen !== open;
    this.lockKnown = true;
    this.lockOpen = open;
    Store.setStr('cardLockOpen', open ? '1' : '0');
    Store.setStr('cardLockKnown', '1');
    if (this.cmdPendingWant >= 0) {
      const matched = (this.cmdPendingWant === 1) === open;
      if (this.cmdPendingTimer >= 0) {
        clearTimeout(this.cmdPendingTimer);
        this.cmdPendingTimer = -1;
      }
      this.cmdPendingWant = -1;
      this.log('[lock] 车端确认（' + src + '）→ ' + (open ? '已解锁' : '已闭锁')
        + (matched ? '，与下发一致' : '，与下发不一致（以车端为准）'));
      if (matched) {
        this.lastCmd = '「' + (open ? '解锁' : '上锁') + '」车端已确认';
        this.lastCmdOk = true;
      }
    }
    if (changed) {
      this.pushToForms().catch((e: Error) => this.log('[form] ' + e.message));
      if (open) {
        this.showTopPill('车端确认：已解锁', true, 5000);
      } else {
        this.log('[pill] 车端确认：已闭锁（上锁提醒按设定关闭）');
      }
    }
  }

  /** 车辆已连接（常驻胶囊，直到被「车辆已锁」顶掉） */
  private onCarConnected(): void {
      // 【2026-10-28 10:5x】握手成功 → 立刻补云端数据（车况/位置），不再等固定 3 秒
      this.kickCloudOnce('握手成功');
    // 【b6095】连上就补一次手机位置：手机此刻就在车旁十几米内，位置可信。
    //   原来只在「手机蓝牙解锁 → 锁车」这条路上传，人不开门就永远不刷
    //   （12-07 停在 2 天 23 小时前）。30 分钟内不重复。
    if (Date.now() - this.plNearAt > 30 * 60 * 1000) {
      this.plNearAt = Date.now();
      this.captureAndSend('near').catch((e: Error) => this.log('[phoneloc] ' + e.message));
    }
    // 慢慢走/RSSI 抖动时会反复连上-断开，60 秒内只提示一次
    if (Date.now() - this.lastConnectedPill < 60000) {
      this.log('[pill] 60 秒内已提示过「车辆已连接」，本次静默');
      return;
    }
    this.lastConnectedPill = Date.now();
    const rssi = this.unlockRssi;
    const detail = rssi < 0 ? (' · ' + rssi + 'dBm') : '';
    // 【2026-10-31 17:5x】恢复常驻连接胶囊：连上就先挂一条「车辆已连接」，
    // 后面「已解锁 / 已锁」会把它顶掉（顶掉时胶囊会横向回弹一下）。
    this.showTopPill('车辆已连接' + detail, true, 8000);   // 【2026-11-01】不再常驻，8 秒自动收
  }

  /**
   * 【2026-10-25 12:2x】车端 BLE 主动推送的锁态 —— 纯蓝牙，不等云端。
   * 依据（2026-11-15 用车端毫秒日志更正）：cat8 = 已解锁、cat9 = 已闭锁；
   *   vehicle_unlocked → 约 2 秒后 cat8；vehicle_locked → 约 2 秒后 cat9。
   * 云端轮询有 10~30 秒延迟，这条是即时真相，所以优先级高于 RSSI 推断。
   */
  /**
   * 【2026-12-04】手机位置上报重写：一次用车只传一次，闸门是「蓝牙连着车机 + 解锁」，触发是「锁车」。
   * 老逻辑的病：车机报 park、以及"断开满 5 秒判上锁"都会无条件上报 ——
   * 人在家、车停在单位时，把家的坐标写成了「车辆位置」。
   * 现在的语义：
   *   解锁（链路必须已连）→ 武装 plArmed=1，立刻传一次（此刻人就在车边，坐标≈车的位置）
   *   锁车（车端 cat9，或断开满 5 秒判定）→ 传一次，plArmed=0；之后不再传，直到下次解锁重置
   *   传失败 → 把这一份坐标存起来（24 小时内有效），链路恢复后补传一次，补的仍是当时那份坐标
   */
  private plLoad(): void {
    this.plArmed = Store.str('plArmed', '0') === '1';
    this.plPendingTs = Store.num('plPendingTs', 0);
    this.plPendingLat = Store.num('plPendingLat', 0);
    this.plPendingLon = Store.num('plPendingLon', 0);
    this.plPendingAcc = Store.num('plPendingAcc', 0);
  }

  private plSavePending(): void {
    Store.setNum('plPendingTs', this.plPendingTs);
    Store.setNum('plPendingLat', this.plPendingLat);
    Store.setNum('plPendingLon', this.plPendingLon);
    Store.setNum('plPendingAcc', this.plPendingAcc);
  }

  /** 蓝牙链路是否连着车机（引擎已建连，或调试页手动连上） */
  private linkUpNow(): boolean {
    return this.unlockState === 'armed' || this.connState.indexOf('已连接') === 0;
  }

  /** 取一份可用坐标：优先系统缓存（不耗电），缓存超过 2 分钟或没有才现取；返回 [lat, lon, acc] */
  private async curLoc(): Promise<number[]> {
    try {
      const last: geoLocationManager.Location = geoLocationManager.getLastLocation();
      if (last.latitude !== 0 || last.longitude !== 0) {
        // 【b6095】缓存可能是几小时前（在家时取的那一颗）：超过 2 分钟就必须现取，
        //   否则会把家里的坐标当成车旁的位置传上去。
        const ts = last.timeStamp;
        const age = (typeof ts === 'number' && ts > 0) ? Date.now() - ts : Number.MAX_SAFE_INTEGER;
        if (age >= 0 && age < 120000) {
          return [last.latitude, last.longitude, last.accuracy];
        }
      }
    } catch (e1) {
      // 没有缓存位置 → 落到下面现取
    }
    const single: geoLocationManager.SingleLocationRequest = {
      locatingPriority: geoLocationManager.LocatingPriority.PRIORITY_LOCATING_SPEED,
      locatingTimeoutMs: 8000
    };
    const loc = await geoLocationManager.getCurrentLocation(single);
    return [loc.latitude, loc.longitude, loc.accuracy];
  }

  private async postPhoneLoc(lat: number, lon: number, acc: number, kind: string, src: string): Promise<boolean> {
    try {
      const body = JSON.stringify({
        lat: lat, lon: lon, ts: Math.floor(Date.now() / 1000),
        kind: kind, vin: this.vin, phone: this.phone,
        acc: acc, src: src
      });
      await CarLocApi.postJson('/phoneloc', body);
      // 精度写进日志：>100 米只是"大概在哪片区域"，<30 米才能定位到车位
      this.lastPhonLocAt = Date.now();
      this.lastPhonLocLat = lat;
      this.lastPhonLocLon = lon;
      this.log('[phoneloc] 已上报（' + kind + ' · ' + src + '）'
        + lat.toFixed(6) + ', ' + lon.toFixed(6)
        + (acc > 0 ? ('  ±' + Math.round(acc) + 'm') : '  精度未知'));
      return true;
    } catch (e) {
      this.log('[phoneloc] 上报失败（' + kind + '）: ' + (e as Error).message + '，已记账等补传');
      return false;
    }
  }

  /** 【b6095】「连上车」那次位置上报的节流时间戳 */
  private plNearAt: number = 0;
  /** 【b6097】「下车停车位置」上报的节流时间戳 */
  private plParkAt: number = 0;
  /** 【b6100】读取服务器手机上报位置的节流时间戳 */
  private phoneLocFetchAt: number = 0;
  /** 【b6101】车况里上一次看到的挡位（4=P 2=R 1=N 8=D），用来就地判 D/R→P */
  private lastGear: number = 0;
  /** 【b6101】本次进程是否已经打印过 parkTs 诊断 */
  private parkTsSeen: number = 0;
  /** 【b6103】已经处理过的车位时间戳（NAS 经 /car/status 带出来） */
  private parkLocSeen: number = 0;

  /** 锁/解锁事件入口：单次语义，同一轮用车里重复事件自动忽略 */
  private async locEvent(kind: string): Promise<void> {
    this.plLoad();
    if (kind === 'unlock') {
      if (!this.linkUpNow()) {
        this.log('[phoneloc] 解锁但蓝牙未连 → 不武装、不上报（避免把家里的位置传成车的位置）');
        return;
      }
      this.plArmed = true;
      Store.setStr('plArmed', '1');
      await this.captureAndSend('unlock');
      return;
    }
    if (!this.plArmed) {
      this.log('[phoneloc] 锁车但本轮未武装（没有蓝牙解锁过）→ 不上报');
      return;
    }
    this.plArmed = false;
    Store.setStr('plArmed', '0');
    await this.captureAndSend('lock');
  }

  /** 取当前坐标并上传；失败就把这份坐标留作补传（补传用的仍是这一秒的位置） */
  private async captureAndSend(kind: string): Promise<void> {
    try {
      const p = await this.curLoc();
      if (p[0] === 0 && p[1] === 0) {
        this.log('[phoneloc] 没有有效坐标，记为待补传');
        this.plPendingTs = Date.now();
        this.plPendingLat = 0;
        this.plPendingLon = 0;
        this.plPendingAcc = 0;
        this.plSavePending();
        return;
      }
      const ok = await this.postPhoneLoc(p[0], p[1], p[2], kind, 'fresh');
      if (!ok) {
        this.log('[phoneloc] 上报失败（' + kind + '），已存待补传');
        this.plPendingTs = Date.now();
        this.plPendingLat = p[0];
        this.plPendingLon = p[1];
        this.plPendingAcc = p[2];
        this.plSavePending();
      }
    } catch (e) {
      this.log('[phoneloc] 取坐标失败: ' + (e as Error).message + '，记为待补传');
      this.plPendingTs = Date.now();
      this.plPendingLat = 0;
      this.plPendingLon = 0;
      this.plPendingAcc = 0;
      this.plSavePending();
    }
  }

  /** 补传：网络恢复后补一次，成功后清账；超过 24 小时作废，2 分钟内不重复尝试 */
  private async flushPending(): Promise<void> {
    this.plLoad();
    if (this.plPendingTs === 0) {
      return;
    }
    if (Date.now() - this.plPendingTs > 24 * 3600 * 1000) {
      this.plPendingTs = 0;
      this.plSavePending();
      this.log('[phoneloc] 待补传已超过 24 小时，作废');
      return;
    }
    if (Date.now() - this.plRetryAt < 120000) {
      return;
    }
    this.plRetryAt = Date.now();
    let lat = this.plPendingLat;
    let lon = this.plPendingLon;
    let acc = this.plPendingAcc;
    let src = 'pending';
    if (lat === 0 && lon === 0) {
      // 当时连坐标都没取到，只能现在补一份
      try {
        const p = await this.curLoc();
        lat = p[0];
        lon = p[1];
        acc = p[2];
        src = 'fresh';
      } catch (e) {
        this.log('[phoneloc] 补传取坐标失败: ' + (e as Error).message);
        return;
      }
    }
    const ok = await this.postPhoneLoc(lat, lon, acc, 'lock-retry', src);
    if (ok) {
      this.plPendingTs = 0;
      this.plPendingLat = 0;
      this.plPendingLon = 0;
      this.plPendingAcc = 0;
      this.plSavePending();
      this.log('[phoneloc] 补传成功，本轮用车的位置已落账');
    }
  }

  private applyBleLock(open: boolean, cat: number): void {
    const txt = open ? '已解锁' : '已闭锁';
    const changed = !this.lockKnown || this.lockOpen !== open;
    const src = cat === 0 ? '本地推断(RSSI 区间)' : ('车端推送 cat' + cat);
    // 【2026-11-01 15:2x】双检测优先级：蓝牙 > 云端
    //   cat8/cat9 = 车端真实推送 → 直接作为确认（并结束待确认）
    //   cat0      = RSSI 推断     → 只在「没有待确认指令」时才允许改锁态，
    //                              否则点完上锁图标会被信号推断提前改掉
    if (cat === 0) {
      // 【2026-11-01 16:0x】dBm 推断彻底弃用：锁态只认车端推送(cat8/cat9)与云端车况。
      this.log('[lock] 忽略 RSSI 推断的「' + txt + '」：锁态只认车机反馈');
      return;
    }
    this.log('[lock] ' + src + ' → ' + txt);
    this.lockCloudAt = 0;
    // 【锁态核对】① 双确认（不延迟图标）：事件帧立刻定稿，同时登记"待核对"，
    // 云端车况回来后若相反 → 记冲突日志并以车端事件为准（车端实时 > 云端滞后）
    this.lockBleOpen = open;
    this.lockBleAt = Date.now();
    if (open) {
      this.strongLockAt = 0;      // 车端报解锁 → 解除「上锁强信号」护栏
    }
    this.lockVerifyPending = true;
    this.confirmLockState(open, src);
    // 开锁/上锁各上报一次手机定位（2026-12-04：改为「蓝牙连着解锁 → 锁车传一次」的单次语义）
    if (cat !== 0) {
      this.locEvent(open ? 'unlock' : 'lock').catch((e: Error) => this.log('[phoneloc] ' + e.message));
    }
    this.pushToForms().catch((e: Error) => this.log('[form] ' + e.message));
    // ★ 这里原来还有一次 reportPhoneLoc（与上面 if 里的重复）：每次锁事件会上报两遍手机定位，
    //   白耗流量还可能让云端位置时间戳跳两次。已删，只在上面那一处上报。
  }

  /** 车辆已锁（出现几秒后自动消失） */
  /**
   * 车辆已锁。
   * strong=true：证据是「车端事件 / 链路断开」这类强信号（上锁瞬间车机就下电，cat9 常常来不及推）。
   *   强信号允许覆盖「云端 3 分钟内报过已解锁」的旧值 —— 否则会出现「车已经锁了，图标还显示解锁」
   *   （2026-11-15 12:16 现场：12:15:22 云端报已解锁 → 12:16:01 车端 vehicle_locked →
   *     断开 5 秒判上锁被云端旧值挡回去，高亮一直停在「解锁车门」）。
   */
  private onCarLocked(why: string, notify: boolean = true, strong: boolean = false): void {
    // 磁贴状态永远更新（显示要准），只有"提醒"受趋势/节流限制
    // 同样节流：20 秒内重复的"已锁"不再弹
    if (!notify) {
      // 【2026-10-25 12:1x 实测】车刚靠"接近过程"解锁（云端 1/1/1/1），
      // 人一走开 RSSI 变弱，旧逻辑会立刻把胶囊改成「已闭锁」——
      // 但信号变弱只代表"人走开"，不代表车已上锁。云端说解锁时就不许用它覆盖。
      if (this.cloudLockState(this.lastStatusJson) === 'open') {
        // 【2026-10-25 13:3x】现场每秒一条，改成 60 秒一条
        if (Date.now() - this.lastLockedPill > 60000) {
          this.log('[pill] 云端已是解锁态，忽略 RSSI 上锁推断：' + why);
          this.lastLockedPill = Date.now();
        }
        return;
      }
      // 【2026-10-25 13:2x】同状态 60 秒最多记一条，避免每秒刷屏
      if (Date.now() - this.lastLockedPill > 60000) {
        this.log('[pill] 单次读数偏弱（' + why + '）→ 仅记录，不改锁态（上锁要看 3 样本均值 + 30 秒）');
      }
      this.lastLockedPill = Date.now();
      return;
    }
    if (Date.now() - this.lastLockedPill < 20000) {
      this.log('[pill] 20 秒内已提示过「车辆已锁」，本次静默（' + why + '）');
      return;
    }
    this.lastLockedPill = Date.now();
    // 【2026-10-27】按用户要求：上锁不提醒（不弹胶囊、不发通知），只写日志 + 更新锁态
    this.log('[pill] 上锁提醒已关闭，仅记录：' + why);
    // 【2026-10-24 18:0x】同理：云端刚报已解锁时，RSSI 的"已闭锁"不覆盖磁贴
    if (!strong && this.lockCloudAt > 0 && Date.now() - this.lockCloudAt < 180000 && this.lockOpen) {
      this.log('[tile] 云端 ' + Math.round((Date.now() - this.lockCloudAt) / 1000)
        + ' 秒前报已解锁 → RSSI 判定的「' + why + '」不覆盖磁贴');
      return;
    }
    if (strong) {
      // 强信号：把云端旧值作废，并记一个"刚刚确认过已锁"的时刻，
      // 让后面 90 秒内到达的云端「已解锁」旧快照不能把图标翻回去。
      this.lockCloudAt = 0;
      this.strongLockAt = Date.now();
      this.cmdPendingWant = -1;
      // 【b6072】文案纠错：这里的 strong 指「证据充分」（车端事件 / 断开满 5 秒），
      //   不是「信号强」——2026-11-28 10:41 在 -97dBm 弱信号下也打「强信号判上锁」，误导排查。
      this.log('[tile] 确证上锁（' + why + '）→ 作废云端旧值，90 秒内不接受云端「已解锁」');
    }
    // 车端上锁（含"钥匙走远自动重锁"）→ 磁贴跟着变，不再停留在「已解锁」
    this.lockKnown = true;
    Store.setStr('cardLockKnown', '1');
    if (this.lockOpen) {
      this.lockOpen = false;
      Store.setStr('cardLockOpen', '0');
      // 锁态翻转是最要紧的一次推送：立即推一次，1.8 秒后再补一次
      // （系统对 updateForm 有限频，紧挨着信号类推送时第一次可能被吞）
      this.pushToForms(true).catch((e: Error) => this.log('[form] ' + e.message));
      this.pushToFormsRetry('上锁');
      this.log('[tile] 车端已上锁（' + why + '）→ 磁贴改为「已闭锁」');
    }
  }

  /** 解锁成功时同步磁贴 */
  private onCarUnlocked(why: string, notify: boolean = true): void {
    // 【2026-10-24 18:0x】云端刚给过真值（3 分钟内）时，RSSI 推断不许覆盖磁贴。
    // 现场：17:59:54 云端报已闭锁 → 同一秒 RSSI 又判成"已解锁"，图标来回跳。
    if (this.lockCloudAt > 0 && Date.now() - this.lockCloudAt < 180000 && !this.lockOpen) {
      this.log('[tile] 云端 ' + Math.round((Date.now() - this.lockCloudAt) / 1000)
        + ' 秒前报已闭锁 → RSSI 判定的「' + why + '」不覆盖磁贴');
      return;
    }
    this.lockKnown = true;
    Store.setStr('cardLockKnown', '1');
    if (!this.lockOpen) {
      this.lockOpen = true;
      Store.setStr('cardLockOpen', '1');
      this.pushToForms(true).catch((e: Error) => this.log('[form] ' + e.message));
      this.pushToFormsRetry('解锁');
      this.log('[tile] 车辆已解锁（' + why + '）→ 磁贴改为「已解锁」');
    }
    if (!notify) {
      this.log('[pill] 信号抖动，静默更新为「已解锁」：' + why);
      return;
    }
    if (Date.now() - this.lastConnectedPill < 20000) {
      this.log('[pill] 20 秒内已提示过，本次静默');
      return;
    }
    this.lastConnectedPill = Date.now();
    // 刚解锁的 2 分钟内不要主动断链：站在门边没开门时，断链会让车端立刻重锁
    this.presenceHoldUntil = Date.now() + 120000;
    const dbm = this.unlockRssi < 0 ? (' · ' + this.unlockRssi + 'dBm') : '';
    this.showTopPill('车辆已解锁' + dbm, false, 6000);
    Notify.show('车辆已解锁', why + dbm).catch((e: Error) => this.log('[notify] ' + e.message));
  }

  /**
   * 【2026-10-28 18:4x】把蓝牙车况落到界面状态。
   * 值只在车端真的带了该项时覆盖（-1 = 这次没带），所以不会把云端刚拿到的值清掉。
   */
  private applyBleStatus(vs: BleVeStatus): void {
    // 【2026-10-31 13:5x】真实空调状态：蓝牙车况 类别8 字段2 = 空调开关（VeStatus.parseVehicleStatus 已解出 acSwitch）
    // 之前高亮只跟着"我们最后一次成功发出的指令"走，现在只要车身报了，就立刻按车身状态纠正。
    if (vs.acSwitch >= 0) {
      if (!this.acBleSeen) {
        this.acBleSeen = true;
        this.log('[ac] 首次读到车况空调字段 acSwitch=' + vs.acSwitch + '（0=关，非0=开）');
      }
      const on = vs.acSwitch !== 0;
      if (on !== this.acOnKnown) {
        this.log('[ac] 车况纠正空调状态: acSwitch=' + vs.acSwitch + ' → ' + (on ? '开' : '关'));
      }
      this.acOnKnown = on;
      this.clearWishFamily([23, 24], (this.wishOpr === 23) === on,
        '空调 → ' + (on ? '已开' : '已关'));
      Store.setStr('acOnKnown', on ? '1' : '0');
    }
    // 【2026-10-31 14:1x】充电状态：蓝牙类别1 字段3。首次读到记一条，确认 0/N 的语义后再收紧判定
    if (vs.chargingState >= 0) {
      if (!this.chgBleSeen) {
        this.chgBleSeen = true;
        this.log('[chg] 首次读到蓝牙充电状态 chargingState=' + vs.chargingState);
      }
      // 【2026-11-08 08:4x 修的 bug】原来只写 `if (>0) chargingOn = true`，
      // 从来不置回 false → 充过一次电以后，界面永远显示「充电中」。
      // 现在按车端上报三态处理：>0 充电中 / ==0 没充 / <0 这轮没带就不动。
      this.bleChgRaw = vs.chargingState;
      // 【2026-11-08 17:0x】充满后蓝牙这一路仍报"充电中"（枪还插着），把界面一直点亮。
      // 车机真值里 HZ_CHARGE_STATE 才是准的（实测充满后=0），2 分钟内以真值为准。
      const truthOff = this.truthVetoCharging();
      // 【历史优化】★ 只有 chargingState == 1 才算充电中。实测证据（两份日志）：
      //   11-10 08:23 开车途中车端上报 chargingState=3 → 旧逻辑「>0 就算充电」直接点亮，
      //                界面显示「充电中」+ 还发了充电常驻通知，1 分钟后才被云端判定纠正；
      //   11-08 15:22 真充电时是 chargingState=1（功率 2.79 kW、车速 0）。
      // 所以 3 这种值不是"充电中"。非 0/1 的值语义未完全确定，一律按未充电处理并留日志。
      let on = vs.chargingState === 1;
      if (vs.chargingState !== 0 && vs.chargingState !== 1) {
        this.log('[chg] 车端充电字段=' + vs.chargingState + '（非 0/1，按未充电处理）');
      }
      // 【2026-11-21 15:4x 用户反馈"一直反复充电和停止"】
      // 蓝牙这一路在充电中会周期性报 3（语义不明），旧逻辑把它当"未充电"，
      // 于是每收到一次蓝牙推送就把 chargingOn 打回 false，和车机真值(true)来回打架
      // → 通知反复"开始/结束"。真值明确在充电时，蓝牙不许否决。
      if (!on && this.ctFresh() && this.ct !== null && this.ct.ok && this.ct.chgOn) {
        on = true;
        this.logOnce('chgBleConflict_' + String(vs.chargingState),
          '[chg] 蓝牙 chargingState=' + vs.chargingState + ' 与车机真值冲突（真值=充电中）→ 以真值为准');
      }
      if (on && truthOff) {
        on = false;
        if (this.chargingOn) {
          this.log('[chg] 蓝牙说充电中，但车机真值说已停止 → 以真值为准');
        }
      }
      if (on !== this.chargingOn) {
        this.chargingOn = on;
        this.log('[chg] 充电状态 → ' + (on ? '充电中' : '未充电')
          + '（chargingState=' + vs.chargingState + '）');
      }
    }
    // 蓝牙是活数据：记下最后一份数据的时间，离线时卡片显示它
    this.dataAtMs = Date.now();
    this.bleStatusAt = this.dataAtMs;   // 云端与蓝牙打架时的优先级依据
    let changed = false;
    if (vs.soc >= 0 && vs.soc !== this.socPct) {
      this.socPct = vs.soc;
      changed = true;
    }
    // 车端上报 0 多半是"这项没数据"，不是真的跑不动了 → 当未知处理
    if (vs.evRangeKm >= 1) {
      const t = vs.evRangeKm.toFixed(0);
      if (t !== this.rangeEv) {
        this.rangeEv = t;
        changed = true;
      }
    }
    if (vs.gasRangeKm >= 1) {
      const t = vs.gasRangeKm.toFixed(0);
      if (t !== this.rangeOil) {
        this.rangeOil = t;
        changed = true;
      }
    }
    if (vs.gasPct >= 0 && vs.gasPct !== this.fuelPct) {
      this.fuelPct = vs.gasPct;
      changed = true;
    }
    // 总续航：电 + 油（官方没有单独的总续航字段时这样加）
    if (this.rangeEv.length > 0 && this.rangeOil.length > 0) {
      const tot = String(Number(this.rangeEv) + Number(this.rangeOil));
      if (tot !== this.rangeTotal) {
        this.rangeTotal = tot;
      }
    } else if (this.rangeEv.length > 0 && this.rangeTotal.length === 0) {
      this.rangeTotal = this.rangeEv;
    }
    // 胎压（4 条，bar）
    const tb = vs.tireBar;
    if (tb.length === 4 && (tb[0] > 0 || tb[1] > 0)) {
      const arr = tb.map((v: number) => v.toFixed(1));
      const joined = arr.join(' / ');
      if (joined !== this.tires.join(' / ')) {
        this.tires = arr;
        changed = true;
      }
    }
    // 胎温（车端 4 条，℃；某角胎压无效时该角胎温也当未上报）
    const tt = vs.tireTempC;
    if (tb.length === 4 && tt.length === 4 && (tb[0] > 0 || tb[1] > 0)) {
      const arr2: string[] = [];
      for (let ti = 0; ti < 4; ti++) {
        arr2.push(tb[ti] > 0 ? String(Math.round(tt[ti])) : '');
      }
      if (arr2.join(' / ') !== this.tireTemp.join(' / ')) {
        this.tireTemp = arr2;
        changed = true;
      }
    }
    // 车端也带位置：云端还没有位置时用它兜底（有云端值时不覆盖，云端有地址更完整）
    const cur = this.carLoc;
    if (vs.lat > 0 && vs.lon > 0 && (cur === null || cur.lat === 0)) {
      const loc: CarLoc = {
        ok: true,
        time: '',
        lat: vs.lat,
        lon: vs.lon,
        speed: vs.speed >= 0 ? vs.speed : 0,
        accuracy: 0,
        address: cur === null ? '' : cur.address,
        ageSec: 0,
        nearest: cur === null ? null : cur.nearest
      };
      this.carLoc = loc;
      this.carLocAt = Date.now();
      this.log('[ble] 车端位置（蓝牙）: ' + vs.lat.toFixed(6) + ', ' + vs.lon.toFixed(6));
    }
    // 缓存到本机，冷启动可先用（与云端缓存同一套键）
    Store.setStr('lastSoc', this.socPct >= 0 ? String(this.socPct) : '');
    Store.setStr('lastFuel', this.fuelPct >= 0 ? String(this.fuelPct) : '');
    Store.setStr('lastRangeEv', this.rangeEv);
    Store.setStr('lastRangeOil', this.rangeOil);
    Store.setStr('lastRangeTotal', this.rangeTotal);
    if (changed) {
      this.log('[ble] 已用车端车况更新界面：' + bleStatusSummary(vs));
      this.pushToForms().catch((e: Error) => this.log('[form] ' + e.message));
    }
  }

  private refreshUnlockStatus(): void {
    if (this.unlockEngine === null) {
      return;
    }
    const s = this.unlockEngine.status();
    const off = this.keyData !== null ? this.keyData.offlineCount : -1;
    const at = this.unlockEngine.ackSummary() + (off >= 0 ? ' · 离线次数 ' + off : '');
    if (at !== this.ackText) {
      this.ackText = at;
      if (at.indexOf('钥匙 v-1') >= 0 && !this.needAbandon) {
        this.needAbandon = true;
        this.log('[key] 车端不认识这把钥匙（v-1）→ 先按当前账号找备份自动换钥匙，找不到才提示重签');
        this.fixKeyForAccount('车端不认识钥匙').catch((e: Error) => this.log('[key] 自动换钥匙失败: ' + e.message));
      }
    }
    const prevUnlockState = this.unlockState;
    this.unlockState = s.state;
    this.unlockRssi = s.rssi;
    this.unlockDev = s.deviceName;
    // ★【2026-10-28 20:1x】卡片的 dBm 以前只在"连接状态变化"时才推 →
    //   信号一直在变、卡片却定在第一次的那个数（用户反馈"dbm 卡住了"）。
    //   这里让信号变化也驱动推送：变化 ≥3dB 且距上次 ≥15 秒（系统对卡片刷新有配额，别每 2 秒推）。
    if (s.state === 'armed') {
      const dB = Math.abs(s.rssi - this.lastCardRssi);
      if (dB >= 3 && Date.now() - this.lastRssiPushAt >= 15000) {
        this.lastCardRssi = s.rssi;
        this.lastRssiPushAt = Date.now();
        this.pushToForms().catch((e: Error) => this.log('[form] ' + e.message));
      }
    } else {
      // 断开就把基准清掉：下次连上第一条读数也能立刻推
      this.lastCardRssi = 0;
    }
    // 【2026-10-28 09:3x】状态真变了就立刻推一次卡片（pushToForms 内有签名去重 + 10 分钟兜底），
    // 不再干等 60 秒轮询 —— 卡片的体感变成「解锁那一下就变」。
    if (prevUnlockState !== s.state) {
      this.pushToForms().catch((e: Error) => this.log('[form] ' + e.message));
    }
    // 状态迁移：刚连上 / 刚断开（车端判定钥匙离开会自动上锁）
    if (s.state === 'armed' && this.lastEngineState !== 'armed' && this.unlockOn) {
      this.onCarConnected();
    } else if (this.lastEngineState === 'armed' && s.state !== 'armed') {
      // 不要立刻喊"已锁"：断链可能只是抖动，稳住 5 秒再说（下面统一判定）
      this.linkDownAt = Date.now();
    }
    if (s.state === 'armed') {
      this.linkDownAt = 0;    // 又连上了 → 取消待判定的"已锁"
    } else if (this.linkDownAt > 0 && Date.now() - this.linkDownAt > 5000 && this.unlockOn) {
      this.linkDownAt = 0;
      // 【b6075】断链不再直接写成「已闭锁」（这同样是拿信号猜锁态）。
      // 断链只触发一次真值补拉：车端快照 0.2 秒回来就更新，没回来就保持上一次真值/未知。
      this.log('[lock] 链路断开满 5 秒 → 补拉车端真值（不直接判上锁）');
      this.refreshLockTruth().catch((e: Error) => this.log('[lock] 断链补查真值失败: ' + e.message));
      this.doVehicle().catch((e: Error) => this.log('[lock] 断链补查云端失败: ' + e.message));
      // 【2026-11-24 08:5x】「钥匙离开」才是真正的停车瞬间（人下车、车要下电）：
      // 在这里补一次手机位置上报。实测今早 08:10:22 就是这一跳，
      // 而 NAS 侧的 parkTs 依赖车机挡位数据 —— 车一下电就取不到了，靠不住。
      // 【2026-11-24 14:2x 实测】信号在 -95 阈值边缘时连接 30 秒一次抖，
      // 每抖一次都算「钥匙离开」→ 1 小时上报了 5 次位置。加 30 分钟去抖。
      // 【b6097】钥匙离开 = 人下车 → 记一次「停车位置」。不要求本轮武装过：
      //   用户要的是「下车锁车后标出车位，方便回头找车」，哪怕这趟没开蓝牙也成立。
      //   10 分钟内不重复（断链抖动会连着触发几次）。
      if (Date.now() - this.plParkAt > 10 * 60 * 1000) {
        this.plParkAt = Date.now();
        this.captureAndSend('park').catch((e: Error) => this.log('[phoneloc] ' + e.message));
      }
      this.plArmed = false;
      Store.setStr('plArmed', '0');
    }

    // 【2026-10-23 21:1x 现场】站在车边没开门，车端自己重锁（日志 21:12:43，
    // 当时 RSSI 只有 -81，紧接着我们的写入被拒 2900099）。车端重锁后再靠近它不会自己开，
    // 必须走开再回来 —— 这里用人还贴着车这个事实补一刀云控解锁。
    // 【2026-10-24 14:2x 用户明确要求】只用蓝牙，不做任何云端自动解锁。
    // 原来这里会在"还在车边却掉链"时云控补一次（14:15:10 就是它开的门），已停用。
    // 保护窗口内不主动断开（AutoUnlock 里的 holdRssi 判定会被这里刷新掉）
    if (this.presenceHoldUntil > Date.now() && this.unlockEngine !== null) {
      this.unlockEngine.extendPresence(this.presenceHoldUntil - Date.now());
    }
    this.lastEngineState = s.state;
    // 车旁冷启动兜底：车端只认"由远及近"的接近过程，站在车边开 App 时它看不到这个过程
    this.maybeNearReconnect(s.state, s.rssi);
    // 【2026-11-01 16:1x 用户定调】"弃用按 dbm 算解锁上锁，统一按车机反馈的来"
    //   这里原来有一大段「3 样本均值 ≥ -72 判已解锁 / ≤ -82 判已闭锁」的推断逻辑，
    //   已整段删除。锁态现在只有两个来源：
    //     ① 车端推送 cat8（已闭锁）/ cat9（已解锁）  ← 首选，秒级
    //     ② 云端车况 lockStatus                       ← 蓝牙不在场时兜底
    //   dBm 只用于「连不连车」：建连门槛、主动断链、车旁冷启动重连。
    // 【b6075】「RSSI 3 样本均值 ≥ -72 判解锁 / ≤ -82 判上锁」这套推断连同样本窗口一并删除。
    // 锁态只认车机真值：车端快照（0.2 秒）→ 云端 lockStatus（10~30 秒）→ 指令下发后的车端确认；
    // 都没有就显示「未知」。dBm 只剩建链门槛、主动断链、车旁冷启动重连这三个用途。
    // 【2026-11-15 19:5x 日志实证】车端快照一直说「已闭锁」，RSSI 每 2 秒把磁贴改成
    // 「已解锁」→ 每秒来回跳（19:49:16~19:49:19 连跳三轮）。车端锁态是 0.2 秒真值，
    // 它新鲜时 RSSI 只更新距离计时，不许改锁态。
    const truthFresh = this.vdsLock !== 0 && this.vdsAgeMs >= 0 && this.vdsAgeMs < 15000
      && this.lockTruthAt > 0 && (Date.now() - this.lockTruthAt) < 15000;
    // 【b6075】按用户要求废弃「RSSI 强弱翻转解锁/上锁」这套方案，代码整段删除。
    // 锁态现在只有三个来源，全部是车机真值：
    //   ① 车端快照（vehicleStatus 桥接，0.2 秒级）
    //   ② 云端 lockStatus（车机自己上报，10~30 秒）
    //   ③ 一次明确的开关锁指令下发后被车端确认
    // 都没有就是「未知」，不再拿信号强弱猜。dBm 只剩「连不连得上车」这一个用途。
    if (Date.now() - this.lockTruthSkippedAt > 60000) {
      this.lockTruthSkippedAt = Date.now();
      this.log('[lock] RSSI ' + s.rssi + 'dBm 只用于建链/断链，不参与锁态'
        + (truthFresh ? '（车端锁态新鲜 ' + this.vdsAgeMs + 'ms）' : '（车端锁态未取到，界面保持未知/上次真值）'));
    }
  }

  /** 开关切换:开 = 起长时任务 + 进扫描;关 = 断会话 + 停后台任务 */
  private async toggleUnlock(on: boolean): Promise<void> {
    if (this.unlockEngine === null) {
      this.toast('引擎未就绪');
      this.unlockOn = false;
      return;
    }
    if (!on) {
      this.unlockEngine.stop('用户关闭');
      this.unlockOn = false;
      this.refreshUnlockStatus();
      return;
    }
    if (this.keyData === null) {
      const saved = Store.str('keyData', '');
      if (saved.length === 0) {
        this.toast('先签发钥匙');
        this.unlockOn = false;
        return;
      }
      this.keyData = parseKeyData(saved);
    }
    const k = await this.deviceKey();
    const cfg: SessionConfig = {
      keyAlias: this.phone + this.deviceId(),
      userName: this.phone,
      deviceId: this.deviceId(),
      deviceModel: this.deviceModel(),
      seid: this.keyData!.seid
    };
    const ac: AutoUnlockConfig = defaultConfig();
    // 界面可调阈值：从 Store 读回（没存过就用默认）
    this.thUnlock = Store.num('thUnlock', ac.minConnectRssi);
    this.thHold = Store.num('thHold', ac.holdRssi);
    // 与引擎同一套兜底：保持门槛比建连门槛高太多 → 对齐（避免界面显示和实际生效不一致）
    if (this.thHold > this.thUnlock + 10) {
      this.thHold = Math.max(this.thUnlock - 5, -115);
    }
    this.thTicks = Store.num('thTicks', ac.holdTicks);
    this.thSamples = Store.num('thSamples', ac.rssiSamples);
    this.thSend = Store.num('thSend', Rssi.TH_SEND_DEFAULT);
    // 首装/重装（本地没有 cfgSynced 标记）→ 先拉服务器那份；以后每次启动只把本地推上去
    if (Store.num('cfgSynced', 0) === 0) {
      this.bootstrapCfg();
    }
    this.strictGate = Store.str('strictGate', '1') !== '0';
    this.thOpen = Store.str('thOpen', '0') === '1';
    this.loadFav();
    const savedTitle = Store.str('carTitle', '');
    if (savedTitle.length > 0) {
      this.carTitle = savedTitle;
    }
    ac.minConnectRssi = this.thUnlock;
    ac.holdRssi = this.thHold;
    ac.holdTicks = this.thTicks;
    ac.rssiSamples = this.thSamples;
    const savedId = Store.str('lastCarId', '');
    if (savedId.length > 0) {
      ac.targetDeviceIds = [savedId];
    }
    this.unlockEngine.setConfig(ac);
    this.unlockEngine.applyThresholds(this.thUnlock, this.thHold, this.thTicks,
      this.thSamples);
    this.unlockEngine.setUnlockSendRssi(this.thSend);
    this.unlockEngine.setStrictGate(this.strictGate);
    // 只打一次（这个方法会被 aboutToAppear 和 onPageShow 各调一次）
    if (!this.cfgLogged) {
      this.cfgLogged = true;
    this.log('[cfg] holdRssi=' + ac.holdRssi + ' holdTicks=' + ac.holdTicks +
      ' nearRssi=' + ac.nearRssi + ' armedPollMs=' + ac.armedPollMs);
    }
    // 【2026-10-23 07:05】纯蓝牙无钥匙进入已打通 → 默认不再走云端自动解锁。
    // 云端保留为手动按钮（解锁/上锁），必要时可把下面的开关打开做兜底。
    // 【2026-10-23 07:16】云端兜底默认关闭（纯蓝牙自动解锁已打通）。
    // 之前 UI 绑的是 bleOnly（true=纯蓝牙），与"云端兜底"文案意思相反，导致显示 OFF 其实是云端开着。
    // 【2026-10-24 09:4x】曾把默认改为打开：蓝牙偶发没解开时用云端 opr=1 补一刀。
    // 【2026-11-15 09:4x 用户定调：改成关】默认关闭，只有用户自己在这里拨开才启用。
    // 注意这条只管「自动解锁时的云端兜底」；云端车控（71 条指令）不受影响。
    // 老设备上已存的值优先（他的手机 10-27 就存了 '0'，拨开才变 '1'）。
    const savedCf = Store.str('cloudFallback2', '');
    this.cloudFallback = savedCf.length === 0 ? false : savedCf === '1';
    const savedCc = Store.str('cloudCmdOn', '');
    this.cloudCmdOn = savedCc.length === 0 ? true : savedCc === '1';
    const savedBf = Store.str('bleFirstOn', '');
    this.bleFirstOn = savedBf.length === 0 ? true : savedBf === '1';

    this.log('[cfg] 车控通道=' + (this.cloudCmdOn ? '云端' : '蓝牙')
      + (this.cloudCmdOn ? (' · 蓝牙优先=' + (this.bleFirstOn ? '开' : '关')) : '（只用蓝牙，蓝牙优先不适用）'));
    const savedNr = Store.str('nearReconnect', '');
    this.nearReconnectOn = savedNr.length === 0 ? false : savedNr === '1';
    this.log('[cfg] 云端兜底解锁=' + (this.cloudFallback ? '开' : '关')
      + ' · 车边重连=' + (this.nearReconnectOn ? '开' : '关'));
    const savedBle = Store.str('bleOnly', '');
    this.bleOnly = savedBle.length === 0 ? !this.cloudFallback : savedBle === '1';
    this.unlockEngine.setBleOnly(this.bleOnly);
    const err = await this.unlockEngine.start(this.keyData!, k, cfg);
    // 【2026-10-23 07:25】关键修复：程序置 isOn=true 会触发一次 onChange，导致这里被调用第二次，
    // 而 start() 第二次返回 "自动解锁已在运行" → 原来当错误处理把开关弹回关（状态却是 scanning）。
    // "已在运行" 必须视为成功。
    if (err.length > 0 && err.indexOf('已在运行') < 0) {
      this.toast(err);
      this.unlockOn = false;
    } else {
      this.unlockOn = true;
    }
    this.refreshUnlockStatus();
  }

  /** 从 getKeyList 的 data 里取所有 keyID */
  /** 从 getSharedKeys / getSharedKeysByUserName 的返回里挖 keyID（businessObj.currentKey 优先） */

  /**
   * 解析 getWhiteListByVINList 的 data：
   *   data = {"businessObj":{"whiteLists":[{"whiteListRawData":"<base64 protobuf>","whiteListDataVer":N}]}}
   *   protobuf 里 field 4 = repeated string(keyID)。
   */

  /**
   * 从各种响应里取出 KEY_DATA 的 base64 原文。服务端有两个形状：
   *   1) 直接就是 base64（MIIB… 开头）
   *   2) JSON：{"keyID":…,"keyDataVer":…,"keyRawData":"MIIB…"} 或 businessObj.keyRawDataList[0].keyRawData
   */
  /**
   * 【2026-10-28 15:3x】取「重新分享得到的共享钥匙」并落地。
   * 场景：副号被车主重新分享后，新钥匙在 getSharedKeys / getSharedKeysByVin 里，
   *      而 getKeyList 那条路取到的还是旧签发的原文（mobilePubkey 是旧公钥，本机用不了）。
   * 只有 mobilePubkey 与本机公钥一致才落地；否则返回 false，交给上层保留旧钥匙。
   */
  private async pullSharedKeyForMe(): Promise<boolean> {
    try {
      const un = this.userName.length > 0 ? this.userName : this.phone;
      const serial = this.serialNo();
      let ids: string[] = [];
      const sv = await Provision.getSharedKeysByVin(this.token, un, this.deviceId(), this.vin, serial);
      ids = sharedKeyIDsOf(sv.data);
      this.log('[key] 按 VIN 查共享钥匙: code=' + sv.code + ' 共 ' + ids.length + ' 把'
        + (ids.length > 0 ? ' 首把=' + ids[0] : ''));
      if (ids.length === 0) {
        const sk = await Provision.getSharedKeys(this.token, un, serial);
        ids = keyIDsOf(sk.data);
        this.log('[key] 按 userName 查共享钥匙: code=' + sk.code + ' 共 ' + ids.length + ' 把'
          + (ids.length > 0 ? ' 首把=' + ids[0] : ''));
      }
      if (ids.length === 0) {
        this.log('[key] 没有任何共享钥匙');
        return false;
      }
      let resp = await Provision.activeKeyByID(this.token, un, this.deviceId(), ids[0], serial);
      this.log('[key] 激活共享钥匙: code=' + resp.code + ' ' + resp.message);
      if (!resp.ok) {
        this.log('[key] 激活失败 → 直接下载原文');
        resp = await Provision.downloadKeyRawDataByKeyIDList(this.token, un, this.deviceId(), ids, serial);
        this.log('[key] 下载共享钥匙原文: code=' + resp.code + ' ' + resp.message);
      }
      if (!resp.ok) {
        return false;
      }
      const raw = this.keyRawFromDownload(resp.data);
      if (raw.length === 0) {
        this.log('[key] 共享钥匙里没有 keyData 原文');
        return false;
      }
      const kd = parseKeyData(raw);
      const myPub = Store.str('devicePubDer', '');
      if (myPub.length > 0 && kd.mobilePubkey.length > 0 && kd.mobilePubkey !== myPub) {
        this.log('[key] 共享钥匙也不是为本机签发的（keyID=' + kd.keyID.substring(0, 8) + '…）→ 放弃');
        return false;
      }
      // 落地（保留旧钥匙作回滚副本）
      const prev = Store.str('keyData', '');
      if (prev.length > 0 && prev !== raw) {
        Store.setStr('keyDataPrev', prev);
        Store.setStr('keyIDPrev', Store.str('keyID', ''));
      }
      Store.setStr('keyData', raw);
      Store.setStr('keyID', kd.keyID);
      KeyStore.put(KEY_ALIAS, raw)
        .then((err: string) => {
          if (err !== '') {
            this.log('[key] Asset 写入失败 → ' + err);
          }
        })
        .catch((e: Error) => this.log('[key] Asset 写入异常: ' + e.message));
      this.keyData = kd;
      this.keyIssued = true;
      this.keyInfo = 'keyID=' + kd.keyID + ' · ver=' + kd.keyVersion;
      this.needAbandon = false;
      this.log('[key] ✅ 已换上重新分享的钥匙: ' + this.keyInfo);
      this.toast('已换用重新分享的钥匙');
      this.pushToForms().catch((e: Error) => this.log('[form] ' + e.message));
      return true;
    } catch (e) {
      this.log('[key] 取共享钥匙异常: ' + (e as Error).message);
      return false;
    }
  }

  private keyRawFromDownload(dataJson: string): string {
    if (dataJson.length === 0) {
      return '';
    }
    const t = dataJson.trim();
    if (t.indexOf('MII') === 0) {
      return t;
    }
    try {
      const obj = JSON.parse(t) as Record<string, Object>;
      const direct = this.pickRaw(obj);
      if (direct.length > 0) {
        return direct;
      }
      const bo = obj['businessObj'];
      if (bo !== undefined && bo !== null) {
        const boObj = bo as Record<string, Object>;
        const fromBo = this.pickRaw(boObj);
        if (fromBo.length > 0) {
          return fromBo;
        }
        const l = boObj['keyRawDataList'];
        if (l !== undefined && l !== null && Array.isArray(l)) {
          const arr = l as Object[];
          if (arr.length > 0) {
            const e = arr[0] as Record<string, Object>;
            const v = e['keyRawData'];
            if (v !== undefined && v !== null) {
              return String(v);
            }
          }
        }
      }
      const l2 = obj['keyRawDataList'];
      if (l2 !== undefined && l2 !== null && Array.isArray(l2)) {
        const arr2 = l2 as Object[];
        if (arr2.length > 0) {
          const e2 = arr2[0] as Record<string, Object>;
          const v2 = e2['keyRawData'];
          if (v2 !== undefined && v2 !== null) {
            return String(v2);
          }
        }
      }
    } catch (e) {
      // 不是 JSON，也不像 base64，按空处理
    }
    return '';
  }

  /** 从对象里挑 keyRawData / keyData / keyRaw 任一字段 */
  private pickRaw(o: Record<string, Object>): string {
    const keys: string[] = ['keyRawData', 'keyData', 'keyRaw'];
    for (let i = 0; i < keys.length; i++) {
      const v = o[keys[i]];
      if (v !== undefined && v !== null) {
        const s = String(v);
        if (s.indexOf('MII') === 0) {
          return s;
        }
      }
    }
    return '';
  }

  /** 从 getKeyList 的 data 里取第一把钥匙的 [keyID, keyStatus]（取不到就返回空数组） */
  private firstKeyInfo(dataJson: string): string[] {
    const out: string[] = [];
    try {
      const obj = JSON.parse(dataJson) as Record<string, Object>;
      let arr: Object[] | null = null;
      const kl = obj['keyList'];
      if (kl !== undefined && kl !== null && Array.isArray(kl)) {
        arr = kl as Object[];
      } else if (Array.isArray(obj)) {
        arr = obj as Object[];
      }
      if (arr !== null && arr.length > 0) {
        const e = arr[0] as Record<string, Object>;
        if (e['keyID'] !== undefined && e['keyID'] !== null) {
          out.push(String(e['keyID']));
        }
        if (e['keyStatus'] !== undefined && e['keyStatus'] !== null) {
          out.push(String(e['keyStatus']));
        }
      }
    } catch (e) {
      // 结构不认识就算了，日志里已有原始 data
    }
    return out;
  }

  private deviceId(): string {
    // 云端把「登录时的 seriesNo」和该账号的 deviceID 绑在一起：
    // 数字钥匙接口传别的值会 110516（userName 最后一次登录不是在该 deviceID 上）。
    // Android 端登录的 seriesNo 与后续 deviceID 就是同一个值（G1/r.java:119 vs p073y1/A0.java → C0798a.a()），
    // 所以我们全程只用这一个身份。
    return this.serialNo();
  }

  /**
   * 导出车况原始 JSON 的诊断信息（验证云端到底给不给车位置）：
   *   ① 列出所有键（正则扫原文，比递归解析稳）
   *   ② 专门找 lat/lon/gps/pos/coord 类键并打出值
   *   ③ 原文另存到沙箱 filesDir，日志里给出路径
   */
  /** 从原始 JSON 文本里按花括号配对截出某个键对应的完整对象（导出嵌套结构用） */
  private jsonObjectAt(raw: string, key: string): string {
    const pos = raw.indexOf('"' + key + '"');
    if (pos < 0) {
      return '';
    }
    const open = raw.indexOf('{', pos);
    if (open < 0) {
      return '';
    }
    let depth = 0;
    for (let i = open; i < raw.length; i++) {
      const ch = raw.charAt(i);
      if (ch === '{') {
        depth++;
      } else if (ch === '}') {
        depth--;
        if (depth === 0) {
          const seg = raw.substring(open, i + 1);
          return seg.length > 900 ? seg.substring(0, 900) + '…' : seg;
        }
      }
    }
    return '';
  }

  private dumpVehicleJson(): void {
    if (this.lastVehicleJson.length === 0) {
      this.toast('先点「刷新」读取一次车况');
      return;
    }
    const raw = this.lastVehicleJson;
    this.log('[dump] ===== 车况原始导出 =====');
    this.log('[dump] 长度 ' + raw.length + ' 字节');
    // ① 所有键（去重）
    const keySet: string[] = [];
    const reKey = new RegExp('"([A-Za-z0-9_]{2,40})"\\s*:', 'g');
    let m = reKey.exec(raw);
    while (m !== null) {
      const k = m[1];
      if (keySet.indexOf(k) < 0) {
        keySet.push(k);
      }
      m = reKey.exec(raw);
    }
    this.log('[dump] 键共 ' + keySet.length + ' 个');
    let chunk = '';
    for (let i = 0; i < keySet.length; i++) {
      chunk += (i === 0 ? '' : ',') + keySet[i];
      if (chunk.length > 700) {
        this.log('[dump] 键: ' + chunk);
        chunk = '';
      }
    }
    if (chunk.length > 0) {
      this.log('[dump] 键: ' + chunk);
    }
    // ② 疑似位置字段
    const rePos = new RegExp('"([A-Za-z0-9_]*(?:lat|lon|lng|gps|pos|coord|location)[A-Za-z0-9_]*)"\\s*:\\s*("?[-0-9.]{1,20}"?)', 'gi');
    const hits: string[] = [];
    let pm = rePos.exec(raw);
    while (pm !== null) {
      hits.push(pm[1] + '=' + pm[2]);
      pm = rePos.exec(raw);
    }
    if (hits.length === 0) {
      this.log('[dump] ⚠ 没找到疑似经纬度字段（云端可能不给位置）');
    } else {
      this.log('[dump] ✅ 疑似位置字段: ' + hits.join(' | '));
    }
    // 【2026-10-31 14:1x】②b 车身/空调/门窗/锁/座椅 这些键的**值**也打出来。
    // 之前只打键名，值看不到，所以车窗/天窗语义一直没法确认。
    const wantKey = new RegExp('^(.*(door|cover|window|sky|air|clm|lock|trunk|seat|defrost|thermal).*)$', 'i');
    const kv: string[] = [];
    for (let i = 0; i < keySet.length; i++) {
      if (!wantKey.test(keySet[i])) {
        continue;
      }
      const reVal = new RegExp('"' + keySet[i] + '"\\s*:\\s*([^,}\\]]{0,24})', 'i');
      const vm = reVal.exec(raw);
      if (vm !== null) {
        kv.push(keySet[i] + '=' + vm[1].trim());
      }
    }
    if (kv.length === 0) {
      this.log('[dump] ⚠ 没找到车身/空调/门窗字段');
    } else {
      let line = '';
      for (let i = 0; i < kv.length; i++) {
        const piece = (line.length === 0 ? '' : ' | ') + kv[i];
        if (line.length + piece.length > 800) {
          this.log('[dump] 值: ' + line);
          line = '';
          this.log('[dump] 值: ' + kv[i]);
        } else {
          line += piece;
        }
      }
      if (line.length > 0) {
        this.log('[dump] 值: ' + line);
      }
    }

    // 【2026-10-31 14:1x】②c 把几个**嵌套对象**整段打出来（正则只能抓到第一个子键，不够用）：
    //   windowStatus / airconditionStatus / doorCoverStatus / lockStatus / seatStatus
    const parents: string[] = ['windowStatus', 'airconditionStatus', 'doorCoverStatus', 'lockStatus', 'seatStatus'];
    for (let i = 0; i < parents.length; i++) {
      const seg = this.jsonObjectAt(raw, parents[i]);
      if (seg.length === 0) {
        this.log('[dump] ' + parents[i] + ' = (未找到)');
      } else {
        this.log('[dump] ' + parents[i] + ' = ' + seg);
      }
    }

    // ③ 原文另存一份
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const path = ctx.filesDir + '/vehicle-dump-' + Date.now() + '.json';
      const f = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.writeSync(f.fd, raw);
      fs.closeSync(f.fd);
      this.log('[dump] 已存: ' + path);
    } catch (e) {
      this.log('[dump] 存文件失败: ' + (e as Error).message);
    }
    this.toast('已导出，去调试页看 [dump] 那几行');
  }

  /** 磁贴状态与卡片共用存储：卡片上点过的结果，App 打开时要能看到 */
  private restoreTileState(): void {
    this.lockOpen = Store.str('cardLockOpen', '0') === '1';
    // 【2026-10-24 09:1x 用户反馈】"每次打开 App 车锁都显示已解锁"。
    // 原因是启动时把上次存的 cardLockKnown/cardLockOpen 直接拿来显示，
    // 那一刻还没读任何真实数据 → 每次冷启动都先显示一个凭空的"已解锁"。
    // 现在启动一律按"状态未知"，等云端回读或车端事件再定：
    this.lockKnown = false;
    this.cloudLockDisagree = 0;
    this.log('[tile] 启动时车锁状态未知，等云端/车端数据（不再沿用上次记忆）');
    this.trunkOpen = Store.str('cardTrunkOpen', '0') === '1';
  }

  private serialNo(): string {
    let s = Store.str('serialNo', '');
    if (s.length === 0) {
      s = Math.random().toString(36).substring(2, 18);
      Store.setStr('serialNo', s);
    }
    return s;
  }

  /**
   * 【2026-10-23 06:35】之前硬编码 "HarmonyOS"，导致握手体 85 字节（官方基准 81），
   * 且车端固件可能按机型字段区分"真实手机钥匙 / 未知设备"。改为上报真实机型
   * （如 PLA-AL10 / ALN-AL00），与官方 App 的行为一致。
   */
  private deviceModel(): string {
    try {
      const m = deviceInfo.productModel;
      if (m !== undefined && m !== null && m.length > 0) {
        return m;
      }
    } catch (e) {
      // 忽略，走兜底
    }
    return 'HarmonyOS';
  }

  /** 同一条提示只写一次（状态变了换 key 才会再写）—— 防止周期巡检把日志刷爆 */
  private logOnce(key: string, m: string): void {
    if (this.logOnceSeen.indexOf(key) >= 0) {
      return;
    }
    this.logOnceSeen.push(key);
    this.log(m);
  }

  private log(m: string): void {
    // 【2026-10-29 21:2x】日志统一脱敏：手机号/邮箱打码，帧与 hex 保持原样（见 core/Privacy.ets）
    const line = new Date().toTimeString().substring(0, 8) + ' ' + maskLogLine(m);
    // 【2026-10-24 19:5x】同时落盘：hdc 可直接 file recv，不依赖"上传日志"按钮
    LogFile.append(line);
    // 缓冲区始终记录（暂停期间也不丢），只是暂停时不刷新界面
    this.logBuffer.unshift(line);
    // 【2026-10-31 10:5x】上限 400 → 1500：车况日志每分钟十几行，
    // 400 行只够攒十几分钟，现场按完直进直出再上传，[rpa] 那几行早被挤掉了。
    if (this.logBuffer.length > 1500) {
      this.logBuffer = this.logBuffer.slice(0, 1500);
    }
    // RPA 轨迹单独留一份（不受其它噪音影响，上传时附在末尾）
    if (line.indexOf('[rpa]') >= 0) {
      this.rpaTrace = [line].concat(this.rpaTrace).slice(0, 400);
    }
    if (this.logPaused) {
      return;
    }
    const next = this.logs.slice();
    next.unshift(line);
    this.logs = next.slice(0, 200);
  }

  /** 从车况 JSON 里抠出某个键的原始片段（对象也能看，解决 [object Object]） */
  private rawSlice(json: string, key: string, len: number = 220): string {
    const i = json.indexOf('"' + key + '"');
    if (i < 0) {
      return '';
    }
    return json.substring(i, Math.min(json.length, i + len));
  }

  /** 取某 opr 的官方 value（CAN 指令字），没有就返回空串 */
  private officialValue(opr: number): string {
    const c = findCmd(opr);
    return c === null ? '' : c.value;
  }

  /**
   * 云控测试专用日志：进独立缓冲（页面里单独显示），同时镜像到主日志（[cst] 前缀）
   */
  private cstLog(m: string): void {
    const d = new Date();
    const t = ('0' + d.getHours()).slice(-2) + ':' + ('0' + d.getMinutes()).slice(-2)
      + ':' + ('0' + d.getSeconds()).slice(-2);
    this.cstLogs = [(t + ' · ' + m)].concat(this.cstLogs).slice(0, 200);
    this.log('[cst] ' + m);
  }

  /**
   * 指令显示名：优先用用户在「云控测试」里打过的标签（Store oprTag_<opr>），
   * 没打过才用内置名称。用户明确要求「按我打的标签来」。
   */
  /** 把手机已配对蓝牙设备（含车端钥匙设备）记进日志 */
  private dumpPairedBt(): void {
    try {
      const arr: string[] = btConnection.getPairedDevices();
      if (arr === undefined || arr === null || arr.length === 0) {
        this.log('[bt] 已配对设备: 0 个');
        return;
      }
      const parts: string[] = [];
      for (let i = 0; i < arr.length; i++) {
        const id = arr[i];
        let nm = '';
        try {
          nm = btConnection.getRemoteDeviceName(id);
        } catch (e) {
          nm = '?';
        }
        parts.push(nm + '(' + id + ')');
      }
      this.log('[bt] 已配对设备 ' + arr.length + ' 个: ' + parts.join(' · '));
    } catch (e) {
      this.log('[bt] 读已配对设备失败: ' + (e as Error).message);
    }
  }

  /**
   * 该指令是否「与当前车况一致」——一致就把按钮点亮，让用户不看文字也能知道现在开还是关。
   * 目前能确定的只有车门锁（云端 lockStatus 已解析到 lockKnown/lockOpen）；
   * 车窗/天窗/空调要等车况里那几位解出来（正在做）。
   */
  /**
   * 【2026-11-08 13:2x】下车忘关窗检测：车已上锁，但四窗还有开度 >0。
   * 数据来源：云端 windowStatus 解出来的 winPct（16=关，>16 是开度）。
   * 只做提醒 + 一键关窗（opr=8），不自动发指令。
   */
  private winOpenWarn(): boolean {
    if (!this.lockKnown || this.lockOpen) {
      return false;
    }
    for (let i = 0; i < this.winPct.length; i++) {
      if (this.winPct[i] > 0) {
        return true;
      }
    }
    return false;
  }

  /** 有过开度且现在上锁 → 弹一次胶囊提醒（半小时内不重复） */
  /** 提醒节流：同一件事 30 分钟内只弹一次 */
  private lastWinWarnAt: number = 0;

  /** 已上锁但车窗还开着 → 弹一次胶囊（只提醒，不下发指令） */
  private checkWinWarn(): void {
    if (!this.winOpenWarn()) {
      return;
    }
    if (Date.now() - this.lastWinWarnAt < 1800000) {
      return;
    }
    this.lastWinWarnAt = Date.now();
    this.resultPill('车窗还开着（断开后车端会自动关窗）', false, 6000);
    this.log('[win] 已上锁但车窗仍开着 → 提醒一次（开度 ' + this.winPct.join('/') + '）');
  }

  /**
   * 【2026-11-08 13:3x 定案：不做自动关窗】
   * 车端自己就有：手册 477 行「无感进出…离开有效范围时车辆自动闭锁」，
   * 用户在实车上确认「蓝牙断开后车会自动锁，窗也会自动关」。
   * 我们再补一条 opr=8 属于重复下发，还可能和车端逻辑打架 → 撤掉。
   * 只保留「发现已上锁但窗还开着」的提醒（数据驱动，车端行为异常时才有用）。
   */

  /** 有效锁态：有在途的锁指令就先用期望态点亮，保证点了立刻有反馈 */
  private lockEffOpen(): boolean {
    if (this.wishOpr === 1) {
      return true;
    }
    if (this.wishOpr === 2) {
      return false;
    }
    return this.lockOpen;
  }

  /** 这一对里的「反向指令」（点了开就先把关的灯灭掉） */
  private wishOpposites(opr: number): number[] {
    if (opr === 1) {
      return [2];
    }
    if (opr === 2) {
      return [1];
    }
    if (opr === 10) {
      return [11, 12];
    }
    if (opr === 11) {
      return [10, 12];
    }
    if (opr === 12) {
      return [10, 11];
    }
    if (opr === 23) {
      return [24];
    }
    if (opr === 24) {
      return [23];
    }
    if (opr === 7) {
      return [8, 9];
    }
    if (opr === 8) {
      return [7, 9];
    }
    if (opr === 9) {
      return [7, 8];
    }
    return [];
  }

  /** 设置在途期望（ms 内车端没确认就自动撤） */
 
  /**
   * 按族清理：只有「状态更新属于这条在途指令的族」且「结果与期望一致」时才撤掉期望。
   * 【2026-11-08 10:5x 用户实测三段跳：解锁亮 → 闭锁亮 → 解锁亮】
   * 原因是 clearWish 挂得太宽：一次无关的车况刷新（后备箱/空调/车窗任一更新）就把它清掉了，
   * 图标短暂回到旧的 lockOpen（闭锁），等 cat9 到了才又变解锁。
   * 现在：族不对 → 完全不动；族对但结果相反 → 仍按期望显示（等确认或超时撤回）。
   */
  private clearWishFamily(family: number[], matched: boolean, why: string): void {
    if (this.wishOpr < 0) {
      return;
    }
    let same = false;
    for (let i = 0; i < family.length; i++) {
      if (family[i] === this.wishOpr) {
        same = true;
      }
    }
    if (!same) {
      return;
    }
    if (!matched) {
      this.log('[wish] 状态与在途期望相反（' + why + '）→ 图标继续按期望显示，等车端确认或超时');
      return;
    }
    this.clearWish(why);
  }

  private clearWish(why: string): void {
    if (this.wishOpr < 0) {
      return;
    }
    const was = this.wishOpr;
    this.wishOpr = -1;
    if (this.wishTimer >= 0) {
      clearTimeout(this.wishTimer);
      this.wishTimer = -1;
    }
    this.log('[wish] 车端给结果了，撤掉在途期望 opr=' + was + '（' + why + '）');
  }

  private cmdStateActive(opr: number): boolean {
    // ── 第一优先：在途指令（点下去立刻亮，不等车端） ──
    if (this.wishOpr === opr) {
      return true;
    }
    if (this.wishOpr >= 0) {
      const opp: number[] = this.wishOpposites(this.wishOpr);
      for (let i = 0; i < opp.length; i++) {
        if (opp[i] === opr) {
          return false;         // 同一对里的反向按钮先灭掉
        }
      }
    }
    // ── 其次：车端/云端已知的真实状态 ──
    if (opr === 1) {
      return this.lockEffOpen();
    }
    if (opr === 2) {
      return !this.lockEffOpen();
    }
    // 后备箱（云端 trunkStatus 已解析到 trunkOpen）
    if (opr === 10) {
      return this.trunkOpen;
    }
    if (opr === 11 || opr === 12) {
      return !this.trunkOpen;
    }
    // 空调：用最后一次确认的开关状态
    if (opr === 23) {
      return this.acOnKnown;
    }
    if (opr === 24) {
      return !this.acOnKnown;
    }
    // 车窗：任一窗开度 >0 就算「开着」，全 0 就算「关着」
    if (opr === 7 || opr === 9) {
      let anyOpen = false;
      for (let i = 0; i < this.winPct.length; i++) {
        if (this.winPct[i] > 0) {
          anyOpen = true;
        }
      }
      return anyOpen;
    }
    if (opr === 8) {
      let allClosed = true;
      let known = false;
      for (let i = 0; i < this.winPct.length; i++) {
        if (this.winPct[i] >= 0) {
          known = true;
          if (this.winPct[i] > 0) {
            allClosed = false;
          }
        }
      }
      return known && allClosed;
    }
    return false;
  }

  private cmdLabel(opr: number, fallback: string): string {
    // 读 tagRev 触发重绘（Store 不是 ArkUI 状态）
    if (this.tagRev < 0) {
      this.log('[cst] tagRev 异常');
    }
    // 【2026-10-31 12:1x】优先用指令表里的官方名称，自定义标签只在表里查不到这个 opr 时兜底。
    // 原来是反过来的：探测期随手打的标签（opr7 被打成「车窗透风」、opr8「关闭车窗」）
    // 一直覆盖着真名，界面上就永远看不到「全开」——用户在车上直接说「没有全开的按键」。
    if (fallback.length > 0) {
      return fallback;
    }
    const t = this.oprTag(opr);
    return t.length > 0 ? t : ('opr ' + opr);
  }

  /**
   * 【2026-10-25 22:4x】钥匙有效期文字。
   * 车端/服务端把"永久"表示成很远的 endTime（实测永久那把是 3292981091 = 2074-05-08），
   * 所以超过 30 年就直接写「永久有效」，否则给出到期日与剩余天数。
   */
  /** 秒级时间戳 → 「永久有效 / 有效期至 …（剩 N 天） / 已过期」 */
  private fmtEnd(sec: string): string {
    if (this.srcTick < 0) {
      return '';
    }
    const end = Number(sec);
    if (!isFinite(end) || end <= 0) {
      return '';
    }
    const d = new Date(end * 1000);
    const ymd = d.getFullYear() + '-' + ('0' + (d.getMonth() + 1)).slice(-2) + '-' + ('0' + d.getDate()).slice(-2);
    const leftDays = Math.floor((end * 1000 - Date.now()) / 86400000);
    if (leftDays > 365 * 30) {
      return '永久有效（' + ymd + '）';
    }
    if (leftDays < 0) {
      return '已过期（' + ymd + '）';
    }
    return '有效期至 ' + ymd + '（剩 ' + leftDays + ' 天）';
  }

  /**
   * 从账号侧（服务端）查这把钥匙当前的有效期。
   * 车主在官方 App 改期限后，本地 keyData 不会自动变，只有服务端是准的：
   *   ① getKeyListByUserName 按 keyID 匹配 → endTime / keyDataVer
   *   ② 列表里没有（被分享账号）→ getSharedKeys 的 currentKey.endTime
   */
  private async refreshKeyEndFromAccount(): Promise<void> {
    if (this.token.length === 0 || this.userName.length === 0) {
      return;
    }
    const kd = this.keyData;
    const serial = this.serialNo();
    try {
      const kl = await Provision.getKeyList(this.token, this.userName, this.deviceId(), serial);
      let arr: Object[] | null = null;
      const obj = JSON.parse(kl.data) as Record<string, Object>;
      const listObj = obj['keyList'];
      if (listObj !== undefined && listObj !== null && Array.isArray(listObj)) {
        arr = listObj as Object[];
      }
      let picked: Record<string, Object> | null = null;
      if (arr !== null) {
        for (let i = 0; i < arr.length; i++) {
          const e = arr[i] as Record<string, Object>;
          if (kd !== null && e['keyID'] !== undefined && String(e['keyID']) === kd.keyID) {
            picked = e;
            break;
          }
        }
        if (picked === null && arr.length > 0) {
          picked = arr[0] as Record<string, Object>;
        }
      }
      if (picked !== null) {
        if (picked['endTime'] !== undefined && picked['endTime'] !== null) {
          this.keyEndServer = String(picked['endTime']);
        }
        if (picked['keyDataVer'] !== undefined && picked['keyDataVer'] !== null) {
          this.keyVerServer = String(picked['keyDataVer']);
        }
        this.keyEndServerSrc = '钥匙列表';
        this.log('[valid] 服务器有效期: end=' + this.keyEndServer + ' ver=' + this.keyVerServer
          + '（本地 ver=' + (kd === null ? '无' : kd.keyVersion) + '）');
        return;
      }
      const sv = await Provision.getSharedKeysByVin(this.token, this.userName, this.deviceId(), this.vin, serial);
      const sobj = JsonSafe.obj(sv.data);
      const bo = sobj['businessObj'];
      if (bo !== undefined && bo !== null) {
        const cur = (bo as Record<string, Object>)['currentKey'];
        if (cur !== undefined && cur !== null) {
          const ce = cur as Record<string, Object>;
          if (ce['endTime'] !== undefined && ce['endTime'] !== null) {
            this.keyEndServer = String(ce['endTime']);
          }
          if (ce['keyDataVer'] !== undefined && ce['keyDataVer'] !== null) {
            this.keyVerServer = String(ce['keyDataVer']);
          }
          this.keyEndServerSrc = '共享钥匙';
          this.log('[valid] 服务器有效期(共享): end=' + this.keyEndServer + ' ver=' + this.keyVerServer);
        }
      }
    } catch (e) {
      this.log('[valid] 查服务器有效期失败: ' + (e as Error).message);
    }
  }

  /** 服务端有效期与本地是否不一致（不一致 = 本地钥匙落后） */
  private keyEndDiffers(): boolean {
    const kd = this.keyData;
    if (kd === null || this.keyEndServer.length === 0) {
      return false;
    }
    return this.keyEndServer !== kd.endTime;
  }

  private keyValidText(): string {
    if (this.srcTick < 0) {
      return '';
    }
    const kd = this.keyData;
    if (kd === null || kd.endTime.length === 0) {
      return '';
    }
    const end = Number(kd.endTime);
    if (!isFinite(end) || end <= 0) {
      return '';
    }
    const d = new Date(end * 1000);
    const ymd = d.getFullYear() + '-' + ('0' + (d.getMonth() + 1)).slice(-2) + '-' + ('0' + d.getDate()).slice(-2);
    const leftDays = Math.floor((end * 1000 - Date.now()) / 86400000);
    if (leftDays > 365 * 30) {
      return '永久有效（' + ymd + '）';
    }
    if (leftDays < 0) {
      return '已过期（' + ymd + '）';
    }
    return '有效期至 ' + ymd + '（剩 ' + leftDays + ' 天）';
  }

  /** 某个 opr 的标签（持久化在 Store） */
  private oprTag(opr: number): string {
    try {
      return Store.str('oprTag_' + opr, '');
    } catch (e) {
      return '';
    }
  }

  /** 编号按钮的文字：有标签就两行显示（编号 + 标签） */

  /** 清掉所有 opr 标签 */
  private clearTags(): void {
    for (let i = 1; i <= 90; i++) {
      try {
        Store.setStr('oprTag_' + i, '');
      } catch (e) {
        // 忽略
      }
    }
    this.tagRev++;
    this.cstLog('已清空全部标签');
  }

  private oprButtons(): number[] {
    // 【2026-10-27】原来写死 1..46 —— opr=47「一键启动」/48「导航下发」/67「关闭视频」
    // 全都没有按键，界面上就"没有启动按键"。改为直接从指令表取，表里有几条就有几个键。
    const out: number[] = [];
    for (let i = 0; i < CLOUD_CMDS.length; i++) {
      const o: number = CLOUD_CMDS[i].opr;
      if (out.indexOf(o) < 0) {
        out.push(o);
      }
    }
    if (out.length === 0) {
      for (let i = 1; i <= 46; i++) {
        out.push(i);
      }
    }
    out.sort((a: number, b: number) => a - b);
    return out;
  }

  /** 单步测试：只发一个 opr，回读车况，然后让用户标注车身动作 */
  private async oneOpr(opr: number): Promise<void> {
    if (this.token.length === 0) {
      this.toast('请先登录');
      return;
    }
    // 【2026-10-24 19:0x】串行保护：上一条还在回读窗口内，先别发 —— 否则两条指令
    // 的车况变化会互相串味（19:51 那次就把 opr=1 的开锁算到了 opr=6 头上）
    if (Date.now() < this.oprPendingUntil) {
      this.toast('上一条还在回读车况（还剩 ' + Math.ceil((this.oprPendingUntil - Date.now()) / 1000) + ' 秒）');
      this.cstLog('已阻止 opr=' + opr + '：上一条仍在回读窗口内');
      return;
    }
    this.oprPendingUntil = Date.now() + 22000;
    this.lastOpr = opr;
    this.pendingOpr = opr;
    this.cstLog('===== 单发 opr=' + opr + '（标签: ' + (this.oprTag(opr).length > 0 ? this.oprTag(opr) : '无') + '）=====');
    let before: string[] = [];
    try {
      const v0 = await Provision.vehicleData(this.token, this.vin, this.serialNo());
      before = this.noiseOf(this.jsonPairs(v0.data));
    } catch (e) {
      this.cstLog('取基准车况失败: ' + (e as Error).message);
    }
    try {
      const r = await Provision.rvcAll(this.token, this.vin, opr, this.serialNo());
      this.cstLog('opr=' + opr + ' 下发 → code=' + r.code + ' ' + r.message);
      if (!r.ok) {
        this.resultPill('下发失败：' + r.message, false, 5000);
        return;
      }
    } catch (e) {
      this.cstLog('opr=' + opr + ' 异常: ' + (e as Error).message);
      this.resultPill('下发异常，可重试', false, 5000);
      return;
    }
    // 【2026-10-24 19:0x】固定等 15 秒再单点回读会漏掉"早就变了"的情况，
    // 也不告诉你什么时候变的。改成每 3 秒读一次、累计首次出现的变化。
    let diff: string = '';
    let firstAt = 0;
    for (let round = 1; round <= 7; round++) {
      await new Promise<void>((res) => setTimeout(res, 3000));
      try {
        const v1 = await Provision.vehicleData(this.token, this.vin, this.serialNo());
        const d = this.diffPairs(before, this.noiseOf(this.jsonPairs(v1.data)));
        if (d.length > 0) {
          diff = d;
          if (firstAt === 0) {
            firstAt = round * 3;
          }
        }
      } catch (e) {
        // 忽略单次失败
      }
    }
    this.cstLog('opr=' + opr + ' 车况变化: ' + (diff.length > 0 ? diff : '(21 秒内无变化)')
      + (firstAt > 0 ? '（首次出现于 +' + firstAt + 's）' : ''));
    this.askOprAction(opr, diff);
  }

  /** 标注：这个 opr 让车身做了什么 */
  private askOprAction(opr: number, diff: string): void {
    const brief = diff.length > 0 ? diff : '车况无变化';
    this.getUIContext().getPromptAction().showDialog({
      title: 'opr=' + opr + ' 车身有动作吗',
      message: brief,
      buttons: [
        { text: '有动作(选类型)', color: Theme.brand },
        { text: '我来打字', color: Theme.danger },
        { text: '看不出动作', color: Theme.text2 }
      ]
    }).then((r: promptAction.ShowDialogSuccessResponse) => {
      this.cstLog('opr=' + opr + ' 标注弹窗点击 index=' + r.index);
      if (r.index === 0) {
        this.askOprWhich(opr, diff, 1);
      } else if (r.index === 1) {
        this.pendingOpr = opr;
        this.pendingDiff = diff;
        this.noteText = '';
        this.cstLog('等用户输入 opr=' + opr + ' 的标签/备注');
        this.toast('在下方输入框写车做了什么，再点保存');
      } else {
        this.saveOprRecord(opr, '无明显动作', diff);
      }
    }).catch(() => {});
  }

  private askOprWhich(opr: number, diff: string, step: number): void {
    const sets: string[][] = [
      ['后备箱/尾门', '车门锁', '天窗/车窗'],
      ['鸣笛/闪灯', '空调', '上电/下电'],
      ['充电', '后视镜', '座椅/其它']
    ];
    const cur = sets[step - 1];
    this.getUIContext().getPromptAction().showDialog({
      title: 'opr=' + opr + ' 动的是',
      message: '第 ' + step + '/3 组；若都不对选"下一组"',
      buttons: [
        { text: cur[0], color: Theme.brand },
        { text: cur[1], color: Theme.brand },
        { text: step < 3 ? '下一组 / ' + cur[2] : cur[2], color: Theme.text2 }
      ]
    }).then((r: promptAction.ShowDialogSuccessResponse) => {
      if (r.index === 0) {
        this.saveOprRecord(opr, cur[0], diff);
      } else if (r.index === 1) {
        this.saveOprRecord(opr, cur[1], diff);
      } else if (step < 3) {
        this.askOprWhich(opr, diff, step + 1);
      } else {
        this.saveOprRecord(opr, cur[2], diff);
      }
    }).catch(() => {});
  }

  /** 保存用户自己输入的备注 */
  private saveTypedNote(): void {
    const opr = this.pendingOpr > 0 ? this.pendingOpr : this.lastOpr;
    if (opr <= 0) {
      this.toast('先点一个编号');
      return;
    }
    const txt = this.noteText.trim();
    if (txt.length === 0) {
      this.toast('先写点什么');
      return;
    }
    this.saveOprRecord(opr, txt, this.pendingDiff);
    this.pendingOpr = 0;
    this.noteText = '';
    this.pendingDiff = '';
  }

  private saveOprRecord(opr: number, action: string, diff: string): void {
    const line = 'opr=' + opr + ' → ' + action + '｜' + (diff.length > 0 ? diff : '车况无变化');
    this.cstLog('★ ' + line);
    // 标签持久化：下次进来按钮上直接看得到这个编号是干什么的
    try {
      Store.setStr('oprTag_' + opr, action);
    } catch (e) {
      // 忽略
    }
    this.tagRev++;
    this.oprRecords = [line].concat(this.oprRecords).slice(0, 40);
    if (this.pendingOpr === opr) {
      this.pendingOpr = 0;
      this.noteText = '';
      this.pendingDiff = '';
    }
    this.toast('已记录 opr=' + opr);
  }

  /** 清空当前显示的日志（上行缓冲也一起清，避免"继续"后又冒出来） */
  private clearLogs(): void {
    this.logs = [];
    this.logBuffer = [];
    this.log('日志已清空');
  }

  /** 暂停/继续调试日志；继续时把暂停期间积压的日志补上 */
  private toggleLogPause(): void {
    this.logPaused = !this.logPaused;
    if (!this.logPaused) {
      this.logs = this.logBuffer.slice(0, 200);
    }
    this.toast(this.logPaused ? '日志已暂停（后台仍记录）' : '日志已继续');
  }

  private toast(m: string): void {
    if (this.quietProvision) {
      this.log('[quiet] ' + m);
      return;
    }
    // 【2026-10-29 21:0x】promptAction.showToast 已废弃（构建日志 10 条 WARN），改用 UIContext 的 openToast
    this.getUIContext().getPromptAction().openToast({ message: m, duration: 2500 });
  }

  /** 设备密钥：首次生成后把 PKCS#8 存在沙箱里 */
  private async deviceKey(): Promise<DeviceKey> {
    const savedPri = Store.str('devicePriDer', '');
    const savedPub = Store.str('devicePubDer', '');
    if (savedPri.length > 0 && savedPub.length > 0) {
      const priRaw = b64decode(savedPri);
      const pubRaw = b64decode(savedPub);
      try {
        const loaded = await DeviceKey.loadPair(priRaw, pubRaw);
        this.log('公钥指纹 sha256=' + (await sha256Hex(loaded.pubDer)).substring(0, 16));
        return loaded;
      } catch (e) {
        this.log('⚠ 已存密钥无法按成对方式恢复（' + (e as Error).message + '）· 私钥 '
          + priRaw.length + 'B / 公钥 ' + pubRaw.length + 'B');
      }
      // ★【2026-10-28 22:3x】安卓端生成的是**标准 PKCS#8（67B）**，鸿蒙自己写的是 51B。
      // 安卓备份恢复到鸿蒙时 loadPair 可能不认标准 PKCS#8；以前这里直接"重新生成一对"，
      // 会悄悄换掉设备身份 → 车端白名单对不上，表现是"能登录、蓝牙握手被拒"，很难查。
      // 现在先试「只给私钥、公钥由私钥推出」，指纹一致就保留原身份，不一致才明确报出来。
      try {
        const only = await DeviceKey.load(priRaw);
        const fpSaved = (await sha256Hex(pubRaw)).substring(0, 16);
        const fpDerived = (await sha256Hex(only.pubDer)).substring(0, 16);
        if (fpSaved === fpDerived) {
          this.log('已用私钥推导出公钥（指纹 ' + fpDerived + ' 与存档一致）→ 保留原设备身份');
          return only;
        }
        this.log('⚠ 私钥能加载，但推导出的公钥指纹 ' + fpDerived + ' ≠ 存档 ' + fpSaved);
      } catch (e2) {
        this.log('⚠ 只给私钥也恢复不了（' + (e2 as Error).message + '）');
      }
      this.log('⚠⚠ 将重新生成设备密钥对：车端白名单里记的还是旧公钥，'
        + '蓝牙握手会被拒，必须重新"刷新钥匙"签发一次');
    } else if (savedPri.length > 0 && savedPub.length === 0) {
      // 早期版本只存了私钥，真机上推不出公钥 → 直接换新的一对（此时还没成功上传过公钥，换掉没有副作用）
      this.log('⚠ 只有私钥没有公钥（旧版本残留），重新生成一对');
    }
    const k = await DeviceKey.generate();
    Store.setStr('devicePriDer', b64encode(k.priDer));
    Store.setStr('devicePubDer', b64encode(k.pubDer));
    this.log('已生成 P-256 设备密钥（私钥 ' + k.priDer.length + 'B / 公钥 ' + k.pubDer.length + 'B）');
    this.log('公钥指纹 sha256=' + (await sha256Hex(k.pubDer)).substring(0, 16));
    return k;
  }

  // ═══════════ 定位守护（后台"走到车边就解锁"的关键） ═══════════
  /**
   * 为什么需要它（都是实测/官方文档结论）：
   *   ① 系统判定"仅扫描"不算真实蓝牙业务 —— 扫描一直在跑，长时任务照样 90 秒被挂起；
   *   ② 任务一挂起，进程就进 freezer:/Frozen，定时器和 BLE 扫描全部停摆；
   *   ③ 于是"人在 100 米外走向车"的这段，我们什么都做不了。
   * 对策：低频定位（10 秒一次）本身就是真实业务，用它把这段撑住；
   *   距离车 < 60 米时踢一脚扫描，< 20 米时靠引擎原有的建连逻辑接手。
   */
  private async startLocWatch(): Promise<void> {
    if (this.locWatchOn) {
      return;
    }
    try {
      // 【2026-10-29 21:0x】后台定位权限在这里按需申请（规范：用到时才申请）。
      // module.json5 里声明了 LOCATION_IN_BACKGROUND，但以前运行时从没申请过 →
      // 前台定位能跑、进后台就断，等于声明作废。现在只在「定位守护」真正开启时弹一次。
      await this.ensureBgLocationPerm();
      this.subscribeLoc(10);
      this.locWatchOn = true;
      if (this.keeperRef !== null) {
        this.keeperRef.withLocation = true;
      }
      this.log('[loc2] 定位守护已开启：按距离分档（>300m 60 秒 / 80~300m 20 秒 / <80m 10 秒），<60 米踢扫描');
    } catch (e) {
      this.log('[loc2] 开启失败: ' + (e as Error).message);
    }
  }

  /**
   * 【2026-10-30 01:1x】拉「车辆档案 + 车机系统」。
   * 四个官方接口逐个独立 try：一个失败不影响其它（实测 OTA/配置/档案/车牌都能通）。
   */
  private async loadCarProfile(): Promise<void> {
    if (this.token.length === 0 || this.vin.length === 0) {
      return;
    }
    try {
      const r1 = await Provision.otaVersion(this.token, this.vin, this.serialNo());
      if (r1.ok && r1.data.length > 0) {
        const o = JSON.parse(r1.data) as Record<string, Object>;
        this.otaVer = o['version'] === undefined ? '' : String(o['version']);
        this.otaNotes = o['releaseNotes'] === undefined || o['releaseNotes'] === null
          ? '' : String(o['releaseNotes']);
        this.log('[profile] 车机版本 ' + this.otaVer + '，公告 ' + this.otaNotes.length + ' 字');
      } else {
        this.log('[profile] 车机版本失败 code=' + r1.code + ' ' + r1.message);
      }
    } catch (e) {
      this.log('[profile] 车机版本异常: ' + (e as Error).message);
    }
    try {
      const r2 = await Provision.carConfig(this.token, this.vin, this.serialNo());
      if (r2.ok && r2.data.length > 0) {
        const o = JSON.parse(r2.data) as Record<string, Object>;
        this.carCfgName = o['config'] === undefined ? '' : String(o['config']);
        this.log('[profile] 车型配置 ' + this.carCfgName);
      }
    } catch (e) {
      this.log('[profile] 车型配置异常: ' + (e as Error).message);
    }
    try {
      const r3 = await Provision.healthRecord(this.token, this.vin, this.serialNo());
      if (r3.ok && r3.data.length > 0) {
        const o = JSON.parse(r3.data) as Record<string, Object>;
        this.mileageKm = o['currentMileage'] === undefined ? 0 : Number(o['currentMileage']);
        this.useDays = o['useTime'] === undefined ? 0 : Number(o['useTime']);
        const st = o['saleTime'] === undefined || o['saleTime'] === null ? '' : String(o['saleTime']);
        this.saleDate = st.length >= 10 ? st.substring(0, 10) : st;
        this.log('[profile] 里程 ' + this.mileageKm + ' km，用车 ' + this.useDays + ' 天，销售 ' + this.saleDate);
      }
    } catch (e) {
      this.log('[profile] 车辆档案异常: ' + (e as Error).message);
    }
    try {
      const r4 = await Provision.bindVehicleList(this.token, this.serialNo());
      if (r4.ok && r4.data.length > 0) {
        const arr = JSON.parse(r4.data) as Record<string, Object>[];
        for (let i = 0; i < arr.length; i++) {
          const v = arr[i];
          if (v['vin'] !== undefined && String(v['vin']) === this.vin) {
            this.plateNo = v['plateNumber'] === undefined || v['plateNumber'] === null
              ? '' : String(v['plateNumber']);
            break;
          }
        }
        this.log('[profile] 车牌 ' + (this.plateNo.length > 0 ? this.plateNo : '（未登记）'));
      }
    } catch (e) {
      this.log('[profile] 车牌异常: ' + (e as Error).message);
    }
    const d = new Date();
    this.profileAt = ('0' + d.getHours()).slice(-2) + ':' + ('0' + d.getMinutes()).slice(-2);
    try {
      const r5 = await Provision.userAuthPage(this.token, this.vin, this.serialNo());
      if (r5.ok && r5.data.length > 0) {
        const o = JSON.parse(r5.data) as Record<string, Object>;
        const arr: Record<string, Object>[] = [];
        if (o['list'] !== undefined && o['list'] !== null) {
          const raw = o['list'] as Record<string, Object>[];
          for (let i = 0; i < raw.length; i++) {
            const u = raw[i];
            const item: Record<string, Object> = {};
            item['name'] = u['authName'] === undefined || u['authName'] === null ? '' : String(u['authName']);
            item['phone'] = u['authPhone'] === undefined || u['authPhone'] === null ? '' : String(u['authPhone']);
            const st = u['startTime'] === undefined || u['startTime'] === null ? '' : String(u['startTime']);
            const en = u['endTime'] === undefined || u['endTime'] === null ? '' : String(u['endTime']);
            item['start'] = st.length >= 10 ? st.substring(0, 10) : st;
            item['end'] = en.length >= 10 ? en.substring(0, 10) : en;
            arr.push(item);
          }
        }
        this.authUsers = JSON.stringify(arr);
        this.log('[profile] 授权用户 ' + arr.length + ' 人');
      } else {
        this.log('[profile] 授权用户查询失败 code=' + r5.code + ' ' + r5.message);
      }
    } catch (e) {
      this.log('[profile] 授权用户异常: ' + (e as Error).message);
    }
  }

  /** 当前定位订阅的间隔（秒），换档时重订阅 */
  private locIntervalSec: number = 0;

  /** 按"离车多远"选定位频率：远的地方没必要 10 秒一次，省电；近了才加密 */
  private locBand(d: number): number {
    if (d <= 80) {
      return 10;
    }
    if (d <= 300) {
      return 20;
    }
    return 60;
  }

  /** 订阅/重订阅定位（间隔变了才重订阅，否则系统会叠加多个监听） */
  private subscribeLoc(sec: number): void {
    try {
      if (this.locIntervalSec > 0) {
        geoLocationManager.off('locationChange');
      }
      const req: geoLocationManager.ContinuousLocationRequest = {
        interval: sec,
        locationScenario: geoLocationManager.PowerConsumptionScenario.LOW_POWER_CONSUMPTION
      };
      geoLocationManager.on('locationChange', req, (loc: geoLocationManager.Location) => {
        this.onSelfLocation(loc.latitude, loc.longitude);
      });
      this.locIntervalSec = sec;
      this.log('[loc2] 定位间隔 → ' + sec + ' 秒');
    } catch (e) {
      this.log('[loc2] 重订阅失败: ' + (e as Error).message);
    }
  }

  /**
   * 【2026-10-29 21:0x】申请「后台定位」权限（ohos.permission.LOCATION_IN_BACKGROUND）。
   * 系统要求先有前台定位授权才允许申请它，所以放在 startLocWatch 里、前台定位已经有了之后调用。
   * 已授权时 requestPermissionsFromUser 不会弹窗，直接返回 0。
   */
  private async ensureBgLocationPerm(): Promise<void> {
    try {
      const at = abilityAccessCtrl.createAtManager();
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      // ★【2026-10-30 00:3x】关键修正：用户已经在系统设置里选了「始终允许」，
      //   但 requestPermissionsFromUser('LOCATION_IN_BACKGROUND') 依然返回 2（拒绝）。
      //   因为鸿蒙这个权限不是独立弹窗授权的 —— 它跟着「位置」的「始终允许」一起生效，
      //   所以要**查**真实授权态（checkAccessToken），而不是拿申请结果当结论。
      const tok = await this.tokenIdOfSelf();
      if (tok > 0) {
        const state = await at.checkAccessToken(tok, 'ohos.permission.LOCATION_IN_BACKGROUND');
        if (state === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED) {
          this.log('[loc2] 后台定位: 已允许（系统设置里的「始终允许」已生效）');
          return;
        }
        const stateLoc = await at.checkAccessToken(tok, 'ohos.permission.LOCATION');
        this.log('[loc2] 后台定位未放开（LOCATION=' + stateLoc
          + ' / IN_BACKGROUND=' + state + '）→ 后台靠定位长时任务撑住');
      }
      // 还没放开就按规范再申请一次（有的系统版本这里会弹「始终允许」）
      const perms: Permissions[] = ['ohos.permission.LOCATION_IN_BACKGROUND'];
      const res = await at.requestPermissionsFromUser(ctx, perms);
      if (tok > 0) {
        const after = await at.checkAccessToken(tok, 'ohos.permission.LOCATION_IN_BACKGROUND');
        this.log('[loc2] 申请后复查: ' + (after === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED
          ? '已允许' : '仍未允许(' + after + '，申请结果 ' + JSON.stringify(res.authResults) + '）'));
      }
    } catch (e) {
      this.log('[loc2] 后台定位申请异常: ' + (e as Error).message);
    }
  }

  /** 本应用的 accessTokenId（查权限状态要用） */
  private async tokenIdOfSelf(): Promise<number> {
    try {
      const bi = bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION);
      return bi.appInfo.accessTokenId;
    } catch (e) {
      return 0;
    }
  }

  /** 【2026-11-22 16:2x】车辆位置有多旧（秒）。-1 = 根本没有车位置
   *  实测坑：15:38 云端车位置是 351 分钟前的、手机上报位置 7 天前的，
   *  两者相减照样算出一个"距车 136 米"，然后拿这个假距离去决定扫描档位/接近窗口。
   *  所以这里给出真实年龄，超过 120 秒就不许算米数。 */
  private carPosAgeSec(): number {
    if (this.carLoc === null) {
      return -1;
    }
    const base: number = this.carLoc.ageSec !== undefined ? this.carLoc.ageSec : 0;
    const extra: number = this.carLocAt > 0 ? (Date.now() - this.carLocAt) / 1000 : 0;
    return base + extra;
  }

  /** 自己位置变化：算与车的距离，够近就踢一脚（引擎的 kick 自带去重与节流） */
  private onSelfLocation(lat: number, lon: number): void {
    if (this.cloudLat <= 0 || this.cloudLon <= 0) {
      return;
    }
    const now = Date.now();
    const d = distanceMeters(lat, lon, this.cloudLat, this.cloudLon);
    if (now - this.lastSelfLocLog >= 60000) {
      this.lastSelfLocLog = now;
      // 【冻结项回退】距离闸门已撤：距离判定回到基线（按云端/车机坐标直接算）。
      // 这里只额外带上车位置年龄，纯观测，不参与任何判定。
      const carAge = this.carPosAgeSec();
      this.log('[loc2] 距车 ' + Math.round(d) + ' 米' + (d <= 60 ? '（已进入 60 米窗口）' : '')
        + (carAge >= 0 ? '（车位置 ' + Math.round(carAge) + ' 秒前）' : ''));
    }
    // 【分档省电】档位由「距车 + 走动 + 接近速度」共同决定
    // 【b6074】车位置超过 120 秒没更新时，这个距离是假的（12-05 早上车位置 20 小时前还说"距车 17 米"），
    // 拿它定档会整天钉在高速档。这种情况下按「距离未知」处理，靠扫到的车（atCarSeen）判远近。
    const ageS = this.carPosAgeSec();
    const fresh = ageS >= 0 && ageS < 120;
    this.updateScanTier(fresh ? d : 0, now);
    // 按距离换档（>300m 60 秒 / 80~300m 20 秒 / <80m 10 秒）
    // 静默档一律 5 分钟：人在远处时没必要 60 秒定位一次
    const want = this.scanTier === 'idle' ? 300 : this.locBand(fresh ? d : 300);
    if (want !== this.locIntervalSec) {
      this.subscribeLoc(want);
    }
    if (this.unlockEngine !== null) {
      // 【车边高占空】把「人在车附近」喂给引擎：≤120m 走高占空扫描，否则永远匹配不上车的广播
      this.unlockEngine.setGeoNear(d <= 120);
      this.unlockEngine.setDistance(d);   // 【休眠闸门】休眠催醒闸门要用真实米数
    }
    if (d <= 60 && this.unlockEngine !== null) {
      this.unlockEngine.kick('定位接近');
    }
  }

  /** 【分档省电】走动状态变化：走动 = 触发一次「距离采样 + 试探扫描」，档位仍由距离/蓝牙决定 */
  private onWalkChanged(walking: boolean): void {

    // 【休眠闸门】把走动状态喂给解锁引擎（休眠催醒闸门用：走动 = 人在往车边来，值得催）
    if (this.unlockEngine !== null) {
      this.unlockEngine.setWalking(walking);
    }
    if (walking) {
      // 【b6074】原来一动就升 approach（人远也升），250 米外在家走动照样高频扫，白耗电。
      // 现在只做一次采样：立刻定位算距离 + 踢一轮扫描，扫到车才升全速。
      this.kickMoveScan().catch((e: Error) => this.log('[tier] 移动采样异常: ' + e.message));
      this.armMoveLoop();
    } else {
      this.stopMoveLoop();
    }
    this.updateScanTier(this.tierDist, Date.now());
  }

  /** 走动期间每 10 秒重采一次「定位 + 踢扫描」，直到停步（不再只在起步那一下做一次） */
  private armMoveLoop(): void {
    if (this.moveLoopTimer >= 0) {
      return;
    }
    this.moveLoopTimer = setTimeout(() => {
      this.moveLoopTimer = -1;
      if (this.motion === null || !this.motion.isWalking()) {
        return;
      }
      this.kickMoveScan().catch((e: Error) => this.log('[tier] 移动采样异常: ' + e.message));
      this.armMoveLoop();
    }, 10000) as number;
  }

  private stopMoveLoop(): void {
    if (this.moveLoopTimer >= 0) {
      clearTimeout(this.moveLoopTimer);
      this.moveLoopTimer = -1;
    }
  }

  /**
   * 【b6074】检测到移动 → 立刻取一次定位（换算距车距离）+ 触发一轮扫描。
   * 走动期间每 10 秒重来一次；结果走 onSelfLocation，档位按「距离够近 / 扫到车」升，否则保持低功耗。
   */
  private async kickMoveScan(): Promise<void> {
    const now = Date.now();
    if (now - this.lastMoveKick < 10000) {
      return;
    }
    this.lastMoveKick = now;
    this.log('[tier] 检测到移动 → 立刻定位一次 + 扫一轮，按结果定档');
    if (this.unlockEngine !== null) {
      this.unlockEngine.kick('移动触发');
    }
    try {
      const single: geoLocationManager.SingleLocationRequest = {
        locatingPriority: geoLocationManager.LocatingPriority.PRIORITY_LOCATING_SPEED,
        locatingTimeoutMs: 5000
      };
      const loc = await geoLocationManager.getCurrentLocation(single);
      this.onSelfLocation(loc.latitude, loc.longitude);
    } catch (e) {
      this.log('[tier] 移动触发定位失败: ' + (e as Error).message);
    }
  }

  /**
   * 【分档省电】三档决策（b6074 改成「距离/蓝牙说了算」）：
   *   full      扫到车（atCarSeen）｜距车 ≤150m（车位置新鲜）｜走动中朝车靠近且 ≤500m
   *   approach  距车 ≤500m｜距离未知但人在走动（只剩这一条兜底：车位置不新鲜时不能冻在静默档）
   *   idle      其余：距车 >500m，或距离未知且静止 → 低功耗
   * 升档立即生效；降档要连续 3 次判定且本档已驻留 ≥2 分钟（防抖动来回切）。
   * 走动本身不再直接升档：那会让「在 250 米外的家里走动」也保持高频扫描。
   */
  private updateScanTier(d: number, now: number): void {
    if (d > 0) {
      this.tierDist = d;
    }
    let v = 0;   // 接近速度 m/s（正=在靠近车）
    if (this.tierPrevDist > 0 && this.tierPrevAt > 0 && now > this.tierPrevAt) {
      v = (this.tierPrevDist - d) / ((now - this.tierPrevAt) / 1000);
    }
    if (d > 0) {
      this.tierPrevDist = d;
      this.tierPrevAt = now;
    }
    const walking = this.motion !== null && this.motion.isWalking();
    const dist = this.tierDist;
    let want = 'idle';
    if (this.atCarSeen) {
      want = 'full';                 // 扫到车本身比任何距离推断都准（地库/定位漂移时靠它）
    } else if (dist > 0 && dist <= 150) {
      want = 'full';
    } else if (walking && dist > 0 && dist <= 500 && v >= 0.5) {
      want = 'full';                 // 正朝车走，且还在 500 米内
    } else if (dist > 0 && dist <= 500) {
      want = 'approach';
    } else if (dist <= 0 && walking) {
      want = 'approach';             // 距离未知（无车位置/车位置过期）时才用走动兜底
    }
    if (want === this.scanTier) {
      this.tierDownCount = 0;
      return;
    }
    const rank = (t: string): number => t === 'full' ? 2 : (t === 'approach' ? 1 : 0);
    if (rank(want) > rank(this.scanTier)) {
      this.applyTier(want, '距离 ' + Math.round(dist) + 'm 走动=' + walking + ' v=' + v.toFixed(1) + 'm/s');
    } else {
      this.tierDownCount++;
      if (this.tierDownCount >= 3 && now - this.tierSince >= 120000) {
        this.tierDownCount = 0;
        this.applyTier(want, '降档 距离 ' + Math.round(dist) + 'm 走动=' + walking);
      }
    }
  }

  private applyTier(t: string, why: string): void {
    if (t === this.scanTier) {
      return;
    }
    const old = this.scanTier;
    this.scanTier = t;
    this.tierSince = Date.now();
    this.tierDownCount = 0;
    this.log('[tier] ' + old + ' → ' + t + '（' + why + '）');
    if (t !== 'full') {
      const want = t === 'idle' ? 300 : this.locBand(this.tierDist);
      if (want !== this.locIntervalSec) {
        this.subscribeLoc(want);
      }
    }
    if (this.unlockEngine !== null) {
      this.unlockEngine.kick('档位 ' + t);
    }
  }

  /** 运行时在 UI 上下文里申请蓝牙权限（只在 module.json5 声明会 201 Permission denied） */
  private async ensurePermissions(): Promise<void> {
    try {
      const at = abilityAccessCtrl.createAtManager();
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const perms: Permissions[] = [
        // 【2026-10-28 10:5x】启动只弹一次权限窗：蓝牙 + 定位合并申请
        'ohos.permission.ACCESS_BLUETOOTH',
        'ohos.permission.LOCATION',
        'ohos.permission.APPROXIMATELY_LOCATION',
        // 【计步权限】计步传感器是 user_grant 级：只在 module.json5 声明不够，
        // 必须运行时申请，否则 sensor.on 直接返回 201 Permission denied
        //（上一版现场日志：计步不可用(201) → 加速度计也不可用(201) → 走动检测根本没起来）
        'ohos.permission.ACTIVITY_MOTION'
      ];
      const res = await at.requestPermissionsFromUser(ctx, perms);
      this.log('权限申请结果: ' + JSON.stringify(res.authResults));
      // 【运动权限】运动检测原来在权限窗弹出之前就 start() 了 → sensor.on 拿到 201。
      // 授权完成后补启一次（Motion.start 已改成「订阅成功才标记启动」，可以安全重试）。
      if (this.motion !== null) {
        this.motion.start();
        this.log('[motion] 授权后补启 传感器=' + this.motion.activeMode()
          + (this.motion.activeMode().length === 0 ? '（仍不可用，去系统设置里开「健身/运动」权限）' : ''));
      }
    } catch (e) {
      this.log('权限申请异常: ' + (e as Error).message);
    }
  }

  private async doSendCode(): Promise<void> {
    this.log('开始发码: ' + this.phone);
    try {
      const r = await Provision.sendCode(this.phone, this.deviceId(), (m: string) => this.log(m));
      this.log('发码结果: code=' + r.code + ' ' + r.message);
      this.toast(r.message.length > 0 ? r.message : ('code=' + r.code));
    } catch (e) {
      this.log('发码异常: ' + (e as Error).message);
      this.toast('发码异常: ' + (e as Error).message);
    }
  }

  private async doLogin(): Promise<void> {
    const r = await Provision.login(this.phone, this.code, this.serialNo(), this.deviceId());
    this.log('登录: code=' + r.code + ' ' + r.message + ' data=' + r.data.substring(0, 160));
    if (r.ok) {
      const obj = JSON.parse(r.data) as Record<string, Object>;
      // 服务端返回的是嵌套结构：{"type":2,"token":{"access_token":"...","token_type":...}}
      let t = '';
      if (obj['accessToken'] !== undefined) {
        t = String(obj['accessToken']);
      } else if (obj['token'] !== undefined) {
        const tk = obj['token'] as Record<string, Object>;
        if (tk['refresh_token'] !== undefined && tk['refresh_token'] !== null) {
          // token 过期时用它静默换新的（官方 refreshApiToken）
          Store.setStr('refreshToken', String(tk['refresh_token']));
          this.log('[login] 已保存 refresh_token（' + String(tk['refresh_token']).length + ' 字符）');
        }
        if (tk['access_token'] !== undefined) {
          t = String(tk['access_token']);
        } else if (tk['accessToken'] !== undefined) {
          t = String(tk['accessToken']);
        }
      }
      if (t.length > 0) {
        this.token = t;
        Store.setStr('token', t);
        this.log('token 已保存(' + t.length + ' 字符)');
        this.log('登录 data 前 400 字: ' + r.data.substring(0, 400));
        this.log('登录 data 共 ' + r.data.length + ' 字符');
        this.logKeyHits('登录响应', r.data);
        // 整段打出来（分段，避免单行被截断），用来找 keyID / seid / 授权凭据这类字段
        const chunk = 550;
        for (let ci = 0; ci * chunk < r.data.length && ci < 4; ci++) {
          const a = ci * chunk;
          const b = a + chunk < r.data.length ? a + chunk : r.data.length;
          this.log('登录原文[' + (ci + 1) + '] ' + r.data.substring(a, b));
        }
        // 登录响应里带账号绑定的 VIN；Android 端的 ownerKeyRequest 用的就是它（D1/k.java → A0.java），不是手填值
        let sv = '';
        try {
          const o = JSON.parse(r.data) as Record<string, Object>;
          if (o['vin'] !== undefined && o['vin'] !== null) {
            sv = String(o['vin']);
          }
          const cu = o['customer'];
          if (sv.length === 0 && cu !== undefined && cu !== null) {
            const c2 = cu as Record<string, Object>;
            if (c2['vin'] !== undefined && c2['vin'] !== null) {
              sv = String(c2['vin']);
            }
          }
        } catch (e) {
          // data 结构异常就当没有
        }
        if (sv.length > 0) {
          this.vin = sv;
          Store.setStr('vin', sv);
          this.log('VIN(登录响应) = ' + sv + '，已覆盖输入框');
        } else {
          this.log('登录响应里没有 vin，沿用输入值 ' + this.vin);
        }
        const un = Provision.jwtUserName(t);
        const cands = Provision.userNameCandidates(r.data, un, this.phone);
        Store.setStr('userNames', JSON.stringify(cands));
        this.log('userName 候选: ' + cands.join(' | '));
        if (un.length > 0) {
          this.log('userName(token 内) = ' + un);
        }
        if (cands.length > 0) {
          this.userName = cands[0];
          Store.setStr('userName', cands[0]);
          this.log('先按 userName=' + cands[0] + ' 试；若 110415 签钥匙时会自动换下一个');
        } else {
          this.log('⚠ 没凑出 userName 候选，后续可能 110415');
        }
      } else {
        this.log('⚠ 登录成功但没解析出 token，原始 data: ' + r.data.substring(0, 200));
      }
      // 【2026-10-28 14:0x】换号登录：旧账号残留的钥匙有效期/备份徽标/云端在线态必须清掉重查，
      // 否则界面上还显示上一个手机号的信息（用户实测就是这个问题）。
      const oldPhone = Store.str('phone', '');
      Store.setStr('phone', this.phone);
      if (oldPhone !== this.phone) {
        // 换了账号（或首次绑号）：本地这套阈值属于上一个号，去拉这个号自己的存档
        Store.setNum('cfgSynced', 0);
        this.bootstrapCfg();
      }
      if (oldPhone.length > 0 && oldPhone !== this.phone) {
        this.log('[login] 账号切换 ' + oldPhone + ' → ' + this.phone + '，清理旧账号残留状态');
        // ① 先把旧账号这套身份（设备密钥 + 钥匙）存到它名下，切回来时才能一键还原
        this.saveAccountProfile(oldPhone);
        this.keyEndServer = '';
        this.bkBadge = '检查备份…';
        this.bkBadgeOk = false;
        this.cloudChecked = false;
        this.cloudOnline = false;
        this.phoneLocText = '';
        this.phoneLocLat = 0;
        this.phoneLocLon = 0;
        this.phoneLocAcc = 0;
        this.phoneLocKind = '';
        this.phoneLocAgo = 0;
        this.bkList = [];
        this.bkListMsg = '';
        this.bkAutoHit = '';
        // 换主账号：分享栏先清空，再按当前备份名重拉（绝不显示上一个账号的分享）
        this.clearShareState('主账号切换');
        this.refreshLocalShares();
        // 新账号的钥匙有效期、备份状态、云端在线态立刻重查（不等用户手动点）
        this.refreshKeyEndFromAccount().catch((e: Error) => this.log('[login] 有效期重查失败: ' + e.message));
        this.refreshBackupBadge();
        this.checkCloudOnline().catch((e: Error) => this.log('[login] 在线态重查失败: ' + e.message));
        // ② 新账号在本机有身份档案 → 直接换回它那一套（每个号一套密钥，互不干扰）
        this.restoreAccountProfile(this.phone).then((ok: boolean) => {
          if (ok) {
            this.toast('已切换到该账号的钥匙');
            return;
          }
          // ③ 没有档案 → 走「有备份就恢复 / 没有就签发」（含设备码校验）
          this.autoRestoreOrIssue('账号切换')
            .catch((e: Error) => this.log('[restore] 自动处理失败: ' + e.message));
        }).catch((e: Error) => this.log('[prof] ' + e.message));
      }
      this.resultPill('登录成功', true);
      // 先按「绑定车辆」纠正 VIN，再签钥匙（否则换车/换账号必 110405）；
      // 第一次登录就把钥匙办好，用户不必再点一次
      this.autoPickVin()
        .then(() => this.autoProvision('登录成功'))
        .catch((e: Error) => this.log('[auto] ' + e.message));
    } else {
      this.toast(r.message);
    }
  }

  /** 外层兜底：任何一步抛异常都要在界面上留痕，否则 onClick 里静默 reject 看起来就是“点了没反应” */
  /**
   * 自动签发（静默）：已登录 + 没钥匙时调一次，不弹 toast。
   * 时机：第一次登录成功后、启动自检。
   */
  private async autoProvision(why: string): Promise<void> {
    if (this.keyIssued) {
      return;
    }
    if (this.token.length === 0) {
      this.log('[自动签发] ' + why + '：未登录，跳过');
      return;
    }
    if (this.vin.length === 0) {
      this.log('[自动签发] ' + why + '：没有 VIN，跳过');
      return;
    }
    this.log('[自动签发] ' + why + ' → 开始');
    this.quietProvision = true;
    try {
      await this.doProvisionInner();
    } catch (e) {
      this.log('[自动签发] 失败: ' + (e as Error).message);
    } finally {
      this.quietProvision = false;
    }
  }

  /**
   * 【2026-10-24 14:0x】一键「刷新钥匙」：签发前后都把 keyStatus 打进日志，
   * 然后重启引擎重新握手。用于排查「车端验签通过但未执行（0x1000）」这类授权态问题。
   */
  /** 刷新钥匙前的确认：钥匙能用时不要点，会重新签发 */
  /** 从 getKeyList 的 data 里挑出「车主钥匙」（keyType=1）的 keyID */

  /**
   * 作废旧车主钥匙并重签 —— 解决「车主号在本 App 里用不了」。
   *
   * 起因：车主号名下已有车主钥匙（多半是官方 App 签的），服务端按「账号+VIN」判重 →
   * ownerKeyRequest 直接 110202；而那把老钥匙绑定的是旧设备公钥，本机私钥签的握手
   * 车端验不过（KEY_DATA 里的 mobilePubkey 与本机公钥不一致）。
   * 唯一出路：abandonOwnerKey 作废它，再用本机公钥重新申请。
   */
  private confirmAbandonOwnerKey(): void {
    this.getUIContext().getPromptAction().showDialog({
      title: '作废旧车主钥匙并重签？',
      message: '会先作废本账号在当前车下的旧车主钥匙，再用本机公钥重新签发一把。\n\n'
        + '代价：该账号在官方 App 里的那把钥匙会同时失效（车端白名单会换新）。\n\n'
        + '只在「车主号在本 App 里用不了」时才点。作废后若重签失败，可以先在官方 App 里重新申请一把，再用本功能。',
      buttons: [
        { text: '取消', color: Theme.text2 },
        { text: '确认作废并重签', color: Theme.danger }
      ]
    }).then((r: promptAction.ShowDialogSuccessResponse) => {
      if (r.index === 1) {
        this.abandonAndReissue().catch((e: Error) => this.log('[key] ' + e.message));
      }
    }).catch(() => {
    });
  }

  private async abandonAndReissue(): Promise<void> {
    if (this.token.length === 0) {
      this.toast('请先登录');
      return;
    }
    const serial = this.serialNo();
    const un = this.userName;
    this.log('[key] ===== 作废旧车主钥匙并重签 开始 =====');
    this.log('[key] 账号 userName=' + un + ' deviceID=' + this.deviceId() + ' VIN=' + this.vin);
    try {
      const list = await Provision.getKeyList(this.token, un, this.deviceId(), serial);
      this.log('[key] 作废前钥匙列表: code=' + list.code + ' data=' + list.data.substring(0, 400));
      if (!list.ok) {
        this.toast('查钥匙列表失败: ' + list.message);
        return;
      }
      const owners = ownerKeyIDsOf(list.data);
      if (owners.length === 0) {
        this.log('[key] 列表里没有 keyType=1 的车主钥匙 → 不作废，直接走重签流程');
      }
      for (let i = 0; i < owners.length; i++) {
        const ab = await Provision.abandonOwnerKey(this.token, un, this.deviceId(), owners[i], serial);
        this.log('[key] 作废 ' + owners[i] + ' → code=' + ab.code + ' ' + ab.message);
        if (!ab.ok) {
          this.toast('作废失败: ' + ab.message);
          this.lastCmd = '作废失败 code=' + ab.code + ' ' + ab.message;
          this.lastCmdOk = false;
          return;
        }
      }
      // 作废完交给现有重签流程：它会重新上传公钥、发现列表为空 → ownerKeyRequest，
      // 并对「钥匙是不是为本机公钥签发」做核对（不匹配就不覆盖，避免连不上车）。
      this.log('[key] 作废完成，进入重签流程');
      await this.refreshKeyFlow();
      this.log('[key] ===== 作废旧车主钥匙并重签 结束 =====');
    } catch (e) {
      this.log('[key] 作废重签异常: ' + (e as Error).message);
      this.toast('异常: ' + (e as Error).message);
    }
  }

  /**
   * 【实验 2026-10-27】更换设备密钥对并重签。
   *
   * 背景：主号那把车主钥匙的 mobilePubkey 是 222ee048…，不是本机这把 980f687d…，
   * 车端用它验我们的签名必然失败。服务端没有「替换公钥」接口，上传撞了只回 110201。
   * 唯一没试过的办法：换一对**从未登记过**的密钥，让上传真正登记成功（200），
   * 再看 ownerKeyRequest 会不会按新公钥签发。
   *
   * 危险：副号那把能用的钥匙绑的是当前这对私钥，换掉后立刻用不了。
   * 所以先把四项（私钥/公钥/钥匙原文/keyID）存进 .bak 键，随时可一键还原。
   */
  private confirmRotateDeviceKey(): void {
    this.getUIContext().getPromptAction().showDialog({
      title: '更换设备密钥对？',
      message: '会做四件事：\n'
        + '① 把当前私钥/公钥/钥匙原文备份到本地（.bak）\n'
        + '② 生成一对全新的设备密钥（服务端没见过的公钥）\n'
        + '③ 上传新公钥，再重新签发钥匙\n'
        + '④ 看签发出来的钥匙是不是绑在新公钥上\n\n'
        + '风险：当前能用的那把钥匙会立刻失效（副号那把），成功后要重新分享才能再拿到。\n'
        + '失败可以点「还原设备密钥」退回原样。',
      buttons: [
        { text: '取消', color: Theme.text2 },
        { text: '确认更换', color: Theme.danger }
      ]
    }).then((r: promptAction.ShowDialogSuccessResponse) => {
      if (r.index === 1) {
        this.rotateDeviceKey().catch((e: Error) => this.log('[rotate] ' + e.message));
      }
    }).catch(() => {
    });
  }

  private async rotateDeviceKey(): Promise<void> {
    if (this.token.length === 0) {
      this.toast('请先登录');
      return;
    }
    this.log('[rotate] ===== 更换设备密钥对 开始 =====');
    // ① 本地兜底备份
    Store.setStr('devicePriDerBak', Store.str('devicePriDer', ''));
    Store.setStr('devicePubDerBak', Store.str('devicePubDer', ''));
    Store.setStr('keyDataBak', Store.str('keyData', ''));
    Store.setStr('keyIDBak', Store.str('keyID', ''));
    this.log('[rotate] 已备份到 .bak（私钥 ' + Store.str('devicePriDerBak', '').length
      + ' / 公钥 ' + Store.str('devicePubDerBak', '').length
      + ' / 钥匙 ' + Store.str('keyDataBak', '').length + ' 字符）');
    // ② 清掉当前密钥对，让 deviceKey() 生成新的
    Store.setStr('devicePriDer', '');
    Store.setStr('devicePubDer', '');
    this.log('[rotate] 已清空当前密钥对，接下来会重新生成并上传');
    // ③ 走完整签发流程
    await this.refreshKeyFlow();
    const pub = Store.str('devicePubDer', '');
    this.log('[rotate] 新公钥长度 ' + pub.length + ' · 指纹 '
      + (pub.length > 0 ? (await sha256Hex(b64decode(pub))).substring(0, 16) : '(空)'));
    this.resultPill('更换完成，请把日志上传给我', true, 6000);
    this.log('[rotate] ===== 更换设备密钥对 结束 =====');
  }

  /** 还原上一次更换前的密钥与钥匙 */
  private confirmRestoreDeviceKey(): void {
    this.getUIContext().getPromptAction().showDialog({
      title: '还原设备密钥？',
      message: '把私钥/公钥/钥匙原文恢复成更换前那一份。\n\n'
        + '这一步不重新签发，只把本地备份写回去；点完需要划掉 App 重开一次才会重新握手。',
      buttons: [
        { text: '取消', color: Theme.text2 },
        { text: '确认还原', color: Theme.brand }
      ]
    }).then((r: promptAction.ShowDialogSuccessResponse) => {
      if (r.index === 1) {
        const pri = Store.str('devicePriDerBak', '');
        const pub = Store.str('devicePubDerBak', '');
        const kd = Store.str('keyDataBak', '');
        const kid = Store.str('keyIDBak', '');
        if (pri.length === 0 || kd.length === 0) {
          this.toast('没有可还原的备份');
          return;
        }
        Store.setStr('devicePriDer', pri);
        Store.setStr('devicePubDer', pub);
        Store.setStr('keyData', kd);
        Store.setStr('keyID', kid);
        this.keyData = parseKeyData(kd);
        this.keyInfo = 'keyID=' + this.keyData.keyID + ' · ver=' + this.keyData.keyVersion;
        this.log('[rotate] 已还原备份：keyID=' + this.keyData.keyID + ' ver=' + this.keyData.keyVersion);
        this.toast('已还原，请划掉 App 重开');
      }
    }).catch(() => {
    });
  }

  /** 退出登录前确认（防误触；数字钥匙不会删，蓝牙解锁照旧可用） */
  private confirmLogout(): void {
    this.getUIContext().getPromptAction().showDialog({
      title: '退出登录？',
      message: '退出后云端车控、车况、刷新钥匙都不能用了；'
        + '已签发的数字钥匙会保留，蓝牙解锁照旧可用。重新登录需要短信验证码。',
      buttons: [
        { text: '取消', color: Theme.text2 },
        { text: '确认退出', color: Theme.danger }
      ]
    }).then((r: promptAction.ShowDialogSuccessResponse) => {
      if (r.index === 1) {
        this.clearLogin('已退出登录', false);
      }
    }).catch(() => {});
  }

  private confirmRefreshKey(): void {
    this.getUIContext().getPromptAction().showDialog({
      title: '刷新钥匙？',
      message: '会重新签发/激活钥匙并重启引擎。现在钥匙能用的话不要点，只有车边连得上但车不解锁时才需要。',
      buttons: [
        { text: '取消', color: Theme.text2 },
        { text: '确认刷新', color: Theme.danger }
      ]
    }).then((r: promptAction.ShowDialogSuccessResponse) => {
      if (r.index === 1) {
        this.refreshKeyFlow().catch((e: Error) => this.log('[key] ' + e.message));
      }
    }).catch(() => {});
  }

  private async refreshKeyFlow(): Promise<void> {
    if (this.token.length === 0) {
      this.toast('请先登录');
      return;
    }
      this.log('[key] ===== 刷新钥匙 开始 =====');
    this.log('[key] 刷新前 keyInfo: ' + (this.keyInfo.length > 0 ? this.keyInfo : '(无)'));
    try {
      const r0 = await Provision.getKeyList(this.token, this.userName, this.deviceId(), this.serialNo());
      this.log('[key] getKeyList code=' + r0.code + ' '+r0.message);
      if (r0.ok) {
        const st = this.keyStatusOf(r0.data);
        this.log('[key] 刷新前 keyID/keyStatus: ' + (st.length > 0 ? st.join(' / ') : '(空)'));
      }
    } catch (e) {
      this.log('[key] 刷新前查询异常: ' + (e as Error).message);
    }
    await this.doProvisionInner();
    try {
      const r1 = await Provision.getKeyList(this.token, this.userName, this.deviceId(), this.serialNo());
      this.log('[key] 刷新后 getKeyList code=' + r1.code + ' ' + r1.message);
      if (r1.ok) {
        const st1 = this.keyStatusOf(r1.data);
        this.log('[key] 刷新后 keyID/keyStatus: ' + (st1.length > 0 ? st1.join(' / ') : '(空)'));
      }
    } catch (e) {
      this.log('[key] 刷新后查询异常: ' + (e as Error).message);
    }
    this.log('[key] 刷新后 keyInfo: ' + (this.keyInfo.length > 0 ? this.keyInfo : '(无)'));
    // 重启引擎，让车端用新钥匙重新握手（状态码会打在 [ack] 行）
    if (this.unlockOn && this.unlockEngine !== null) {
      this.log('[key] 重启引擎，重新握手…');
      this.unlockEngine.stop('刷新钥匙');
      this.unlockOn = false;
      await this.toggleUnlock(true);
    }
    this.log('[key] ===== 刷新钥匙 结束 =====');
    this.toast('钥匙已刷新，去车边看 [ack] 状态码');
  }

  private async doProvision(): Promise<void> {
    this.log('签钥匙 开始：token=' + this.token.length + ' 字符, userName=' + this.userName
      + ', deviceID=' + this.deviceId() + ', vin=' + this.vin);
    this.toast('签钥匙 开始…');
    if (this.token.length === 0) {
      this.log('⚠ 没有 token：请先「登录」（覆盖安装正常不会丢，卸载重装才会）');
      this.toast('请先登录');
      return;
    }
    if (this.vin.length === 0) {
      this.log('⚠ VIN 为空，先填 VIN');
      this.toast('请先填 VIN');
      return;
    }
    try {
      await this.doProvisionInner();
    } catch (e) {
      const msg = (e as Error).message;
      this.log('✗ 签钥匙 异常: ' + msg);
      this.toast('签钥匙异常: ' + msg);
    }
  }

  /**
   * 按 Android 端 p073y1/A0.java 的三条分支取 KEY_DATA：
   *  1) 列表空                → ownerKeyRequest（车主自己申请；授权用车人会 110405）
   *  2) 列表非空且 status=1    → downloadKeyRawDataByKeyIDList（别人分享过来的钥匙，直接下原文）
   *  3) 列表非空且 status≠1    → activeKeyByID 激活，失败再回退下载原文
   */
  /** 从 getKeyList 的 data 里取 ["keyID=… keyStatus=…", …]（仅用于诊断日志） */
  private keyStatusOf(dataJson: string): string[] {
    const out: string[] = [];
    try {
      const obj = JSON.parse(dataJson) as Record<string, Object>;
      const arr = obj['keyList'] as Object[];
      if (arr === undefined || arr === null) {
        return out;
      }
      for (let i = 0; i < arr.length; i++) {
        const e = arr[i] as Record<string, Object>;
        const id = e['keyID'] === undefined ? '?' : String(e['keyID']);
        const st = e['keyStatus'] === undefined ? '?' : String(e['keyStatus']);
        const ver = e['keyVersion'] === undefined ? '' : (' ver=' + String(e['keyVersion']));
        out.push('keyID=' + id.substring(0, 8) + '… status=' + st + ver);
      }
    } catch (e) {
      out.push('解析失败');
    }
    return out;
  }

  private async doProvisionInner(): Promise<void> {
    const k = await this.deviceKey();
    const serial = this.serialNo();
    let cands: string[] = [];
    const saved = Store.str('userNames', '');
    if (saved.length > 0) {
      try {
        cands = JSON.parse(saved) as string[];
      } catch (e) {
        cands = [];
      }
    }
    if (cands.length === 0) {
      cands = this.userName.length > 0 ? [this.userName] : [this.phone];
    }
    // 用只读的 getKeyList 先试出哪个 userName 能被认（110415 = token 与身份不匹配）
    let un = '';
    for (let i = 0; i < cands.length; i++) {
      const probe = await Provision.getKeyList(this.token, cands[i], this.deviceId(), serial);
      this.log('试 userName=' + cands[i] + ' → ' + probe.code + ' ' + probe.message);
      if (probe.code !== 110415) {
        un = cands[i];
        break;
      }
    }
    if (un.length === 0) {
      this.log('⚠ 所有候选都 110415：token 与 userName 的映射仍不对');
      this.toast('身份映射失败 110415');
      return;
    }
    this.userName = un;
    Store.setStr('userName', un);
    this.log('签钥匙使用 userName=' + un);
    const up = await Provision.uploadPubkey(this.token, un, this.deviceId(),
      this.deviceModel(), '7.0', k, serial);
    this.log('上传公钥: code=' + up.code + ' ' + up.message);
    // ★ 2026-10-26 23:4x：核对用的 devicePubDer 以前只在「首次生成密钥」时写，
    //   一旦密钥对被重建过（旧版本只剩私钥会重建），Store 里就是一把过期的公钥，
    //   于是新签发的钥匙明明是本机的，也会被判成「不是为本机签发」而拒绝保存。
    //   现在每次上传都用本次真正上传的那把公钥覆盖它。
    Store.setStr('devicePubDer', b64encode(k.pubDer));
    Store.setStr('devicePriDer', b64encode(k.priDer));
    this.log('核对付公钥：devicePubDer 已同步为本次上传的公钥（len=' + b64encode(k.pubDer).length + '）');
    const list = await Provision.getKeyList(this.token, un, this.deviceId(), serial);
    this.log('钥匙列表: ' + list.code + ' 共 ' + list.data.length + ' 字符: ' + list.data.substring(0, 300));
    const ids = keyIDsOf(list.data);
    const kf = this.firstKeyInfo(list.data);
    const status = kf.length > 1 ? kf[1] : '';
    let keyRaw = '';
    if (ids.length === 0) {
      // ★ 2026-10-27：车主列表为空时，先看有没有「别人分享给本账号」的钥匙。
      //   被授权账号（非车主）永远签不出车主钥匙（110405），但可以下载分享来的钥匙。
      this.log('车主列表为空 → 查共享钥匙（被授权账号走这条）');
      const sk = await Provision.getSharedKeys(this.token, un, serial);
      const skIDs = keyIDsOf(sk.data);
      this.log('共享钥匙: code=' + sk.code + ' 共 ' + skIDs.length + ' 把'
        + (skIDs.length > 0 ? ' 首把=' + skIDs[0] : '') + ' | ' + sk.data.substring(0, 200));
      if (skIDs.length > 0) {
        let shared = await Provision.activeKeyByID(this.token, un, this.deviceId(), skIDs[0], serial);
        this.log('激活共享钥匙: code=' + shared.code + ' ' + shared.message);
        if (!shared.ok) {
          this.log('激活失败 → 改下载原文');
          shared = await Provision.downloadKeyRawDataByKeyIDList(this.token, un, this.deviceId(),
            [skIDs[0]], serial);
        }
        this.log('取共享钥匙: code=' + shared.code + ' ' + shared.message);
        if (shared.ok) {
          keyRaw = this.keyRawFromDownload(shared.data);
        }
      }
      if (keyRaw.length === 0) {
        // ★ 2026-10-27：按 userName 查不到时，再按 VIN 查一次 —— getSharedKeys 的 currentKey
        //   才是「本机在这台车上可用的钥匙」，被分享账号走的就是这条。
        this.log('按 userName 无共享钥匙 → 按 VIN 查 getSharedKeys');
        const sv = await Provision.getSharedKeysByVin(this.token, un, this.deviceId(), this.vin, serial);
        const svIDs = sharedKeyIDsOf(sv.data);
        this.log('按 VIN 共享钥匙: code=' + sv.code + ' ' + sv.message + ' 共 ' + svIDs.length + ' 把'
          + (svIDs.length > 0 ? ' 首把=' + svIDs[0] : '') + ' | ' + sv.data.substring(0, 240));
        if (svIDs.length > 0) {
          let sv1 = await Provision.activeKeyByID(this.token, un, this.deviceId(), svIDs[0], serial);
          this.log('激活（按 VIN）: code=' + sv1.code + ' ' + sv1.message);
          if (!sv1.ok) {
            this.log('激活失败 → 改下载原文');
            sv1 = await Provision.downloadKeyRawDataByKeyIDList(this.token, un, this.deviceId(), svIDs, serial);
          }
          this.log('取钥匙（按 VIN）: code=' + sv1.code + ' ' + sv1.message);
          if (sv1.ok) {
            keyRaw = this.keyRawFromDownload(sv1.data);
          }
        }
      }
      if (keyRaw.length > 0) {
        this.log('已用共享钥匙拿到原文，跳过车主申请');
      } else {
      this.log('列表为空 → 车主申请（ownerKeyRequest），VIN=' + this.vin);
      const req0 = await Provision.ownerKeyRequest(this.token, un, this.deviceId(), this.vin, serial);
      // 【2026-10-26 17:2x】返回码翻成人话，点一次就知道卡在哪
      let reqWhy = '';
      if (req0.code === 200 || req0.ok) {
        reqWhy = '成功（车主钥匙已签发）';
      } else if (req0.code === 110202) {
        reqWhy = '这个账号在本车下已有一把车主钥匙（服务端按 账号+VIN 判重，换公钥/换手机都没用）';
      } else if (req0.code === 110405) {
        reqWhy = '这个账号不是本车车主（授权用车人只能等车主分享）';
      } else if (req0.code === 110516) {
        reqWhy = '登录时的 seriesNo 与当前 deviceID 不一致（换手机后需要先用同一个号重新登录一次）';
      } else if (req0.code === 110201) {
        reqWhy = '这个设备的公钥已经在服务端登记过（正常，继续取列表即可）';
      } else {
        reqWhy = '未预期返回，看 message';
      }
      this.log('申请车主钥匙: code=' + req0.code + ' → ' + reqWhy + ' | ' + req0.message);
      if (req0.ok) {
        keyRaw = this.keyRawFromDownload(req0.data);
      } else if (req0.code === 110202) {
        // 实测结论：换了新的公钥仍然是 110202 —— 说明服务端是按「账号 + VIN」判重（不是按公钥）。
        // 这个账号名下已经有一把车主钥匙（多半是官方 App 里那把），所以第二把签不出来。
        // 正确做法：车主在官方 App「数字钥匙」里把钥匙**分享**给授权账号，然后授权账号登录本 App 取。
        this.needAbandon = true;
        this.log('→ 110202：该账号在这个 VIN 下已有一把车主钥匙（换公钥也签不出第二把，服务端按账号+VIN 判重）。');
        this.log('   要把钥匙拿到本 App，需车主在官方哪吒 App：数字钥匙 → 分享钥匙 → 选本车 → 分享给 13800000000；'
          + '分享后用 13800000000 登录本 App 点「签钥匙」，会走 status=1 直接下载原文那条分支。');
      } else if (req0.code === 110405) {
        // 只读探测：账号对该车的授权是否有效、白名单里有没有钥匙
        try {
          const vd = await Provision.vehicleData(this.token, this.vin, serial);
          this.log('车况探测: code=' + vd.code + ' ' + vd.message + ' data ' + vd.data.length + ': '
            + vd.data.substring(0, 200));
        } catch (e) {
          this.log('车况探测异常: ' + (e as Error).message);
        }
        try {
          const wl = await Provision.whiteList(this.token, un, this.deviceId(), [this.vin], serial);
          this.log('白名单探测: code=' + wl.code + ' ' + wl.message + ' data ' + wl.data.length + ': '
            + wl.data.substring(0, 200));
          // 白名单里一旦出现 keyID，说明车主已签发/分享，直接按 keyID 拉原文（不依赖 deviceID 过滤）
          const wids = whiteListKeyIDs(wl.data);
          if (wids.length > 0) {
            this.log('白名单里有 ' + wids.length + ' 个 keyID: ' + wids.join(', '));
            const dl = await Provision.downloadKeyRawDataByKeyIDList(this.token, un, this.deviceId(), wids, serial);
            this.log('按白名单下载钥匙原文: code=' + dl.code + ' ' + dl.message + ' data ' + dl.data.length + ' 字符');
            keyRaw = this.keyRawFromDownload(dl.data);
          } else {
            this.log('白名单为空：这台车还没有任何数字钥匙（车主需在官方 App「数字钥匙」里签发/分享）');
          }
        } catch (e) {
          this.log('白名单探测异常: ' + (e as Error).message);
        }
        this.log('→ 110405 是预期内的：这个账号在该 VIN 下不是车主。授权用车人要走「车主分享钥匙」：'
          + '车主在官方哪吒 App 里 数字钥匙 → 分享钥匙 → 填 ' + this.phone
          + '，分享完成后本 App 再点一次「签钥匙」即可（会走下载原文那条分支）');
      }
      }   // ← 结束「共享钥匙没拿到 → 才走车主申请」的分支
    } else if (status.indexOf('1') === 0) {
      // 新版服务端返回的是 1_GENERATE / 2_APPDOWNLOADED，1 开头 = 待取原文
      // 【2026-10-22 23:10】主号走这里只下载旧原文，车端已经不认了（握手应答 #1=13 / status_code=13 = 拒签）。
      // 改成跟子号一样的路径：先 activeKeyByID 激活（服务端会按当前公钥重新签一把），激活拿不到再回退下载。
      this.log('列表里有 ' + ids.length + ' 把待取钥匙（status=1）→ 先 activeKeyByID 激活（旧原文会被车端拒 status=13）');
      let gotRaw = '';
      try {
        const act1 = await Provision.activeKeyByID(this.token, un, this.deviceId(), ids[0], serial);
        this.log('激活钥匙: code=' + act1.code + ' ' + act1.message);
        if (act1.ok) {
          gotRaw = this.keyRawFromDownload(act1.data);
        }
      } catch (e) {
        this.log('激活异常: ' + (e as Error).message);
      }
      if (gotRaw.length > 0) {
        keyRaw = gotRaw;
      } else {
        this.log('激活没拿到原文，回退到下载原文');
        const dl = await Provision.downloadKeyRawDataByKeyIDList(this.token, un, this.deviceId(), ids, serial);
        this.log('下载钥匙原文: code=' + dl.code + ' ' + dl.message + ' data ' + dl.data.length + ' 字符');
        keyRaw = this.keyRawFromDownload(dl.data);
      }
    } else {
      this.log('列表里有 ' + ids.length + ' 把钥匙，首把 status=' + status + ' → activeKeyByID 激活');
      const act = await Provision.activeKeyByID(this.token, un, this.deviceId(), ids[0], serial);
      this.log('激活钥匙: code=' + act.code + ' ' + act.message);
      if (act.ok) {
        keyRaw = this.keyRawFromDownload(act.data);
      } else {
        this.log('激活失败，回退到下载原文');
        const dl2 = await Provision.downloadKeyRawDataByKeyIDList(this.token, un, this.deviceId(), ids, serial);
        this.log('下载钥匙原文: code=' + dl2.code + ' data ' + dl2.data.length + ' 字符');
        keyRaw = this.keyRawFromDownload(dl2.data);
      }
    }
    if (keyRaw.length === 0) {
      // 兜底：车主钥匙可能早已签发（110202），但列表按 deviceID 过滤查不到 —— 车端白名单里一定有 keyID
      this.log('没拿到 KEY_DATA，兜底：查车端白名单取 keyID');
      try {
        const wl2 = await Provision.whiteList(this.token, un, this.deviceId(), [this.vin], serial);
        this.log('白名单: code=' + wl2.code + ' ' + wl2.message + ' data ' + wl2.data.length + ': '
          + wl2.data.substring(0, 200));
        const wids2 = whiteListKeyIDs(wl2.data);
        if (wids2.length > 0) {
          this.log('白名单里有 ' + wids2.length + ' 个 keyID: ' + wids2.join(', '));
          const dl3 = await Provision.downloadKeyRawDataByKeyIDList(this.token, un, this.deviceId(), wids2, serial);
          this.log('按白名单下载: code=' + dl3.code + ' ' + dl3.message + ' data ' + dl3.data.length + ' 字符');
          keyRaw = this.keyRawFromDownload(dl3.data);
          if (keyRaw.length === 0) {
            this.log('白名单拿到 keyID 但没下到原文，原始 data: ' + dl3.data.substring(0, 300));
          }
        } else {
          this.log('白名单为空：车端还没有任何数字钥匙');
          // 最后的探针：keyIDList 传空，看服务端是否把该账号名下的钥匙全给我（有些实现会忽略空过滤）
          try {
            const dl5 = await Provision.downloadKeyRawDataByKeyIDList(this.token, un, this.deviceId(), [], serial);
            this.log('探针 download(keyIDList=[]) → code=' + dl5.code + ' ' + dl5.message
              + ' data ' + dl5.data.length + ': ' + dl5.data.substring(0, 300));
            const raw5 = this.keyRawFromDownload(dl5.data);
            if (raw5.length > 0) {
              keyRaw = raw5;
            }
          } catch (e) {
            this.log('探针 download 异常: ' + (e as Error).message);
          }
          this.log('→ 110202 说明服务端已有该公钥的车主钥匙，但列表/白名单都查不到（钥匙挂在更早的 deviceID 上）。'
            + '最干净的做法：车主用官方哪吒 App 进「数字钥匙」把现有那把删掉（或移除该设备），再回本 App 点「签钥匙」重新签发。');
        }
      } catch (e) {
        this.log('白名单兜底异常: ' + (e as Error).message);
      }
    }
    if (keyRaw.length === 0) {
      this.log('✗ 没拿到 KEY_DATA');
      this.toast('没拿到 KEY_DATA，看日志');
      return;
    }
    try {
      const synth: ApiResp = { ok: true, code: 200, message: 'ok', data: keyRaw };
      this.keyData = Provision.keyDataFrom(synth);
      // 【2026-10-26 19:3x 关键防线】先核对：这把钥匙是不是**为本机公钥**签发的。
      // 依据：KEY_DATA 里带 mobilePubkey（签发时那台设备的公钥），车端用白名单条目的公钥
      // 验我们的握手签名 → 钥匙不是为本机签的，就必然 status_code=13 拒绝。
      // 现场：账号名下那把钥匙（ver61）是在另一台安卓机上签的（官方 App 日志 keyDataVer 37/38），
      // 拿来本机用直接被车端拒，还覆盖掉了能用的 db1c1bb6 ver80。
      const myPub = Store.str('devicePubDer', '');
      let keyForMe = true;
      if (myPub.length > 0 && this.keyData.mobilePubkey.length > 0) {
        keyForMe = (this.keyData.mobilePubkey === myPub);
      }
      if (!keyForMe) {
        const prevKeep = Store.str('keyData', '');
        this.log('[key] ⛔ 这把钥匙不是为本机签发的（mobilePubkey 与本机公钥不一致）'
          + ' keyID=' + this.keyData.keyID + ' ver=' + this.keyData.keyVersion);
        this.log('[key]    本机公钥 len=' + myPub.length + ' 头=' + myPub.substring(0, 24)
          + ' · 钥匙里 len=' + this.keyData.mobilePubkey.length + ' 头=' + this.keyData.mobilePubkey.substring(0, 24));
        this.log('[key]    本机公钥指纹=' + (await sha256Hex(b64decode(myPub))).substring(0, 16)
          + ' · 钥匙里手机公钥指纹=' + (await sha256Hex(b64decode(this.keyData.mobilePubkey))).substring(0, 16));
        // 【2026-10-28 15:3x】副号被重新分享后，新钥匙只能从共享钥匙接口拿到 —— 先试一次
        this.log('[key]    先去共享钥匙接口找一把绑本机公钥的钥匙（重新分享后新钥匙在这里）');
        if (await this.pullSharedKeyForMe()) {
          this.log('[key]    ✅ 已换用共享钥匙，本次不用旧钥匙');
          return;
        }
        if (prevKeep.length > 0) {
          this.log('[key]    保留现有本地钥匙，不用这把覆盖（否则车端会一律拒绝握手）');
          this.toast('这把钥匙不是为本机签发的，已跳过（否则会连不上车）');
          return;
        }
        this.log('[key]    本地没有别的钥匙，只能先用它试；若握手被拒请重新签钥匙');
      }
      // 【2026-10-26 19:2x 现场事故】覆盖前先把旧钥匙存一份，连续被拒时自动回滚。
      const prevRaw = Store.str('keyData', '');
      const prevId = Store.str('keyID', '');
      if (prevRaw.length > 0 && prevId !== this.keyData.keyID) {
        Store.setStr('keyDataPrev', prevRaw);
        Store.setStr('keyIDPrev', prevId);
        this.log('[key] 已把旧钥匙存为回滚副本: ' + prevId);
      }
      Store.setStr('keyData', this.keyData.raw);
      Store.setStr('keyID', this.keyData.keyID);
      // 【2026-10-24 16:0x】同时写进系统加密存储（Asset Store）；Storage 保留作回退
      KeyStore.put(KEY_ALIAS, this.keyData.raw)
        .then((err: string) => {
          if (err !== '') { this.log('[key] Asset 写入失败 → ' + err + '（仍用 Storage）'); }
        })
        .catch((e: Error) => this.log('[key] Asset 写入异常: ' + e.message));
      this.keyIssued = true;
      this.pushToForms().catch((e: Error) => this.log('[form] ' + e.message));
      this.keyInfo = 'keyID=' + this.keyData.keyID + ' · ver=' + this.keyData.keyVersion;
      this.log('离线次数=' + this.keyData.offlineCount + ' 字段=' + this.keyData.fieldCount);
      this.log('KEY_DATA 解析成功: ' + this.keyInfo);
      this.needAbandon = false;
      this.log('KEY_DATA 头: ' + keyRaw.substring(0, 120));
      this.log('车端公钥: ' + this.keyData.vehiclePubkey.substring(0, 60) + '…');
      this.log('KEY_DATA 手机公钥: ' + this.keyData.mobilePubkey.substring(0, 40) + '…');
      this.resultPill('钥匙签发成功', true, 5000);
    } catch (e) {
      this.log('✗ KEY_DATA 解析失败: ' + (e as Error).message + ' 头=' + keyRaw.substring(0, 60));
      this.resultPill('KEY_DATA 解析失败', false, 6000);
    }
  }

  private async doScan(): Promise<void> {
    this.devices = await NetaBle.scan(6000, (m: string) => this.log(m));
    this.log('发现 ' + this.devices.length + ' 个设备');
  }

  private async doConnect(dev: ScannedDevice): Promise<void> {
    if (this.keyData === null) {
      const saved = Store.str('keyData', '');
      if (saved.length === 0) {
        this.toast('先签发钥匙');
        return;
      }
      this.keyData = parseKeyData(saved);
    }
    const k = await this.deviceKey();
    const cfg: SessionConfig = {
      keyAlias: this.phone + this.deviceId(),
      userName: this.phone,
      deviceId: this.deviceId(),
      deviceModel: this.deviceModel(),
      seid: this.keyData!.seid
    };
    try {
      this.connState = '连接中…';
      await this.session.connect(dev.deviceId, this.keyData!, k, cfg);
      Store.setStr('lastCarId', dev.deviceId);
      this.connState = '已连接 ' + dev.name + ' (' + dev.rssi + 'dBm)';
      this.pushToForms().catch((e: Error) => this.log('[form] ' + e.message));
    } catch (e) {
      this.connState = '失败';
      // 【2026-11-03 16:0x】连接失败时把官方排查入口摆出来（只提示一次，避免刷屏）
      this.log('[ble] 连接失败：调试页有「蓝牙排查」（官方 8 条设置清单）');
      if (Date.now() - this.bleHelpHintAt > 10 * 60 * 1000) {
        this.bleHelpHintAt = Date.now();
        this.toast('连不上？调试页有「蓝牙排查」，按官方 8 条设置项检查');
      }
      this.log('连接失败：' + (e as Error).message);
      this.toast((e as Error).message);
    }
  }

  /** 云端车控（已验证可用）：opr = 1 解锁 / 2 上锁 */
  /** 在 JSON 文本里找所有含 key/keyID 的片段并打出来（用来发现服务端藏在响应里的钥匙标识） */
  private logKeyHits(label: string, json: string): void {
    if (json.length === 0) {
      return;
    }
    const low = json.toLowerCase();
    let from = 0;
    let hits = 0;
    while (hits < 6) {
      const i = low.indexOf('key', from);
      if (i < 0) {
        break;
      }
      const a = i - 60 > 0 ? i - 60 : 0;
      const b = i + 140 < json.length ? i + 140 : json.length;
      this.log(label + ' 命中: …' + json.substring(a, b) + '…');
      hits++;
      from = i + 3;
    }
    if (hits === 0) {
      this.log(label + ' 里没有 key 字段');
    }
  }

  

  /**
   * 把调试日志整段上传到服务器，开发者直接在 NAS 上读文件，不用再截屏。
   * 内容 = 头部信息（机型/版本/账号/时间）+ 全部 logBuffer（按时间正序）。
   */

  /**
   * 【2026-10-24 17:5x】上传结果弹窗（用户要求：不要界面上的小字，要弹窗）
   */
  private showUploadResult(ok: boolean, detail: string): void {
    this.getUIContext().getPromptAction().showDialog({
      title: ok ? '日志上传成功' : '日志上传失败',
      message: detail,
      buttons: [
        { text: '知道了', color: Theme.brand }
      ]
    }).catch((e: Error) => this.log('[upload] 弹窗失败: ' + e.message));
  }

  /** @param manual true = 用户手动点按钮（才弹窗提醒）；false = 自动上传（静默） */
  /** 自动上传失败的退避间隔：失败次数越多间隔越长，但永远不整天停。 */
  private uploadBackoffMs(tries: number): number {
    if (tries <= 5) {
      return 60 * 1000;
    }
    if (tries <= 10) {
      return 5 * 60 * 1000;
    }
    if (tries <= 20) {
      return 30 * 60 * 1000;
    }
    return 2 * 60 * 60 * 1000;
  }

  /** @param manual true = 用户手动点按钮（才弹窗提醒）；false = 自动上传（静默） */
  private async uploadDebugLogs(manual: boolean = false): Promise<void> {
      // 【2026-10-24 17:2x】现场反馈「点了没成功也没失败提示」。现在：
      //   ① 点一下立刻在页面上显示状态（不靠 toast）② 每步都写日志 ③ 失败自动重试 3 次
      // 【2026-11-10】原来不分手动/自动都写「按钮点击」，日志里 15 条「按钮点击」其实没人点过，排障时误导
      this.log(manual ? '[upload] 按钮点击 → 开始上传' : '[upload] 自动重试 → 开始上传');
      if (this.uploading) {
        this.toast('正在上传，请稍候');
        return;
      }
      this.uploading = true;
      try {
        const buf = this.logBuffer.slice();
        buf.reverse();
        // 把 RPA 轨迹追加到末尾（正序），保证直进直出的下发/应答一定在上传内容里
        if (this.rpaTrace.length > 0) {
          buf.push('# ===== RPA 轨迹（单独留存，不受日志噪音影响）=====');
          const rt = this.rpaTrace.slice();
          rt.reverse();
          for (let i = 0; i < rt.length; i++) {
            buf.push(rt[i]);
          }
        }
        const head: string[] = [];
        head.push('# 哪吒L 调试日志');
        head.push('# 时间: ' + new Date().toString());
        head.push('# 机型: ' + deviceInfo.productModel + ' / API ' + deviceInfo.sdkApiVersion);
        let vn = '';
        let vc = 0;
        try {
          const bi = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
          vn = bi.versionName;
          vc = bi.versionCode;
        } catch (e) {
          // 取不到就留空
        }
        head.push('# 版本: ' + vn + ' (vc=' + vc + ')');
        head.push('# 账号: ' + (this.phone.length > 0 ? this.phone : '(未登录)') + ' / vc连接: ' + (this.vin.length > 0 ? '有' : '无'));
        head.push('# 行数: ' + buf.length);
        head.push('# ----------------------------------------');
        // 【2026-10-24 17:2x】线程池可能卡住不返回（现场就是"没请求、没提示"）
        // → 8 秒超时强制回退主线程，保证上传流程一定往前走
        let body = "";
        try {
          const task = new taskpool.Task(buildLogText, buf, 6000);
          const timeoutP = new Promise<string>((resolve) =>
            setTimeout(() => resolve('__TIMEOUT__'), 8000));
          const got = await Promise.race([taskpool.execute(task) as Promise<string>, timeoutP]);
          if (got === '__TIMEOUT__') {
            this.log('[upload] 线程池 8 秒未返回 → 主线程组装');
            body = buf.join('\n');
          } else {
            body = got;
            this.log('[upload] 线程池组装完成（' + buf.length + ' 行）');
          }
        } catch (e) {
          this.log('[upload] 线程池不可用，回退主线程: ' + (e as Error).message);
          body = buf.join('\n');
        }
        const text = head.join('\n') + '\n' + body + '\n';
        const name = 'netaL-' + (this.phone.length > 0 ? this.phone : 'anon') + '-vc' + vc;
        let lastErr = '';
        for (let attempt = 1; attempt <= 3; attempt++) {
          try {
            this.uploadMsg = '上传中 第 ' + attempt + '/3 次…';
            const resp = await Backup.uploadLogs(text, name, (m: string) => this.log(m), manual);
            this.log('[upload] 服务器回执: ' + resp);
            Store.setNum('lastLogUpload', Date.now());
            const prevTries = Number(Store.str('uploadRetries', '0'));
            if (prevTries > 0) {
              this.log('[upload] 之前失败 ' + prevTries + ' 次，本次成功');
            }
            Store.setStr('uploadRetries', '0');
            if (manual) {
              this.showUploadResult(true, '已上传 ' + Math.round(text.length / 1024) + 'KB'
                + '（第 ' + attempt + ' 次尝试）· ' + new Date().toTimeString().slice(0, 8)
                + (prevTries > 0 ? '\n之前失败 ' + prevTries + ' 次' : ''));
            } else {
              this.log('[upload] 自动上传成功（静默，不打扰）');
            }
            return;
          } catch (e) {
            lastErr = (e as Error).message;
            this.log('[upload] 第 ' + attempt + ' 次失败: ' + lastErr);
            this.uploadMsg = '第 ' + attempt + '/3 次失败：' + lastErr;
            if (attempt < 3) {
              await new Promise<void>((r) => setTimeout(() => r(), 3000));
            }
          }
        }
        if (manual) {
          this.showUploadResult(false, '已试 3 次都失败：' + lastErr);
        } else {
          // 只有这一轮 3 次真失败才记一次，用于「之前失败 N 次」和失败退避
          const fails = Number(Store.str('uploadRetries', '0')) + 1;
          Store.setStr('uploadRetries', String(fails));
          this.log('[upload] 自动上传失败（静默）：' + lastErr + '（今日第 ' + fails + ' 次）');
        }
      } catch (e) {
        this.log('[upload] 失败: ' + (e as Error).message);
        if (manual) {
          this.showUploadResult(false, (e as Error).message);
        } else {
          this.log('[upload] 自动上传异常（静默）：' + (e as Error).message);
        }
      } finally {
        this.uploading = false;
      }
    }

  /**
   * 用云端车况里的真实车锁/尾门状态纠正磁贴。
   *
   * 【2026-10-23 20:3x 现场】车已经锁上了（走远车端自动重锁），
   * 但磁贴还显示「已解锁」—— 磁贴原来只是"点过按钮"的本地记忆，没人纠正它。
   * 这里把车况里能拿到的字段按优先级试一遍，拿到就以车况为准。
   */
  private syncTilesFromVehicle(json: string): void {
    this.lastStatusJson = json;
    // 【2026-10-24 16:5x 修】云端车锁真值：用户指出「官方 App 能读到车辆是否解锁」。
    // 123 个键里 lockStatus 是**对象**，之前被打印成 [object Object] 当作没真值放弃了。
    // 现在 cloudLockState() 钻进对象取四门锁状态，并做新鲜度校验（reportTime 超 10 分钟不采纳）。
    const lockPaused = this.lockSyncPauseUntil > Date.now();
    // 【2026-10-24 17:0x】尾门状态：doorCoverStatus 也是对象（之前 [object Object] 被跳过）
    const cloudTrunk = this.cloudTrunkState(json);
    if (cloudTrunk === 'open' || cloudTrunk === 'closed') {
      const tOpen = cloudTrunk === 'open';
      if (tOpen !== this.trunkOpen) {
        this.log('[tile] 云端尾门 → ' + (tOpen ? '已打开' : '已关闭'));
      }
      if (!this.ctFresh()) {
        this.trunkOpen = tOpen;
      }
      this.clearWishFamily([10, 11, 12], (this.wishOpr === 10) === tOpen,
        '后备箱 → ' + (tOpen ? '已开' : '已关'));
      Store.setStr('cardTrunkOpen', tOpen ? '1' : '0');
    }
    if (!lockPaused) {
      const cloud = this.cloudLockState(json);
      if (cloud === 'locked' || cloud === 'open') {
        const cloudOpen = cloud === 'open';
        // 【锁态核对】① 双确认：车端事件帧刚定稿过 → 拿这条云端值核对一次（只记日志，不改图标）
        this.crossCheckLock(cloudOpen, this.lastVehAtMs());
        // 【2026-11-01 15:2x】待确认期间：云端车况若还是「下发前的旧快照」就不采纳；
        // 一旦云端车况变成下发目标 → 视为车端已确认（蓝牙不在场时的兜底通道）
        if (this.cmdPendingWant >= 0) {
          const wantOpen = this.cmdPendingWant === 1;
          if (wantOpen === cloudOpen) {
            this.log('[lock] 云端车况已变为下发目标（' + (cloudOpen ? '已解锁' : '已闭锁') + '）→ 车端确认');
            this.confirmLockState(cloudOpen, '云端车况');
            return;
          }
          this.log('[lock] 云端车况仍是下发前状态（' + (cloudOpen ? '已解锁' : '已闭锁') + '）→ 待确认中，不采纳');
          return;
        }
        // 【2026-11-15 12:2x】强信号护住：90 秒内刚由「链路断开/车端事件」确认过上锁，
        // 云端这时报「已解锁」几乎一定是上锁前的旧快照（云端比车端慢 10~30 秒），不能翻图标。
        if (cloudOpen && this.strongLockAt > 0 && Date.now() - this.strongLockAt < 90000) {
          if (Date.now() - this.lastCloudStaleLog > 10000) {
            this.lastCloudStaleLog = Date.now();
            this.log('[lock] 云端仍报已解锁，但 ' + Math.round((Date.now() - this.strongLockAt) / 1000)
              + ' 秒前已由强信号确认上锁 → 忽略这条旧快照');
          }
          return;
        }
        // 【2026-12-03】快照优先：车端快照 10 秒内新鲜时，云端这条几乎一定是更早的旧值，
        // 不得把刚由快照确认的锁态翻回去（优先级：快照 → 链路断开 → 云端）。
        // 实测 12:09:38 快照确认「已解锁」（数据龄 476ms），同一秒云端同步拿旧值改回「已闭锁」，
        // 21 秒后云端才纠偏；14:12:20 同样在 7 秒内被云端翻回。
        const snapFresh = this.vdsLock !== 0 && this.vdsAgeMs >= 0 && this.vdsAgeMs < 10000
          && this.lastVdsOkAt > 0 && Date.now() - this.lastVdsOkAt < 10000;
        if (snapFresh && cloudOpen !== this.lockOpen) {
          if (Date.now() - this.lastCloudStaleLog > 10000) {
            this.lastCloudStaleLog = Date.now();
            this.log('[lock] 云端报' + (cloudOpen ? '已解锁' : '已闭锁') + '，但 ' + this.vdsAgeMs
              + 'ms 前的车端快照是' + (this.lockOpen ? '已解锁' : '已闭锁') + ' → 以车端为准，忽略云端');
          }
          this.cloudLockDisagree = 0;
          if (this.lockRecheckTimer !== 0) {
            clearTimeout(this.lockRecheckTimer);
            this.lockRecheckTimer = 0;
          }
          return;
        }
        // 【2026-11-01 15:2x 用户要求】蓝牙没连上时，别人用别的手机/车机开关锁，
        // 我们只能靠云端同步图标 —— 这种情况一次就采纳，不再等第二轮（否则慢半分钟）。
        // 蓝牙连着时才保留 2 轮防抖：云端本身有 10~30 秒延迟，车端推送才是快通道。
        const bleLinked = (this.unlockState === 'armed');
        // 【2026-11-16 20:2x 用户实测】车已上锁，图标仍停在「已解锁」：
        // 本地状态当时来自一条 14 分钟的旧桥接快照（vdsAgeMs 88 万毫秒），
        // 却按「蓝牙在线」要求云端连报 2 轮才改，而轮询停过一次就永远停在那儿。
        // 现在：桥接数据超过 60 秒就当它不作数 → 云端一次即可定案。
        const bridgeFresh = this.vdsLock !== 0 && this.vdsAgeMs >= 0 && this.vdsAgeMs < 60000;
        const needRounds = (bleLinked && bridgeFresh) ? 2 : 1;
        if (cloudOpen !== this.lockOpen) {
          this.cloudLockDisagree++;
          if (this.cloudLockDisagree < needRounds) {
            this.log('[tile] 云端车锁与本地不一致（' + (cloudOpen ? '云端已解锁' : '云端已闭锁')
              + '，第 ' + this.cloudLockDisagree + '/' + needRounds + ' 次）→ 再等一轮');
            // 兜底复查：轮询可能因为切后台/静默档停掉，19 秒后还没定案就直接以云端为准
            if (this.lockRecheckTimer === 0) {
              this.lockRecheckTimer = setTimeout(() => {
                this.lockRecheckTimer = 0;
                if (this.cloudLockDisagree > 0) {
                  this.log('[tile] 19 秒复查：云端仍与本地不一致 → 直接以云端为准');
                  this.confirmLockState(cloudOpen, '云端车况（复查）');
                  this.cloudLockDisagree = 0;
                }
              }, 19000) as number;
            }
            return;
          }
          this.log('[tile] 车锁以云端为准（' + (bleLinked ? '蓝牙也在线' : '蓝牙未连，走云端同步') + '）→ '
            + (cloudOpen ? '已解锁' : '已闭锁'));
        } else {
          this.cloudLockDisagree = 0;
        }
        // 统一出口：confirmLockState 内部负责写 Store / 更新卡片 / 弹胶囊
        this.confirmLockState(cloudOpen, '云端车况');
        this.cloudLockDisagree = 0;
        return;
        return;
      }
      // 云端给不出真值时，保持车锁未知（绝不用车端事件之外的猜测去显示"已解锁"）
    }
    // 【2026-10-24 09:2x】车身中控锁（carBoarLockStatus 等）与真车不符（车锁着报 0），
    // 一并停用。车锁只由车端事件 / 云控指令决定，这里仅记录日志备查。
    const lockKeys: string[] = ['carBoarLockStatus', 'lockStatus'];
    const probeVals: string[] = [];
    for (let i2 = 0; i2 < lockKeys.length; i2++) {
      const v2 = this.findKeyDeep(json, lockKeys[i2]);
      if (v2 !== null) {
        probeVals.push(lockKeys[i2] + '=' + v2);
      }
    }
    if (probeVals.length > 0) {
      if (!this.lockLogOnce2) {
        this.lockLogOnce2 = true;
        this.log('[tile] 云端车锁字段（仅供参考，不采纳）: ' + probeVals.join(' '));
      }
    }
    this.pushToForms().catch((e: Error) => this.log('[form] ' + e.message));
  }

  /**
   * 云端胎压原始值 → bar。
   *
   * 【2026-10-27 定标】以前按「raw × 2 = kPa」算成 2.48bar，而车机屏幕显示 2.2bar ——
   * 差 0.28。查官方 6.4.4 源码 `NetV3ConditionConverter.initTire()` 得到真公式：
   *     bar = (raw + 0.5) × 0.0177        // raw >= 254 视为无效
   *     胎温 = temp - 50                  // temp >= 254 无效（与官方一致）
   * 验证：raw 124 → 2.2037bar（车机 2.2 ✓）、126 → 2.2396bar（车机 2.2 ✓）
   * 注意 raw 是 0.0177bar 一格，不是 2kPa 一格，绝不能再乘 2。
   */
  private kpaText(raw: string): string {
    const v = Number.parseFloat(raw.replace(/[^0-9.\-]/g, ''));
    if (!isFinite(v) || v < 0 || v >= 254) {
      return '—';
    }
    const bar = (v + 0.5) * 0.0177;
    if (bar < 0.5 || bar > 5.0) {
      return '—';
    }
    const sig = String(raw);
    if (sig !== this.lastTireSig) {
      this.lastTireSig = sig;
      this.log('[tire] 原始 ' + v + ' → ' + bar.toFixed(2) + 'bar'
        + '（官方换算 (raw+0.5)×0.0177；旧算法 ×2/100 会得 '
        + (Math.round(v * 2) / 100) + 'bar，是错的）');
    }
    return bar.toFixed(2) + 'bar';
  }

  /** 胎压诊断：把车况里所有 tire/tyre 相关原始片段打出来（一次拿全证据） */
  private async diagTires(): Promise<void> {
    if (this.token.length === 0) {
      this.toast('请先登录');
      return;
    }
    try {
      const json = await this.fetchVehicleShared(3000);
      this.log('[tire] ==== 胎压诊断 ====');
      const keys: string[] = ['tyreStatus', 'tireStatus', 'tireLeftFrontPress', 'tireRightFrontPress',
        'tireLeftAfterPress', 'tireRightAfterPress', 'flTirePressure', 'frTirePressure',
        'rlTirePressure', 'rrTirePressure'];
      for (let i = 0; i < keys.length; i++) {
        const sl = this.rawSlice(json, keys[i], 120);
        if (sl.length > 0) {
          this.log('[tire] ' + keys[i] + ' → ' + sl);
        }
      }
      this.log('[tire] 解析结果: ' + this.tires.join(' / '));
      this.toast('胎压诊断已记录');
    } catch (e) {
      this.log('[tire] 诊断异常: ' + (e as Error).message);
    }
  }

  /** 时间戳 → HH:MM */
  private hhmm(ts: number): string {
    const d = new Date(ts);
    const h = d.getHours();
    const m = d.getMinutes();
    return (h < 10 ? '0' + h : '' + h) + ':' + (m < 10 ? '0' + m : '' + m);
  }

  /** 读一组"锁"相关字段，拼成一行（探测用） */
  /** 取一次云端车况原文（探测用） */
  private async fetchVehicleJson(): Promise<string> {
    try {
      const vd = await Provision.vehicleData(this.token, this.vin, this.serialNo());
      return vd.ok ? vd.data : '';
    } catch (e) {
      this.log('[vd] 取车况失败: ' + (e as Error).message);
      return '';
    }
  }
  /** 拉一次车况并纠正磁贴（云控指令发完后延迟调用）
   *  fromTimer=true（15 秒定时器那条路）时遵守网络失败节流：手机没网时定时器会一直撞同一个错
   *  ——11-14 实测 3.5 小时离线窗口里 72 条「纠正状态取车况失败: Failed to resolve the host name」，
   *  11-10~11-12 每天 340+ 条。连续失败 2 次就静默 60 秒、每 10 次才记一条日志；
   *  云控/结果轮询触发的显式调用不受节流影响（网络刚恢复时要立刻能纠正磁贴）。 */
  private async refreshVehicleTiles(fromTimer: boolean = false): Promise<void> {
    if (this.token.length === 0) {
      return;
    }
    if (fromTimer && Date.now() < this.tileSkipUntil) {
      return;
    }
    try {
      // 与 doVehicle / 胎压诊断 / 位置判断共用同一个请求（单飞 + 5 秒缓存）
      const json = await this.fetchVehicleShared(5000);
      this.tileNetFail = 0;
      this.tileSkipUntil = 0;
      if (json.length > 0) {
        this.syncTilesFromVehicle(json);
      }
    } catch (e) {
      this.tileNetFail++;
      if (this.tileNetFail === 1 || this.tileNetFail % 10 === 0) {
        this.log('[tile] 纠正状态取车况失败（连续 ' + this.tileNetFail + ' 次）: ' + (e as Error).message);
      }
      if (this.tileNetFail >= 2) {
        this.tileSkipUntil = Date.now() + 60000;
      }
    }
  }

  /** 会自己漂移的字段（时间戳、电压电流、GPS 抖动等）：探测时一律忽略 */
  private static readonly NOISE_KEYS: string[] = ['reportTime', 'lastChangeTime', 'lat', 'lng',
    'totalVoltage', 'totalCurrent', 'battery12Voltage', 'batVoltage', 'obcChargeVoltage',
    'obcChargeVoltageInp', 'obcChargeCurrent', 'obcChargeCurrentInp', 'bmsHdsAhActiveCpSum',
    'airInTemp', 'airOutTemp', 'thermalContainerTemp', 'powerChargeTime', 'powerPercentage',
    'soc', 'batElectricity', 'cellularNetDb', 'onlineStatus', 'online', 'mileage'];

  private noiseOf(pairs: string[]): string[] {
    const out: string[] = [];
    for (let i = 0; i < pairs.length; i++) {
      const eq = pairs[i].indexOf('=');
      const k = eq > 0 ? pairs[i].substring(0, eq) : pairs[i];
      let isNoise = false;
      for (let j = 0; j < Index.NOISE_KEYS.length; j++) {
        if (k === Index.NOISE_KEYS[j] || k.indexOf(Index.NOISE_KEYS[j]) === 0) {
          isNoise = true;
          break;
        }
      }
      if (!isNoise) {
        out.push(pairs[i]);
      }
    }
    return out;
  }

  /** 探测用的车况键（反映指令到底动了哪个执行机构） */

  /** 把车况 JSON 里所有 "键":值 拉平成 k=v 列表（不预设字段名） */
  private jsonPairs(json: string): string[] {
    const out: string[] = [];
    const re = new RegExp('"([A-Za-z0-9_]+)"\\s*:\\s*("?[^,{}\\[\\]]*"?)', 'g');
    let m = re.exec(json);
    while (m !== null) {
      out.push(m[1] + '=' + m[2].replace(new RegExp('"', 'g'), ''));
      m = re.exec(json);
    }
    return out;
  }

  /** 只列出键名（第一次用来确认云端到底有哪些字段） */
  private keysOf(pairs: string[]): string {
    const ks: string[] = [];
    for (let i = 0; i < pairs.length; i++) {
      const eq = pairs[i].indexOf('=');
      ks.push(eq > 0 ? pairs[i].substring(0, eq) : pairs[i]);
    }
    return ks.join(',');
  }

  /** 前后两次车况的差异 */
  private diffPairs(a: string[], b: string[]): string {
    const mapA: Map<string, string> = new Map<string, string>();
    for (let i = 0; i < a.length; i++) {
      const eq = a[i].indexOf('=');
      if (eq > 0) {
        mapA.set(a[i].substring(0, eq), a[i].substring(eq + 1));
      }
    }
    const changed: string[] = [];
    for (let i = 0; i < b.length; i++) {
      const eq = b[i].indexOf('=');
      if (eq <= 0) {
        continue;
      }
      const k = b[i].substring(0, eq);
      const v = b[i].substring(eq + 1);
      const old = mapA.get(k);
      if (old === undefined) {
        changed.push(k + ' 新增=' + v);
      } else if (old !== v) {
        changed.push(k + ' ' + old + '→' + v);
      }
    }
    return changed.join('; ');
  }

  /** 点按钮先确认（会真的往车上发指令） */
  /**
   * 【2026-11-05 17:5x ②】手输 opr 执行：用于测试指令表里没登记的 opr（冷暖箱 64/65/66 等）。
   * 直接复用 magicCmd 那条链路：下发 rvcAll → 轮询 queryResult → 外层/内层 code 都记进日志。
   */
  /**
   * 【2026-11-05 17:5x ①】数据探针：把最近一次车况原始 JSON 摊平成「字段 = 值」。
   * 借鉴「哪吒美式」的「数据探针」形态 —— 之前只能「导出原始」到日志再翻，
   * 现在在车况页点一下就能看，且不依赖上传日志。
   * 用正则取 pairs 而不是 JSON.parse，是为了避开 ArkTS 里 any/Record 的类型限制。
   */
  private toggleProbe(): void {
    if (this.probeOpen) {
      this.probeOpen = false;
      return;
    }
    const raw = this.lastVehicleJson;
    if (raw.length === 0) {
      this.toast('先点「刷新」读取一次车况');
      return;
    }
    const lines: string[] = [];
    const re = new RegExp('"([A-Za-z0-9_]{2,40})"\\s*:\\s*("[^"]{0,40}"|-?[0-9.]+|true|false|null)', 'g');
    let m = re.exec(raw);
    while (m !== null && lines.length < 140) {
      const k = m[1];
      let v = m[2];
      if (v.length > 2 && v.charAt(0) === '"') {
        v = v.substring(1, v.length - 1);
      }
      if (v.length > 34) {
        v = v.substring(0, 34) + '…';
      }
      lines.push(k + ' = ' + v);
      m = re.exec(raw);
    }
    this.probeLines = lines;
    this.probeOpen = true;
    this.log('[probe] 摊平 ' + lines.length + ' 个字段（原始 ' + raw.length + ' 字节）');
  }

  /** 数据探针面板（车况页，默认折叠） */
  @Builder
  probePanel() {
    Column({ space: 6 }) {
      Row({ space: 4 }) {
        Text(this.probeOpen ? '数据探针（收起）' : '数据探针（展开看原始字段）')
          .fontSize(Theme.fsTag)
          .fontColor(Theme.brand)
          .layoutWeight(1)
        Text(this.probeOpen ? '^' : 'v')
          .fontSize(Theme.fsTag)
          .fontColor(Theme.brand)
      }
      .width('100%')
      .hoverEffect(HoverEffect.Auto).onClick(() => { this.toggleProbe(); })

      if (this.probeOpen) {
        Column({ space: 2 }) {
          ForEach(this.probeLines, (line: string) => {
            Text(line)
              .fontSize(Theme.fsTag)
              .fontColor(Theme.text2)
              .width('100%')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }, (line: string) => line)
        }
        .width('100%')
        .padding(Theme.sp2)
        .backgroundColor(Theme.fill)
        .borderRadius(Theme.rChip)
        Text('共 ' + this.probeLines.length + ' 个字段 · 「导出原始」可拿完整 JSON')
          .fontSize(Theme.fsTag)
          .fontColor(Theme.text3)
          .width('100%')
      }
    }
    .width('100%')
  }

  private execOprManual(): void {
    const raw = this.oprExecOpr.trim();
    if (raw.length === 0) {
      this.toast('先填 opr');
      return;
    }
    const opr = Number(raw);
    if (isNaN(opr) || opr <= 0) {
      this.toast('opr 必须是正整数');
      return;
    }
    const params = this.oprExecParams.trim();
    this.log('[manual] 手输执行 opr=' + opr + ' params=' + (params.length > 0 ? params : '(无)'));
    this.magicCmd(opr, params, '手输 opr ' + opr).catch((e: Error) => {
      this.log('[manual] 执行异常: ' + e.message);
      this.toast('执行异常: ' + e.message);
    });
  }

  private askProbeRvc(): void {
    this.getUIContext().getPromptAction().showDialog({
      title: '云控逐条探测',
      message: '将按 opr=1~12 逐条发到车上，每条间隔 8 秒。可能出现车窗、鸣笛等动作，请在车边观察。继续？',
      buttons: [
        { text: '车况探测 1~12', color: Theme.brand },
        { text: '车况探测 13~30', color: Theme.brand },
        { text: '车况探测 31~46', color: Theme.brand }
      ]
    }).then((res: promptAction.ShowDialogSuccessResponse) => {
      if (res.index === 0) {
        this.probeRvcCommands(1, 12);
      } else if (res.index === 1) {
        this.probeRvcCommands(13, 30);
      } else if (res.index === 2) {
        this.probeRvcCommands(31, 46);
      }
    }).catch(() => {});
  }

  /**
   * 逐条探测云控指令：每条发完等 8 秒再拉一次车况，
   * 用 trunkState / sunroofState 等字段有没有变化判断这个 opr 到底控制什么。
   */
  private async probeRvcCommands(from: number, to: number): Promise<void> {
    if (this.token.length === 0) {
      this.toast('请先登录');
      return;
    }
    this.probeSummary = [];
    this.log('[probe] ===== 云控逐条探测 ' + from + '~' + to + '（每条间隔 15s，已过滤漂移字段）=====');
    for (let opr = from; opr <= to; opr++) {
      let before: string[] = [];
      try {
        const v0 = await Provision.vehicleData(this.token, this.vin, this.serialNo());
        before = this.jsonPairs(v0.data);
        if (opr === from) {
          this.log('[probe] 车况共 ' + before.length + ' 个键: ' + this.keysOf(before));
    // 舱盖/尾门类字段在云端是对象，这里把原始结构打出来，便于找尾门真正的子字段名
    try {
      const raw = await this.fetchVehicleJson();
      const root = JSON.parse(raw) as Record<string, Object>;
      const groups = Object.keys(root);
      for (let gi = 0; gi < groups.length; gi++) {
        const gs = JSON.stringify(root[groups[gi]]);
        if (gs.indexOf('doorCoverStatus') >= 0) {
          this.log('[probe] cover 结构（' + groups[gi] + '）: ' + gs.substring(0, 600));
          break;
        }
      }
    } catch (e) {
      this.log('[probe] 打 cover 结构失败: ' + (e as Error).message);
    }
        }
      } catch (e) {
        this.log('[probe] opr=' + opr + ' 取车况异常: ' + (e as Error).message);
      }
      try {
        const r = await Provision.rvcAll(this.token, this.vin, opr, this.serialNo(), this.officialValue(opr));
        this.log('[probe] opr=' + opr + ' → code=' + r.code + ' ' + r.message
          + ' data=' + r.data.substring(0, 80));
        const ev = r.data.replace(/\"/g, '').trim();
        if (ev.length > 0 && ev.length < 40) {
          const q = await Provision.queryResult(this.token, ev, this.serialNo());
          this.log('[probe] opr=' + opr + ' 执行结果: code=' + q.code + ' ' + q.message
            + ' data=' + q.data.substring(0, 120));
        }
      } catch (e) {
        this.log('[probe] opr=' + opr + ' 下发异常: ' + (e as Error).message);
      }
      // 云端车况有 10~30 秒延迟：15 秒、25 秒各看一次
      await new Promise<void>((r) => setTimeout(r, 15000));
      let sig = '';
      const quietBefore = this.noiseOf(before);
      try {
        const v1 = await Provision.vehicleData(this.token, this.vin, this.serialNo());
        sig = this.diffPairs(quietBefore, this.noiseOf(this.jsonPairs(v1.data)));
      } catch (e) {
        this.log('[probe] opr=' + opr + ' 15 秒回读异常: ' + (e as Error).message);
      }
      await new Promise<void>((r) => setTimeout(r, 10000));
      try {
        const v2 = await Provision.vehicleData(this.token, this.vin, this.serialNo());
        const d2 = this.diffPairs(quietBefore, this.noiseOf(this.jsonPairs(v2.data)));
        if (d2.length > sig.length) {
          sig = d2;
        }
      } catch (e) {
        // 忽略
      }
      if (sig.length > 0) {
        this.log('[probe] ★ opr=' + opr + ' 影响: ' + sig);
        this.probeSummary.push('opr=' + opr + ' → ' + sig);
      } else {
        this.log('[probe] opr=' + opr + ' 影响: (车况里看不出变化)');
        this.probeSummary.push('opr=' + opr + ' → 无可见变化');
      }
    }
    this.log('[probe] ===== 探测汇总 =====');
    for (let i = 0; i < this.probeSummary.length; i++) {
      this.log('[probe] ' + this.probeSummary[i]);
    }
    this.log('[probe] ===== 探测结束，把以上 [probe] 行发我 =====');
  }

  /**
   * 【2026-10-24 13:2x】按「人到车辆当前位置的距离」决定是否高占空扫描。
   * 车辆位置优先取云端 lat/lng，其次 Traccar；手机位置走单次定位。
   * 结果交给引擎 setCarDistance：300m 以内算在车边，否则退回低功耗。
   */
  /**
   * 【2026-10-24 16:5x】云端车锁真值
   *
   * 用户指出「官方 App 能读到车辆是否解锁」——对。123 个键里有个 lockStatus，
   * 但它是个**对象**（之前打印成 [object Object]，被我当成没有真值放弃了）。
   * 官方 App 的锁图标就是从这个对象来的。
   *
   * 返回：'' = 未知 / 'locked' = 已闭锁 / 'open' = 已解锁
   */

  /**
   * 【2026-10-24 17:0x】云端尾门状态
   *
   * 和 lockStatus 一样，doorCoverStatus 也是对象（日志里一直打印成 [object Object]）。
   * 取里面门/盖的开关状态，用于磁贴显示。注意：这只解决「看」，
   * 尾门的控制指令（opr）至今没定位，按钮仍是停发状态。
   */
  private cloudTrunkState(data: string): string {
    try {
      const o = JSON.parse(data) as Record<string, Object>;
      const dc: Object = o['doorCoverStatus'];
      if (dc === undefined || dc === null) {
        return '';
      }
      const sDc = JSON.stringify(dc);
      if (sDc.indexOf('{') !== 0) {
        return '';
      }
      if (this.trunkObjRaw !== sDc) {
        this.trunkObjRaw = sDc;
        this.log('[trunk] doorCoverStatus 对象 = ' + sDc);
      }
      // 尾门相关键名按可能性排序；值为 1/2 视为打开（官方 opr 探测时 doorCoverStatus 曾出现非 0）
      // 【2026-10-24 18:5x】用户实测：发后备箱指令后 carBoarStatus / carBoarLockStatus 0→1，
      // 说明云端用这两个字段反映尾门，先拿它们当尾门状态来源
      const names: string[] = ['carBoarStatus', 'carBoarLockStatus', 'doorCoverStatus',
        'tailDoorStatus', 'trunkStatus', 'trunkState', 'doorBackStatus'];
      const inner = JSON.parse(sDc) as Record<string, Object>;
      // 顶层字段优先（carBoarStatus 在车况根层，不在 doorCoverStatus 对象里）
      const topNames: string[] = ['carBoarStatus', 'carBoarLockStatus'];
      for (let i = 0; i < topNames.length; i++) {
        const tv = o[topNames[i]];
        if (tv !== undefined && tv !== null) {
          const tn = Number(String(tv));
          if (!isNaN(tn)) {
            this.log('[trunk] 顶层尾门字段 ' + topNames[i] + '=' + tn);
            return tn === 0 ? 'closed' : 'open';
          }
        }
      }
      for (let i = 0; i < names.length; i++) {
        const v = inner[names[i]];
        if (v !== undefined && v !== null) {
          const n = Number(String(v));
          if (!isNaN(n)) {
            // 【2026-10-25 20:5x】值没变就不再记录（原来每次刷车况都打，一天 81 行）
            const sig = names[i] + '=' + n;
            if (sig !== this.lastTrunkSig) {
              this.lastTrunkSig = sig;
              this.log('[trunk] 尾门字段 ' + sig);
            }
            return n === 0 ? 'closed' : 'open';
          }
        }
      }
      this.log('[trunk] doorCoverStatus 里没找到尾门字段，键: ' + Object.keys(inner).join(','));
      return '';
    } catch (e) {
      this.log('[trunk] 解析异常: ' + (e as Error).message);
      return '';
    }
  }

  /**
   * 车窗副标题：优先显示开度最大的那扇窗，例如「主驾 97%」；全关显示「关」；无数据返回空
   * 编码依据见 winPct 的注释（16=关、16+N=开N%、1=全开）
   */
  /** 【完善】座椅加热读数：-1=本次车况没带 · 0=关 · 1~3=档位 */
  private seatText(i: number): string {
    const v = this.seatHeat[i];
    if (v < 0) {
      return '—';
    }
    return v === 0 ? '关' : (v + '档');
  }

  private seatColor(i: number): string {
    const v = this.seatHeat[i];
    if (v < 0) {
      return Theme.text3;
    }
    return v > 0 ? Theme.brand : Theme.text3;
  }

  // ══════════════ 首页概览数据（续航 / 定位 / 座舱 / 轮胎） ══════════════
  /** 标题下「更新于 HH:MM:SS」：取最近一次车况到本机的时间，读 srcTick 让它实时走秒 */
  private updTimeText(): string {
    if (this.srcTick < 0) {
      return '';
    }
    const ms = this.dataAtMs > 0 ? this.dataAtMs : this.vehAtMs;
    if (ms <= 0) {
      return '尚未更新';
    }
    const d = new Date(ms);
    const h = d.getHours();
    const m = d.getMinutes();
    const s = d.getSeconds();
    return (h < 10 ? '0' + h : '' + h) + ':' + (m < 10 ? '0' + m : '' + m) + ':'
      + (s < 10 ? '0' + s : '' + s);
  }

  /** 顶栏蓝牙状态胶囊文案 */
  private connPillText(): string {
    if (this.unlockState === 'armed') {
      return this.unlockRssi < 0 ? ('蓝牙已连接 ' + this.unlockRssi + ' dBm') : '蓝牙已连接';
    }
    if (this.unlockState === 'connecting') {
      return '蓝牙连接中…';
    }
    if (this.unlockState === 'scanning') {
      return '正在搜索附近车辆…';
    }
    if (this.connState.indexOf('已连接') === 0) {
      return '蓝牙已连接';
    }
    return '蓝牙未连接';
  }

  /** 驻车位置地址（Traccar 最新地址优先，其次云端地址，最后坐标） */
  private locAddrText(): string {
    if (this.carLoc !== null && this.carLoc.address.length > 0) {
      return (this.carLoc.ageSec > 600 ? '最后位置 · ' : '') + this.carLoc.address;
    }
    if (this.carLoc !== null && this.carLoc.lat > 0) {
      return '坐标 ' + this.carLoc.lat.toFixed(5) + ', ' + this.carLoc.lon.toFixed(5);
    }
    if (this.cloudAddr.length > 0) {
      return this.cloudAddr;
    }
    if (this.cloudLat > 0) {
      return '坐标 ' + this.cloudLat.toFixed(5) + ', ' + this.cloudLon.toFixed(5);
    }
    return '暂无位置';
  }

  /** 座舱卡头：车内 / 车外温度（有哪个显示哪个） */
  private cabinSummary(): string {
    const parts: string[] = [];
    if (this.cabinTemp.length > 0) {
      parts.push('车内 ' + this.cabinTemp);
    }
    let outT = this.outTemp;
    if (outT.length === 0 && this.ct !== null && this.ct.outsideTemp > -50) {
      outT = this.ct.outsideTemp.toFixed(0) + '℃';
    }
    if (outT.length > 0) {
      parts.push('车外 ' + outT);
    }
    return parts.join(' · ');
  }

  /** 快速解锁磁贴的锁态小字 */
  private lockSubText(): string {
    if (!this.lockKnown) {
      return '锁态未知';
    }
    return this.lockEffOpen() ? '已解锁' : '已闭锁';
  }

  /** 尾门小字 */
  private trunkSubText(): string {
    if (this.trunkStateNum() === 2) {
      return '尾门未上报';
    }
    return this.trunkOpen ? '尾门开着' : '尾门关着';
  }

  /** 空调状态值 */
  private acTileValue(): string {
    if (!this.acOnShow()) {
      return '已关闭';
    }
    const t = this.acTempShowText();
    return t.length > 0 ? ('开启 ' + t) : '已开启';
  }

  /** 除霜状态值 */
  private defrostValue(): string {
    if (this.defrostOn < 0) {
      return '未上报';
    }
    return this.defrostOn === 1 ? '已开启' : '已关闭';
  }

  /** 座椅加热/通风是否在开 */
  private seatActive(): boolean {
    for (let i = 0; i < this.seatHeat.length; i++) {
      if (this.seatHeat[i] > 0) {
        return true;
      }
    }
    for (let i = 0; i < this.seatVent.length; i++) {
      if (this.seatVent[i] > 0) {
        return true;
      }
    }
    return false;
  }

  /** 座椅状态值：开了列位置 + 档位，全关写未开启，没上报写未上报 */
  private seatSummary(): string {
    const names: string[] = ['主驾', '副驾', '左后', '右后'];
    const on: string[] = [];
    let known = false;
    for (let i = 0; i < 4; i++) {
      const v = this.seatHeat[i];
      if (v > 0) {
        on.push(names[i] + ' ' + v + ' 档');
        known = true;
      } else if (v === 0) {
        known = true;
      }
    }
    for (let i = 0; i < 2; i++) {
      const v = this.seatVent[i];
      if (v > 0) {
        on.push(names[i] + ' 通风');
        known = true;
      } else if (v === 0) {
        known = true;
      }
    }
    if (on.length > 0) {
      return on.join(' · ');
    }
    return known ? '未开启' : '未上报';
  }

  /** 轮胎 bar 数值（两位小数，无数据 —） */
  private tireVal(i: number): string {
    if (i >= this.tires.length) {
      return '—';
    }
    const v = parseFloat(this.tires[i].replace('bar', '').trim());
    if (isNaN(v) || v <= 0) {
      return '—';
    }
    return v.toFixed(2);
  }

  /** 轮胎温度文字 */
  private tireTempText(i: number): string {
    if (i >= this.tireTemp.length) {
      return '';
    }
    const t = this.tireTemp[i];
    return t.length > 0 ? (t + '℃') : '';
  }

  /** 快速动作：按 opr 取指令表条目并下发（沿用现有渠道选择与回执链路） */
  private tapQuickCmd(opr: number): void {
    const c = findCmd(opr);
    if (c === null) {
      this.toast('未登记的指令 opr=' + opr);
      return;
    }
    this.doCloudCmd(c).catch((e: Error) => this.log('[quick] 下发异常: ' + e.message));
  }

  /** 【完善】数据时间戳：超过 30 分钟明确标陈旧，避免把旧值当实时 */
  private vehStampText(): string {
    if (this.vehAt.length === 0) {
      return '数据 未拉取';
    }
    if (this.vehStaleMin >= 30) {
      return '数据 ' + this.vehAt + ' · 已 ' + this.vehStaleMin + ' 分钟前 ⚠';
    }
    return '数据 ' + this.vehAt;
  }

  private vehStampColor(): string {
    return this.vehStaleMin >= 30 ? Theme.warn : Theme.text3;
  }

  /** 车身部件卡底部那一行：云端数据时间 + 车机真值的新鲜度（原来这两条分别摊在两张卡上）。 */
  private stampText(): string {
    const cloud = this.vehStampText();
    if (this.ct === null) {
      return cloud + (this.ctFail >= 5 ? ' · 车机离线' : ' · 车机读取中');
    }
    return cloud + ' · 车机 ' + this.agoText(this.ct.at);
  }

  /**
   * 车机直读里那些「车身部件」卡还没有的东西：车外温度、有雨、充电枪、防盗、双闪。
   * 车内温度在卡头、胎压在四个轮子、座椅加热在下面一行、里程在「车辆状态」里，都不在这里重复。
   */
  private ctExtraText(): string {
    const t = this.ct;
    if (t === null) {
      return '';
    }
    const parts: string[] = [];
    if (t.outsideTemp > -50) {
      parts.push('车外 ' + t.outsideTemp.toFixed(0) + '℃');
    }
    if (t.rain === 1) {
      parts.push('有雨');
    }
    if (t.chgGun) {
      parts.push('充电枪已插');
    }
    if (t.alarmText.length > 0 && t.alarmText.indexOf('未上报') < 0) {
      parts.push('防盗' + t.alarmText);
    }
    if (t.hazard === 1) {
      parts.push('双闪开着');
    }
    return parts.join(' · ');
  }

  // ══════════════ 12V 电瓶（C）══════════════
  /**
   * 存一次 12V 电压。刻度与 CarStatus 一致：云端给的 120~145 是 0.1V 刻度（138 → 13.8V）；
   * 带小数点的（13.8）按伏特直接用。超出 6~20V 一律当脏值丢弃，不显示错的电压。
   */
  private applyV12(raw: string, at: number): void {
    if (raw.length === 0) {
      return;
    }
    const n = Number(raw);
    if (isNaN(n) || n <= 0) {
      return;
    }
    const v = n >= 60 ? n / 10 : n;
    if (v < 6 || v > 20) {
      this.log('[v12] 取值异常 raw=' + raw + ' → 丢弃');
      return;
    }
    this.v12V = Math.round(v * 10) / 10;
    this.v12AtMs = at;
  }

  /** 电压颜色：按「静置电压（车下电）」判，不按充电电压判 —— 云端实测本车静置 122 = 12.2V，
   *  误当偏低会天天误报。铅酸静置 12.0~12.8V 都正常；≥13.0V 说明 DCDC 在工作（车醒着/充电中）。 */
  private v12Color(): string {
    if (this.v12V < 0) {
      return Theme.text3;
    }
    if (this.v12V < 11.8) {
      return Theme.dangerText;
    }
    if (this.v12V < 12.0) {
      return Theme.warnText;
    }
    return Theme.okText;
  }

  private v12Note(): string {
    if (this.v12V < 0) {
      return '本次车况没带这个字段';
    }
    if (this.v12V < 11.8) {
      return '亏电风险 · 别长期停放';
    }
    if (this.v12V < 12.0) {
      return '偏低 · 建议补电';
    }
    if (this.v12V >= 13.0) {
      return '正常 · 车在上电/充电';
    }
    return '正常 · 静置值';
  }

  // ══════════════ 数据来源与新鲜度（D）══════════════
  /** 蓝牙车况 90 秒内到过 —— 与 doVehicle 里「以蓝牙为准」的判据同一口径 */
  private bleFreshNow(): boolean {
    return this.bleStatusAt > 0 && (Date.now() - this.bleStatusAt) < 90000;
  }

  /** 云端车况 10 分钟内成功过 */
  private cloudFreshNow(): boolean {
    return this.vehAtMs > 0 && (Date.now() - this.vehAtMs) < 600000;
  }

  private srcSummary(): string {
    if (this.bleFreshNow()) {
      return this.cloudFreshNow() ? '蓝牙为主 · 云端为辅' : '仅蓝牙（云端旧）';
    }
    return this.cloudFreshNow() ? '云端兜底（蓝牙未连）' : '两条都旧 · 点刷新';
  }

  private srcSummaryColor(): string {
    if (this.bleFreshNow()) {
      return Theme.okText;
    }
    return this.cloudFreshNow() ? Theme.warnText : Theme.dangerText;
  }

  private winSubText(): string {
    const names: string[] = ['主驾', '副驾', '左后', '右后'];
    let best = -1;
    let bestPct = 0;
    let seen = false;
    for (let i = 0; i < this.winPct.length; i++) {
      const v = this.winPct[i];
      if (v < 0) {
        continue;
      }
      seen = true;
      if (v > bestPct) {
        bestPct = v;
        best = i;
      }
    }
    if (!seen) {
      return '';
    }
    if (bestPct < 3) {
      return '关';
    }
    // 【2026-11-07 21:3x 用户反馈「主驾全开却显示 97%」】
    // 原因：车端把「全开」上报成 raw=113，官方规则 raw-16 得 97（刻度不是 0~100）。
    // 实测只有这一个样本，中间值刻度还没定标 —— 所以高位一律说「全开」，不硬报百分比；
    // 中间值仍给数字，等拿到半开样本再校准。
    if (bestPct >= 90) {
      return names[best] + ' 全开';
    }
    return names[best] + ' ' + bestPct + '%';
  }

  /** 云端车况的采样时间（毫秒），用于判断"这条锁态有多旧" */
  private lastVehAtMs(): number {
    const json = this.lastStatusJson;
    if (json.length === 0) {
      return 0;
    }
    try {
      const o = JSON.parse(json) as Record<string, Object>;
      for (const k of ['reportTime', 'dataTime', 'collectTime', 'updateTime', 'gpsTime']) {
        const v = o[k];
        if (v !== undefined && v !== null) {
          const n = Number(v);
          if (!isNaN(n) && n > 1000000000) {
            return n < 100000000000 ? n * 1000 : n;
          }
        }
      }
    } catch (e) {
      return 0;
    }
    return 0;
  }

  private cloudLockState(data: string): string {
    // 【2026-10-26 11:2x 现场】退出登录后 lastStatusJson 是空串，
    // 这里每秒抛一次 Unexpected Text in JSON: Empty Text，一天 134 条噪音。
    if (data.length === 0) {
      return '';
    }
    try {
      const o = JSON.parse(data) as Record<string, Object>;
      const names: string[] = ['driverSizeDoorLockStatus', 'coDriverSizeDoorLockStatus',
        'leftAfterDoorLockStatus', 'rightAfterDoorLockStatus'];
      const vals: number[] = [];
      const collect = (obj: Record<string, Object>): void => {
        for (let i = 0; i < names.length; i++) {
          const v = obj[names[i]];
          if (v !== undefined && v !== null) {
            const n = Number(String(v));
            if (!isNaN(n)) {
              vals.push(n);
            }
          }
        }
      };

      // ① lockStatus 若为对象，先钻进它（官方 App 用的就是里面这套）
      const ls: Object = o['lockStatus'];
      if (ls !== undefined && ls !== null) {
        const sLs = JSON.stringify(ls);
        if (sLs.indexOf('{') === 0) {
          if (this.lockObjRaw !== sLs) {
            this.lockObjRaw = sLs;
            this.log('[lock] lockStatus 对象 = ' + sLs);
          }
          collect(JSON.parse(sLs) as Record<string, Object>);
        } else {
          this.log('[lock] lockStatus 标量 = ' + sLs);
        }
      }
      // ② 顶层同名四门字段（兜底）
      collect(o);

      if (vals.length === 0) {
        this.log('[lock] 车况里没有四门锁字段 → 车锁状态未知');
        return '';
      }

      // ③ 新鲜度：云端数据可能是陈旧的（车休眠时不动），reportTime 超过 10 分钟不信
      const rt = o['reportTime'];
      let stale = false;
      if (rt !== undefined && rt !== null) {
        const t = Number(String(rt));
        if (!isNaN(t) && t > 1000000000) {
          const ageMs = Date.now() - t;
          stale = ageMs > 900000;
          if (stale) {
            this.log('[lock] 云端车锁数据已 ' + Math.round(ageMs / 60000) + ' 分钟未更新 → 不采纳');
          }
        }
      }

      // ④ 判定【2026-10-24 18:0x 用户纠正】：0 = 车已锁 / 1 = 车已解锁
      //    证据：17:58~17:59:24 四门 0/0/0/0（车锁着）；17:59:12 握手成功、
      //    17:59:41 四门变 1/1/1/1 —— 那正是走近后车端自动开门的时刻。
      //    之前按「1=上锁」理解反了，导致又说 RSSI 和云端"打架"。
      let lockedCnt = 0;
      let openCnt = 0;
      for (let i = 0; i < vals.length; i++) {
        if (vals[i] === 0) {
          lockedCnt++;
        } else if (vals[i] === 1 || vals[i] === 2) {
          openCnt++;
        }
      }
      // 【2026-10-25 13:2x】现场日志每秒一条"云端四门锁原值"，把有用信息全淹了。
      // 改成：只有四门原值发生变化（或首次）才打，其余静默。
      const sig = vals.join('/') + (stale ? 'S' : '');
      if (sig !== this.lastLockSig) {
        this.lastLockSig = sig;
        this.log('[lock] 云端四门锁原值 ' + vals.join('/') + '（0=锁车 1=解锁）→ 锁车 '
          + lockedCnt + ' 门 · 解锁 ' + openCnt + ' 门' + (stale ? '（数据陈旧，仅记录）' : ''));
      }
      if (stale) {
        return '';
      }
      if (lockedCnt === vals.length) {
        return 'locked';
      }
      if (openCnt === vals.length) {
        return 'open';
      }
      // 部分上锁（比如只开了驾驶门）按"未锁"处理，符合官方 App 的观感
      return openCnt > 0 ? 'open' : '';
    } catch (e) {
      this.log('[lock] 解析异常: ' + (e as Error).message);
      return '';
    }
  }

  private maybeNearReconnect(state: string, rssi: number): void {
    if (!this.unlockOn || this.unlockEngine === null) {
      this.resetNearReconnect();
      return;
    }
    // 【2026-11-15 10:4x 重设计】复位条件改成「已解锁 / 走远 / 读数无效」，
    // 不再因为"当前没连着"就把计时清零 —— 否则掉链期间永远攒不满阈值。
    if (this.lockOpen || rssi <= Index.LOCK_RSSI || rssi >= 0) {
      this.resetNearReconnect();
      return;
    }
    if (rssi < Index.UNLOCK_RSSI) {
      return;
    }
    if (this.nearSince === 0) {
      this.nearSince = Date.now();
      return;
    }
    const waited = Date.now() - this.nearSince;
      // 【2026-10-24 16:4x 修重复】到车门旁 5 秒云端补解锁 → 实测会和蓝牙撞车：
      // 16:35:26 蓝牙已经把门开了，云端 opr=1 又执行了一遍。
      // 根因是我们没有「车门已开」的真值（云端四门锁字段不可信）。
      // 现在只有「蓝牙确实没起作用」才补：
      //   a) 车端静默 ≥ 8 秒（正常时车况推送 1~2 秒一帧，静默=链路断了/车端不理人）
      //   b) 或期间被车端掐链 ≥ 2 次（拒接）
      // 车端还在正常推送 → 蓝牙工作正常，等它自己开，绝不重复调云端。
      if (this.cloudFallback) {
        if (this.nearCloudFired || waited < 8000) {
          return;
        }
        if (Date.now() - this.lastAutoUnlockAt < 120000) {
          return;
        }
        const silent = NetaBle.lastRxAt === 0 ? 999999 : (Date.now() - NetaBle.lastRxAt);
        const kicked = this.unlockEngine === null ? 0 : this.unlockEngine.staticKicked();
        if (silent < 8000 && kicked < 2) {
          this.nearCloudFired = true;
          this.log('[near] 车边(' + rssi + 'dBm)满 8 秒，但车端 '
            + Math.round(silent / 1000) + ' 秒前还在正常应答（掐链 ' + kicked
            + ' 次）→ 蓝牙工作正常，不重复调云端');
          return;
        }
        this.nearCloudFired = true;
        this.lastAutoUnlockAt = Date.now();
        this.log('[near] 蓝牙没起作用（车端静默 ' + Math.round(silent / 1000)
          + ' 秒 · 掐链 ' + kicked + ' 次）→ 云端补解锁 opr=1');
        this.doCloud(1).catch((e: Error) => this.log('[near] 云端解锁失败: ' + e.message));
        return;
      }
    // ── 纯蓝牙模式：车边连上但车端一直不解锁 → 主动断开重连，最多 2 次 ──
    // 只在 state==='armed' 时动手：掉链/退避(scanning/backoff) 由引擎自己的状态机重连，
    // 我们再插一脚只会互相打架（3 天日志里 GATT 超时 1134 次，够多了）。
    if (!this.nearReconnectOn) {
      return;
    }
    if (state !== 'armed') {
      return;
    }
    if (this.nearRetryCount >= Index.NEAR_RETRY_MAX) {
      return;
    }
    // 【2026-11-15 11:0x】指令在途保护：最近 10 秒内发过指令就不断链。
    // 引擎里没有「发指令中勿断链」的锁，若正好撞上一条等确认的指令，
    // 这次断开会让它超时失败；宁可这次不重连，等下一拍/下一次靠近。
    const sinceCmd = Date.now() - this.lastCmdAt;
    if (this.lastCmdAt > 0 && sinceCmd < Index.CMD_QUIET_MS) {
      if (Date.now() - this.cmdSkipLogAt > 10000) {
        this.cmdSkipLogAt = Date.now();
        this.log('[near] ' + Math.round(sinceCmd / 1000)
          + ' 秒前刚发过指令 → 本次不断链，等指令安静下来再说');
      }
      return;
    }
    const needAt = Index.NEAR_FIRST_MS + this.nearRetryCount * Index.NEAR_GAP_MS;
    if (waited < needAt) {
      return;
    }
    this.nearRetryCount++;
    this.log('[near] 车边 ' + rssi + 'dBm 已 ' + Math.round(waited / 1000)
      + ' 秒仍未解锁 → 第 ' + this.nearRetryCount + ' 次车边重连（上限 '
      + Index.NEAR_RETRY_MAX + ' 次）');
    this.unlockEngine.reconnectOnce('车边第 ' + this.nearRetryCount + ' 次尝试');
  }

  /** 【2026-11-15 11:0x】记一次指令下发：车边重连据此避让，避免把在途指令的链路掐掉 */
  private noteCmd(): void {
    this.lastCmdAt = Date.now();
  }

  /** 车边重连计时/次数复位（已解锁、走远、读数无效、自动解锁关闭时调用） */
  private resetNearReconnect(): void {
    this.nearSince = 0;
    this.nearCloudFired = false;
    this.nearRetryCount = 0;
  }

  // ── 车况请求「单飞 + 3 秒缓存」──
  // 之前车况刷新、磁贴同步、胎压诊断、位置判断各自发一次 getAppVehicleData，
  // 一分钟能有 5 次请求（云端已经开始 67516 限流）。现在同一时刻只有一个请求在飞，
  // 3 秒内的重复调用直接复用结果 —— 这是并发改造里收益最实的一块。
  private vehInFlight: Promise<string> | null = null;
  private vehJsonCache: string = '';
  private vehJsonAt: number = 0;

  /** 取车况 JSON：3 秒内复用、并发时共用同一个请求 */
  /**
   * 客户端自律节流：任意两次云端车况请求至少隔 12 秒；
   * 被 67516 拒过后按 60s → 120s → 240s … 封顶 10 分钟退避。
   * 返回 false 表示本次不发请求（调用方直接返回）。
   */
  private async vehGate(): Promise<boolean> {
    if (Date.now() < this.vehBackoffUntil) {
      return false;
    }
    const now = Date.now();
    if (now < this.vehGateUntil) {
      const wait = this.vehGateUntil - now;
      await new Promise<void>((r) => setTimeout(r, wait));
    }
    this.vehGateUntil = Date.now() + 12000;
    this.vehReqCount++;
    return true;
  }

  /** 记录一次 67516（渐进退避） */
  private vehRejected(): void {
    this.vehFailStreak++;
    let back = 60000;
    for (let i = 1; i < this.vehFailStreak && back < 600000; i++) {
      back = back * 2;
    }
    if (back > 600000) {
      back = 600000;
    }
    this.vehBackoffUntil = Date.now() + back;
    this.log('[veh] 第 ' + this.vehFailStreak + ' 次被拒(67516) → 退避 ' + Math.round(back / 1000) + ' 秒');
  }

  private async fetchVehicleShared(maxAgeMs: number = 3000): Promise<string> {
    if (this.vehJsonCache.length > 0 && Date.now() - this.vehJsonAt < maxAgeMs) {
      return this.vehJsonCache;
    }
    if (this.vehInFlight !== null) {
      return await this.vehInFlight;
    }
    if (!(await this.vehGate())) {
      return this.vehJsonCache;
    }
    const p = Provision.vehicleData(this.token, this.vin, this.serialNo());
    this.vehInFlight = p.then((vd) => {
      this.vehInFlight = null;
      if (vd.ok) {
        this.vehJsonCache = vd.data;
        this.vehJsonAt = Date.now();
      }
      return vd.data;
    }).catch((e: Error) => {
      this.vehInFlight = null;
      throw e;
    });
    return await this.vehInFlight;
  }

  private async doVehicle(): Promise<void> {
    this.lastVehFetchMs = Date.now();
    if (this.token.length === 0) {
      this.toast('请先登录');
      return;
    }
      if (!(await this.vehGate())) {
        return;
      }
    this.log('查询车况…');
    this.vehicleLoading = true;
    try {
      // 【2026-10-29 23:4x】车况先用 V2（官方 6.4.4 用的 getAppVehicleV2Data，字段是 V1 超集），
      // V2 不通就静默回落 V1 —— 对用户完全无感，但日志里能看出走的是哪套。
      let vd = await Provision.vehicleDataV2(this.token, this.vin, this.serialNo());
      // 车辆档案/车机版本：首次成功拿到车况后拉一次（4 个官方接口，实测都通）
      if (this.profileAt.length === 0) {
        this.loadCarProfile();
      }
      let vehVer = 'V2';
      if (!vd.ok || vd.data.length < 20) {
        this.log('车况 V2 不可用（code=' + vd.code + ' ' + vd.message
          + ' 长度=' + vd.data.length + '）→ 回落 V1');
        vd = await Provision.vehicleData(this.token, this.vin, this.serialNo());
        vehVer = 'V1';
      }
      this.log('车况(' + vehVer + '): code=' + vd.code + ' ' + vd.message
        + ' 长度=' + vd.data.length);
      // 【2026-11-07 06:4x】续期成功必须立刻重试一次车况：原来只续期不重试，vd 里还是 30219，
      // 下一句 checkSession 就判「登录已过期，自动退出」把用户踢掉（11-06 08:08:45 日志即此序列：
      // 车况 30219 → [token] 续期成功 → [车况] code=30219 → 自动退出）。对齐 8309 云控那条写法。
      if (this.isTokenOverdue(vd.code)) {
        const tkOk: boolean = await this.tryRefreshToken();
        if (tkOk) {
          vd = await Provision.vehicleDataV2(this.token, this.vin, this.serialNo());
          vehVer = 'V2';
          if (!vd.ok || vd.data.length < 20) {
            vd = await Provision.vehicleData(this.token, this.vin, this.serialNo());
            vehVer = 'V1';
          }
          this.log('车况(续期后重试·' + vehVer + '): code=' + vd.code + ' ' + vd.message
            + ' 长度=' + vd.data.length);
        }
      }
        // 67516：云端瞬时拒绝（实测下一次就恢复，像限流/车端忙）→ 退避 60 秒，不当作登录失效
        if (vd.code === 67516) {
          this.vehRejected();
        } else if (vd.ok) {
          this.vehFailStreak = 0;
        }
      if (!vd.ok) {
        if (this.checkSession(vd, '车况')) {
          return;
        }
        // 【2026-10-25 21:2x】toast 一闪而过，看不见原因 —— 同时写一条常驻提示
        this.vehErr = '车况刷新失败（' + new Date().toTimeString().substring(0, 5) + '）：' + vd.message;
        this.toast('车况查询失败: ' + vd.message);
        return;
      }
      // 【2026-10-25 21:2x】刷新成功就清掉常驻提示
      if (this.vehErr.length > 0) {
        this.vehErr = '';
      }
      this.lastVehicleJson = vd.data;
      const o = JsonSafe.obj(vd.data);
      const vb = o['vehicleBasic'];
      if (vb !== undefined && vb !== null) {
        const b = vb as Record<string, Object>;
        const soc = b['soc'] !== undefined ? String(b['soc']) : '?';
        const mil = b['mileage'] !== undefined ? String(b['mileage']) : '?';
        // 【b6114】车速单位 0.1 km/h，>=65534 为无效哨兵（官方 NetV3ConditionConverter:
        //   getSpeed() >= 65534 ? 无效 : getSpeed() / 10）。此前直接显示原值，
        //   12-09 23:52 车况页「车速 407」实为 40.7 km/h。
        const spdRaw = b['speed'] !== undefined ? String(b['speed']) : '?';
        const spdNumRaw = Number(spdRaw);
        const spd = isNaN(spdNumRaw) ? spdRaw
          : (spdNumRaw >= 65534 ? '—' : (spdNumRaw / 10).toFixed(0) + ' km/h');
        const cs = b['chargeStatus'] !== undefined ? String(b['chargeStatus']) : '?';
        const vs = b['vehicleStatus'] !== undefined ? String(b['vehicleStatus']) : '?';
        const socNum = Number(soc.replace('%', ''));
        if (this.bleStatusAt > 0 && Date.now() - this.bleStatusAt < 90000) {
          // 蓝牙刚给过 → 电量以蓝牙为准
          if (!isNaN(socNum) && this.socPct !== socNum) {
            this.log('[src] 云端电量 ' + socNum + '% 与蓝牙 ' + this.socPct + '% 不同 → 以蓝牙为准');
          }
        } else if (!(this.ct !== null && this.ct.ok && this.ct.soc >= 0 && (Date.now() - this.ct.at) < 60000)) {
          // 车机真值（2 秒一条）正刷着实时电量时，不让 60 秒的云端旧值盖它
          this.socPct = isNaN(socNum) ? -1 : socNum;
        }
        const milNum = Number(mil);
        const milText = isNaN(milNum) ? mil : (milNum / 10).toFixed(0) + ' km';
        // 【2026-11-21 13:4x】"行驶"必须由车速判定：车端 vehicleStatus=2 只表示上电
        const spdNum0 = spdNumRaw;
        const vsShown = (isFinite(spdNum0) && spdNum0 > 0 && spdNum0 < 65534) ? '行驶中'
          : (vs === '2' ? '上电 · 驻车' : (vs === '1' ? '驻车 · 下电' : vs));
        this.carInfo = '电量 ' + soc + '% · 里程 ' + milText + ' · 车速 ' + spd
          + ' · 充电 ' + cs + ' · 状态 ' + vsShown;
        // 【2026-10-31 13:3x】把电源/充电状态留一份给提示文案用（原来只是局部变量）
        this.lastVs = vs;
        this.lastCs = cs;
        // 【b6072】此前 vehicleStatus 完全不落日志 → 「一直是上电」没法复盘。
        // 只在取值变化时记一条，不刷屏。
        this.logOnce('vs_' + vs + '_' + spd, '[vs] 云端 vehicleStatus=' + vs + ' 车速=' + spd
          + ' → 界面显示「' + vsShown + '」');
        // 按官方 vehicleStatus 语义逐行展开（字段名→中文，取值翻译见 core/CarStatus.ets）
        this.cloudRowsData = cloudRows(vd.data);
        // 【2026-10-24 16:4x】用户：官方 App 云端能读到续航分解/充电三相，我们也从同一份
        // getAppVehicleData 里取。字段名逐个候选试，取到就打日志（下次日志能对名字）。
        const pick = (keys: string[]): string => {
          for (let i = 0; i < keys.length; i++) {
            const v = this.findKeyDeep(vd.data, keys[i]);
            if (v !== null && v.length > 0 && v !== '0') {
              return v;
            }
          }
          return '';
        };
        // 【2026-10-28 10:2x】续航换算按官方 NetV3ConditionConverter.initElectricAndGas()：
        //   powerResidueMileage >= 65534 → 无效；否则「纯电续航 = raw / 10」km
        //   fuelMileageRemaining 同样 /10（>=65534 或 null → 无效）
        // 之前直接把 raw 当 km 显示 → 2590 而不是 259，正好差 10 倍。
        const rawMile = (keys: string[]): string => {
          const raw = pick(keys);
          if (raw.length === 0) {
            return '';
          }
          const n = Number(raw);
          // 0 / 65534 及以上都是"无效值"（官方 initElectricAndGas 同口径），别显示 0 km
          // 【2026-11-15 15:4x】n=1~9 会算成 0.1~0.9 km，toFixed(0) 直接变 "0" →
          // 卡片上出现「纯电 0 km」（日志实测 93% 电量时出现过）。不足 1 km 一律当无数据。
          if (isNaN(n) || n < 10 || n >= 65534) {
            return '';
          }
          return (n / 10).toFixed(0);
        };
        if (!(this.bleStatusAt > 0 && Date.now() - this.bleStatusAt < 90000)) {
          this.rangeEv = rawMile(['powerResidueMileage', 'enduranceMileage', 'batteryResidueMileage', 'evResidueMileage']);
        }
        this.rangeOil = rawMile(['oilResidueMileage', 'fuelMileageRemaining', 'fuelResidueMileage', 'gasolineResidueMileage', 'oilResidue', 'fuelRange']);
        // 总续航：能取到云端总续航就用它（同样 /10）；取不到就电 + 油相加
        const tot = rawMile(['availableMileage', 'endurance', 'totalResidueMileage', 'residueMileage']);
        if (tot.length > 0) {
          this.rangeTotal = tot;
        } else if (this.rangeEv.length > 0 && this.rangeOil.length > 0) {
          this.rangeTotal = String(Number(this.rangeEv) + Number(this.rangeOil));
        } else {
          this.rangeTotal = this.rangeEv.length > 0 ? this.rangeEv : '';
        }
        // 【2026-10-28 10:3x】油量百分比：官方 initElectricAndGas 用 estimateFuelPercent
        // （null 或 >=254 视为无效）。电量与油量分开显示，所以两套值各自独立解析。
        const fp = pick(['estimateFuelPercent', 'fuelPercent', 'oilPercent', 'fuelLevelPercent']);
        const fpNum = fp.length > 0 ? Number(fp) : NaN;
        if (!(this.bleStatusAt > 0 && Date.now() - this.bleStatusAt < 90000)) {
          this.fuelPct = (!isNaN(fpNum) && fpNum >= 0 && fpNum < 254) ? fpNum : -1;
        }
        // 【2026-10-28 18:1x】把电量/油量/续航缓存到本机：云端偶尔取不到时，
        // 卡片和首页仍有上次的值可显示，不会像"新功能不见了"那样一片空白。
        Store.setStr('lastSoc', this.socPct >= 0 ? String(this.socPct) : '');
        Store.setStr('lastFuel', this.fuelPct >= 0 ? String(this.fuelPct) : '');
        Store.setStr('lastRangeEv', this.rangeEv);
        Store.setStr('lastRangeOil', this.rangeOil);
        Store.setStr('lastRangeTotal', this.rangeTotal);
        Store.setStr('lastStatusAt', String(Math.floor(Date.now() / 1000)));
        this.applyChgPower(pick(['chargePower', 'chargingPower', 'obcChargePower']));
        // 【2026-11-08 08:5x】充电中「导出原始」发现云端其实有整套充电字段（125 键里的）：
        //   powerChargeTime  ← 剩余充电时间（本次要用的）
        //   bmsBatteryTotalCapacity / obcChargeVoltage / obcChargeCurrent
        //   chargingStatus / powerChargeStatus / chargeStatus
        // 注意 pick() 会把 '0' 当没值，这里用 raw 取，0 也是有效值。
        const rawPick = (keys: string[]): string => {
          for (let i = 0; i < keys.length; i++) {
            const v = this.findKeyDeep(vd.data, keys[i]);
            if (v !== null && v.length > 0) {
              return v;
            }
          }
          return '';
        };
        const tTime = rawPick(['powerChargeTime']);
        const tCap = rawPick(['bmsBatteryTotalCapacity', 'batterySize']);
        const tVolt = rawPick(['obcChargeVoltage', 'obcChargeVoltageInp', 'totalVoltage']);
        const tCurr = rawPick(['obcChargeCurrent', 'obcChargeCurrentInp', 'totalCurrent']);
        let tState = rawPick(['chargingStatus', 'powerChargeStatus', 'chargeStatus']);
        // chargingStatus 有时是对象（{...}），取出来会变成 [object Object] → 当没值
        if (tState.indexOf('[object') >= 0 || tState.indexOf('{') >= 0) {
          tState = rawPick(['powerChargeStatus', 'chargeStatus', 'dcStatus']);
        }
        // 【2026-11-08 09:1x】用户要求标定 充电电压/电流/总电流。
        // 车机侧 MCU_DC_LINK_VOLTAGE/CURRENT 也是 null，没法交叉验证；
        // 云端 obc 有一对 Inp（输入）与输出字段，把 8 个全打出来才能判断
        // 哪个是交流输入（≈220V 级）、哪个是直流母线（≈350V 级），从而定刻度。
        const vInp = rawPick(['obcChargeVoltageInp']);
        const cInp = rawPick(['obcChargeCurrentInp']);
        const vTot = rawPick(['totalVoltage', 'batVoltage']);
        const cTot = rawPick(['totalCurrent']);
        const v12 = rawPick(['battery12Voltage']);
        // 【2026-11-14 20:1x】12V 电瓶：云端每次车况都带（充电中实测 138 = 13.8V），
        // 以前只写进 [chg8] 日志、界面上看不到 → 这里存下来给车况页显示。
        this.applyV12(v12, Date.now());
        this.log('[chg8] 电压电流原始值: obcVoltage=' + tVolt + ' obcVoltageInp=' + vInp
          + ' totalVoltage=' + vTot + ' battery12Voltage=' + v12
          + ' | obcCurrent=' + tCurr + ' obcCurrentInp=' + cInp + ' totalCurrent=' + cTot);
        // 【2026-11-18 20:5x 用户要求「记下充电时自动抓取」】充电中每 60 秒把云端 OBC 原始值
        // 和车机真值一起回传到 NAS（/chgcap → 06-数据/充电标定/charge-capture.jsonl）。
        // 目的：给「充电电压/电流」定标 —— 现在车机 carpd 还读不到这两项，只能靠云端 60 秒值，
        // 有了这批样本就能确认 0x11600304/305/307 那几个未定标浮点的刻度。
        if ((tState === '1' || this.chargingOn) && Date.now() - this.lastChgCapAt > 55000) {
          this.lastChgCapAt = Date.now();
          const capUrl = CarLocApi.HOSTS[CarLocApi.lastOkHost] + '/chgcap'
            + '?obcv=' + tVolt + '&obci=' + tCurr
            + '&obcv_inp=' + vInp + '&obci_inp=' + cInp
            + '&totv=' + vTot + '&toti=' + cTot + '&b12=' + v12
            + '&state=' + tState + '&pow=' + this.chgPower + '&rem=' + this.chgLeft
            + '&soc=' + this.socPct + '&v12=' + this.v12V + '&vin=' + this.vin;
          CarLocApi.getTextRaw(capUrl, 2500, 6000).then((r: string) => {
            if (r.indexOf('"saved": true') >= 0) {
              this.log('[chgcap] 已抓取一组充电样本（云端 OBC + 车机真值）');
            }
          }).catch(() => {});
        }
        if (tTime !== this.chgTimeRaw || tState !== this.chgStateRaw) {
          this.log('[chg] 云端充电字段: powerChargeTime=' + tTime + ' chargingStatus=' + tState
            + ' 容量=' + tCap + ' 电压=' + tVolt + ' 电流=' + tCurr
            + ' → 换算后 电压=' + this.chgVolt + 'V 电流=' + this.chgAmp + 'A 功率=' + this.chgPower + 'kW'
            + ' SOC=' + this.socPct);
        }
        this.chgTimeRaw = tTime;
        this.chgStateRaw = tState;
        // 云端给了剩余时间就直接用（比估算准），并把车机真值/估算让位
        // 【2026-11-08 08:5x 定标完成】powerChargeTime 实测 336 → 335，一分钟减 1，
        // 且 336 分钟 ≈ 5 小时 36 分，与「57% 充满、慢充约 3kW、电池约 40kWh」自洽
        // → **单位就是分钟**。
        const tMin = this.cloudChgMinutes();
        // 超过 12 小时的"预计还需"必然是残值/异常（这台车断电后给过 18 小时 12 分），不显示
        if (tMin > 0 && tMin <= 720 && this.chargingOn) {
          this.chgRemainText = this.remainLineText(tMin, '云端');
          this.chgRemainSrc = 'cloud';
        }
        // 【2026-11-08 08:5x】蓝牙没连/没上报时，用云端判断是否在充电，
        // 否则只有连上蓝牙才看得到充电提示。
        if (!this.chgBleSeen || (Date.now() - this.dataAtMs) > 30000) {
          const cloudChg = pick(['chargingState', 'chargeState', 'chargeStatus']);
          const cn = Number(cloudChg);
          // 【2026-11-08 16:5x】充电结束后界面还挂着「充电中 · 0.20 kW」，根因两条：
          //  ① OBC 断电后仍上报残值（obcVoltage=7201 obcCurrent=11 → 0.20kW），旧逻辑 >0 就算在充电；
          //  ② 车机真值明明说 状态=0，云端这条兜底逻辑完全不看它。
          // 现在：功率门槛抬到 0.4kW（0.2 是残留噪声），且车机真值 2 分钟内说过"没在充"就以它为准。
          // 【充电判定】★ 这里必须用「本轮原始值现算」的功率：this.chgPower 的换算是本函数后面
          // 20 多行才做的，判定用上一轮残留 → 14:15:23 出现「功率= 空 → 判未充电」，
          // 5 分钟后 SOC 涨了又判回充电中 → 充电结束/开始提示音反复响。
          const vJudge = Number(pick(['obcChargeVoltage', 'chargeVoltage'])) * 0.05;
          const aJudge = Number(pick(['obcChargeCurrent', 'chargeCurrent', 'obcChargeCurrentInp'])) * 0.05;
          const pwJudge = (isFinite(vJudge) && isFinite(aJudge) && vJudge > 0 && aJudge > 0)
            ? (vJudge * aJudge / 1000) : NaN;
          const pwStr = (!isNaN(pwJudge) && pwJudge > 0 && pwJudge < 22)
            ? pwJudge.toFixed(2) : this.chgPower;
          const pwNum = parseFloat(pwStr.replace(/[^0-9.]/g, ''));
          const pwOk = pwStr.length > 0 && pwStr.indexOf('—') < 0
            && !isNaN(pwNum) && pwNum > 0.4;
          // 高电量时 0.2~0.5kW 可能是正常涓流，不能一律当"没在充电"；低电量时小功率才判为残值
          const pwOn = pwOk && (this.socPct < 95 || pwNum > 0.8);
          const truthSaysOff = this.truthVetoCharging();
          // 【2026-11-08 17:3x】云端那个 chargingState 充完电后会一直挂着 >0（车机睡着时更明显），
          // 所以它不再单独成立：必须有"真值说在充 / 功率>0.4kW / SOC 真的在涨"之一。
          // 正证据只认「功率>0.4kW」或「SOC 真的在涨」：
          // 真值 state=1 实测会在停充后挂两个多小时（12:50 停充，15:22 仍是 1），当正证据会复现同一个 bug。
          const on = !truthSaysOff && !this.gunSaysNotCharging() && (pwOn || this.socRoseRecent());
          // 【2026-11-13】车机实时数据可用时以它为准，云端不参与跳变判定（否则两路互相翻）
          if (this.chgLiveUsable()) {
            this.log('[chg] 云端判定(' + (on ? '充电中' : '未充电') + ') 被忽略 —— 车机实时数据优先');
          } else if (on !== this.chargingOn) {
            this.log('[chg] 云端判定充电状态 → ' + (on ? '充电中' : '未充电')
              + '（功率=' + pwStr + ' chargingState=' + cloudChg + '）');
            if (!this.ctFresh()) {
              this.chargingOn = on;
            }
          }
        }
        // 【2026-11-18 20:2x 用户反馈「没充电却显示 0.23kW」】根因：OBC 断电后仍上报残值，
        // 云端 chargingStatus=0（明确没充）时给了 obcVoltage=7077→353.9V、obcCurrent=13→0.65A，
        // 乘出来 0.23 kW 被界面当成充电功率。没在充电 → 电压/电流/功率一律清空。
        const stNum = Number(tState);
        const stIdle = tState.length > 0 && isFinite(stNum) && stNum === 0;
        if (this.ctFresh()) {
          // 车机真值就绪：电压/电流/功率/剩余时长全由 applyChgTruth() 负责，云端不参与，
          // 免得 0.23kW 这种 OBC 残值在两次轮询之间闪一下。
        } else if (stIdle) {
          this.chgVolt = '';
          this.chgAmp = '';
          this.applyChgPower('');
          if (this.chargingOn) {
            this.log('[chg] 云端 chargingStatus=0 → 清掉充电电压/电流/功率（残值不再当充电）');
          }
          // 【2026-11-21 19:2x 用户反馈「充满后一直反复弹充电」】
          // 车充满后车机进睡眠 → 真值过期；此前的代码只清电压电流，从不动 chargingOn，
          // 于是常驻通知永远每 60 秒刷一次，看起来像"反复通知充电"。
          // 云端已明确 chargingStatus=0 且真值过期时，以云端为准收掉充电态。
          if (!this.ctFresh() && this.chargingOn) {
            this.log('[chg] 云端 chargingStatus=0 且车机真值过期 → 结束充电态，收掉常驻通知');
            this.chargingOn = false;
            this.chgRemainText = '';
            this.chgRemainSrc = '';
            this.chgSocHist = [];
            this.chgLastSoc = -1;
          }
        } else {
        // 定标后换算：obcChargeVoltage(直流侧) 与 obcChargeVoltageInp(交流输入) 都是 ×0.05 V
        const vRaw = pick(['obcChargeVoltage']);
        if (vRaw.length > 0) {
          const vn = Number(vRaw);
          this.chgVolt = isNaN(vn) ? vRaw : (vn * 0.05).toFixed(1);
        } else {
          const viRaw = pick(['obcChargeVoltageInp']);
          const vin2 = Number(viRaw);
          this.chgVolt = viRaw.length === 0 ? '' : (isNaN(vin2) ? viRaw : (vin2 * 0.05).toFixed(1));
        }
        // 【2026-11-08 12:4x 修正】obcChargeCurrent 与 obcChargeVoltage 同一刻度 ×0.05，
        // 上一版我加了「>1000 / >200 才换算」的阈值 → raw 150 落在阈值下面没换算，
        // 界面就成了「150 A」，功率更离谱地算成 361.7×150 = 54.26 kW。
        // 日志实证（12:37，慢充中）：
        //   obcVoltage=7233 → 7233×0.05 = 361.7 V（对得上车机屏 362V）
        //   obcCurrent=150  → 150×0.05  = 7.50 A（对得上车机屏 7.9A）
        //   obcVoltageInp=4223 → 211 V、obcCurrentInp=302 → 15.1 A（交流侧 ≈3.2kW，合理）
        // 功率 = 361.7 × 7.5 = 2.71 kW（慢充该有的数）
        const aRaw = pick(['obcChargeCurrent', 'chargeCurrent', 'obcChargeCurrentInp']);
        if (aRaw.length > 0) {
          const an = Number(aRaw);
          this.chgAmp = isNaN(an) ? aRaw : (an * 0.05).toFixed(2);
        } else {
          this.chgAmp = '';
        }
        // 云端没给 chargePower 时，用 直流侧电压×电流 算（慢充 ≈2.7kW）
        if (this.chgPower.length === 0 && this.chgVolt.length > 0 && this.chgAmp.length > 0) {
          const kw = (Number(this.chgVolt) * Number(this.chgAmp)) / 1000;
          if (isFinite(kw) && kw > 0 && kw < 400) {
            this.applyChgPower(kw.toFixed(2));
          }
        }
        // 兜底校验：慢充不可能几十上百 kW，超 22kW 一律判成算错，别往界面送
        const kwNum = Number(this.chgPower);
        if (this.chgPower.length > 0 && isFinite(kwNum) && kwNum > 22) {
          this.log('[chg] 功率 ' + this.chgPower + ' kW 明显不合理（慢充上限约 11kW）→ 按电压电流重算');
          const kw2 = (Number(this.chgVolt) * Number(this.chgAmp)) / 1000;
          this.applyChgPower((isFinite(kw2) && kw2 > 0 && kw2 < 22) ? kw2.toFixed(2) : '');
        }
        }
        this.chgLeft = pick(['powerChargeTime', 'chargeRemainTime', 'leftChargeTime', 'chargeTimeLeft']);
        // 哨兵值过滤：云端没在充电时会给 65534(=0xFFFE)/65535 这类无效值，
        // 直接显示会变成「预计剩余 65534 分钟」（23:45 日志实测就是这个）。
        if (this.chgLeft.length > 0) {
          const n = Number(this.chgLeft);
          if (!isNaN(n) && (n <= 0 || n > 6000)) {
            this.log('[chg] 剩余充电时长是无效哨兵值 ' + this.chgLeft + ' → 当作没有');
            this.chgLeft = '';
          }
        }
        this.log('[chg] 电续航=' + (this.rangeEv.length > 0 ? this.rangeEv : '—')
          + ' 油续航=' + (this.rangeOil.length > 0 ? this.rangeOil : '—')
          + ' 总续航=' + (this.rangeTotal.length > 0 ? this.rangeTotal : '—')
          + ' 功率=' + (this.chgPower.length > 0 ? this.chgPower : '—')
          + ' 电压=' + (this.chgVolt.length > 0 ? this.chgVolt : '—')
          + ' 电流=' + (this.chgAmp.length > 0 ? this.chgAmp : '—')
          + ' 剩余=' + (this.chgLeft.length > 0 ? this.chgLeft : '—'));
        this.logOnce('vd_rows_' + this.cloudRowsData.length, '车况字段解析出 ' + this.cloudRowsData.length + ' 行');
        this.checkCarAbnormal();
        this.syncTilesFromVehicle(vd.data);
        // 云端位置：dump 实测字段名是 lat / lng（还有 gpsStatus、positionStatus）
        this.pickCloudPosition(vd.data);
          // 车位置变了：重算「人离车多远」，决定是否高占空扫描
        // 【2026-10-24 13:1x】胎压修复：云端字段名和我们原先猜的不一样。
        // 实测云端车况里是 tireLeftFrontPress / tireRightFrontPress /
        // tireLeftAfterPress / tireRightAfterPress（+ …Temp），
        // 而官方字典（CAN 位图）里是 flTirePressure…。两套名字都试。
        const cornerKeys: string[][] = [
          ['tireLeftFrontPress', 'flTirePressure', 'flTirePress'],
          ['tireRightFrontPress', 'frTirePressure', 'frTirePress'],
          ['tireLeftAfterPress', 'rlTirePressure', 'rlTirePress'],
          ['tireRightAfterPress', 'rrTirePressure', 'rrTirePress']
        ];
        const got: string[] = [];
        const rawList: string[] = [];
        let hit = 0;
        for (let t = 0; t < cornerKeys.length; t++) {
          let raw = '';
          for (let k = 0; k < cornerKeys[t].length; k++) {
            const v = this.findKeyDeep(vd.data, cornerKeys[t][k]);
            if (v !== null && v.length > 0) {
              raw = v;
              break;
            }
          }
          if (raw.length > 0) {
            hit++;
            rawList.push(raw);
            got.push(this.kpaText(raw));
          } else {
            got.push('—');
          }
        }
        if (!(this.bleStatusAt > 0 && Date.now() - this.bleStatusAt < 90000)) {
          this.tires = got;
        } else {
          this.log('[src] 蓝牙胎压（' + this.tires.join('/') + '）比云端新 → 不覆盖');
        }
        // 胎温：云端 raw - 50（与胎压同一套来源优先级）
        const tempKeys: string[] = ['tireLeftFrontTemp', 'tireRightFrontTemp', 'tireLeftAfterTemp',
          'tireRightAfterTemp'];
        const gotT: string[] = [];
        for (let t2 = 0; t2 < tempKeys.length; t2++) {
          const rawT = this.findKeyDeep(vd.data, tempKeys[t2]);
          if (rawT !== null && rawT.length > 0) {
            const tv = Number(rawT);
            gotT.push((isNaN(tv) || tv < 0 || tv >= 254) ? '' : String(Math.round(tv - 50)));
          } else {
            gotT.push('');
          }
        }
        if (!(this.bleStatusAt > 0 && Date.now() - this.bleStatusAt < 90000)) {
          this.tireTemp = gotT;
        }
        this.vehAt = this.hhmm(Date.now());
        this.vehAtMs = Date.now();
        this.dataAtMs = Date.now();
        this.tiresRaw = rawList.join('/');
        this.log('胎压(左前/右前/左后/右后): ' + got.join(' / ') + (hit === 0 ? '（云端未返回胎压字段）' : ''));
          // 续航写进 Store，卡片上直接显示（powerResidueMileage = 剩余续航 km）
          const rng = this.findKeyDeep(vd.data, 'powerResidueMileage');
          if (rng !== null && rng.length > 0) {
            Store.setStr('cardRange', rng);
          }
        this.logOnce('vd_' + this.carInfo, '车况: ' + this.carInfo
          + (this.unlockState === 'armed' ? '（蓝牙在线）' : '（蓝牙未连，云端同步）'));
        this.logOnce('vd_len_' + vd.data.length, '车况原始 data 长度 ' + vd.data.length);
        this.logKeyHits('车况', vd.data);
      }
      const dc = o['doorCoverStatus'];
      if (dc !== undefined && dc !== null) {
        const d = dc as Record<string, Object>;
        // 【2026-10-31 14:1x 日志实证】真实键名是这四个（之前写的 doorFLStatus 等根本不存在，
        // 所以车门状态一直读不到）：
        const keys: string[] = ['driverSizeDoorStatus', 'coDriverSizeDoorStatus', 'leftAfterDoorStatus',
          'rightAfterDoorStatus', 'coverFrontStatus', 'carBoarStatus', 'slowChargeCoverStatus',
          'fastChargeCoverStatus', 'fuelTankCoverStatus'];
        let parts = '';
        for (let i = 0; i < keys.length; i++) {
          const v = d[keys[i]];
          if (v !== undefined && v !== null) {
            parts += keys[i] + '=' + String(v) + ' ';
          }
        }
        this.carDoor = parts.length > 0 ? parts : JSON.stringify(d).substring(0, 120);
        // 【2026-10-31 14:1x】门盖 0/1 → 两态图标（任一门为 1 即"有门开着"）
        let anyDoor = 0;
        const doorKeys: string[] = ['driverSizeDoorStatus', 'coDriverSizeDoorStatus', 'leftAfterDoorStatus',
          'rightAfterDoorStatus'];
        for (let i = 0; i < doorKeys.length; i++) {
          const dv = d[doorKeys[i]];
          if (dv !== undefined && dv !== null && String(dv) === '1') {
            anyDoor = 1;
          }
        }
        if (!this.ctFresh()) {
          this.doorOpen = anyDoor;
        }
        // ── 空调真实状态（官方 NetV3ConditionConverter.initAir 原样实现）──
        //   airStatus == 1        → 空调开
        //   airTemp   raw*0.5+16  → 设定温度（raw>=254 为无效）
        //   airInTemp raw*0.5-55  → 车内温度
        //   airOutTemp raw*0.5-55 → 车外温度
        //   airWindLevel          → 风量（>=254 无效）
        const airOn = this.findKeyDeep(vd.data, 'airStatus');
        if (airOn !== null && airOn.length > 0) {
          const on = Number(airOn) === 1;
          if (!this.acCloudSeen) {
            this.acCloudSeen = true;
            this.log('[ac] 云端空调字段 airStatus=' + airOn + '（1=开）');
          }
          if (on !== this.acOnKnown) {
            this.log('[ac] 云端车况纠正空调: airStatus=' + airOn + ' → ' + (on ? '开' : '关'));
          }
          if (!this.ctFresh()) {
            this.acOnKnown = on;
          }
          this.clearWishFamily([23, 24], (this.wishOpr === 23) === on,
            '空调 → ' + (on ? '已开' : '已关'));
          Store.setStr('acOnKnown', on ? '1' : '0');
        }
        const awv = this.findKeyDeep(vd.data, 'airWindLevel');
        if (awv !== null && awv.length > 0) {
          const w = Number(awv);
          this.acWind = (isNaN(w) || w >= 254) ? -1 : w;
        }
        const atv = this.findKeyDeep(vd.data, 'airTemp');
        if (atv !== null && atv.length > 0) {
          const n = Number(atv);
          this.acTempSet = (isNaN(n) || n >= 254) ? '' : ((n * 0.5 + 16).toFixed(1) + '℃');
        }
        const ainv = this.findKeyDeep(vd.data, 'airInTemp');
        if (ainv !== null && ainv.length > 0) {
          const n = Number(ainv);
          this.cabinTemp = (isNaN(n) || n >= 254) ? '' : ((n * 0.5 - 55).toFixed(1) + '℃');
        }
        // 【2026-11-05 18:0x】车外温度（官方语义 airOutTemp*0.5-55）
        const aoutv = this.findKeyDeep(vd.data, 'airOutTemp');
        if (aoutv !== null && aoutv.length > 0) {
          const n2 = Number(aoutv);
          this.outTemp = (isNaN(n2) || n2 >= 254) ? '' : ((n2 * 0.5 - 55).toFixed(1) + '℃');
        }
        // 除霜状态（airconditionStatus.defrostStatus：1=开，0=关）
        const dfv = this.findKeyDeep(vd.data, 'defrostStatus');
        if (dfv !== null && dfv.length > 0) {
          const dn = Number(dfv);
          if (!isNaN(dn) && (dn === 0 || dn === 1)) {
            this.defrostOn = dn;
          }
        }

        // ── 车窗真实状态（官方 initWindow 原样实现）──
        //   值 == 1        → 开
        //   16 ~ 253       → raw-16 = 开度百分比，>=3 视为开
        //   其它（0）      → 关
        // 【2026-11-07 20:3x 修 bug】原来第四个写成 rightAfterWinLockStatus（那是车窗锁/童锁状态，
        // 常量 16），跟窗开度不是一回事 → 右后窗状态一直读错。
        // 车况真值里同时存在 rightAfterWinStatus（窗开度）和 rightAfterWinLockStatus（锁），取前者。
        const winKeys: string[] = ['driverSizeWinStatus', 'coDriverSizeWinStatus', 'leftAfterWinStatus',
          'rightAfterWinStatus'];
        let winAny = 0;
        let winSeen = false;
        for (let i = 0; i < winKeys.length; i++) {
          const wv = this.findKeyDeep(vd.data, winKeys[i]);
          if (wv === null || wv.length === 0) {
            continue;
          }
          const n = Number(wv);
          if (isNaN(n)) {
            continue;
          }
          winSeen = true;
          // 逐窗换算开度：1=全开100；16~253 → raw-16；0/16=关
          let pct = -1;
          if (n === 1) {
            pct = 100;
          } else if (n >= 16 && n < 254) {
            pct = n - 16;
          } else if (n === 0) {
            pct = 0;
          }
          if (i < this.winPct.length) {
            this.winPct[i] = pct;
          }
          // 原始 raw 值也记一条（变了才打），用于后续校准开度刻度
          let anyOpen = false;
          let allClosed = true;
          let known = false;
          for (let wi = 0; wi < this.winPct.length; wi++) {
            if (this.winPct[wi] >= 0) {
              known = true;
              if (this.winPct[wi] > 0) {
                anyOpen = true;
                allClosed = false;
              }
            }
          }
          let winMatched = false;
          if (this.wishOpr === 7) {
            winMatched = anyOpen;
          } else if (this.wishOpr === 8) {
            winMatched = known && allClosed;
          } else if (this.wishOpr === 9) {
            winMatched = true;      // 停止没有目标态，收到新开度就算到点
          }
          this.clearWishFamily([7, 8, 9], winMatched, '车窗开度 → ' + this.winPct.join('/'));
          this.checkWinWarn();
          const rawSig = winKeys.join(',') + '=' + this.winPct.join('/');
          if (rawSig !== this.lastWinSig) {
            this.lastWinSig = rawSig;
            this.log('[win] 四窗 raw→开度 主/副/左后/右后=' + this.winPct.join('/')
              + '（16=关，实测全开=113→97，≥90 按全开显示）');
          }
          if (pct >= 3) {
            winAny = 1;
          }
        }
        if (winSeen) {
          if (winAny !== this.winOpen) {
            this.log('[win] 云端车窗状态更正: ' + (winAny === 1 ? '有窗开着' : '全关'));
          }
          if (!this.ctFresh()) {
            this.winOpen = winAny;
          }
        }

        // ── 座椅加热档位（0=关 1~3=档位；车机 HZ_SEAT_HEAT_SET 与云端已对齐）──
        const seatKeys: string[] = ['driverSeatHeatingStatus', 'coDriverSeatHeatingStatus',
          'leftAfterSeatHeatingStatus', 'rightAfterSeatHeatingStatus'];
        let seatSeen = false;
        for (let i = 0; i < seatKeys.length; i++) {
          const sv = this.findKeyDeep(vd.data, seatKeys[i]);
          if (sv === null || sv.length === 0) {
            continue;
          }
          const n = Number(sv);
          if (isNaN(n) || n < 0 || n > 3) {
            continue;
          }
          seatSeen = true;
          if (!this.ctFresh()) {
            this.seatHeat[i] = n;
          }
        }
        if (seatSeen) {
          const sig2 = this.seatHeat.join('/');
          if (sig2 !== this.lastSeatSig) {
            this.lastSeatSig = sig2;
            this.log('[seat] 云端座椅加热档位 主/副/左后/右后 = ' + sig2 + '（0=关）');
          }
        }

        const tv = d['trunkStatus'];
        if (tv !== undefined && tv !== null) {
          this.trunkOpen = String(tv) === '1';
          this.clearWishFamily([10, 11, 12], (this.wishOpr === 10) === this.trunkOpen,
            '后备箱 → ' + (this.trunkOpen ? '已开' : '已关'));
        }
        // 0/1 的含义等真机数据确认后再上图标，这里先原样展示
        this.logOnce('vd_door_' + this.carDoor, '门/盖: ' + this.carDoor);
      }
      this.vehicleLoading = false;
      this.vehFailStreak = 0;
      this.vehNetFail = 0;
    } catch (e) {
      this.vehicleLoading = false;
      const em = (e as Error).message;
      // 【降噪】一夜实测 218 条「车况异常: Failed to resolve the host name」——
      // 手机侧 DNS 不稳时每 30 秒撞一次，日志刷屏、还白耗电。同类错误 5 分钟一条。
      if (em !== this.lastVehErrMsg || Date.now() - this.lastVehErrAt > 5 * 60 * 1000) {
        this.lastVehErrMsg = em;
        this.lastVehErrAt = Date.now();
        this.log('车况异常: ' + em);
      }
      // 连续失败 3 次 → 车况拉取退避到 5 分钟（成功一次就恢复）
      // 注意：vehFailStreak 是 67516 限流专用的，这里另用一个计数器
      this.vehNetFail++;
      if (this.vehNetFail === 3) {
        this.log('[net] 车况连续失败 ' + this.vehNetFail + ' 次 → 退避 5 分钟再试');
      }
    }
  }

  /**
   * 云端不可用时用蓝牙下发锁车/解锁（帧格式已用官方 App 空口实测验证，见 Session.sendNearLock）
   */
  /**
   * 蓝牙近场兜底（通用）：按云端指令的 opr 决定发什么。
   *   opr 1  → 解锁        opr 2  → 上锁
   *   opr 10 → 开后备箱    opr 11 → 关后备箱
   * 其它 opr（空调/车窗等）蓝牙通道尚未验证，返回 false 交回云端处理。
   */
  private async nearFallback(opr: number): Promise<boolean> {
    this.noteCmd();
    if (this.unlockEngine === null || !this.unlockEngine.isHealthy()) {
      return false;
    }
    if (opr === 1 || opr === 2) {
      return await this.nearLockFallback(opr === 1);
    }
    if (opr !== 10 && opr !== 11 && opr !== 12) {
      return false;
    }
    const open: boolean = (opr === 10);
    const label: string = opr === 12 ? '后备箱停止' : (open ? '开后备箱' : '关后备箱');
    this.log('[neartrunk] 改走蓝牙下发「' + label + '」');
    this.toast('改走蓝牙…');
    const ok: boolean = opr === 12
      ? await this.unlockEngine.sendNearTrunkStop()
      : await this.unlockEngine.sendNearTrunk(open);
    if (ok) {
      this.lastCmd = '「' + label + '」已通过蓝牙下发';
      this.lastCmdOk = true;
      // ★车端没有独立的尾门事件（94 条指令日志里都没出现），所以蓝牙通道只能"下发即认"：
      //   成功就把状态写回，卡片图标跟着变；之后云端 doorCoverStatus 会纠正
      if (opr !== 12) {
        this.trunkOpen = open;
        this.clearWishFamily([10, 11, 12], (this.wishOpr === 10) === open,
          '后备箱 → ' + (open ? '已开' : '已关'));
        Store.setStr('cardTrunkOpen', open ? '1' : '0');
        this.pushToForms().catch((e: Error) => this.log('[form] ' + e.message));
      }
    }
    return ok;
  }

  private async nearLockFallback(open: boolean): Promise<boolean> {
    if (this.unlockEngine === null || !this.unlockEngine.isHealthy()) {
      return false;
    }
    // 注意：可能来自两条路径 —— ①蓝牙优先（云端还没试）②云端失败兜底，
    // 所以这里不能写死「云端不可用」，否则排查时会被日志带偏。
    this.log('[nearlock] 走蓝牙下发「' + (open ? '解锁' : '锁车') + '」（当前通道状态='
      + (this.unlockState === 'armed' ? '已连接' : this.unlockState) + '）');
    this.resultPill('走蓝牙下发…', true, 2000);
    const ok = await this.unlockEngine.sendNearLock(open);
    if (ok) {
      if (open) {
        this.onCarUnlocked('蓝牙近场解锁');
      } else {
        this.onCarLocked('蓝牙近场上锁');
      }
      this.lastCmd = '「' + (open ? '解锁' : '锁车') + '」已通过蓝牙下发';
      this.lastCmdOk = true;
      // 等车端 cat8/cat9 确认（应答帧只代表"收到并验签"，不代表车动了）
      this.confirmLockByBle(open).catch((e: Error) => this.log('[lock] ' + e.message));
    }
    return ok;
  }

  /**
   * 卡片按钮 → App 执行。
   *
   * 用户定调（2026-10-28 19:2x）：卡片图标点了没反应是因为**只有云端一条路**；
   * 云端不能用就该走蓝牙。蓝牙会话在 App 进程里（扩展进程没有），所以卡片点击
   * 统一转到 App 来做：这里用 App 现成的 doCloud()，它内部就是
   * 「云端 → 失败/无 token/被拒 → nearFallback() 蓝牙近场」的完整兜底。
   */
  private async pickCardCmd(): Promise<void> {
    if (this.cardCmdBusy) {
      return;
    }
    // 文件优先（跨进程可靠）；pref 兜底
    let raw = this.readCardCmdFile();
    const fromFile = raw.length > 0;
    if (raw.length === 0) {
      raw = Store.str('cardCmd', '');
    }
    if (raw.length === 0) {
      return;
    }
    // 先消费掉再执行，避免 2 秒轮询重复下发同一条指令
    if (fromFile) {
      try {
        fs.unlinkSync(Store.filesDir() + '/card_cmd.json');
      } catch (e) {
        // 删不掉就算了，靠 at 去重
      }
    }
    Store.setStr('cardCmd', '');
    this.cardCmdBusy = true;
    try {
      let op = '';
      try {
        const c = JSON.parse(raw) as CardCmd;
        op = c.op === undefined ? '' : c.op;
      } catch (e) {
        op = '';
      }
      let opr = 0;
      if (op === 'lock') {
        // 与卡片一致：当前已解锁就上锁，否则解锁
        opr = this.lockOpen ? 2 : 1;
      } else if (op === 'trunk') {
        opr = this.trunkOpen ? 11 : 10;
      } else {
        return;
      }
      this.log('[card] 收到卡片指令 ' + op + ' → opr=' + opr + '（云端不通会自动改走蓝牙）');
      await this.doCloud(opr);
      this.pushToForms().catch((e: Error) => this.log('[form] ' + e.message));
    } finally {
      this.cardCmdBusy = false;
    }
  }

  /**
   * 指令下发后等车端锁态事件（cat8=已闭锁 / cat9=已解锁），最多 2.5 秒。
   * 依据：指令应答只有 status(0x1006/0x100D)+时间戳，**不是执行结果**；
   * 真正结果来自车端主动推送的 cat8/cat9（实测 0.5~1 秒到达）。
   * 卡片图标就是靠这个状态翻转的，确认到了才写 Store 并推卡片。
   */
  private async confirmLockByBle(want: boolean): Promise<void> {
    for (let i = 0; i < 10; i++) {
      await new Promise<void>((r) => setTimeout(r, 250));
      if (this.lockKnown && this.lockOpen === want) {
        Store.setStr('cardLockOpen', want ? '1' : '0');
        this.log('[lock] 车端已确认 → ' + (want ? '已解锁' : '已闭锁') + '（第 ' + (i + 1) + ' 次检查）');
        this.pushToForms().catch((e: Error) => this.log('[form] ' + e.message));
        return;
      }
    }
    this.log('[lock] 2.5 秒内没等到车端 cat8/cat9 确认（图标保持原状，避免显示未发生的状态）');
  }

  private async doCloud(opr: number, value: string = ''): Promise<void> {
    this.noteCmd();
    this.lastCmd = (opr === 1 ? '「解锁」' : '「上锁」') + '下发中…';
    this.lastCmdOk = false;
    // ★【2026-10-29 23:2x】蓝牙优先（对齐官方 CommonControl.getCmdChannel：
    //   isSupportBle && isBleConnect → 先走 BLE，失败再改 NET 重发）。
    // 车边时蓝牙是本链路（0.5~1 秒车端就回推 cat8/cat9），比云端往返快得多；
    // 只有蓝牙不在/不成功才继续下面的云端流程。
    const bleCapable: boolean = (opr === 1 || opr === 2 || opr === 10 || opr === 11 || opr === 12);
    const bleReady: boolean = this.unlockEngine !== null && this.unlockEngine.isHealthy()
      && this.unlockState === 'armed';
    if (this.cloudCmdOn && this.bleFirstOn && bleCapable && bleReady) {
      this.log('[chan] 蓝牙优先：车已连上（' + this.unlockState + '）→ 先走蓝牙 opr=' + opr);
      if (await this.nearFallback(opr)) {
        this.log('[chan] 蓝牙下发成功，不再打云端');
        return;
      }
      this.log('[chan] 蓝牙没成功 → 改走云端 opr=' + opr);
    } else if (this.cloudCmdOn && this.bleFirstOn && bleCapable && !bleReady) {
      this.log('[chan] 蓝牙优先但车没连上（' + this.unlockState + '）→ 直接走云端');
    }
    // 服务端拒绝过（67516/67520）→ 冷却期内不再打云端，否则会一直续上封禁
    if (this.cloudBlockUntil > Date.now()) {
      const left = Math.ceil((this.cloudBlockUntil - Date.now()) / 60000);
      this.log('[cloud] 冷却中（还剩 ' + left + ' 分钟），跳过云端请求');
      if (await this.nearFallback(opr)) {
        return;
      }
      this.toast('云端被拒，冷却 ' + left + ' 分钟');
      return;
    }
    // 开关关 = 只用蓝牙（用户 2026-10-26 要求：开=云端，关=蓝牙）
    if (!this.cloudCmdOn) {
      this.log('[chan] 车控通道=蓝牙，opr=' + opr);
      if (await this.nearFallback(opr)) {
        return;
      }
      this.toast('蓝牙不可用（没连上车？）');
      return;
    }
    this.log('云控 opr=' + opr + (value.length > 0 ? (' value=' + value) : '') + ' 开始，VIN=' + this.vin);
    if (this.token.length === 0) {
      this.log('⚠ 没有 token → 尝试蓝牙近场锁车/解锁');
      if (await this.nearFallback(opr)) {
        return;
      }
      this.toast('请先登录');
      return;
    }
    try {
      // 实测：rvcAll 走 18443 + form body + 参数分支签名 → 20000，不需要数字钥匙、不需要 mTLS 证书
      const r = await Provision.rvcAll(this.token, this.vin, opr, this.serialNo());
      this.log('云控 opr=' + opr + ' → code=' + r.code + ' ' + r.message + ' data=' + r.data.substring(0, 120));
      if (r.code === 67516 || r.code === 67520) {
        this.cloudBlockUntil = Date.now() + 30 * 60 * 1000;
        this.log('[cloud] 服务端拒绝 code=' + r.code + ' → 云端冷却 30 分钟');
      }
      // token 过期 → 静默续期后立刻重试一次（官方也是这个行为，用户无感）
      if (!r.ok && this.isTokenOverdue(r.code)) {
        if (await this.tryRefreshToken()) {
          const r2 = await Provision.rvcAll(this.token, this.vin, opr, this.serialNo());
          this.log('云控 opr=' + opr + ' 续期后重试 → code=' + r2.code + ' ' + r2.message);
          if (r2.ok) {
            this.toast(opr === 1 ? '解锁已下发' : '上锁已下发');
            if (opr === 1 || opr === 2) {
              this.noteCloudLockCmd(opr);
            }
            const ev2 = r2.data.replace(/"/g, '').trim();
            if (ev2.length > 0 && ev2.length < 40) {
              this.pollRvcResult(ev2, 1);
            }
            return;
          }
        }
      }
      if (!r.ok) {
        if (this.checkSession(r, '云控')) {
          return;
        }
        if (await this.nearFallback(opr)) {
          return;
        }
      this.toast(r.message);
        return;
      }
      this.toast(opr === 1 ? '解锁已下发' : '上锁已下发');
      if (opr === 1 || opr === 2) {
        this.noteCloudLockCmd(opr);
      }
      const ev = r.data.replace(/"/g, '').trim();
      if (ev.length > 0 && ev.length < 40) {
        this.pollRvcResult(ev, 1);
      }
    } catch (e) {
      this.log('✗ 云控异常: ' + (e as Error).message);
      this.toast('云控异常');
    }
  }

  /**
   * 蓝牙版面专用：直接下发一条近场动作（只接受已实测的 opr：1 解锁 / 2 上锁 / 10 开尾门 / 11 关尾门 / 12 尾门停止）。
   */
  private async doNear(opr: number, label: string): Promise<void> {
    this.noteCmd();
    if (this.busy) {
      this.toast('上一条指令还在执行');
      return;
    }
    this.busy = true;
    this.lastCmd = '「' + label + '」下发中…';
    this.lastCmdOk = false;
    this.log('[near] 蓝牙版面点「' + label + '」opr=' + opr);
    try {
      const ok = await this.nearFallback(opr);
      this.lastCmdOk = ok;
      this.lastCmd = ok ? ('「' + label + '」已通过蓝牙下发') : ('「' + label + '」蓝牙下发失败');
      if (!ok) {
        this.toast('蓝牙不可用（没连上车？）');
      }
    } catch (e) {
      this.log('[near] 异常: ' + (e as Error).message);
      this.toast('蓝牙下发异常');
    } finally {
      this.busy = false;
    }
  }

  /**
   * 下发任意一条云端指令（指令表见 core/CloudCmd.ets，opr = commandAndroid）。
   * ★ 只走云端 HTTP，与蓝牙解锁链路完全无关，互不影响。
   */
  private async doCloudCmd(cmd: CloudCmd): Promise<boolean> {
    this.noteCmd();
    // 魔毯座舱是本地页面入口，不是云端指令（opr 900 仅本地保留）
    if (cmd.opr === 900) {
      this.openMagicCockpit();
      return true;
    }
    // 预约空调同样是本地页面入口（opr 901 不会发给云端）
    if (cmd.opr === 901) {
      this.openAcReserve();
      return true;
    }
    if (this.busy) {
      this.toast('上一条指令还在执行');
      return false;
    }
    // 【b6122】「自动」档在这页原来等于「云端」：doCloudCmd 只看 cloudCmdOn，没有蓝牙优先分支
    //   （12-11 12:59 实测：自动档下发上锁，日志直接「云控 opr=2」，零 [chan]、零蓝牙尝试，
    //    而当时链路 connected）。补上与 doCloud 一致的官方策略：已握手就先走蓝牙，失败再改云端。
    const bleCapable: boolean = (cmd.opr === 1 || cmd.opr === 2 || cmd.opr === 10
      || cmd.opr === 11 || cmd.opr === 12);
    const bleReady: boolean = this.unlockEngine !== null && this.unlockEngine.isHealthy()
      && this.unlockState === 'armed';
    if (this.cloudCmdOn && this.bleFirstOn && bleCapable && bleReady) {
      this.log('[chan] 自动·蓝牙优先：车已连上（' + this.unlockState + '）→ 先走蓝牙「'
        + cmd.name + '」opr=' + cmd.opr);
      if (await this.nearFallback(cmd.opr)) {
        this.log('[chan] 蓝牙下发成功，不再打云端');
        this.busy = false;
        return true;
      }
      this.log('[chan] 蓝牙没成功 → 改走云端「' + cmd.name + '」opr=' + cmd.opr);
    } else if (this.cloudCmdOn && this.bleFirstOn && bleCapable && !bleReady) {
      this.log('[chan] 自动但车没连上（' + this.unlockState + '）→ 直接走云端「' + cmd.name + '」');
    }
    // 开关关 = 只用蓝牙；已实现蓝牙帧的指令：解锁(1)/锁车(2)/开后备箱(10)/关后备箱(11)
    if (!this.cloudCmdOn) {
      if (cmd.opr === 1 || cmd.opr === 2 || cmd.opr === 10 || cmd.opr === 11 || cmd.opr === 12) {
        this.log('[chan] 车控通道=蓝牙，指令「' + cmd.name + '」opr=' + cmd.opr);
        if (await this.nearFallback(cmd.opr)) {
          return true;
        }
        this.toast('蓝牙不可用（没连上车？）');
        return false;
      }
      this.log('[chan] 车控通道=蓝牙，但「' + cmd.name + '」opr=' + cmd.opr + ' 还没做蓝牙帧');
      this.toast('这条指令目前只支持云端');
      return false;
    }
    if (this.token.length === 0) {
      this.toast('请先登录');
      return false;
    }
    this.busy = true;
    const label = this.cmdLabel(cmd.opr, cmd.name);
    this.lastCmd = '「' + label + '」下发中…';
    this.lastCmdOk = false;
    this.log('云控「' + cmd.name + '」opr=' + cmd.opr + ' params=' + (cmd.params.length > 0 ? cmd.params : '(无)')
      + ' timeout=' + cmd.timeout + 's');
    try {
      const r = await Provision.rvcAll(this.token, this.vin, cmd.opr, this.serialNo(), '', cmd.params);
      this.log('  → code=' + r.code + ' ' + r.message + ' data=' + r.data.substring(0, 120));
      if (!r.ok) {
        if (this.checkSession(r, '云控「' + cmd.name + '」')) {
          this.lastCmd = '账号已在其他设备登录，已自动退出';
          return false;
        }
        this.lastCmd = '「' + cmd.name + '」失败: ' + r.message;
        this.lastCmdOk = false;
        this.toast(label + ' 失败: ' + r.message);
        return false;
      }
      this.lastCmd = '「' + label + '」已下发，等车端执行…';
      // 【2026-11-04 06:4x 修】外层 20000 只=「云端已受理」，不能据此改磁贴。
      // 2026-11-03 12:20:30 日志实证：云控「解锁车门」下发同一秒磁贴就写成「已解锁」，
      // 而内层结果 12:20:32 还是 code=20001（执行中），12:20:33 才 20000（功能执行成功）。
      // 按「不做乐观更新」铁律：这里只登记期望状态 + 20 秒超时，锁态等车端
      // cat8/cat9 推送或云端车况（lockStatus）真值确认后再改（confirmLockState）。
      if (cmd.opr === 1 || cmd.opr === 2) {
        this.noteCloudLockCmd(cmd.opr);
        this.cloudLockDisagree = 0;
      }
      setTimeout(() => {
        this.refreshVehicleTiles().catch((e: Error) => this.log('[tile] ' + e.message));
      }, 9000);
      // 【2026-11-04】锁指令多补一次车况：云端车况本身有 10~30 秒延迟，9 秒那次常拿到
      // 下发前的旧快照（syncTilesFromVehicle 会判「仍是下发前状态，待确认中」）。15 秒再补一次，
      // 让 20 秒超时判定之前尽量拿到真值。
      if (cmd.opr === 1 || cmd.opr === 2) {
        setTimeout(() => {
          this.refreshVehicleTiles().catch((e: Error) => this.log('[tile] ' + e.message));
        }, 15000);
      }
      this.toast(label + ' 已下发');
      const ev = r.data.replace(/\"/g, '').trim();
      if (ev.length > 0 && ev.length < 40) {
        this.pollRvcResultTo(ev, label, 1, Math.max(2, Math.ceil(cmd.timeout / 1.5)));
      }
      return true;
    } catch (e) {
      this.log('✗ 云控「' + cmd.name + '」异常: ' + (e as Error).message);
      this.toast('云控异常');
      return false;
    } finally {
      this.busy = false;
    }
  }
  /** 轮询指定指令的执行结果，最多 maxN 次（每次 1.5s），成功即停 */
  private pollRvcResultTo(ev: string, name: string, n: number, maxN: number): void {
    setTimeout(() => {
      Provision.queryResult(this.token, ev, this.serialNo()).then((q) => {
        this.log('「' + name + '」结果 #' + n + ': code=' + q.code + ' ' + q.message
          + ' data=' + q.data.substring(0, 160));
        // 【2026-10-31 12:5x】关键修正：外层 code=20000 只代表「查询请求成功」，
        // 真正的执行状态在内层 data.code 里：
        //   20001 = 已受理/执行中 → 必须继续轮询（原来在这里就判定"执行成功"，实际车还没动完）
        //   20000 = 执行成功
        //   其它   = 失败（把内层码打出来，便于对着错误表查）
        let innerCode = -1;
        try {
          const obj = JSON.parse(q.data) as Record<string, Object>;
          const c = obj['code'];
          if (c !== undefined && c !== null) {
            innerCode = Number(c);
          }
        } catch (e) {
          innerCode = -1;
        }
        if (q.ok && innerCode === 20001 && n < maxN) {
          this.log('「' + name + '」仍在执行中（内层 20001），继续查…');
          this.pollRvcResultTo(ev, name, n + 1, maxN);
          return;
        }
        if (q.ok && (innerCode === 20000 || innerCode === -1)) {
          this.lastCmd = '「' + name + '」执行成功';
          this.lastCmdOk = true;
          this.toast(name + ' 执行成功');
          // 【2026-11-04】内层 20000 = 车端真的执行完了 → 立刻拉一次车况，
          // 让锁态/尾门等按云端真值确认（不在这里直接改图标）。与 pollRvcResult 对齐。
          this.refreshVehicleTiles().catch((e: Error) => this.log('[tile] ' + e.message));
        } else if (q.ok && innerCode !== 20001 && innerCode !== 20000) {
          this.lastCmd = '「' + name + '」执行失败 车端码=' + innerCode;
          this.lastCmdOk = false;
          this.toast(name + ' 失败（车端码 ' + innerCode + '）');
          this.log('「' + name + '」失败详情: ' + q.data.substring(0, 200));
        } else if (n < maxN) {
          this.pollRvcResultTo(ev, name, n + 1, maxN);
        } else {
          this.lastCmd = '「' + name + '」超时未确认（以车机状态为准）';
          this.lastCmdOk = false;
          this.toast(name + ' 超时未确认（可能已执行，车机状态为准）');
        }
      }).catch((e: Error) => {
        this.log('结果查询异常: ' + e.message);
        // 以前这里什么都不做，lastCmd 会永远停在「已下发，等车端执行…」
        if (n < maxN) {
          this.pollRvcResultTo(ev, name, n + 1, maxN);
        } else {
          this.lastCmd = '「' + name + '」结果查询失败（指令可能已执行）';
          this.lastCmdOk = false;
        }
      });
    }, 1500);
  }

  /** 轮询云控执行结果，最多 4 次（每次 1.5s） */
  private pollRvcResult(ev: string, n: number): void {
    setTimeout(() => {
      Provision.queryResult(this.token, ev, this.serialNo()).then((q) => {
        this.log('云控结果 #' + n + ': code=' + q.code + ' ' + q.message + ' data=' + q.data.substring(0, 160));
        // 【2026-11-01 15:2x】车端执行完（内层 20000）→ 立刻拉一次云端车况：
        //   蓝牙不在场时，云端车况就是唯一能拿到「车端真实状态」的通道，
        //   锁态图标要等它回来才变（不在这里直接改图标）
        let inner = -1;
        try {
          const obj = JSON.parse(q.data) as Record<string, Object>;
          const c = obj['code'];
          if (c !== undefined && c !== null) {
            inner = Number(c);
          }
        } catch (e) {
          inner = -1;
        }
        if (inner === 20000) {
          // 【锁态核对】③ 车端回执后立刻补查云端车况，不一致就 3 秒后再查，最多 3 次；
          // 三次都对不上 → 明确标"未确认"，绝不做假成功（车下电后云端也可能读不到新状态）
          this.log('[lock] 车端回执 20000 → 拉云端车况做确认（第 1/3 次）');
          this.verifyLockAfterCmd(1);
          return;
        }
        if (!q.ok && n < 4) {
          this.pollRvcResult(ev, n + 1);
        } else if (inner === 20001 && n < 8) {
          this.pollRvcResult(ev, n + 1);
        }
      }).catch((e: Error) => {
        this.log('云控结果查询异常: ' + e.message);
      });
    }, 1500);
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      Column() {
      // 【2026-11-18 22:1x】深色模式实时切换的锚点：这个 0×0 元素引用了 darkRev，
      // 系统主题一变 → Theme.setDark 推新版本号 → 本组件重新 build → 颜色 getter 取到新调色板。
      // 放在最前面是有意的：它保证 Index 的 build 与 darkRev 建立依赖（ArkUI 只跟踪 build 里真正读到的状态）。
      Text('').width(0).height(0).opacity(this.darkRev >= 0 ? 0 : 0)
      // ───────── 顶部标题栏 ─────────
      Row() {
        Column({ space: 2 }) {
          Text(this.carTitle)
            .fontSize(26)
            .fontWeight(FontWeight.Bold)
            .fontColor(Theme.text1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Row({ space: 8 }) {
            Text(this.token.length > 0 ? ('更新于 ' + this.updTimeText()) : ('未登录 · ' + this.updTimeText()))
              .fontSize(Theme.fsSub)
              .fontColor(this.token.length > 0 ? Theme.text3 : Theme.warnText)
            if (this.newVerName.length > 0) {
              Text('新版本 ' + this.newVerName)
                .fontSize(Theme.fsTag)
                .fontColor(Theme.textOnBrand)
                .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                .backgroundColor(Theme.danger)
                .borderRadius(Theme.rPill)
                .hoverEffect(HoverEffect.Auto).onClick(() => { this.curTab = 2; })
            }
          }
          .alignItems(VerticalAlign.Center)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        // 蓝牙连接状态胶囊（已连接显示 dBm，失败/搜索中如实写）
        Row({ space: 5 }) {
          SymbolGlyph(this.headConnOk() ? $r('sys.symbol.bluetooth') : $r('sys.symbol.bluetooth_slash'))
            .fontSize(15)
            .fontColor([Theme.brand])
          Circle()
            .width(6)
            .height(6)
            .fill(this.headConnOk() ? Theme.ok : Theme.text3)
          Text(this.connPillText())
            .fontSize(Theme.fsSub)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.headConnOk() ? Theme.okText : Theme.text2)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .padding({ left: 10, right: 12, top: 7, bottom: 7 })
        .backgroundColor(Theme.card)
        .borderRadius(Theme.rPill)
        .constraintSize({ maxWidth: 200 })
        .shadow({ radius: 8, color: '#0A000000', offsetX: 0, offsetY: 2 })
        .margin({ left: 8 })
      }
      .width('100%')
      // 深色模式下这张渐变必须跟着卡片色走，否则是「白→黑」的脏渐变
      .linearGradient({ angle: 180, colors: [[Theme.card, 0.0], [Theme.bg, 1.0]] })
      .padding({ left: Theme.padPage, right: Theme.padPage, top: 14, bottom: 12 })

      // ───────── 四个页签 ─────────
      Stack({ alignContent: Alignment.Bottom }) {
      Tabs({ barPosition: BarPosition.End, index: this.curTab }) {
        // 【2026-11-19 00:4x 用户要求「导航栏做成鸿蒙系统统一样式」】
        // 原来是我自己拼的 Column(图标+文字)，尺寸/配色都要手调；现在改用系统组件
        // BottomTabBarStyle —— 图标大小、选中态、深浅色全部由系统按鸿蒙规范渲染。
        TabContent() { this.controlTab() }
          .tabBar(new BottomTabBarStyle($r('sys.symbol.car'), '车控'))
        TabContent() { this.statusTab() }
          .tabBar(new BottomTabBarStyle($r('sys.symbol.speed_100percent'), '车况'))
        TabContent() { this.keyTab() }
          .tabBar(new BottomTabBarStyle($r('sys.symbol.car_key'), '钥匙'))
        TabContent() { this.debugTab() }
          .tabBar(new BottomTabBarStyle($r('sys.symbol.code_square'), '调试'))
      }
      // 【2026-11-22 08:0x 参照 HoKit】切页加 200ms 过渡，120Hz 屏上不再硬切
      .animationDuration(200)
      .onChange((i: number) => {
        this.curTab = i;
        // 切到车况页立刻刷一次位置（用户吐槽"每次都要手动点刷新"）
        if (i === 1) {
          this.doCarLoc().catch((e: Error) => this.log('[loc] 切页刷新异常: ' + e.message));
        }
      })
      .layoutWeight(1)
      .width('100%')
      .barHeight(0)
      // 内容底部留出悬浮胶囊的高度，最后一行不会被挡
      .padding({ bottom: 82 })

      this.floatTabBar()
      }
      .layoutWeight(1)
      .width('100%')
    }
      .width('100%')
      .height('100%')
      // 【2026-11-22 08:3x 根因】这里原来有一层 .backgroundColor(Theme.bg)：
      // 它正好压在悬浮胶囊下面，胶囊无论怎么模糊，取样到的都是一块纯色 → 光影永远看不见。
      // 去掉它（外层 Column 已经有背景），胶囊才能真正透出下层内容。
      // 【2026-11-19 00:3x】沉浸式：背景铺到状态栏下面，内容避开状态栏（高度由 EntryAbility 测）
      // 【2026-11-21 23:5x】实测状态栏 58vp（Mate 70 Pro+ 三挖孔机身高），
      // 原来内容紧贴状态栏底部、看起来被“压住”。多留 6vp 呼吸。
      .padding({ top: this.statusBarH + 6, bottom: this.navBarH })
      if (this.topPillVisible) {
        this.topPillOverlay()
      }
      if (this.showCloudTest) {
        CloudTestPage({
          oprExecOpr: this.oprExecOpr, oprExecParams: this.oprExecParams, noteText: this.noteText,
          pendingOpr: this.pendingOpr, lastOpr: this.lastOpr, cstLogs: this.cstLogs, oprList: this.oprButtons(),
          labelOf: (o: number) => this.cmdLabel(o, '未登记'),
          onBack: () => { this.showCloudTest = false; },
          onClearTags: () => { this.clearTags(); },
          onClearRecords: () => { this.oprRecords = []; this.cstLogs = []; },
          onExecManual: () => { this.execOprManual(); },
          onOneOpr: (o: number) => { this.oneOpr(o); },
          onSaveNote: () => { this.saveTypedNote(); },
          onInputOpr: (v: string) => { this.oprExecOpr = v; },
          onInputParams: (v: string) => { this.oprExecParams = v; },
          onInputNote: (v: string) => { this.noteText = v; }
        })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Theme.bg)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  @Builder
  topPillOverlay() {
    if (this.topPillVisible) {
      Row({ space: 8 }) {
        Circle()
          .width(8)
          .height(8)
          .fill(this.topPillOk ? Theme.ok : Theme.text2)
        Text(this.topPillText)
          .fontSize(Theme.fsBody)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.topPillOk ? Theme.okText : Theme.text1)
      }
      .padding({ left: 14, right: 18, top: 9, bottom: 9 })
      // 华为规范：胶囊用白色/浅灰实底 + 状态点表达语义，不用大面积彩色底
      .backgroundColor('#F7FFFFFF')
      .backgroundBlurStyle(BlurStyle.Thick)
      .borderRadius(Theme.rPill)
      // 锁车/成功态加一圈很淡的绿描边，失败/中性态保持灰描边
      .border({ width: 1, color: this.topPillRing ? Theme.ok + '33' : '#14000000' })
      .shadow({ radius: 18, color: '#1F000000', offsetX: 0, offsetY: 6 })
      // 【2026-11-22 08:4x 用户反馈「胶囊被三挖孔挡住」】
      // 这个胶囊是根 Stack 的 Top 对齐子节点，原来只有 margin top 10 → 落在状态栏区域里，
      // Mate 70 Pro+ 的三挖孔正好在那一片。改成按实测状态栏高度下移。
      .margin({ top: this.statusBarH + 10 })
      .scale({ x: this.topPillScale * this.topPillBounce, y: this.topPillScale })
      .opacity(this.topPillOpacity)
      .hitTestBehavior(HitTestMode.None)
    }
  }

  /** 页签图标（系统 Symbol） */
  /** 导航高亮：0..2 直接对 curTab；3=美式只跳页不高亮；4=调试对应 curTab 3 */
  /** keyID 太长会把 '· ver=N' 顶到下一行，列表里只显示首尾 */
  private keyShort(): string {
    const kd = this.keyData;
    if (!kd || !kd.keyID) {
      return this.keyInfo;
    }
    const id = kd.keyID;
    const mid = id.length > 20 ? id.substring(0, 10) + '…' + id.substring(id.length - 6) : id;
    return 'keyID=' + mid + ' · ver=' + kd.keyVersion;
  }

  private tabOn(i: number): boolean {
    if (i < 3) {
      return this.curTab === i;
    }
    if (i === 4) {
      return this.curTab === 3;
    }
    return false;
  }

  private tabIcon(i: number): Resource {
    if (i === 0) {
      return $r('sys.symbol.car');
    }
    if (i === 1) {
      return $r('sys.symbol.speed_100percent');
    }
    if (i === 2) {
      return $r('sys.symbol.car_key');
    }
    if (i === 3) {
      return $r('sys.symbol.car_side_rear');
    }
    return $r('sys.symbol.code_square');
  }

  /**
   * 悬浮胶囊导航栏（对齐鸿蒙应用市场的底部样式）
   *   · 不贴底整条，而是左右留 16、底部留 10 的圆角胶囊
   *   · 半透明底 + 背景模糊，滚动内容从下面透过去
   *   · 选中品牌色、未选二级文字色
   */
  @Builder
  floatTabBar() {
    // 【2026-11-22 08:1x 用户要求「把导航栏的光影效果移植过来」】
    // HoKit 用的是 HDS 的 systemMaterialEffect（IMMERSIVE 材质），开源鸿蒙里没有这个库，
    // 按它的视觉效果拆成四层自己实现：
    //   ① 底：backgroundEffect —— 模糊 + 提饱和 + 提亮（= 沉浸材质的"透光"）
    //   ② 边：0.5 描边高光，暗色用白 15%、亮色用白 100%（= 玻璃边缘反光）
    //   ③ 顶：上半部白→透明渐变（= 材质表面的高光带）
    //   ④ 底：内容区到栏下的渐隐遮罩（= HDS 的 gradientMask，内容不会硬切在栏边）
    Stack({ alignContent: Alignment.Bottom }) {
      // ④ 渐隐：内容滚到胶囊后面时淡出，不出现一条硬边
      Column()
        .width('100%')
        .height(118)
        .linearGradient({
          angle: 180,
          colors: [
            [Theme.withAlpha(Theme.bg, 0), 0],
            [Theme.withAlpha(Theme.bg, 0.72), 0.45],
            [Theme.bg, 1]
          ]
        })
        .hitTestBehavior(HitTestMode.None)

      // ①②③ 胶囊本体
      Stack({ alignContent: Alignment.Top }) {
        Row() {
          ForEach([0, 1, 2, 3, 4], (i: number) => {
            Column({ space: 2 }) {
              SymbolGlyph(this.tabIcon(i))
                .fontSize(24)
                .fontColor([this.tabOn(i) ? Theme.brand : Theme.text2])
              Text(['车控', '车况', '钥匙', '美式', '调试'][i])
                .fontSize(10)
                .maxFontScale(1.15)
                .fontColor(this.tabOn(i) ? Theme.brand : Theme.text2)
                .fontWeight(this.tabOn(i) ? FontWeight.Medium : FontWeight.Normal)
            }
            .layoutWeight(1)
            .height(48)
            .justifyContent(FlexAlign.Center)
            .backgroundColor(this.tabOn(i) ? (Theme.isDark() ? '#1FFFFFFF' : '#0F000000') : '#00000000')
            .borderRadius(18)
            .margin({ left: 3, right: 3 })
            .hoverEffect(HoverEffect.Auto).onClick(() => {
              if (i === 3) {
                router.pushUrl({ url: 'pages/Qiankun' });   // 美式：网页容器，独立页
              } else {
                this.curTab = i === 4 ? 3 : i;
              }
            })
          }, (i: number) => 'tab' + i)
        }
        .height(58)
        .padding({ left: 6, right: 6, top: 4, bottom: 4 })
        // ① 系统材质底：改用 ArkUI 的 backgroundBlurStyle（API 11+ 的组件级材质，
        //    也就是 HDS 的 systemMaterialEffect 在系统内部最终走的那条路），
        //    再叠一层半透明底色 —— 即使模糊在某些机型上不生效，底色也一定看得见。
        .backgroundBlurStyle(BlurStyle.COMPONENT_ULTRA_THICK, {
          colorMode: ThemeColorMode.SYSTEM,
          adaptiveColor: AdaptiveColor.AVERAGE,
          scale: 1.0
        })
        .backgroundColor(Theme.isDark()
          ? Theme.withAlpha('#1C1C1E', 0.55)
          : Theme.withAlpha('#FFFFFF', 0.45))
        .borderRadius(29)
        // ② 玻璃边缘高光
        .border({
          width: 0.5,
          color: Theme.isDark() ? Theme.withAlpha('#FFFFFF', 0.16) : Theme.withAlpha('#FFFFFF', 0.95)
        })

        // ③ 顶部高光带（只覆盖上半部，下半部保持通透）
        Column()
          .width('100%')
          .height(29)
          .linearGradient({
            angle: 180,
            colors: [
              [Theme.withAlpha('#FFFFFF', Theme.isDark() ? 0.14 : 0.55), 0],
              [Theme.withAlpha('#FFFFFF', 0), 1]
            ]
          })
          .borderRadius({ topLeft: 29, topRight: 29, bottomLeft: 0, bottomRight: 0 })
          .hitTestBehavior(HitTestMode.None)
      }
      .margin({ left: 16, right: 16, bottom: 10 })
      .borderRadius(29)
      // 柔和大阴影：越往下越淡，模拟材质浮起
      // 单个柔和阴影（ArkUI 的 shadow 连写会互相覆盖，别写两层）
      .shadow({ radius: 26, color: Theme.withAlpha('#000000', 0.22), offsetX: 0, offsetY: 8 })
    }
    .width('100%')
    .height(118)
  }

  /** 卡片标题行 */
  /** 卡片式入口：图标 + 标题 + 说明，两列并排 */
  @Builder
  entryTile(icon: string, title: string, sub: string, tap: () => void) {
    Column({ space: 6 }) {
      Row() {
        Text(icon)
          .fontSize(15)
          .fontColor(Theme.brand)
          .width(34).height(34)
          .textAlign(TextAlign.Center)
          .backgroundColor(Theme.brandLight)
          .borderRadius(10)
        Blank()
        Text('›').fontSize(16).fontColor(Theme.text3)
      }
      .width('100%')

      Text(title)
        .fontSize(Theme.fsSection)
        .fontWeight(FontWeight.Medium)
        .fontColor(Theme.text1)
        .width('100%')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(sub)
        .fontSize(10)
        .fontColor(Theme.text3)
        .width('100%')
        .maxLines(2)
        .height(26)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .alignItems(HorizontalAlign.Start)
    .layoutWeight(1)
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .backgroundColor(Theme.card)
    .borderRadius(Theme.rCard)
    .shadow({ radius: 12, color: '#0D000000', offsetX: 0, offsetY: 2 })
    .hoverEffect(HoverEffect.Auto)
    .onClick(tap)
  }

  @Builder
  cardTitle($$: TitleParam) {
    // 【b5838】★ 原来写成 cardTitle(title: string, right: string) 这种"按值传递"，
    // ArkUI 的 @Builder 按值传参不会随状态变化重绘 → 开关明明打开着，标题右边还写着「已关闭」。
    // 改成单个对象参数（$$ 按引用传递），状态一变标题就跟着变。
    Row() {
      Text($$.title)
        .fontSize(Theme.fsSection)
        .fontWeight(FontWeight.Medium)
        .fontColor(Theme.text1)
        .layoutWeight(1)
      if ($$.right.length > 0) {
        Text($$.right)
          .fontSize(Theme.fsSub)
          .fontColor(Theme.text3)
      }
    }
    .width('100%')
  }

  /** 数据行：左标签 右数值 */
  @Builder
  dataRow($$: RowParam) {
    Row() {
      Text($$.label)
        .fontSize(Theme.fsBody)
        .fontColor(Theme.text2)
      if ($$.pulse === true) {
        // 【2026-10-31 14:1x】充电中：⚡ 跟着真实充电状态脉动
        AnimIcon({ icon: $r('app.media.ve_ic_charging'), mode: 'pulse', active: this.chargingOn, iconSize: 15 })
          .margin({ left: 5 })
      }
      Blank()
      Text($$.value)
        .fontSize(Theme.fsBody)
        .fontColor($$.warn ? Theme.danger : (($$.pulse === true && this.chargingOn) ? Theme.brand : Theme.text1))
        .textAlign(TextAlign.End)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
    }
    .width('100%')
    .height(Theme.dataRowH)
  }

  /** 车辆图上的数据格 */

  /** 胎压是否偏低（< 2.0 bar 认为偏低；数据缺失不告警） */
  private tireLow(v: string): boolean {
    const n = parseFloat(v);
    return !isNaN(n) && n > 0 && n < 2.0;
  }

  /** 轮胎角标（绝对定位在车轮附近） */
  @Builder
  tireChip($$: ChipParam) {
    Column({ space: 1 }) {
      // 【2026-10-31 14:0x】胎压偏低时数值旁边闪红点，跟真实胎压联动
      Row({ space: 3 }) {
        Text($$.value === '—' ? '—' : $$.value)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.tireLow($$.value) ? Theme.dangerText : ($$.value === '—' ? Theme.text3 : Theme.text1))
          .maxLines(1)
        BlinkDot({ show: this.tireLow($$.value), dotSize: 6 })
      }
      .alignItems(VerticalAlign.Center)
      Text($$.label)
        .fontSize(9)
        .fontColor(Theme.text3)
    }
    .padding({ left: 8, right: 8, top: 4, bottom: 4 })
    .backgroundColor(this.tireLow($$.value) ? Theme.dangerBg : ($$.value === '—' ? Theme.bg : Theme.brandLight))
    .borderRadius(9)
  }

  /**
   * 【2026-10-31 19:2x 用户要求「这个界面的图标也要改」】
   * 车控页图标统一规则：
   *   打开类 → 品牌蓝   关闭类 → 深灰   危险/会动 → 橙色   当前真实状态 → 蓝底高亮
   * 有鸿蒙官方符号的直接用 SymbolGlyph（描边风格一致、颜色可随状态变），
   * 没有对应符号的继续用原来的 ve_ic_* 图（不硬换，避免出现空白图标）。
   */
  @Builder
  cmdIconView($$: IconParam) {
    // ★ 原来是 cmdIconView(android, px, on) 按值传递：on 来自 cmdStateActive()，
    // 状态变了图标颜色不会刷新（跟 cardTitle 同一类 bug）。改成 $$ 按引用。
    // 注意：@Builder 里不能声明 const/let，所有条件都内联（这条以前踩过）
    if ($$.android === 'DOOR_UNLOCK' || $$.android === 'LOCK_OPEN') {
      SymbolGlyph($r('sys.symbol.lock_open')).fontSize($$.px).fontColor([$$.on ? Theme.brandDark : Theme.text2])
    } else if ($$.android === 'DOOR_LOCK' || $$.android === 'LOCK_CLOSE') {
      SymbolGlyph($r('sys.symbol.lock')).fontSize($$.px).fontColor([$$.on ? Theme.brandDark : Theme.text2])
    } else if ($$.android === 'TRUNK_UNLOCK' || $$.android === 'TRUNK_OPEN') {
      SymbolGlyph($r('sys.symbol.car_side_rear_open_1')).fontSize($$.px).fontColor([$$.on ? Theme.brandDark : Theme.text2])
    } else if ($$.android === 'TRUNK_LOCK' || $$.android === 'TRUNK_CLOSE') {
      SymbolGlyph($r('sys.symbol.car_side_rear')).fontSize($$.px).fontColor([$$.on ? Theme.brandDark : Theme.text2])
    } else if ($$.android === 'START') {
      SymbolGlyph($r('sys.symbol.car_key')).fontSize($$.px).fontColor([$$.on ? Theme.brandDark : Theme.text2])
    } else {
      Image(cmdIcon($$.android))
        .width($$.px)
        .height($$.px)
        .objectFit(ImageFit.Contain)
    }
  }

  /** 车辆状态大字指标 */
  @Builder
  metricCell($$: MetricParam) {
    Column({ space: 4 }) {
        if ($$.icon !== undefined) {
          // 【2026-10-31 14:0x】图标改成会动的：车速>0 转、充电中呼吸、低电量闪
          AnimIcon({ icon: $$.icon, mode: $$.anim, active: $$.on, iconSize: 26 })
        }
      Row({ space: 2 }) {
        Text($$.value)
          .fontSize(21)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.text1)
          .maxLines(1)
        if ($$.unit.length > 0) {
          Text($$.unit)
            .fontSize(11)
            .fontColor(Theme.text3)
            .margin({ bottom: 2 })
        }
      }
      .alignItems(VerticalAlign.Bottom)
      Text($$.label)
        .fontSize(Theme.fsTag)
        .fontColor(Theme.text3)
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
    // 【2026-11-22 08:0x】三档灰阶：卡片(card) → 卡内块(card2)，代替竖线分隔
    .padding({ left: Theme.sp3, right: Theme.sp3, top: 10, bottom: 10 })
    .backgroundColor(Theme.card2)
    .borderRadius(Theme.rBox)
  }

  /** 白底数据格 */

  /** 分隔线 */
  /**
   * 「常用」云端按键面板
   *   · 展示态：按 大/中/小 三档自适应排列（L 占整行、M 半行、S 三分一行）
   *   · 编辑态：大中小切换、上移下移、删除，下方点按键加入
   */
  @Builder
  favPanel() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text('常用 · ' + this.favArr.length + ' 个')
          .fontSize(Theme.fsSub)
          .fontColor(Theme.text2)
          .layoutWeight(1)
        Text(this.favEdit ? '完成' : '编辑')
          .fontSize(Theme.fsSub)
          .fontColor(Theme.brand)
          .padding({ left: 12, right: 12, top: 5, bottom: 5 })
          .backgroundColor(Theme.brandLight)
          .borderRadius(Theme.rPill)
          .hoverEffect(HoverEffect.Auto).onClick(() => { this.favEdit = !this.favEdit; })
      }
      .width('100%')

      if (!this.favEdit) {
        // ── 展示态：大中小混排 ──
        if (this.favArr.length === 0) {
          Text('还没有常用按键，点右上「编辑」把常用的加进来')
            .fontSize(Theme.fsTag)
            .fontColor(Theme.text3)
            .width('100%')
            .padding({ top: 6, bottom: 6 })
        }
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
          ForEach(this.favArr, (f: FavCmd) => {
            if (f.s === 'L') {
              Row({ space: 12 }) {
                this.cmdIconView({ android: this.cmdAndroid(f.o), px: this.favIcon(f.s), on: this.cmdStateActive(f.o) })
                Column({ space: 3 }) {
                  Text(this.cmdLabel(f.o, this.cmdName(f.o)))
                    .fontSize(Theme.fsSection)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(Theme.text1)
                    .maxLines(1)
                  Text('云端下发')
                    .fontSize(Theme.fsTag)
                    .fontColor(Theme.text3)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
              }
              .width(this.favW(f.s))
              .height(this.favH(f.s))
              .padding({ left: 16, right: 16 })
              .alignItems(VerticalAlign.Center)
              .backgroundColor(Theme.brandLight)
              .borderRadius(18)
              .margin({ bottom: 10 })
              .opacity(this.busy ? 0.45 : 1)
              .hoverEffect(HoverEffect.Auto).onClick(() => { this.doFav(f.o); })
            } else {
              Column({ space: 6 }) {
                this.cmdIconView({ android: this.cmdAndroid(f.o), px: this.favIcon(f.s), on: this.cmdStateActive(f.o) })
                Text(this.cmdLabel(f.o, this.cmdName(f.o)))
                  .fontSize(this.favFont(f.s))
                  .fontColor(Theme.text2)
                  .textAlign(TextAlign.Center)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .padding({ left: 4, right: 4 })
              }
              .width(this.favW(f.s))
              .height(this.favH(f.s))
              .justifyContent(FlexAlign.Center)
              .alignItems(HorizontalAlign.Center)
              .backgroundColor(this.cmdStateActive(f.o) ? '#C9DBFE' : Theme.fill)
              .borderRadius(14)
              .margin({ bottom: 10 })
              .opacity(this.busy ? 0.45 : 1)
              .hoverEffect(HoverEffect.Auto).onClick(() => { this.doFav(f.o); })
            }
          }, (f: FavCmd) => String(f.o) + f.s)
        }
        .width('100%')
      } else {
        // ── 编辑态：排序 + 尺寸 + 删除 ──
        ForEach(this.favArr, (f: FavCmd) => {
          Row({ space: 6 }) {
            Text(this.cmdLabel(f.o, this.cmdName(f.o)))
              .fontSize(Theme.fsTag)
              .fontColor(Theme.text1)
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })

            ForEach(['L', 'M', 'S'], (sz: string) => {
              Text(sz === 'L' ? '大' : (sz === 'M' ? '中' : '小'))
                .fontSize(Theme.fsTag)
                .fontColor(f.s === sz ? Theme.textOnBrand : Theme.text2)
                .backgroundColor(f.s === sz ? Theme.brand : Theme.fill)
                .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                .borderRadius(Theme.rChip)
                .hoverEffect(HoverEffect.Auto).onClick(() => { this.favSetSize(f.o, sz); })
            }, (sz: string) => 'sz' + sz + String(f.o))

            // 上移 / 下移 / 移除：鸿蒙系统风格细线圆头矢量（不用文字字符）
            Column() {
              SymbolGlyph($r('sys.symbol.arrow_up'))
                .fontSize(Theme.fsSection)
                .fontColor([Theme.text2])
            }
            .width(30).height(30)
            .justifyContent(FlexAlign.Center)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.favMove(f.o, -1); })
            Column() {
              SymbolGlyph($r('sys.symbol.arrow_down'))
                .fontSize(Theme.fsSection)
                .fontColor([Theme.text2])
            }
            .width(30).height(30)
            .justifyContent(FlexAlign.Center)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.favMove(f.o, 1); })
            Column() {
              SymbolGlyph($r('sys.symbol.xmark'))
                .fontSize(Theme.fsSection)
                .fontColor([Theme.danger])
            }
            .width(30).height(30)
            .justifyContent(FlexAlign.Center)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.favToggle(f.o); })
          }
          .width('100%')
          .padding({ top: 6, bottom: 6 })
        }, (f: FavCmd) => 'e' + String(f.o) + f.s)

        Divider().strokeWidth(0.5).color(Theme.line).width('100%')

        Text('点一下加入常用（已加入的再点即移出）')
          .fontSize(Theme.fsTag)
          .fontColor(Theme.text3)
          .width('100%')
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(CLOUD_CMDS, (c: CloudCmd) => {
            Text(this.cmdLabel(c.opr, c.name))
              .fontSize(Theme.fsTag)
              .fontColor(this.favHas(c.opr) ? Theme.brand : Theme.text2)
              .padding({ left: 10, right: 10, top: 6, bottom: 6 })
              .backgroundColor(this.favHas(c.opr) ? Theme.brandLight : Theme.fill)
              .borderRadius(10)
              .margin({ right: 6, bottom: 6 })
              .maxLines(1)
              .hoverEffect(HoverEffect.Auto).onClick(() => { this.favToggle(c.opr); })
          }, (c: CloudCmd) => 'a' + String(c.id) + (this.favHas(c.opr) ? '1' : '0'))
        }
        .width('100%')
      }
    }
    .width('100%')
    .padding(Theme.sp3)
    .backgroundColor(Theme.card)
    .borderRadius(Theme.rCard)
    .margin({ bottom: 10 })
  }

  /** 点常用卡片下发（opr 找不到指令时只记日志，不崩） */
  private doFav(opr: number): void {
    const c = findCmd(opr);
    if (c === null) {
      this.log('[fav] opr ' + opr + ' 不在指令表里，忽略');
      return;
    }
    this.doCloudCmd(c);
  }

  /** opr → 指令原名（找不到就给「未知」） */
  private cmdName(opr: number): string {
    const c = findCmd(opr);
    return c === null ? ('opr ' + opr) : c.name;
  }

  /** opr → 官方图标键（android 名） */
  private cmdAndroid(opr: number): string {
    const c = findCmd(opr);
    return c === null ? '' : c.android;
  }

  /**
   * 阈值行（建连门槛 / 保持门槛 / 抖拍数 / 平滑样本 / 区间上下限）。
   * ★ 参数只放常量（kind / title / hint），数值在 builder 内部用 thText(kind) 读 ——
   *   ArkUI 的 @Builder 参数是按值传的，把 this.thXxx 当参数传会不刷新（这坑踩过）。
   * 【2026-10-31 00:2x 清理】原先是 6 段 29 行复制粘贴，还各带一对没有 onClick 的
   *   +/- 图标（纯摆设，点了没反应）—— 这里收成一个 builder，摆设一起去掉。
   */
  @Builder
  thRow(kind: number, title: string, hint: string) {
    Row({ space: 8 }) {
      Column({ space: 2 }) {
        Text(title)
          .fontSize(Theme.fsBody)
          .fontColor(Theme.text1)
        Text(hint)
          .fontSize(Theme.fsTag)
          .fontColor(Theme.text3)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text(this.thText(kind))
        .fontSize(Theme.fsBody)
        .fontWeight(FontWeight.Medium)
        .fontColor(Theme.brand)
        .width(76)
        .textAlign(TextAlign.End)
    }
    .width('100%')
    .padding({ top: 7, bottom: 7 })
  }

  /** 阈值当前值文案（读状态，所以能跟着调参刷新） */
  private thText(kind: number): string {
    if (kind === 0) {
      return String(this.thUnlock) + ' dBm';
    }
    if (kind === 1) {
      return String(this.thHold) + ' dBm';
    }
    if (kind === 2) {
      return String(this.thTicks) + ' 拍';
    }
    if (kind === 3) {
      return String(this.thSamples) + ' 个';
    }
    if (kind === 6) {
      return String(this.thSend) + ' dBm';
    }
    return '';
  }

  @Builder
  hLine() {
    Divider()
      .strokeWidth(0.5)
      .color(Theme.line)
      .width('100%')
  }

  // ═══════════════════════ 首页概览卡（续航 / 定位）═══════════════════════
  @Builder
  homeOverview() {
    Column({ space: 14 }) {
      // 纯电续航 + 电量圆环
      Row() {
        Column({ space: 2 }) {
          Text('纯电续航')
            .fontSize(Theme.fsSub)
            .fontColor(Theme.text3)
          Row({ space: 4 }) {
            Text(this.rangeEv.length > 0 ? this.rangeEv : '—')
              .fontSize(46)
              .fontWeight(FontWeight.Bold)
              .fontColor(Theme.text1)
              .maxLines(1)
            Text('km')
              .fontSize(Theme.fsSub)
              .fontColor(Theme.text3)
              .margin({ bottom: 8 })
          }
          .alignItems(VerticalAlign.Bottom)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Stack({ alignContent: Alignment.Center }) {
          Progress({
            value: this.socPct < 0 ? 0 : (this.socPct > 100 ? 100 : this.socPct),
            total: 100,
            type: ProgressType.Ring
          })
            .width(92)
            .height(92)
            .style({ strokeWidth: 7, enableSmoothEffect: true })
            .color(this.socColor())
            .backgroundColor(Theme.track)
          Column({ space: 0 }) {
            Text(this.socPct >= 0 ? (Math.round(this.socPct) + '%') : '—')
              .fontSize(21)
              .fontWeight(FontWeight.Bold)
              .fontColor(Theme.text1)
            Text('电量')
              .fontSize(Theme.fsTag)
              .fontColor(Theme.text3)
          }
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      // 燃油续航 + 油量进度条
      Column({ space: 7 }) {
        Row() {
          Column({ space: 2 }) {
            Text('燃油续航')
              .fontSize(Theme.fsSub)
              .fontColor(Theme.text3)
            Row({ space: 4 }) {
              Text(this.rangeOil.length > 0 ? this.rangeOil : '—')
                .fontSize(28)
                .fontWeight(FontWeight.Bold)
                .fontColor(Theme.text1)
                .maxLines(1)
              Text('km')
                .fontSize(Theme.fsTag)
                .fontColor(Theme.text3)
                .margin({ bottom: 4 })
            }
            .alignItems(VerticalAlign.Bottom)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Text(this.fuelPct >= 0 ? ('油量 ' + this.fuelPct + '%') : '油量 —')
            .fontSize(Theme.fsSub)
            .fontColor(this.fuelPct >= 0 && this.fuelPct < 15 ? Theme.warnText : Theme.text2)
        }
        .width('100%')
        .alignItems(VerticalAlign.Bottom)

        Stack({ alignContent: Alignment.Start }) {
          Row()
            .width('100%')
            .height(5)
            .backgroundColor(Theme.track)
            .borderRadius(3)
          Row()
            .width((this.fuelPct < 0 ? 0 : (this.fuelPct > 100 ? 100 : this.fuelPct)) + '%')
            .height(5)
            .backgroundColor(this.fuelPct >= 0 && this.fuelPct < 15 ? Theme.warn : Theme.brand)
            .borderRadius(3)
        }
        .width('100%')
        .height(5)
      }
      .width('100%')

      if (this.chargingOn) {
        Row({ space: 6 }) {
          SymbolGlyph($r('sys.symbol.bolt'))
            .fontSize(14)
            .fontColor([Theme.ok])
          Text('充电中')
            .fontSize(Theme.fsSub)
            .fontWeight(FontWeight.Medium)
            .fontColor(Theme.ok)
          if (this.chgPower.length > 0) {
            Text(this.chgPower + ' kW')
              .fontSize(Theme.fsSub)
              .fontColor(Theme.text1)
          }
          if (this.chgRemainText.length > 0) {
            Text(this.chgRemainText)
              .fontSize(Theme.fsTag)
              .fontColor(Theme.text3)
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
        .width('100%')
      }

      this.hLine()

      // 驻车位置
      Row() {
        Column({ space: 3 }) {
          Text('驻车位置')
            .fontSize(Theme.fsTag)
            .fontColor(Theme.text3)
          Text(this.locAddrText())
            .fontSize(Theme.fsBody)
            .fontColor(Theme.text1)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ right: 10 })

        Row({ space: 1 }) {
          Text('导航')
            .fontSize(Theme.fsSub)
            .fontColor(Theme.text2)
          SymbolGlyph($r('sys.symbol.chevron_right'))
            .fontSize(12)
            .fontColor([Theme.text3])
        }
        .padding({ left: 10, right: 6, top: 6, bottom: 6 })
        .backgroundColor(Theme.fill)
        .borderRadius(Theme.rPill)
        .hoverEffect(HoverEffect.Auto)
        .onClick(() => { this.openCarLocMap(); })
      }
      .width('100%')
    }
    .width('100%')
    .padding(Theme.padCard)
    .backgroundColor(Theme.card)
    .borderRadius(Theme.rCard)
    .shadow({ radius: 12, color: '#0D000000', offsetX: 0, offsetY: 2 })
  }

  // ═══════════════════════ 首页座舱卡 ═══════════════════════
  @Builder
  homeCabinCard() {
    Column({ space: 12 }) {
      Row() {
        Text('座舱')
          .fontSize(Theme.fsSection)
          .fontWeight(FontWeight.Medium)
          .fontColor(Theme.text1)
          .layoutWeight(1)
        if (this.cabinSummary().length > 0) {
          Text(this.cabinSummary())
            .fontSize(Theme.fsSub)
            .fontColor(Theme.text3)
            .maxLines(1)
        }
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(12)
          .fontColor([Theme.text3])
          .margin({ left: 2 })
      }
      .width('100%')
      .hoverEffect(HoverEffect.Auto)
      .onClick(() => { this.openMagicCockpit(); })

      Row({ space: 8 }) {
        CabinTile({
          label: '空调',
          value: this.acTileValue(),
          active: this.acOnShow(),
          onTap: () => { this.openMagicCockpit(); }
        })
        CabinTile({
          label: '除霜',
          value: this.defrostValue(),
          active: this.defrostOn === 1,
          onTap: () => { this.tapQuickCmd(this.defrostOn === 1 ? 33 : 32); }
        })
        CabinTile({
          label: '座椅',
          value: this.seatSummary(),
          active: this.seatActive(),
          onTap: () => { this.openMagicCockpit(); }
        })
      }
      .width('100%')
    }
    .width('100%')
    .padding(Theme.padCard)
    .backgroundColor(Theme.card)
    .borderRadius(Theme.rCard)
    .shadow({ radius: 12, color: '#0D000000', offsetX: 0, offsetY: 2 })
  }

  // ═══════════════════════ 首页车辆详情卡（胎压 / 胎温）═══════════════════════
  @Builder
  tireCell($$: TireHomeParam) {
    Column({ space: 2 }) {
      Text($$.label)
        .fontSize(Theme.fsTag)
        .fontColor(Theme.text3)
      Row({ space: 3 }) {
        Text($$.value)
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor($$.low ? Theme.dangerText : ($$.value === '—' ? Theme.text3 : Theme.text1))
        if ($$.value !== '—') {
          Text('bar')
            .fontSize(10)
            .fontColor(Theme.text3)
            .margin({ bottom: 2 })
        }
      }
      .alignItems(VerticalAlign.Bottom)
      if ($$.temp.length > 0) {
        Text($$.temp)
          .fontSize(Theme.fsTag)
          .fontColor(Theme.text3)
      }
    }
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  homeDetailCard() {
    Column({ space: 10 }) {
      Row() {
        Text('车辆详情')
          .fontSize(Theme.fsSection)
          .fontWeight(FontWeight.Medium)
          .fontColor(Theme.text1)
          .layoutWeight(1)
        Row({ space: 1 }) {
          Text('车况')
            .fontSize(Theme.fsSub)
            .fontColor(Theme.text3)
          SymbolGlyph($r('sys.symbol.chevron_right'))
            .fontSize(12)
            .fontColor([Theme.text3])
        }
        .padding({ left: 8, top: 4, bottom: 4 })
        .hoverEffect(HoverEffect.Auto)
        .onClick(() => { this.curTab = 1; })
      }
      .width('100%')

      Row() {
        Column({ space: 24 }) {
          this.tireCell({ label: '左前', value: this.tireVal(0), temp: this.tireTempText(0),
            low: this.tireLow(this.tires[0]) })
          this.tireCell({ label: '左后', value: this.tireVal(2), temp: this.tireTempText(2),
            low: this.tireLow(this.tires[2]) })
        }
        .width('26%')
        .alignItems(HorizontalAlign.Start)

        Stack({ alignContent: Alignment.Center }) {
          Image($r('app.media.nl_car_top_light'))
            .width('100%')
            .height(150)
            .objectFit(ImageFit.Contain)
        }
        .layoutWeight(1)
        .height(160)

        Column({ space: 24 }) {
          this.tireCell({ label: '右前', value: this.tireVal(1), temp: this.tireTempText(1),
            low: this.tireLow(this.tires[1]) })
          this.tireCell({ label: '右后', value: this.tireVal(3), temp: this.tireTempText(3),
            low: this.tireLow(this.tires[3]) })
        }
        .width('26%')
        .alignItems(HorizontalAlign.End)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding(Theme.padCard)
    .backgroundColor(Theme.card)
    .borderRadius(Theme.rCard)
    .shadow({ radius: 12, color: '#0D000000', offsetX: 0, offsetY: 2 })
  }

  // ═══════════════════════ 车控 ═══════════════════════
  @Builder
  controlTab() {
    Scroll() {
      Column({ space: Theme.gapCard }) {

        // ── 首页概览（续航 / 电量 / 油量 / 驻车位置）──
        this.homeOverview()

        // ── 最近一条指令的结果 ──
        if (this.lastCmd.length > 0) {
          Row({ space: 8 }) {
            Circle()
              .width(7)
              .height(7)
              .fill(this.lastCmdOk ? Theme.ok : Theme.warn)
            Text(this.lastCmd)
              .fontSize(Theme.fsSub)
              .fontColor(this.lastCmdOk ? Theme.okText : Theme.warnText)
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 9, bottom: 9 })
          .backgroundColor(this.lastCmdOk ? Theme.okBg : Theme.warnBg)
          .borderRadius(Theme.rBox)
          .hoverEffect(HoverEffect.Auto).onClick(() => {
            // 点一下立刻收起（不想等的可以直接点掉）
            this.lastCmd = '';
          })
        }

        // ── 远程车控（快捷 4 格 + 展开全部 71 条）──
        Column({ space: 12 }) {
          Row() {
            Text('远程车控')
              .fontSize(Theme.fsSection)
              .fontWeight(FontWeight.Medium)
              .fontColor(Theme.text1)
              .layoutWeight(1)
            Row({ space: 1 }) {
              Text(this.cmdAllOpen ? '收起' : '全部')
                .fontSize(Theme.fsSub)
                .fontColor(Theme.text3)
              SymbolGlyph(this.cmdAllOpen ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
                .fontSize(12)
                .fontColor([Theme.text3])
            }
            .padding({ left: 8, top: 4, bottom: 4 })
            .hoverEffect(HoverEffect.Auto)
            .onClick(() => { this.cmdAllOpen = !this.cmdAllOpen; })
          }
          .width('100%')

          // 四个快捷动作：按当前车况换文案（锁着 = 解锁 / 充着 = 停止充电 …）
          Row({ space: 8 }) {
            CtrlTile({
              icon: this.lockEffOpen() ? 'lock_open' : 'lock',
              title: this.lockEffOpen() ? '闭锁车门' : '解锁车门',
              sub: this.lockSubText(),
              active: this.lockKnown && this.lockEffOpen(),
              onTap: () => { this.tapQuickCmd(this.lockEffOpen() ? 2 : 1); }
            })
            CtrlTile({
              icon: 'power',
              title: '上电启动',
              sub: '远程上电',
              active: false,
              onTap: () => { this.tapQuickCmd(47); }
            })
            CtrlTile({
              icon: 'bolt',
              title: this.chargingOn ? '停止充电' : '开始充电',
              sub: this.chargingOn ? '充电中' : '未充电',
              active: this.chargingOn,
              onTap: () => { this.tapQuickCmd(this.chargingOn ? 37 : 36); }
            })
            CtrlTile({
              icon: this.trunkOpen ? 'trunk_open' : 'trunk',
              title: this.trunkOpen ? '关闭尾门' : '打开尾门',
              sub: this.trunkSubText(),
              active: this.trunkOpen,
              onTap: () => { this.tapQuickCmd(this.trunkOpen ? 11 : 10); }
            })
          }
          .width('100%')

          // 非默认通道（仅云端 / 仅蓝牙）折起后要留一句提示，否则用户不知道快捷格为什么发不出去
          if (!this.cmdAllOpen && (!this.cloudCmdOn || !this.bleFirstOn)) {
            Text('车控通道：' + (!this.cloudCmdOn ? '仅蓝牙' : '仅云端') + ' · 点「全部」切换')
              .fontSize(Theme.fsTag)
              .fontColor(Theme.warnText)
              .width('100%')
          }

          if (this.cmdAllOpen) {
          // ★【2026-10-30 00:3x】原来「用云端下发」+「蓝牙优先」两个开关表达三种状态，
          // 看着像重复功能（用户直接问了）。合并成一个三档选择，一档一句话：
          //   自动   蓝牙已连就先走蓝牙，失败改云端（官方同样策略）
          //   云端   只用云端，需联网
          //   蓝牙   只用蓝牙，需在车边
          Row({ space: 8 }) {
            this.chanChip('自动')
            this.chanChip('云端')
            this.chanChip('蓝牙')
            // 【2026-10-31 11:0x】直进直出：和上面三档同款样式，点它先确认再进页面
            Text('直进直出')
              .fontSize(Theme.fsBody)
              .fontColor(Theme.textOnBrand)
              .backgroundColor(Theme.warn)
              .padding({ left: 18, right: 18, top: 8, bottom: 8 })
              .borderRadius(Theme.rPill)
              .hoverEffect(HoverEffect.Auto).onClick(() => { this.confirmEnterPark(); })
          }
          .width('100%')
          .padding({ top: 2, bottom: 6 })

          // 【2026-10-31 12:4x】实验组提示：这些指令官方本车没开放，别让用户以为是 App 坏了
          if (this.cmdGroup === '实验') {
            Text('这些功能官方 App 在本车没有开放（远程车控编辑器里只有九项），点了可能没反应 —— 留着供摸索。')
              .fontSize(Theme.fsTag)
              .fontColor(Theme.warnText)
              .width('100%')
              .padding({ left: 2, bottom: 6 })
          }

          Text(this.chanHint())
            .fontSize(Theme.fsTag)
            .fontColor(Theme.text3)
            .width('100%')
            .padding({ left: 2, bottom: 6 })

          if (this.cloudCmdOn) {
          // ══ 云端版面：71 条，按分组 ══
          Scroll() {
            Row({ space: 8 }) {
              ForEach(CLOUD_GROUPS, (g: string) => {
                Text(g)
                  .fontSize(Theme.fsBody)
                  .fontColor(this.cmdGroup === g ? Theme.textOnBrand : Theme.text2)
                  .backgroundColor(this.cmdGroup === g ? Theme.brand : Theme.fill)
                  .padding({ left: 14, right: 14, top: 7, bottom: 7 })
                  .borderRadius(Theme.rPill)
                  .hoverEffect(HoverEffect.Auto).onClick(() => { this.cmdGroup = g; })
              }, (g: string) => g)
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')
            if (this.cmdGroup === '常用') {
              this.favPanel()
            }

            Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
              ForEach(this.cmdGroup === '常用' ? [] : cmdsOfGroup(this.cmdGroup), (c: CloudCmd) => {
                Column({ space: 6 }) {
                  this.cmdIconView({ android: c.android, px: 34, on: this.cmdStateActive(c.opr) })
                  Text(this.cmdLabel(c.opr, c.name))
                    .fontSize(Theme.fsTag)
                    .fontColor(Theme.text2)
                    .textAlign(TextAlign.Center)
                    .maxLines(2)
                    .padding({ left: 2, right: 2 })
                }
                .width('31.5%')
                .height(86)
                .justifyContent(FlexAlign.Center)
                .alignItems(HorizontalAlign.Center)
                // 【2026-10-31 13:0x】按当前车辆状态高亮：看图标就知道现在是开还是关
                .backgroundColor(this.cmdStateActive(c.opr) ? '#1F0AA06E' : Theme.fill)
                .border({ width: this.cmdStateActive(c.opr) ? 1.5 : 0, color: Theme.ok })
                .borderRadius(14)
                .margin({ bottom: 10 })
                // 【2026-10-25 21:1x】没实测过的指令标灰：以前点了没反应，看着像 App 坏了
                .opacity(this.busy ? 0.45 : (c.name.indexOf('待确认') >= 0 || c.name.indexOf('无反应') >= 0 ? 0.55 : 1))
                .hoverEffect(HoverEffect.Auto).onClick(() => { this.doCloudCmd(c); })
              }, (c: CloudCmd) => String(c.id))
            }
            .width('100%')

          Text('云端下发 · 人在外地也能用')
            .fontSize(Theme.fsTag)
            .fontColor(Theme.text3)
            .width('100%')
          } else {
          // ══ 蓝牙版面：只放已实测能用的动作；解锁/闭锁各占半行最醒目 ══
          Row({ space: 10 }) {
            ForEach(NEAR_MAIN, (n: NearCmdDef) => {
              Column({ space: 10 }) {
                this.cmdIconView({ android: n.icon, px: 56, on: false })
                Text(n.label)
                  .fontSize(Theme.fsBody)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Theme.text1)
                  .textAlign(TextAlign.Center)
                  .maxLines(1)
              }
              .layoutWeight(1)
              .height(132)
              .justifyContent(FlexAlign.Center)
              .alignItems(HorizontalAlign.Center)
              .backgroundColor(Theme.fill)
              .borderRadius(18)
              .opacity(this.busy ? 0.45 : 1)
              .hoverEffect(HoverEffect.Auto).onClick(() => { this.doNear(n.opr, n.label); })
            }, (n: NearCmdDef) => 'main' + n.opr)
          }
          .width('100%')

          Row({ space: 10 }) {
            ForEach(NEAR_TRUNK, (n: NearCmdDef) => {
              Column({ space: 5 }) {
                this.cmdIconView({ android: n.icon, px: 26, on: false })
                Text(n.label)
                  .fontSize(Theme.fsTag)
                  .fontColor(Theme.text2)
                  .textAlign(TextAlign.Center)
                  .maxLines(1)
              }
              .layoutWeight(1)
              .height(68)
              .justifyContent(FlexAlign.Center)
              .alignItems(HorizontalAlign.Center)
              .backgroundColor(Theme.fill)
              .borderRadius(14)
              .opacity(this.busy ? 0.45 : 1)
              .hoverEffect(HoverEffect.Auto).onClick(() => { this.doNear(n.opr, n.label); })
            }, (n: NearCmdDef) => 'trunk' + n.opr)
          }
          .width('100%')
          .margin({ top: 10 })

          Text('蓝牙直连 · 人车 5 米内 · 不耗流量（只列已实测可用）')
            .fontSize(Theme.fsTag)
            .fontColor(Theme.text3)
            .width('100%')
          }
          }
        }
        .width('100%')
        .padding(Theme.padCard)
        .backgroundColor(Theme.card)
        .borderRadius(Theme.rCard)
        .shadow({ radius: 12, color: '#0D000000', offsetX: 0, offsetY: 2 })

        // ── 座舱 ──
        this.homeCabinCard()

        // ── 车辆详情（胎压 / 胎温）──
        this.homeDetailCard()

        // ── 自动解锁与保活 ──
        Column({ space: 0 }) {
          this.cardTitle({ title: '自动解锁与保活', right: this.unlockOn ? '已开启' : '已关闭' })
          this.hLine()
          Row() {
            Column({ space: 2 }) {
              Text('接近自动解锁')
                .fontSize(Theme.fsBody)
                .fontColor(Theme.text1)
              Text('走近自动开锁（纯蓝牙）')
                .fontSize(Theme.fsTag)
                .fontColor(Theme.text3)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.unlockOn })
              .selectedColor(Theme.brand)
              .onChange((v: boolean) => {
                this.unlockOn = v;
                Store.setStr('autoUnlock', v ? '1' : '0');
                this.toggleUnlock(v);
              })
          }
          .width('100%')
          .constraintSize({ minHeight: 60 })

          this.hLine()

          Row() {
            Column({ space: 2 }) {
              Text('云端兜底解锁')
                .fontSize(Theme.fsBody)
                .fontColor(Theme.text1)
              Text('蓝牙 8 秒无响应才补一次，2 分钟内不重复（默认关）')
                .fontSize(Theme.fsTag)
                .fontColor(Theme.text3)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.cloudFallback })
              .selectedColor(Theme.brand)
              .onChange((v: boolean) => {
                this.cloudFallback = v;
                Store.setStr('cloudFallback2', v ? '1' : '0');
                this.log('[cfg] 云端兜底解锁=' + (v ? '开' : '关'));
              })
          }
          .width('100%')
          .constraintSize({ minHeight: 60 })

          this.hLine()

          Row() {
            Column({ space: 2 }) {
              Text('车边重连')
                .fontSize(Theme.fsBody)
                .fontColor(Theme.text1)
              Text('车边 6 秒没解锁 → 断开重连，最多 2 次（间隔 15 秒，默认关）')
                .fontSize(Theme.fsTag)
                .fontColor(Theme.text3)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.nearReconnectOn })
              .selectedColor(Theme.brand)
              .onChange((v: boolean) => {
                this.nearReconnectOn = v;
                Store.setStr('nearReconnect', v ? '1' : '0');
                this.log('[log] 车边解锁重连 ' + (v ? '开' : '关'));
                this.toast(v ? '车边解锁重连已开启' : '已关闭车边解锁重连');
              })
          }
          .width('100%')
          .constraintSize({ minHeight: 60 })

          this.hLine()

          Row() {
            Column({ space: 2 }) {
              Text('后台保活')
                .fontSize(Theme.fsBody)
                .fontColor(Theme.text1)
              Text(this.keepAliveWarn.length > 0 ? ('⚠ ' + this.keepAliveWarn) : '长时任务运行正常')
                .fontSize(Theme.fsTag)
                .fontColor(this.keepAliveWarn.length > 0 ? Theme.danger : Theme.text3)
                .maxLines(2)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Button('保活检查')
              .height(32)
              .fontSize(Theme.fsSub)
              .fontColor(Theme.brand)
              .backgroundColor(Theme.brandLight)
              .borderRadius(Theme.rCard)
              .hoverEffect(HoverEffect.Auto).onClick(() => {
                this.checkKeepAlive(false).catch((e: Error) => this.toast('检查失败: ' + e.message));
                this.toast('正在检查…');
              })
          }
          .width('100%')
          .height(64)
          .hoverEffect(HoverEffect.Auto).onClick(() => {
            if (this.keepAliveWarn.length > 0) {
              this.openBatterySettings().catch((e: Error) => this.toast('跳转失败: ' + e.message));
            }
          })

          this.hLine()

          Row() {
            Text('蓝牙状态')
              .fontSize(Theme.fsBody)
              .fontColor(Theme.text2)
            Blank()
            Text(this.unlockState + (this.unlockRssi !== 0 ? '  ' + this.unlockRssi + ' dBm' : ''))
              .fontSize(Theme.fsSub)
              .fontColor(Theme.text1)
          }
          .width('100%')
          .height(44)

          Row() {
            Text('目标车')
              .fontSize(Theme.fsBody)
              .fontColor(Theme.text2)
            Blank()
            Text(this.unlockDev.length > 0 ? this.unlockDev : '未发现')
              .fontSize(Theme.fsSub)
              .fontColor(Theme.text1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
              .textAlign(TextAlign.End)
          }
          .width('100%')
          .height(44)
        }
        .width('100%')
        .padding({ left: Theme.padCard, right: Theme.padCard, top: 6, bottom: 6 })
        .backgroundColor(Theme.card)
        .borderRadius(Theme.rCard)
        .shadow({ radius: 12, color: '#0D000000', offsetX: 0, offsetY: 2 })

        // ── 蓝牙设备 ──
        Column({ space: 10 }) {
          Row() {
            Text('附近的蓝牙设备')
              .fontSize(Theme.fsSection)
              .fontWeight(FontWeight.Medium)
              .fontColor(Theme.text1)
              .layoutWeight(1)
            Button('扫描')
              .height(32)
              .fontSize(Theme.fsSub)
              .fontColor(Theme.brand)
              .backgroundColor(Theme.brandLight)
              .borderRadius(Theme.rCard)
              .hoverEffect(HoverEffect.Auto).onClick(() => { this.doScan(); })
          }
          .width('100%')

          if (this.devices.length === 0) {
            Text('点「扫描」搜索附近的车辆')
              .fontSize(Theme.fsSub)
              .fontColor(Theme.text3)
              .width('100%')
              .padding({ top: 6, bottom: 6 })
          } else {
            List({ space: 0 }) {
              ForEach(this.devices, (d: ScannedDevice) => {
                ListItem() {
                  Row() {
                    Column({ space: 2 }) {
                      Text(d.name.length > 0 ? d.name : '(无名设备)')
                        .fontSize(Theme.fsBody)
                        .fontColor(Theme.text1)
                      Text(d.deviceId)
                        .fontSize(Theme.fsTag)
                        .fontColor(Theme.text3)
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                    Text(d.rssi + ' dBm')
                      .fontSize(Theme.fsSub)
                      .fontColor(Theme.text2)
                    Button('连接')
                      .height(30)
                      .fontSize(Theme.fsSub)
                      .margin({ left: 10 })
                      .backgroundColor(Theme.brandLight)
                      .fontColor(Theme.brand)
                      .borderRadius(15)
                      .hoverEffect(HoverEffect.Auto).onClick(() => { this.doConnect(d); })
                  }
                  .width('100%')
                  .height(52)
                }
              }, (d: ScannedDevice) => d.deviceId)
            }
            .height(210)
            .width('100%')
            .scrollBar(BarState.Off)
          }
        }
        .width('100%')
        .padding(Theme.padCard)
        .backgroundColor(Theme.card)
        .borderRadius(Theme.rCard)
        .shadow({ radius: 12, color: '#0D000000', offsetX: 0, offsetY: 2 })

        if (this.logs.length > 0) {
          Text('最近：' + this.logs[this.logs.length - 1])
            .fontSize(Theme.fsTag)
            .fontColor(Theme.text3)
            .width('100%')
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .padding({ left: 4 })
        }
      }
      .width('100%')
      .padding({ left: Theme.padPage, right: Theme.padPage, top: 4, bottom: 20 })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  // ═══════════════════════ 车况 ═══════════════════════
  @Builder
  statusTab() {
    Scroll() {
      Column({ space: Theme.gapCard }) {
        // 【2026-10-25 21:2x】车况刷新失败：toast 一闪而过，这里留一条常驻提示 + 重试
        if (this.vehErr.length > 0) {
          Row({ space: 10 }) {
            Text(this.vehErr)
              .fontSize(Theme.fsSub)
              .fontColor(Theme.dangerText)
              .layoutWeight(1)
            Text('重试')
              .fontSize(Theme.fsSub)
              .fontColor(Theme.brand)
              .hoverEffect(HoverEffect.Auto).onClick(() => { this.doVehicle(); })
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 10, bottom: 10 })
          .backgroundColor(Theme.dangerBg)
          .borderRadius(Theme.rCard)
        }

        // ── 车身部件（车辆俯视图 + 两态图标 + 真实状态）【本页第一张卡】──
        // 【2026-10-31 14:1x】开=张开高亮并呼吸，关=合上变暗，车端没报的显示"未上报"，
        // 不猜。车锁/后备箱/空调来自蓝牙 car8 + 云端；车门来自云端 doorCoverStatus；
        // 车窗/天窗云端目前只有原始字段、语义未定 → 保持"未上报"，等原始导出确认。
        Column({ space: 10 }) {
          Row() {
            Text('车身部件')
              .fontSize(Theme.fsSection)
              .fontWeight(FontWeight.Medium)
              .fontColor(Theme.text1)
              .layoutWeight(1)
            Text(this.cabinTemp.length > 0 ? ('车内 ' + this.cabinTemp) : (this.chargingOn ? '充电中' : (this.lockOpen ? '已解锁' : '已闭锁')))
              .fontSize(Theme.fsTag)
              .fontColor(this.chargingOn ? Theme.ok : (this.lockOpen ? Theme.brand : Theme.text3))
              // 【2026-11-18 22:3x】锁态/充电状态切换加 220ms 过渡，不再瞬变
              .animation({ duration: 220, curve: Curve.EaseOut })
          }
          .width('100%')


          // 左右两列紧贴车图（角标不再飘到卡片边缘）：
          // 车图竖版 398x768，高度固定 250 → 宽约 130，两侧留白由列吃掉
          Row() {
            Column({ space: 72 }) {
              this.tireChip({ label: '左前', value: this.tires[0] })
              this.tireChip({ label: '左后', value: this.tires[2] })
            }
            .width('26%')
            .height(250)
            .justifyContent(FlexAlign.Center)
            .alignItems(HorizontalAlign.End)

            // 【2026-10-31 14:1x】车顶图联动：解锁 → 描边呼吸；充电中 → 光环流转
            Stack({ alignContent: Alignment.Center }) {
              if (this.chargingOn) {
                // 【恢复充电提示】外环随 chgPulse 缩放 + 明暗呼吸，内环常亮 —— 充电中一眼能看出来。
                // chgPulse 原本就有定时器在翻（0.9 秒一次），但源码事故后没有 UI 读它，等于白跑。
                Row()
                  .width(this.chgPulse ? 214 : 196)
                  .height(this.chgPulse ? 214 : 196)
                  .borderRadius(this.chgPulse ? 107 : 98)
                  .border({ width: 2, color: Theme.ok })
                  .opacity(this.chgPulse ? 0.22 : 0.8)
                  .animation({ duration: 900, curve: Curve.EaseInOut })
                Row()
                  .width(182)
                  .height(182)
                  .borderRadius(91)
                  .border({ width: 1.5, color: Theme.ok })
                  .opacity(0.55)
              }
              if (this.lockOpen) {
                Row()
                  .width(210)
                  .height(210)
                  .borderRadius(105)
                  .border({ width: 2, color: Theme.brand })
                  .opacity(0.35)
              }
              Image($r('app.media.nl_car_top_light'))
                .width('100%')
                .height(250)
                .objectFit(ImageFit.Contain)
              // 【b6166】车模型正中显示实时电量（车机真值 2 秒一刷；拿不到时显示云端/蓝牙值）
              if (this.socPct >= 0) {
                Column({ space: 0 }) {
                  Text(Math.round(this.socPct) + '%')
                    .fontSize(30)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(this.chargingOn ? Theme.ok : Theme.text1)
                    .animation({ duration: 220, curve: Curve.EaseOut })
                  Text('电量')
                    .fontSize(Theme.fsTag)
                    .fontColor(Theme.text3)
                }
              }
            }
            .layoutWeight(1)
            .height(250)

            Column({ space: 72 }) {
              this.tireChip({ label: '右前', value: this.tires[1] })
              this.tireChip({ label: '右后', value: this.tires[3] })
            }
            .width('26%')
            .height(250)
            .justifyContent(FlexAlign.Center)
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .height(250)
          .alignItems(VerticalAlign.Center)

          if (this.chargingOn) {
            Row({ space: 8 }) {
              Text('⚡ 充电中')
                .fontSize(Theme.fsSub)
                .fontWeight(FontWeight.Medium)
                .fontColor(Theme.ok)
              if (this.chgPower.length > 0) {
                Text(this.chgPower + ' kW')
                  .fontSize(Theme.fsSub)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Theme.text1)
              }
              if (this.chgRemainText.length > 0) {
                Text(this.chgRemainText)
                  .fontSize(Theme.fsTag)
                  .fontColor(Theme.text3)
                  .layoutWeight(1)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
            }
            .width('100%')
            .justifyContent(FlexAlign.Center)
            .margin({ top: 2 })
          }

          Row({ space: 8 }) {
            Text(this.stampText())
              .fontSize(Theme.fsTag)
              .fontColor(this.vehStampColor())
              .layoutWeight(1)
              .maxLines(1)
              .textAlign(TextAlign.Center)
            if (this.ct === null && this.ctFail >= 5) {
              // 车机离线时给一个「唤醒」入口：云端 opr=19，约 45 秒上电
              Text(this.wakeBusy ? (this.wakeText.length > 0 ? this.wakeText : '唤醒中…') : '唤醒')
                .fontSize(Theme.fsTag)
                .fontColor(this.wakeBusy ? Theme.text3 : Theme.brand)
                .padding({ left: 10, right: 10, top: 3, bottom: 3 })
                .backgroundColor(Theme.brandLight)
                .borderRadius(Theme.rPill)
                .hoverEffect(HoverEffect.Auto)
                .onClick(() => {
                  if (!this.wakeBusy) {
                    this.wakeVehicle();
                  }
                })
            }
          }
          .width('100%')
          .margin({ top: 4 })

          this.hLine()

          Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
            StateIcon({
              state: this.lockStateNum(), label: '车锁',
              // 【2026-11-17 00:2x 用户要求】原来跟车门/车窗一样只写"关/开"，
              // 车锁的"关"到底是锁上了还是没锁，看不出。改成明确的两态文字。
              sub: !this.lockKnown ? '未知' : (this.lockOpen ? '已解锁' : '已闭锁'),
              iconOff: $r('app.media.ve_ic_full_lock_closed'), iconOn: $r('app.media.ve_ic_full_lock_opened')
            })
            StateIcon({
              state: this.doorOpen, label: '车门',
              // 【b5837】原来开关两态共用一个 nl_door.png，而那张图画的就是"门开着"，
              // 所以车门明明是关的也像开着。改成一对专用图标：关=门板贴合、开=门向外旋开
              iconOff: $r('app.media.ve_ic_door_closed'), iconOn: $r('app.media.ve_ic_door_opened')
            })
            StateIcon({
              state: this.trunkStateNum(), label: '后备箱',
              iconOff: $r('app.media.ve_ic_trunk_closed'), iconOn: $r('app.media.ve_ic_trunk_opened')
            })
            StateIcon({
              state: this.winOpen, label: '车窗',
              sub: this.winSubText(),
              iconOff: $r('app.media.ve_ic_window_closed'), iconOn: $r('app.media.ve_ic_window_opened')
            })
            StateIcon({
              state: this.skyOpen, label: '天窗',
              iconOff: $r('app.media.ve_ic_skylight_closed'), iconOn: $r('app.media.ve_ic_skylight_opened')
            })
            StateIcon({
              state: this.acOnShow() ? 1 : 0, label: '空调',
              sub: this.acOnShow() ? ('开 ' + this.acTempShowText()) : '关',
              iconOff: $r('app.media.ve_ic_ac_closed'), iconOn: $r('app.media.ve_ic_ac_opened')
            })
          }
          .width('100%')
          .padding({ top: 2, bottom: 2 })

          // ── 座椅加热档位（四座，数据来自云端车况；0=关显示灰字）【完善】──
          Row({ space: 6 }) {
            Text('座椅加热')
              .fontSize(Theme.fsTag)
              .fontColor(Theme.text3)
            Text('主 ' + this.seatText(0))
              .fontSize(Theme.fsTag)
              .fontColor(this.seatColor(0))
            Text('副 ' + this.seatText(1))
              .fontSize(Theme.fsTag)
              .fontColor(this.seatColor(1))
            Text('左后 ' + this.seatText(2))
              .fontSize(Theme.fsTag)
              .fontColor(this.seatColor(2))
            Text('右后 ' + this.seatText(3))
              .fontSize(Theme.fsTag)
              .fontColor(this.seatColor(3))
          }
          .width('100%')

          if (this.ctExtraText().length > 0) {
            Text(this.ctExtraText())
              .fontSize(Theme.fsTag)
              .fontColor(Theme.text3)
              .width('100%')
              .maxLines(2)
          }

          // ── 12V 电瓶（C）【2026-11-14 20:1x】 ──
          // 数据源只有云端 `battery12Voltage`（×0.1）。阈值按「静置电压」定：云端实测本车静置
          // 122 = 12.2V（完全正常），所以 12.0V 以下才算偏低、11.8V 以下才喊亏电风险；
          // ≥13.0V 是 DCDC 在工作（车醒着/充电中），不是"更高更好"。
          this.hLine()
          Row({ space: 6 }) {
            Text('12V 电瓶')
              .fontSize(Theme.fsTag)
              .fontColor(Theme.text3)
            Text(this.v12V >= 0 ? (this.v12V.toFixed(1) + ' V') : '未上报')
              .fontSize(Theme.fsSub)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.v12Color())
            Text(this.v12Note())
              .fontSize(Theme.fsTag)
              .fontColor(this.v12Color())
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (this.v12AtMs > 0) {
              Text(this.agoText(this.v12AtMs))
                .fontSize(Theme.fsTag)
                .fontColor(Theme.text3)
            }
          }
          .width('100%')
        }
        .width('100%')
        .padding(Theme.padCard)
        .backgroundColor(Theme.card)
        .borderRadius(Theme.rCard)
        .shadow({ radius: 12, color: '#0D000000', offsetX: 0, offsetY: 2 })

        // ── 卡片式入口：两列并排，左右都用上 ──
        Row({ space: 10 }) {
          this.entryTile('◉', '360 环视', '看车周围 · 前后左右四宫格', () => {
            router.pushUrl({ url: 'pages/FindCar' });
          })
          this.entryTile('⌚', '手表钥匙', '抬腕也能蓝牙解锁', () => {
            router.pushUrl({ url: 'pages/KeySharePage' });
          })
        }
        .width('100%')

        Row({ space: 10 }) {
          this.entryTile('⇢', '行程', '里程 · 电耗 · 智驾占比', () => {
            router.pushUrl({ url: 'pages/Trips' });
          })
          this.entryTile('⚡', '充电历史', '每次充电的电量、花费、曲线', () => {
            router.pushUrl({ url: 'pages/ChgHistory' });
          })
        }
        .width('100%')

        // ── 概览 ──
        Column({ space: 10 }) {
          Row() {
            Column({ space: 2 }) {
              Text('车辆状态')
                .fontSize(Theme.fsSection)
                .fontWeight(FontWeight.Medium)
                .fontColor(Theme.text1)
              Text(this.vehModel.length > 0 ? (this.vin + ' · ' + this.vehModel) : this.vin)
                .fontSize(Theme.fsTag)
                .fontColor(Theme.text3)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Text('导出原始')
              .fontSize(Theme.fsSub)
              .fontColor(Theme.text2)
              .padding({ left: 10, right: 10, top: 7, bottom: 7 })
              .backgroundColor(Theme.fill)
              .borderRadius(Theme.rCard)
              .margin({ right: 8 })
              .hoverEffect(HoverEffect.Auto).onClick(() => { this.dumpVehicleJson(); })
            Text('记录状态码')
              .fontSize(Theme.fsSub)
              .fontColor(Theme.text2)
              .padding({ left: 10, right: 10, top: 7, bottom: 7 })
              .backgroundColor(Theme.fill)
              .borderRadius(Theme.rCard)
              .margin({ right: 8 })
              .hoverEffect(HoverEffect.Auto).onClick(() => { this.recordStatusCode(); })
            Button('刷新')
              .height(32)
              .fontSize(Theme.fsSub)
              .fontColor(Theme.brand)
              .backgroundColor(Theme.brandLight)
              .borderRadius(Theme.rCard)
              .opacity(this.vehicleLoading ? 0.6 : 1)
              .hoverEffect(HoverEffect.Auto).onClick(() => { this.doVehicle(); })
          }
          .width('100%')

          this.probePanel()

          if (this.vehicleLoading) {
            Row({ space: 8 }) {
              LoadingProgress().width(18).height(18).color(Theme.brand)
              Text('正在读取云端车况…')
                .fontSize(Theme.fsSub)
                .fontColor(Theme.text2)
            }
            .width('100%')
          }

          if (this.carInfo.length === 0) {
            Column({ space: 6 }) {
              Text('还没有车况数据')
                .fontSize(Theme.fsBody)
                .fontColor(Theme.text2)
              Text('点右上角「刷新」读取云端车况')
                .fontSize(Theme.fsSub)
                .fontColor(Theme.text3)
            }
            .width('100%')
            .padding({ top: 18, bottom: 18 })
          } else {
            // 三个关键指标
            Row({ space: Theme.sp2 }) {
              this.metricCell({ label: '电量', value: this.carNum(0), unit: '%', icon: $r('app.media.ve_ic_battery'),
                anim: this.socPct >= 0 && this.socPct < 20 ? 'blink' : 'flow', on: this.socPct >= 0 })
              this.metricCell({ label: '总里程', value: this.carNum(1), unit: 'km', icon: $r('app.media.ve_ic_mileage'),
                anim: 'none', on: false })
              this.metricCell({ label: '车速', value: this.carNum(2), unit: 'km/h', icon: $r('app.media.ve_ic_speed'),
                anim: 'spin', on: this.carSpeedNum() > 0 })
            }
            .width('100%')
            .padding({ top: 8, bottom: 10 })
            .alignItems(VerticalAlign.Center)

            // 电量进度条
            Row({ space: 10 }) {
              Stack({ alignContent: Alignment.Start }) {
                Row()
                  .width('100%')
                  .height(7)
                  .backgroundColor(Theme.track)
                  .borderRadius(4)
                Row()
                  .width(this.socWidth())
                  .height(7)
                  .backgroundColor(this.socColor())
                  .borderRadius(4)
              }
              .layoutWeight(1)
              .height(7)

            }
            .width('100%')
            .padding({ bottom: 4 })

            // ── 续航 / 充电：并进这张卡，每一项都是一个小卡片块 ──
            if (this.rangeEv.length > 0 || this.rangeOil.length > 0 || this.chgPower.length > 0 || this.fuelPct >= 0) {
              Row() {
                Text('续航 / 充电')
                  .fontSize(Theme.fsTag)
                  .fontColor(Theme.text3)
                Blank()
                if (this.rangeTotal.length > 0) {
                  Text('共 ' + this.rangeTotal + ' km')
                    .fontSize(Theme.fsTag)
                    .fontColor(Theme.text3)
                }
              }
              .width('100%')
              .padding({ top: 12, bottom: 8 })

              Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
                if (this.rangeEv.length > 0 || this.rangeOil.length > 0) {
                  StatTile({ label: '纯电续航', value: this.rangeEv.length > 0 ? this.rangeEv : '—', unit: 'km' })
                  StatTile({ label: '燃油续航', value: this.rangeOil.length > 0 ? this.rangeOil : '—', unit: 'km' })
                }
                if (this.fuelPct >= 0) {
                  StatTile({ label: '油量', value: this.fuelPct + '', unit: '%', warn: this.fuelPct < 15 })
                }
                if (this.chgPower.length > 0) {
                  StatTile({ label: '充电功率', value: this.chgPower, unit: 'kW' })
                  StatTile({ label: '充电电压', value: this.chgVoltShow(), unit: '' })
                  StatTile({ label: '充电电流', value: this.chgAmpShow(), unit: '' })
                  if (this.chgRemainText.length > 0 || this.chgLeft.length > 0) {
                    StatTile({ label: '预计剩余', value: this.chgRemainText.length > 0 ? this.chgRemainText : (this.chgLeft + ' 分钟'), unit: '' })
                  }
                }
              }
              .width('100%')
            }
          }
        }
        .width('100%')
        .padding(Theme.padCard)
        .backgroundColor(Theme.card)
        .borderRadius(Theme.rCard)
        .shadow({ radius: 12, color: '#0D000000', offsetX: 0, offsetY: 2 })

        // ── 全字段 ──
        if (this.cloudRowsData.length > 0) {
          Column({ space: 0 }) {
            ForEach(this.cloudRowsShown(), (r: StatusRow, i: number) => {
              if (r.head) {
                // 【2026-11-18 22:3x】分组标题按鸿蒙列表规范：12vp 三级文字 + 浅底条，
                // 原来是品牌蓝正文字号，跟可点链接混在一起分不清
                Text(r.label)
                  .fontSize(Theme.fsSub)
                  .fontColor(Theme.text3)
                  .fontWeight(FontWeight.Medium)
                  .width('100%')
                  .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                  .backgroundColor(Theme.fill)
                  .borderRadius(Theme.rSmall)
                  .margin({ top: 14, bottom: 6 })
              } else {
                Column({ space: 0 }) {
                  this.dataRow({ label: r.label, value: r.value, warn: r.warn })
                  if (i < this.cloudRowsData.length - 1 && !this.cloudRowsData[i + 1].head) {
                    this.hLine()
                  }
                }
                .width('100%')
              }
            }, (r: StatusRow, i: number) => String(i) + r.label)
          }
          .width('100%')
          .padding({ left: Theme.padCard, right: Theme.padCard, top: 4, bottom: 10 })
          .backgroundColor(Theme.card)
          .borderRadius(Theme.rCard)
          .shadow({ radius: 12, color: '#0D000000', offsetX: 0, offsetY: 2 })
        }

        if (this.bleCarInfo.length > 0) {
          Row({ space: 8 }) {
            Image($r('app.media.nl_door'))
              .width(18)
              .height(18)
            Text('蓝牙直读（断网可用）：' + this.bleCarInfo)
              .fontSize(Theme.fsSub)
              .fontColor(Theme.brand)
              .layoutWeight(1)
          }
          .width('100%')
          .padding(Theme.sp3)
          .backgroundColor(Theme.brandLight)
          .borderRadius(Theme.rCard)
        }

        Text('已登录后自动刷新：亮屏/接近时 60 秒一次，静默档 5 分钟一次 · 想对照状态码可到「调试」页记录')
          .fontSize(Theme.fsTag)
          .fontColor(Theme.text3)
          .width('100%')
          .padding({ left: 4 })

        // 【2026-10-30 01:1x】车辆档案 / 车机系统（官方 4 个接口实测可用）
        CarProfileCard({
          profileAt: this.profileAt, otaVer: this.otaVer, otaNotes: this.otaNotes, otaOpen: this.otaOpen,
          carCfgName: this.carCfgName, plateNo: this.plateNo, mileageKm: this.mileageKm,
          useDays: this.useDays, saleDate: this.saleDate,
          bleLine: this.bleCarLine(), authSummaryText: this.authSummary(), authUsers: this.authUsers,
          authOpen: this.authOpen,
          onReload: () => { this.loadCarProfile(); },
          onToggleOta: () => { this.otaOpen = !this.otaOpen; },
          onToggleAuth: () => { this.authOpen = !this.authOpen; }
        })

        // 【2026-10-29 09:3x】定位/逆地理的高德 Key 入口从调试页挪到车况页最下面
        // （用户在哪看地址，就在哪配 key）
        AmapKeyCard({
          keyIn: this.amapKeyIn, configured: Store.str('amapKey', '').length > 0,
          busy: this.amapKeyBusy, msg: this.amapKeyMsg,
          onInput: (v: string) => { this.amapKeyIn = v; },
          onSave: () => { this.saveAmapKey(); },
          onClear: () => {
            Store.setStr('amapKey', '');
            this.amapKeyIn = '';
            this.amapKeyMsg = '已清除，仍可用免 key 的门牌级地址';
          }
        })
        // ── 数据来源与新鲜度（D）【2026-11-14 20:1x】──
        // 用户反馈过「图标/电量有时候不准」：不准时多半是某条数据源已经旧了（蓝牙断开后
        // 界面还沿用旧值、云端被限流没刷新）。这里把三条来源各自的年龄摊开，不用猜。
        Column({ space: 6 }) {
          Row({ space: 8 }) {
            Text('数据来源')
              .fontSize(Theme.fsSection)
              .fontWeight(FontWeight.Medium)
              .fontColor(Theme.text1)
              .layoutWeight(1)
            Text(this.srcSummary())
              .fontSize(Theme.fsTag)
              .fontColor(this.srcSummaryColor())
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .backgroundColor(Theme.fill)
              .borderRadius(Theme.rPill)
          }
          .width('100%')

          Row({ space: 6 }) {
            // ① 蓝牙车况
            Column({ space: 2 }) {
              Text('蓝牙车况')
                .fontSize(Theme.fsTag)
                .fontColor(Theme.text3)
              Text(this.bleStatusAt > 0 ? this.agoText(this.bleStatusAt) : '未连接')
                .fontSize(Theme.fsSub)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.bleStatusAt > 0 ? (this.bleFreshNow() ? Theme.okText : Theme.warnText) : Theme.text3)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            .padding({ left: 10, right: 10, top: 7, bottom: 7 })
            .backgroundColor(Theme.fill)
            .borderRadius(Theme.rBox)

            // ② 云端车况
            Column({ space: 2 }) {
              Text('云端车况')
                .fontSize(Theme.fsTag)
                .fontColor(Theme.text3)
              Text(this.vehAtMs > 0 ? this.agoText(this.vehAtMs) : '未拉取')
                .fontSize(Theme.fsSub)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.vehAtMs > 0 ? (this.cloudFreshNow() ? Theme.okText : Theme.warnText) : Theme.text3)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            .padding({ left: 10, right: 10, top: 7, bottom: 7 })
            .backgroundColor(Theme.fill)
            .borderRadius(Theme.rBox)

          }
          .width('100%')

          Text('电量/续航/门锁/空调：蓝牙 90 秒内到过就以蓝牙为准，否则回落云端')
            .fontSize(Theme.fsTag)
            .fontColor(Theme.text3)
            .width('100%')
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 12, bottom: 12 })
        .alignItems(HorizontalAlign.Start)
        .backgroundColor(Theme.card)
        .borderRadius(Theme.rCard)
        .shadow({ radius: 12, color: '#0D000000', offsetX: 0, offsetY: 2 })

        // ── 充电与电池（2026-11-18）入口做成整行卡片，别只藏在标题右边的小标签里 ──
        Row({ space: 10 }) {
          Text('电')
            .fontSize(Theme.fsSection)
            .fontWeight(FontWeight.Medium)
            .fontColor(Theme.brand)
            .textAlign(TextAlign.Center)
            .width(36).height(36)
            .backgroundColor(Theme.brandLight)
            .borderRadius(10)
          Column({ space: 2 }) {
            Text('充电与电池')
              .fontSize(Theme.fsSection)
              .fontWeight(FontWeight.Medium)
              .fontColor(Theme.text1)
            Text('充电账本 · 电池健康 · 30 天能耗')
              .fontSize(Theme.fsTag)
              .fontColor(Theme.text3)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Text('查看')
            .fontSize(Theme.fsSub)
            .fontColor(Theme.brand)
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 12, bottom: 12 })
        .alignItems(VerticalAlign.Center)
        .backgroundColor(Theme.card)
        .borderRadius(Theme.rCard)
        .shadow({ radius: 12, color: '#0D000000', offsetX: 0, offsetY: 2 })
        .hoverEffect(HoverEffect.Auto).onClick(() => { this.openBattery(); })

        // ── 车辆当前位置（Traccar）──
        Column({ space: 10 }) {
          Row() {
            Text('当前位置')
              .fontSize(Theme.fsSection)
              .fontWeight(FontWeight.Medium)
              .fontColor(Theme.text1)
              .layoutWeight(1)
            Text(this.locLoading ? '读取中…' : (this.carLoc !== null ? '刷新' : '读取'))
              .fontSize(Theme.fsSub)
              .fontColor(Theme.brand)
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .backgroundColor(Theme.brandLight)
              .borderRadius(Theme.rPill)
              .hoverEffect(HoverEffect.Auto).onClick(() => { this.doCarLoc(); })
          }
          .width('100%')

          // 云端车况自带的位置（刷新车况后就有）
          // 【2026-10-29 22:0x】没有 Traccar 位置时才显示云端坐标；有车位置时坐标/精度/gps 合并成一行
          if (this.carLoc === null && this.cloudLat > 0) {
            Text('云端 ' + this.cloudLat.toFixed(5) + ', ' + this.cloudLon.toFixed(5)
              + (this.cloudGpsStatus.length > 0 ? ('  · gps=' + this.cloudGpsStatus) : '')
              + (this.cloudAddr.length > 0 ? ('  · ' + this.cloudAddr) : ''))
              .fontSize(Theme.fsTag)
              .fontColor(Theme.text3)
              .width('100%')
              .maxLines(2)
          }

          if (this.carLoc === null) {
            Text(this.cloudLat > 0 ? '' : '点「读取」拉取车辆最近一次上报的位置（Traccar）')
              .fontSize(Theme.fsTag)
              .fontColor(Theme.text3)
              .width('100%')
          } else {
            // 【2026-11-07 09:5x】车机熄火断电后就不再上报，界面显示的其实是「最后一次上报的位置」。
            // 超过 10 分钟就在地址前加「最后位置 ·」，避免把旧坐标当成实时位置看。
            Text((this.carLoc.ageSec > 600 ? '最后位置 · ' : '')
              + (this.carLoc.address.length > 0 ? this.carLoc.address : '（地址解析失败）'))
              .fontSize(Theme.fsBody)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.carLoc.ageSec > 600 ? Theme.text2 : Theme.text1)
              .width('100%')

            Row({ space: 8 }) {
              Text(this.carMoving()
                ? ('行驶中 ' + Math.round(this.carLoc.speed) + ' km/h')
                : (this.carLoc.ageSec > 600 ? '已停车（熄火）' : '已停车'))
                .fontSize(Theme.fsSub)
                .fontColor(this.carMoving() ? Theme.ok : Theme.text2)
              Text('·')
                .fontSize(Theme.fsSub)
                .fontColor(Theme.text3)
              Text(this.locAgoText())
                .fontSize(Theme.fsSub)
                // 超过 10 分钟用提示色：数据是旧的，不是当前车辆位置
                .fontColor(this.carLoc.ageSec > 600 ? Theme.warnText : Theme.text3)
            }
            .width('100%')

            Text(this.carLoc.lat.toFixed(5) + ', ' + this.carLoc.lon.toFixed(5)
              + (this.carLoc.accuracy > 0 ? ('  ±' + Math.round(this.carLoc.accuracy) + 'm') : '')
              + (this.cloudGpsStatus.length > 0 ? ('  · gps=' + this.cloudGpsStatus) : ''))
              .fontSize(Theme.fsTag)
              .fontColor(Theme.text3)
              .width('100%')

            // 【2026-10-29 22:0x】两个地图入口改成并排胶囊按钮（原来是两行纯文字链接，跟页面其它操作不一致）
            Row({ space: 8 }) {
              Text('🧭 车辆位置')
                .fontSize(Theme.fsSub)
                .fontColor(Theme.brand)
                .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                .backgroundColor(Theme.brandLight)
                .borderRadius(Theme.rPill)
                .hoverEffect(HoverEffect.Auto).onClick(() => { this.openCarLocMap(); })
              if (this.phoneLocText.length > 0) {
                Text('📍 上报位置')
                  .fontSize(Theme.fsSub)
                  .fontColor(Theme.text2)
                  .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                  .backgroundColor(Theme.fill)
                  .borderRadius(Theme.rPill)
                  .hoverEffect(HoverEffect.Auto).onClick(() => { this.openMapAt(this.phoneLocLat, this.phoneLocLon, '手机上报位置'); })
              }
            }
            .width('100%')

            // 手机上报的还车位置（与云端位置各自独立，各自有自己的地图入口）
            if (this.phoneLocText.length > 0) {
              this.hLine()
              Text('手机上报 · ' + this.phoneLocKindText()
                + ' · ' + this.locAgoTextOf(this.phoneLocAgo)
                + (this.phoneLocAcc > 0 ? (' · ±' + Math.round(this.phoneLocAcc) + 'm') : ''))
                .fontSize(Theme.fsTag)
                .fontColor(Theme.text3)
                .width('100%')

              Text(this.phoneLocText)
                .fontSize(Theme.fsBody)
                .fontColor(Theme.text1)
                .width('100%')
                .maxLines(2)

            }
          }
        }
        .width('100%')
        .padding(Theme.padCard)
        .alignItems(HorizontalAlign.Start)
        .backgroundColor(Theme.card)
        .borderRadius(Theme.rCard)
        .shadow({ radius: 12, color: '#0D000000', offsetX: 0, offsetY: 2 })

      }
      .width('100%')
      .padding({ left: Theme.padPage, right: Theme.padPage, top: 4, bottom: 20 })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  /**
   * 身份备份 / 恢复（弹层内容）
   *
   * 【2026-10-29 21:4x 重做版面】按鸿蒙规范重排成「状态卡 → 操作 → 列表 → 脚注」四段：
   *   未登录：一把钥匙图标的说明卡 + 备份名/口令 + 主按钮「登录备份」+ 次按钮「新建/覆盖备份」
   *   已登录：绿色状态卡（已验证 + 账号 + 角色 + 锁定）+ 备注名 + 备份/恢复两按钮 + 备份列表卡
   * 所有状态变量与回调保持原样，只动版面。
   */
  @Builder
  backupSheet() {
    Scroll() {
      Column({ space: 14 }) {
      // ───────── 状态卡 ─────────
      if (this.bkUnlocked && this.bkAcct().length > 0) {
        Column({ space: 12 }) {
          Row({ space: 10 }) {
            Text('✅')
              .fontSize(Theme.fsBody)
              .width(34)
              .height(34)
              .textAlign(TextAlign.Center)
              .backgroundColor(Theme.card)
              .borderRadius(17)
            Column({ space: 3 }) {
              Text(this.bkVerified.length > 0 ? this.bkVerified : '已验证')
                .fontSize(Theme.fsBody)
                .fontWeight(FontWeight.Medium)
                .fontColor(Theme.text1)
              Text('账号 ' + this.bkAcct() + (Store.str('bkRole', '') === 'admin' ? ' · 管理员' : ''))
                .fontSize(Theme.fsTag)
                .fontColor(Theme.text3)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Text('锁定')
              .fontSize(Theme.fsSub)
              .fontColor(Theme.text2)
              .padding({ left: 10, right: 10, top: 6, bottom: 6 })
              .backgroundColor(Theme.card)
              .borderRadius(Theme.rPill)
              .hoverEffect(HoverEffect.Auto).onClick(() => {
                this.bkUnlocked = false;
                this.bkVerified = '';
                this.bkList = [];
                this.bkMsg = '';
                this.bkListMsg = '';
              })
          }
          .width('100%')

          Row({ space: 8 }) {
            if (Store.str('bkRole', '') === 'admin') {
              Text('管理备份名')
                .fontSize(Theme.fsTag)
                .fontColor(Theme.brand)
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .backgroundColor(Theme.card)
                .borderRadius(Theme.rPill)
                .hoverEffect(HoverEffect.Auto).onClick(() => { this.openAcctAdmin(); })
            }
            Text('退出备份登录')
              .fontSize(Theme.fsTag)
              .fontColor(Theme.danger)
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .backgroundColor(Theme.card)
              .borderRadius(Theme.rPill)
              .hoverEffect(HoverEffect.Auto).onClick(() => { this.doBkLogout(); })
          }
          .width('100%')
        }
        .width('100%')
        .padding(14)
        .backgroundColor('#E8F7F0')
        .borderRadius(Theme.rCard)
        .alignItems(HorizontalAlign.Start)
      }

      // ───────── 未登录：说明 + 登录 ─────────
      if (!this.bkUnlocked) {
        Row({ space: 10 }) {
          Text('🔒')
            .fontSize(Theme.fsSection)
            .width(34)
            .height(34)
            .textAlign(TextAlign.Center)
            .backgroundColor(Theme.brandLight)
            .borderRadius(17)
          Column({ space: 3 }) {
            Text('备份区未解锁')
              .fontSize(Theme.fsBody)
              .fontWeight(FontWeight.Medium)
              .fontColor(Theme.text1)
            Text('用「备份名 + 口令」登录后，才能查看 / 恢复服务器上的备份')
              .fontSize(Theme.fsTag)
              .fontColor(Theme.text3)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
        }
        .width('100%')
        .padding(14)
        .backgroundColor(Theme.fill)
        .borderRadius(Theme.rCard)

        TextInput({ placeholder: '备份名', text: this.bkName })
          .height(48)
          .fontSize(Theme.fsBody)
          .backgroundColor(Theme.fill)
          .borderRadius(Theme.rBox)
          .padding({ left: 14, right: 14 })
          .onChange((v: string) => { this.bkName = v; })

        TextInput({ placeholder: '口令（至少 6 位）', text: this.bkPass })
          .height(48)
          .fontSize(Theme.fsBody)
          .type(InputType.Password)
          .backgroundColor(Theme.fill)
          .borderRadius(Theme.rBox)
          .padding({ left: 14, right: 14 })
          .onChange((v: string) => { this.bkPass = v; })

        Button(this.bkBusy ? '验证中…' : '登录备份')
          .width('100%')
          .height(48)
          .fontSize(Theme.fsSection)
          .fontColor(Theme.textOnBrand)
          .backgroundColor(Theme.brand)
          .borderRadius(Theme.rPill)
          .enabled(!this.bkBusy)
          .hoverEffect(HoverEffect.Auto).onClick(() => { this.doBackupLogin(); })

        Button(this.bkBusy ? '处理中…' : '新建 / 覆盖备份')
          .width('100%')
          .height(48)
          .fontSize(Theme.fsSection)
          .fontColor(Theme.brand)
          .backgroundColor(Theme.brandLight)
          .borderRadius(Theme.rPill)
          .enabled(!this.bkBusy)
          .hoverEffect(HoverEffect.Auto).onClick(() => { this.doBackup(); })

        Text('同名再备份会覆盖旧的那份；服务器只存密文，口令丢了谁也解不开')
          .fontSize(Theme.fsTag)
          .fontColor(Theme.text3)
          .width('100%')
      }

      // ───────── 换号后自动发现的备份 ─────────
      if (this.bkAutoHit.length > 0 && !this.bkUnlocked) {
        Row({ space: 8 }) {
          Text('💡')
            .fontSize(Theme.fsSub)
          Text('已找到当前号码的备份「' + this.bkAutoHit + '」，输口令点「登录备份」即可换回这把钥匙')
            .fontSize(Theme.fsTag)
            .fontColor(Theme.brand)
            .layoutWeight(1)
        }
        .width('100%')
        .padding(Theme.sp3)
        .backgroundColor('#EAF1FF')
        .borderRadius(Theme.rCard)
        .alignItems(VerticalAlign.Top)
      }

      // ───────── 已登录：操作 + 列表 ─────────
      if (this.bkUnlocked) {
        Text('备份备注名')
          .fontSize(Theme.fsTag)
          .fontColor(Theme.text3)
          .width('100%')

        TextInput({ placeholder: '自命名，如「主号」「副号」，留空用备份名', text: this.bkLabel })
          .height(48)
          .fontSize(Theme.fsBody)
          .backgroundColor(Theme.fill)
          .borderRadius(Theme.rBox)
          .padding({ left: 14, right: 14 })
          .onChange((v: string) => { this.bkLabel = v; })

        Row({ space: 10 }) {
          Button(this.bkBusy ? '处理中…' : '备份到服务器')
            .layoutWeight(1)
            .height(48)
            .fontSize(Theme.fsBody)
            .fontColor(Theme.textOnBrand)
            .backgroundColor(Theme.brand)
            .borderRadius(Theme.rPill)
            .enabled(!this.bkBusy)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.doBackup(); })

          Button(this.bkBusy ? '处理中…' : '从服务器恢复')
            .layoutWeight(1)
            .height(48)
            .fontSize(Theme.fsBody)
            .fontColor(Theme.text1)
            .backgroundColor(Theme.fill)
            .borderRadius(Theme.rPill)
            .enabled(!this.bkBusy)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.doRestore(); })
        }
        .width('100%')

        if (this.bkMsg.length > 0) {
          Text(this.bkMsg)
            .fontSize(Theme.fsSub)
            .fontColor(this.bkMsg.indexOf('✅') >= 0 ? Theme.ok : Theme.text2)
            .width('100%')
            .padding(Theme.sp3)
            .backgroundColor(this.bkMsg.indexOf('✅') >= 0 ? '#E8F7F0' : Theme.fill)
            .borderRadius(Theme.rBox)
        }

        // 备份列表
        Row({ space: 8 }) {
          Text('服务器上的备份')
            .fontSize(Theme.fsBody)
            .fontWeight(FontWeight.Medium)
            .fontColor(Theme.text1)
          Text(this.bkListMsg.length > 0 ? this.bkListMsg : '')
            .fontSize(Theme.fsTag)
            .fontColor(Theme.text3)
            .layoutWeight(1)
          Text('刷新')
            .fontSize(Theme.fsSub)
            .fontColor(Theme.brand)
            .padding({ left: 10, right: 10, top: 5, bottom: 5 })
            .backgroundColor(Theme.brandLight)
            .borderRadius(Theme.rPill)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.refreshBkList(); })
        }
        .width('100%')
        .margin({ top: 4 })

        if (this.bkList.length > 0) {
          Column({ space: 8 }) {
            ForEach(this.bkList, (b: BackupMeta) => {
              Row({ space: 10 }) {
                Column({ space: 3 }) {
                  Row({ space: 6 }) {
                    Text(b.label.length > 0 ? b.label : b.name)
                      .fontSize(Theme.fsBody)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(Theme.text1)
                      .maxLines(1)
                    if (b.name === this.bkName) {
                      Text('已选中')
                        .fontSize(Theme.fsTag)
                        .fontColor(Theme.brand)
                        .backgroundColor(Theme.brandLight)
                        .borderRadius(Theme.rPill)
                        .padding({ left: 8, right: 8, top: 2, bottom: 2 })
                    }
                  }
                  Text(b.name + (b.phone.length > 0 && b.phone !== b.name ? ' · ' + b.phone : ''))
                    .fontSize(Theme.fsTag)
                    .fontColor(Theme.text3)
                    .width('100%')
                    .maxLines(1)
                  Text((b.keyID.length > 0 ? '钥匙 ' + b.keyID.substring(0, 8) + ' · ' : '')
                    + b.ts
                    + (b.serialNo.length > 0 ? ' · 设备 ' + b.serialNo.substring(0, 6) : ''))
                    .fontSize(Theme.fsTag)
                    .fontColor(Theme.text3)
                    .width('100%')
                    .maxLines(1)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Text('选用')
                  .fontSize(Theme.fsSub)
                  .fontColor(Theme.brand)
                  .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                  .backgroundColor(Theme.brandLight)
                  .borderRadius(Theme.rPill)
                  .hoverEffect(HoverEffect.Auto).onClick(() => {
                    this.bkName = b.name;
                    this.bkLabel = b.label;
                    this.bkMsg = '已选中备份「' + (b.label.length > 0 ? b.label : b.name)
                      + '」，点「从服务器恢复」并输口令';
                  })
              }
              .width('100%')
              .padding(Theme.sp3)
              .backgroundColor(Theme.fill)
              .borderRadius(Theme.rCard)
            }, (b: BackupMeta) => b.name + b.ts)
          }
          .width('100%')
        } else {
          Column({ space: 6 }) {
            Text('还没有备份')
              .fontSize(Theme.fsSub)
              .fontColor(Theme.text2)
            Text('先点上面的「备份到服务器」把当前身份存一份')
              .fontSize(Theme.fsTag)
              .fontColor(Theme.text3)
          }
          .width('100%')
          .padding({ top: 18, bottom: 18 })
          .alignItems(HorizontalAlign.Center)
        }
      }

      Text('备份内容：设备 ID + 设备密钥 + 数字钥匙 + 登录态（token），加密后存到你的服务器。'
        + '注意：谁拿到备份名 + 口令，等于同时拿到这把钥匙和你的登录态。')
        .fontSize(Theme.fsTag)
        .fontColor(Theme.text3)
        .width('100%')
    }
      .width('100%')
      .padding({ left: Theme.padCard, right: Theme.padCard, top: 4, bottom: 24 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  @Builder
  acctAdminSheet() {
    Column({ space: 10 }) {
      Text(this.acctMsg).fontSize(Theme.fsTag).fontColor(Theme.text3).width('100%')
      List({ space: 6 }) {
        ForEach(this.acctList, (a: Acct) => {
          ListItem() {
            Row({ space: 6 }) {
              Column({ space: 2 }) {
                Text(a.name + (a.role === 'admin' ? '（管理员）' : '')).fontSize(Theme.fsSub).fontColor(Theme.text1)
                Text(a.at.length > 0 ? ('创建于 ' + a.at) : '').fontSize(Theme.fsTag).fontColor(Theme.text3)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              if (a.role !== 'admin') {
                Button('升级管理员')
                  .height(28).fontSize(Theme.fsTag)
                  .fontColor(Theme.brand).backgroundColor(Theme.brandLight).borderRadius(14)
                  .hoverEffect(HoverEffect.Auto).onClick(() => { this.acctPromote(a.name); })
              }
              if (a.name !== this.bkAcct()) {
                Button('删除')
                  .height(28).fontSize(Theme.fsTag)
                  .fontColor(Theme.danger).backgroundColor(Theme.dangerBg).borderRadius(14)
                  .hoverEffect(HoverEffect.Auto).onClick(() => { this.acctDel(a.name); })
              }
            }
            .width('100%').padding({ top: 4, bottom: 4 })
          }
        }, (a: Acct) => a.name + ':' + a.role)
      }
      .height(240)
      .width('100%')

      TextInput({ placeholder: '新备份名（对方用它登录后自己设口令）', text: this.acctNewName })
        .height(42).fontSize(Theme.fsBody)
        .backgroundColor(Theme.fill).borderRadius(10)
        .padding({ left: 12, right: 12 })
        .onChange((v: string) => { this.acctNewName = v; })
      Button('添加备份名')
        .width('100%').height(42).fontSize(Theme.fsBody)
        .fontColor(Theme.textOnBrand).backgroundColor(Theme.brand).borderRadius(Theme.rPill)
        .hoverEffect(HoverEffect.Auto).onClick(() => { this.acctAdd(); })
      Text('管理员之间权限相同：都能添加 / 删除备份名、把别人升级成管理员。'
        + '备份名必须先在这里添加，对方才能用「备份名 + 口令」登录。')
        .fontSize(Theme.fsTag).fontColor(Theme.text3).width('100%')
    }
    .width('100%')
    .padding(Theme.padCard)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  keyTab() {
    Scroll() {
      Column({ space: Theme.gapCard }) {
        // 【2026-10-25 21:2x】车端握手结果常显：万一又出现「验签通过但没执行」，
        // 用户自己一眼能看出来，不必翻日志找 [ack] 行
        // 【2026-10-25 22:4x】钥匙有效期：半年的分享钥匙到期那天会突然开不了门，
        // 所以在界面上常显。永久钥匙（endTime 在 30 年以上）显示「永久有效」。
        // ── 账号：已登录 → 只显示账号与退出登录；未登录 → 登录表单 ──
        if (this.token.length > 0) {
          Column({ space: 12 }) {
            this.cardTitle({ title: '账号', right: '已登录' })

            Row() {
              Column({ space: 3 }) {
                Text(this.phone.length > 0 ? this.phone : '（账号）')
                  .fontSize(Theme.fsSection)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Theme.text1)
                Text('云端功能已授权 · 数字钥匙独立于账号')
                  .fontSize(Theme.fsTag)
                  .fontColor(Theme.text3)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Row({ space: 6 }) {
                Circle().width(7).height(7)
                  .fill(!this.cloudChecked ? Theme.text3 : (this.cloudOnline ? Theme.ok : Theme.warn))
                Text(!this.cloudChecked ? '检测中' : (this.cloudOnline ? '在线' : '离线'))
                  .fontSize(Theme.fsSub)
                  .fontColor(!this.cloudChecked ? Theme.text3 : (this.cloudOnline ? Theme.ok : Theme.warn))
              }
              .padding({ left: 10, right: 12, top: 5, bottom: 5 })
              .backgroundColor(!this.cloudChecked ? Theme.fill : (this.cloudOnline ? Theme.okBg : Theme.dangerBg))
              .borderRadius(Theme.rPill)
              .hoverEffect(HoverEffect.Auto).onClick(() => { this.checkCloudOnline(); })
            }
            .width('100%')
            .height(48)

            // 钥匙有效期：服务端账号记录为准，本地钥匙做对照
            if (this.keyValidText().length > 0 || this.keyEndServer.length > 0) {
              Column({ space: 3 }) {
                Row({ space: 8 }) {
                  Text('钥匙有效期')
                    .fontSize(Theme.fsTag)
                    .fontColor(Theme.text3)
                  Text(this.keyEndServer.length > 0 ? this.fmtEnd(this.keyEndServer) : this.keyValidText())
                    .fontSize(Theme.fsTag)
                    .fontColor((this.keyEndServer.length > 0 ? this.fmtEnd(this.keyEndServer) : this.keyValidText())
                      .indexOf('已过期') >= 0 ? Theme.dangerText : Theme.text2)
                    .layoutWeight(1)
                }
                .width('100%')

                if (this.keyEndServer.length > 0 && this.keyValidText().length > 0) {
                  Text('本地钥匙：' + this.keyValidText()
                    + (this.keyEndDiffers() ? ' · 与服务端不一致，建议点「刷新钥匙」' : ' · 与服务端一致'))
                    .fontSize(Theme.fsTag)
                    .fontColor(this.keyEndDiffers() ? Theme.warn : Theme.text3)
                    .width('100%')
                }
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 8, bottom: 8 })
              .backgroundColor(Theme.fill)
              .borderRadius(Theme.rPill)
              .hoverEffect(HoverEffect.Auto).onClick(() => { this.refreshKeyEndFromAccount(); })
            }

            this.hLine()

            Button('刷新钥匙（重新签发/激活）')
              .width('100%')
              .height(44)
              .fontSize(Theme.fsBody)
              .fontColor(Theme.brand)
              .backgroundColor(Theme.brandLight)
              .borderRadius(Theme.rPill)
              .hoverEffect(HoverEffect.Auto).onClick(() => { this.confirmRefreshKey(); })

            if (this.needAbandon) {
              Text('检测到钥匙在车端不被认可（110202 / 钥匙 v-1），可作废后重签一次')
                .fontSize(Theme.fsTag)
                .fontColor(Theme.warn)
                .width('100%')
            }

            if (this.needAbandon) {
            Button('作废旧车主钥匙并重签（车主号用不了时）')
              .width('100%')
              .height(44)
              .fontSize(Theme.fsBody)
              .fontColor(Theme.danger)
              .backgroundColor(Theme.noticeBg)
              .borderRadius(Theme.rPill)
              .hoverEffect(HoverEffect.Auto).onClick(() => { this.confirmAbandonOwnerKey(); })
            }

            Row({ space: 16 }) {
              Text('更换设备密钥（车端不认主号时）')
                .fontSize(Theme.fsTag)
                .fontColor(Theme.warn)
                .decoration({ type: TextDecorationType.Underline })
                .hoverEffect(HoverEffect.Auto).onClick(() => { this.confirmRotateDeviceKey(); })
              Text('还原设备密钥')
                .fontSize(Theme.fsTag)
                .fontColor(Theme.brand)
                .decoration({ type: TextDecorationType.Underline })
                .hoverEffect(HoverEffect.Auto).onClick(() => { this.confirmRestoreDeviceKey(); })
            }
            .width('100%')
            .justifyContent(FlexAlign.Start)

            Text('「更换设备密钥」会换一对新密钥并重签钥匙；「还原设备密钥」只是退回更换前那一份本地备份，不重签。'
              + '两个都只在“车边能连上却不解锁”时才用。')
              .fontSize(Theme.fsTag)
              .fontColor(Theme.text3)
              .width('100%')

            Button('退出登录')
              .width('100%')
              .height(44)
              .fontSize(Theme.fsBody)
              .fontColor(Theme.danger)
              .backgroundColor(Theme.dangerBg)
              .borderRadius(Theme.rPill)
              .hoverEffect(HoverEffect.Auto).onClick(() => { this.confirmLogout(); })

            Text('在其它设备登录同一账号时，本机会自动退出并提示')
              .fontSize(Theme.fsTag)
              .fontColor(Theme.text3)
              .width('100%')
          }
          .width('100%')
          .padding(Theme.padCard)
          .alignItems(HorizontalAlign.Start)
          .backgroundColor(Theme.card)
          .borderRadius(Theme.rCard)
          .shadow({ radius: 12, color: '#0D000000', offsetX: 0, offsetY: 2 })
        } else {
        Column({ space: 12 }) {
          this.cardTitle({ title: '账号', right: '' })

          TextInput({ placeholder: '手机号', text: this.phone })
            .height(44)
            .fontSize(Theme.fsBody)
            .backgroundColor(Theme.fill)
            .borderRadius(Theme.rBox)
            .padding({ left: 16, right: 16 })
            .onChange((v: string) => { this.phone = v; })

          Row({ space: 10 }) {
            TextInput({ placeholder: '短信验证码', text: this.code })
              .layoutWeight(1)
              .height(44)
              .fontSize(Theme.fsBody)
              .backgroundColor(Theme.fill)
              .borderRadius(Theme.rBox)
              .padding({ left: 16, right: 16 })
              .onChange((v: string) => { this.code = v; })
            Button('发码')
              .width(78)
              .height(44)
              .fontSize(Theme.fsBody)
              .fontColor(Theme.brand)
              .backgroundColor(Theme.brandLight)
              .borderRadius(Theme.rPill)
              .hoverEffect(HoverEffect.Auto).onClick(() => { this.doSendCode(); })
          }
          .width('100%')

          Button('登录')
            .width('100%')
            .height(44)
            .fontSize(Theme.fsBody)
            .fontWeight(FontWeight.Medium)
            .backgroundColor(Theme.brand)
            .borderRadius(Theme.rPill)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.doLogin(); })
        }
        .width('100%')
        .padding(Theme.padCard)
        .alignItems(HorizontalAlign.Start)
        .backgroundColor(Theme.card)
        .borderRadius(Theme.rCard)
        .shadow({ radius: 12, color: '#0D000000', offsetX: 0, offsetY: 2 })
        }

        // ── 数字钥匙：已签发 → 收起表单，只显示状态（以 keyData 实际内容为准）──
        if (this.hasKeyData()) {
          Column({ space: 0 }) {
            Row({ space: 10 }) {
              Text('⚿')
                .fontSize(15).fontColor(Theme.brand)
                .width(34).height(34).textAlign(TextAlign.Center)
                .backgroundColor(Theme.brandLight).borderRadius(10)

              Column({ space: 8 }) {
                Text('数字钥匙')
                  .fontSize(Theme.fsSection)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Theme.text1)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')

                Row({ space: 6 }) {
                  Row({ space: 6 }) {
                    Circle().width(7).height(7).fill(Theme.ok)
                    Text('已签发')
                      .fontSize(Theme.fsSub)
                      .fontColor(Theme.ok)
                  }
                  .padding({ left: 8, right: 10, top: 4, bottom: 4 })
                  .backgroundColor(Theme.okBg)
                  .borderRadius(Theme.rPill)

                  Text('清除')
                    .fontSize(Theme.fsSub)
                    .fontColor(Theme.dangerText)
                    .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                    .backgroundColor(Theme.dangerBg)
                    .borderRadius(Theme.rPill)
                    .hoverEffect(HoverEffect.Auto).onClick(() => { this.confirmClearKey(); })

                  Row({ space: 6 }) {
                    Circle().width(7).height(7)
                      .fill(this.bkBadgeOk ? Theme.ok : Theme.warn)
                    Text(this.bkBadgeOk ? '已备份' : (this.bkBadge.indexOf('检查中') >= 0 ? '检查备份…' : '未备份'))
                      .fontSize(Theme.fsSub)
                      .fontColor(this.bkBadgeOk ? Theme.ok : Theme.warn)
                  }
                  .padding({ left: 8, right: 10, top: 4, bottom: 4 })
                  .backgroundColor(this.bkBadgeOk ? Theme.okBg : '#FFF3E6')
                  .borderRadius(Theme.rPill)
                  .hoverEffect(HoverEffect.Auto).onClick(() => { this.refreshBackupBadge(); })
                }
                .width('100%')
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
            }
            .width('100%')
            .padding({ top: 10, bottom: 10 })

            this.hLine()
            this.dataRow({ label: '车辆 VIN', value: this.vin, warn: false })
            this.hLine()
            this.dataRow({ label: '钥匙', value: this.keyShort(), warn: false })
            this.hLine()
            this.dataRow({ label: '设备 ID', value: this.deviceId(), warn: false })
            this.hLine()
            Row() {
              Text('钥匙用不了？修复向导')
                .fontSize(Theme.fsSub)
                .fontColor(Theme.warn)
                .layoutWeight(1)
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(Theme.fsSection)
                .fontColor([Theme.warn])
            }
            .width('100%')
            .height(44)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.openKeyFixWizard().catch((e: Error) => this.log('[wizard] ' + e.message)); })

            Row() {
              Text(this.bkBadge)
                .fontSize(Theme.fsTag)
                .fontColor(Theme.text3)
                .layoutWeight(1)
            }
            .width('100%')
            .height(44)
          }
          .width('100%')
          .padding({ left: Theme.padCard, right: Theme.padCard, top: 2, bottom: 4 })
          .alignItems(HorizontalAlign.Start)
          .backgroundColor(Theme.card)
          .borderRadius(Theme.rCard)
          .shadow({ radius: 12, color: '#0D000000', offsetX: 0, offsetY: 2 })
        } else {
        Column({ space: 12 }) {
          this.cardTitle({ title: '数字钥匙', right: '' })

          Row({ space: 10 }) {
            TextInput({ placeholder: 'VIN', text: this.vin })
              .layoutWeight(1)
              .height(44)
              .fontSize(Theme.fsBody)
              .backgroundColor(Theme.fill)
              .borderRadius(Theme.rBox)
              .padding({ left: 16, right: 16 })
              .onChange((v: string) => { this.vin = v; Store.setStr('vin', v); })
            Button('签钥匙')
              .width(86)
              .height(44)
              .fontSize(Theme.fsBody)
              .fontWeight(FontWeight.Medium)
              .backgroundColor(Theme.brand)
              .borderRadius(Theme.rPill)
              .hoverEffect(HoverEffect.Auto).onClick(() => { this.doProvision(); })
          }
          .width('100%')

          this.hLine()

          Row() {
            Text('状态')
              .fontSize(Theme.fsBody)
              .fontColor(Theme.text2)
            Blank()
            Text(this.keyInfo)
              .fontSize(Theme.fsSub)
              .fontColor(Theme.text1)
              .textAlign(TextAlign.End)
              .layoutWeight(1)
              .maxLines(3)
          }
          .width('100%')
          .constraintSize({ minHeight: 32 })

          this.hLine()

          Row() {
            Text('设备 ID')
              .fontSize(Theme.fsBody)
              .fontColor(Theme.text2)
            Blank()
            Text(this.deviceId())
              .fontSize(Theme.fsSub)
              .fontColor(Theme.text1)
          }
          .width('100%')
          .height(40)
        }
        .width('100%')
        .padding(Theme.padCard)
        .alignItems(HorizontalAlign.Start)
        .backgroundColor(Theme.card)
        .borderRadius(Theme.rCard)
        .shadow({ radius: 12, color: '#0D000000', offsetX: 0, offsetY: 2 })
        }

        // ── 应用更新 ──
        Column({ space: 12 }) {
          Row({ space: 10 }) {
            Text('↻')
              .fontSize(15).fontColor(Theme.brand)
              .width(34).height(34).textAlign(TextAlign.Center)
              .backgroundColor(Theme.brandLight).borderRadius(10)
            Text('应用更新')
              .fontSize(Theme.fsSection)
              .fontWeight(FontWeight.Medium)
              .fontColor(Theme.text1)
              .layoutWeight(1)
            Text(this.curVerName.length > 0 ? ('当前 ' + this.curVerName) : '当前版本未知')
              .fontSize(Theme.fsSub)
              .fontColor(Theme.text3)
          }
          .width('100%')

          if (this.newVerName.length > 0) {
            Column({ space: 6 }) {
              Row() {
                Text('发现新版本 ' + this.newVerName)
                  .fontSize(Theme.fsBody)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Theme.brand)
                  .layoutWeight(1)
                Text(this.newVerMeta)
                  .fontSize(Theme.fsTag)
                  .fontColor(Theme.text3)
              }
              .width('100%')
              ForEach(this.newVerNotes, (n: string) => {
                Text('· ' + n)
                  .fontSize(Theme.fsSub)
                  .fontColor(Theme.text2)
                  .width('100%')
              }, (n: string, i: number) => String(i) + n)
            }
            .width('100%')
            .padding(Theme.sp3)
            .backgroundColor(Theme.brandLight)
            .borderRadius(Theme.rBox)
            .alignItems(HorizontalAlign.Start)
          }

// 已是最新时，常显当前版本的更新内容（与安卓一致）
          if (this.newVerName.length === 0 && this.curVerNotes.length > 0) {
            Row({ space: 6 }) {
              Text('本版本更新内容（' + this.curVerName + '）')
                .fontSize(Theme.fsSub)
                .fontColor(Theme.text2)
                .layoutWeight(1)
              Text(this.showCurNotes ? '收起' : '展开')
                .fontSize(Theme.fsSub)
                .fontColor(Theme.brand)
                .padding({ left: 8, right: 8, top: 2, bottom: 2 })
                .hoverEffect(HoverEffect.Auto).onClick(() => { this.showCurNotes = !this.showCurNotes; })
            }
            .width('100%')
          }

          if (this.showCurNotes && this.newVerName.length === 0 && this.curVerNotes.length > 0) {
            Column({ space: 6 }) {
              ForEach(this.curVerNotes, (n: string) => {
                Text('· ' + n)
                  .fontSize(Theme.fsSub)
                  .fontColor(Theme.text2)
                  .width('100%')
              }, (n: string, i2: number) => 'cur' + String(i2) + n)
            }
            .width('100%')
            .padding(Theme.sp3)
            .backgroundColor(Theme.fill)
            .borderRadius(Theme.rBox)
            .alignItems(HorizontalAlign.Start)
          }

          if (this.dlPct >= 0 && this.dlPct < 100) {
            Row({ space: 10 }) {
              Progress({ value: this.dlPct, total: 100, type: ProgressType.Linear })
                .layoutWeight(1)
                .color(Theme.brand)
              Text(this.dlPct + '%')
                .fontSize(Theme.fsSub)
                .fontColor(Theme.text1)
            }
            .width('100%')
          }

          if (this.newVerName.length > 0) {
            Button(this.updateBusy ? '处理中…' : '下载并安装')
              .width('100%')
              .height(44)
              .fontSize(Theme.fsBody)
              .fontWeight(FontWeight.Medium)
              .backgroundColor(Theme.brand)
              .borderRadius(Theme.rPill)
              .enabled(!this.updateBusy)
              .opacity(this.updateBusy ? 0.6 : 1)
              .hoverEffect(HoverEffect.Auto).onClick(() => { this.downloadUpdate(); })
          } else {
            Button(this.updateBusy ? '检查中…' : '检查更新')
              .width('100%')
              .height(44)
              .fontSize(Theme.fsBody)
              .fontColor(Theme.brand)
              .backgroundColor(Theme.brandLight)
              .borderRadius(Theme.rPill)
              .enabled(!this.updateBusy)
              .hoverEffect(HoverEffect.Auto).onClick(() => { this.checkUpdate(true); })
          }

          if (this.updateMsg.length > 0) {
            Text(this.updateMsg)
              .fontSize(Theme.fsSub)
              .fontColor(Theme.text2)
              .width('100%')
          }
          if (this.dlSavedPath.length > 0) {
            Text('已保存: ' + this.dlSavedPath)
              .fontSize(Theme.fsTag)
              .fontColor(Theme.ok)
              .width('100%')
              .maxLines(2)
          }
          // 【2026-11-15 09:2x】只有「发现新版本」时才解释安装步骤：
          // 已是最新时屏幕上只有「检查更新」，写「点『下载并安装』」等于指一个不存在的按钮。
          if (this.newVerName.length > 0) {
            Text('点「下载并安装」会下载后直接弹出系统「选择打开方式」，选 HoKit 或 小白调试助手即可安装；'
              + '没弹出来的话包会落在「下载」目录。鸿蒙不允许三方应用自己装包，最后一步必须你点一下。')
              .fontSize(Theme.fsTag)
              .fontColor(Theme.text3)
              .width('100%')
          }
        }
        .width('100%')
        .padding(Theme.padCard)
        .alignItems(HorizontalAlign.Start)
        .backgroundColor(Theme.card)
        .borderRadius(Theme.rCard)
        .shadow({ radius: 12, color: '#0D000000', offsetX: 0, offsetY: 2 })

          // ── 自动解锁判定阈值：现场可调（改完立即生效，存本地）──
          Column({ space: 2 }) {
            Row({ space: 10 }) {
              Text('◇')
                .fontSize(15).fontColor(Theme.brand)
                .width(34).height(34).textAlign(TextAlign.Center)
                .backgroundColor(Theme.brandLight).borderRadius(10)
              Text('自动解锁判定')
                .fontSize(Theme.fsSection)
                .fontWeight(FontWeight.Medium)
                .fontColor(Theme.text1)
                .layoutWeight(1)
              Text('当前：' + this.presetName())
                .fontSize(Theme.fsTag)
                .fontColor(Theme.brand)
                .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                .backgroundColor(Theme.okBg)
                .borderRadius(9)
              // 展开/收拢只用图标（鸿蒙系统风格的细圆头 chevron，展开时转 180°）
              SymbolGlyph($r('sys.symbol.chevron_down'))
                .fontSize(Theme.fsSection)
                .fontColor([Theme.text3])
                .rotate({ angle: this.thOpen ? 180 : 0 })
            }
            .width('100%')
            .padding({ top: 2, bottom: 2 })
            .hoverEffect(HoverEffect.Auto).onClick(() => {
              this.thOpen = !this.thOpen;
              Store.setStr('thOpen', this.thOpen ? '1' : '0');
              this.log('[cfg] 自动解锁判定面板 ' + (this.thOpen ? '展开' : '收拢'));
            })

            if (this.thOpen) {
            // 远 / 中 / 近 / 自定义
            Row({ space: 8 }) {
              ForEach(['近', '中', '远', '自定义'], (n: string) => {
                Text(n)
                  .fontSize(Theme.fsBody)
                  .fontColor(this.presetName() === n ? Theme.textOnBrand : Theme.text2)
                  .backgroundColor(this.presetName() === n ? Theme.brand : Theme.fill)
                  .padding({ left: 14, right: 14, top: 7, bottom: 7 })
                  .borderRadius(Theme.rPill)
                  .hoverEffect(HoverEffect.Auto).onClick(() => { this.applyPreset(n); })
              }, (n: string) => n)
            }
            .width('100%')
            .padding({ top: 8, bottom: 4 })

            this.thRow(0, '建连门槛（多远开始连）', '调高=更近才连 / 调低=更远就连；实际会提前到「发送解锁门槛 −7dBm」，让车端先自己解锁')
            this.hLine()
            this.thRow(1, '保持门槛（低了就断链上锁）', '调高=稍弱就锁 / 调低=更抗干扰；会自动跟住建连门槛')
            this.hLine()
            this.thRow(2, '抖动拍数（连续几拍才断）', '越大越不容易误锁')
            this.hLine()
            this.thRow(3, '平滑样本（RSSI 取平均）', '越大越稳但反应慢')
            this.hLine()
            // 【b6091】发解锁帧门槛：可拖动/点按，改完立即按新值判
            Column({ space: 4 }) {
              Row({ space: 8 }) {
                Column({ space: 2 }) {
                  Text('发送解锁门槛')
                    .fontSize(Theme.fsBody)
                    .fontColor(Theme.text1)
                  Text('信号达到这个强度才发蓝牙解锁帧；调低=稍弱也发，调高=更近才发')
                    .fontSize(Theme.fsTag)
                    .fontColor(Theme.text3)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Text('−')
                  .fontSize(Theme.fsSection)
                  .fontColor(Theme.brand)
                  .width(32)
                  .height(32)
                  .textAlign(TextAlign.Center)
                  .borderRadius(16)
                  .backgroundColor(Theme.fill)
                  .hoverEffect(HoverEffect.Auto)
                  .onClick(() => { this.setSendDb(this.thSend - 1); })
                Text(String(this.thSend) + ' dBm')
                  .fontSize(Theme.fsBody)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Theme.brand)
                  .width(76)
                  .textAlign(TextAlign.Center)
                Text('+')
                  .fontSize(Theme.fsSection)
                  .fontColor(Theme.brand)
                  .width(32)
                  .height(32)
                  .textAlign(TextAlign.Center)
                  .borderRadius(16)
                  .backgroundColor(Theme.fill)
                  .hoverEffect(HoverEffect.Auto)
                  .onClick(() => { this.setSendDb(this.thSend + 1); })
              }
              .width('100%')

              Slider({
                value: this.thSend,
                min: -100,
                max: -50,
                step: 1,
                style: SliderStyle.OutSet
              })
                .width('100%')
                .selectedColor(Theme.brand)
                .blockColor(Theme.card)
                .trackColor(Theme.fill)
                .onChange((v: number, mode: SliderChangeMode) => {
                  // 【b6093】拖动中只改值（实时生效），不写日志不写盘；松手才应用 + 存盘 + 记一行
                  this.thSend = Math.round(v);
                  if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                    this.applyTh();
                  } else if (this.unlockEngine !== null) {
                    this.unlockEngine.setUnlockSendRssiQuiet(this.thSend);
                  }
                })
            }
            .width('100%')
            .padding({ top: 7, bottom: 7 })

            this.hLine()
            Row({ space: 8 }) {
              Column({ space: 2 }) {
                Text('严格按阈值建连')
                  .fontSize(Theme.fsBody)
                  .fontColor(Theme.text1)
                Text('开：打开 App/亮屏/重连都先扫描，够近才建连（慢 1~3 秒）')
                  .fontSize(Theme.fsTag)
                  .fontColor(Theme.text3)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Toggle({ type: ToggleType.Switch, isOn: this.strictGate })
                .selectedColor(Theme.brand)
                .onChange((on: boolean) => {
                  this.strictGate = on;
                  Store.setStr('strictGate', on ? '1' : '0');
                  if (this.unlockEngine !== null) {
                    this.unlockEngine.setStrictGate(on);
                  }
                  this.log('[cfg] 严格按阈值建连 = ' + (on ? '开' : '关'));
                })
            }
            .width('100%')
            .padding({ top: 8, bottom: 4 })

            Text('提示：车端自己也在判距离。上表改的是我们这一侧的连接节奏，调完请在车边实测一次再定。')
              .fontSize(Theme.fsTag)
              .fontColor(Theme.text3)
              .width('100%')
              .margin({ top: 6 })
            }
          }
          .width('100%')
          .padding(Theme.padCard)
          .alignItems(HorizontalAlign.Start)
          .backgroundColor(Theme.card)
          .borderRadius(Theme.rCard)
          .shadow({ radius: 12, color: '#0D000000', offsetX: 0, offsetY: 2 })

        // ── 分享：官方分享 + 本地钥匙分享 ──
        Column({ space: 10 }) {
          // 标题行：点击展开 / 收拢（箭头跟着转，不写文字）
          Row({ space: 10 }) {
            Text('⇪')
              .fontSize(15).fontColor(Theme.brand)
              .width(34).height(34).textAlign(TextAlign.Center)
              .backgroundColor(Theme.brandLight).borderRadius(10)
            Text('分享')
              .fontSize(Theme.fsSection)
              .fontWeight(FontWeight.Medium)
              .fontColor(Theme.text1)
              .layoutWeight(1)
            // 和「自动解锁判定」同一套鸿蒙系统风格 chevron（不用文字箭头），展开时转 180°
            SymbolGlyph($r('sys.symbol.chevron_down'))
              .fontSize(Theme.fsSection)
              .fontColor([Theme.text3])
              .rotate({ angle: this.shareOpen ? 180 : 0 })
          }
          .width('100%')
          .hoverEffect(HoverEffect.Auto).onClick(() => {
            this.shareOpen = !this.shareOpen;
            if (this.shareOpen) {
              this.refreshLocalShares();
            }
          })

          if (this.shareOpen) {

          // 官方分享
          Text('官方分享')
            .fontSize(Theme.fsTag)
            .fontColor(Theme.text2)
            .width('100%')
          Row({ space: 8 }) {
            Text('分享给其他手机号').fontSize(Theme.fsSub).fontColor(Theme.brand).layoutWeight(1)
            SymbolGlyph($r('sys.symbol.chevron_right'))
              .fontSize(Theme.fsSection)
              .fontColor([Theme.brand])
          }
          .width('100%').height(40)
          .hoverEffect(HoverEffect.Auto).onClick(() => { this.openShareKey(); })
          Row({ space: 8 }) {
            Text('已分享的人' + (this.shareRecs().length > 0 ? '（' + this.shareRecs().length + '）' : ''))
              .fontSize(Theme.fsSub).fontColor(Theme.brand).layoutWeight(1)
            SymbolGlyph($r('sys.symbol.chevron_right'))
              .fontSize(Theme.fsSection)
              .fontColor([Theme.brand])
          }
          .width('100%').height(40)
          .hoverEffect(HoverEffect.Auto).onClick(() => { this.openShareList(); })

          Divider().color(Theme.line)

          // 本地钥匙分享
          Text('本地钥匙分享')
            .fontSize(Theme.fsTag)
            .fontColor(Theme.text2)
            .width('100%')
          Text('不走官方云端：输入对方「备份名」，把当前这把钥匙（含登录态）加密分享过去；'
            + '对方用那个备份名登录备份区即可恢复')
            .fontSize(Theme.fsTag)
            .fontColor(Theme.text3)
            .width('100%')

          TextInput({ placeholder: '目标备份名', text: this.shareTargetName })
            .height(40).fontSize(Theme.fsBody)
            .backgroundColor(Theme.fill).borderRadius(10)
            .padding({ left: 12, right: 12 })
            .onChange((v: string) => { this.shareTargetName = v; })
          TextInput({ placeholder: '分享天数（留空=永久）', text: this.shareDaysText })
            .height(40).fontSize(Theme.fsBody)
            .type(InputType.Number)
            .backgroundColor(Theme.fill).borderRadius(10)
            .padding({ left: 12, right: 12 })
            .onChange((v: string) => { this.shareDaysText = v; })

          Row({ space: 10 }) {
            Button(this.shareBusy ? '处理中…' : '分享当前钥匙')
              .layoutWeight(1).height(40).fontSize(Theme.fsSub)
              .fontColor(Theme.textOnBrand).backgroundColor(Theme.brand).borderRadius(Theme.rPill)
              .enabled(!this.shareBusy)
              .hoverEffect(HoverEffect.Auto).onClick(() => { this.doLocalShare(); })
            Button('刷新')
              .height(40).fontSize(Theme.fsSub)
              .fontColor(Theme.brand).backgroundColor(Theme.brandLight).borderRadius(Theme.rPill)
              .hoverEffect(HoverEffect.Auto).onClick(() => { this.refreshLocalShares(); })
          }
          .width('100%')

          if (this.shareOutMsg.length > 0) {
            Text(this.shareOutMsg)
              .fontSize(Theme.fsTag).fontColor(Theme.text3).width('100%')
          }

          Text('我分享出去的').fontSize(Theme.fsTag).fontColor(Theme.text2).width('100%')
          ForEach(this.shareOut, (it: ShareItem) => {
            Row({ space: 6 }) {
              Column({ space: 2 }) {
                Text('→ ' + it.target).fontSize(Theme.fsSub).fontColor(Theme.text1)
                Text(it.days <= 0 ? '永久' : (it.days + ' 天 · 剩 ' + Share.leftText(it.expireAt)))
                  .fontSize(Theme.fsTag).fontColor(Theme.text3)
              }
              .alignItems(HorizontalAlign.Start).layoutWeight(1)
              Button('改天数')
                .height(28).fontSize(Theme.fsTag)
                .fontColor(Theme.brand).backgroundColor(Theme.brandLight).borderRadius(14)
                .hoverEffect(HoverEffect.Auto).onClick(() => { this.editShareDays(it); })
              Button('撤销')
                .height(28).fontSize(Theme.fsTag)
                .fontColor(Theme.danger).backgroundColor(Theme.dangerBg).borderRadius(14)
                .hoverEffect(HoverEffect.Auto).onClick(() => { this.revokeShare(it); })
            }
            .width('100%').padding({ top: 4, bottom: 4 })
          }, (it: ShareItem) => it.owner + '->' + it.target)
          if (this.shareOut.length === 0) {
            Text('还没有分享出去的钥匙').fontSize(Theme.fsTag).fontColor(Theme.text3).width('100%')
          }

          Text('分享给我的').fontSize(Theme.fsTag).fontColor(Theme.text2).width('100%')
          ForEach(this.shareIn, (it: ShareItem) => {
            Row({ space: 6 }) {
              Column({ space: 2 }) {
                Text('来自 ' + it.owner).fontSize(Theme.fsSub).fontColor(Theme.text1)
                Text('剩 ' + Share.leftText(it.expireAt) + ' · ' + it.createdAt)
                  .fontSize(Theme.fsTag).fontColor(Theme.text3)
              }
              .alignItems(HorizontalAlign.Start).layoutWeight(1)
              Button('恢复')
                .height(28).fontSize(Theme.fsTag)
                .fontColor(Theme.brand).backgroundColor(Theme.brandLight).borderRadius(14)
                .hoverEffect(HoverEffect.Auto).onClick(() => { this.useSharedKey(it); })
            }
            .width('100%').padding({ top: 4, bottom: 4 })
          }, (it: ShareItem) => it.owner + '->' + it.target + it.createdAt)
          if (this.shareIn.length === 0) {
            Text('没有人分享钥匙给你').fontSize(Theme.fsTag).fontColor(Theme.text3).width('100%')
          }
          }
        }
        .width('100%')
        .padding(Theme.padCard)
        .alignItems(HorizontalAlign.Start)
        .backgroundColor(Theme.card)
        .borderRadius(Theme.rCard)
        .shadow({ radius: 12, color: '#0D000000', offsetX: 0, offsetY: 2 })

        // ── 身份备份：收成一行，点开弹层操作（省版面）──
        Row({ space: 10 }) {
          Text('⛨')
            .fontSize(15).fontColor(Theme.brand)
            .width(34).height(34).textAlign(TextAlign.Center)
            .backgroundColor(Theme.brandLight).borderRadius(10)
          Column({ space: 2 }) {
            Text('身份备份 / 恢复')
              .fontSize(Theme.fsSection)
              .fontWeight(FontWeight.Medium)
              .fontColor(Theme.text1)
            Text('重装 / 换机 / 换密钥时用')
              .fontSize(Theme.fsTag)
              .fontColor(Theme.text3)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          // 整行都可点，不需要「打开」按钮；用一个箭头表示可进入
          SymbolGlyph($r('sys.symbol.chevron_right'))
            .fontSize(18)
            .fontColor([Theme.text3])
        }
        .width('100%')
        .padding(Theme.padCard)
        .backgroundColor(Theme.card)
        .borderRadius(Theme.rCard)
        .shadow({ radius: 12, color: '#0D000000', offsetX: 0, offsetY: 2 })
        .hoverEffect(HoverEffect.Auto).onClick(() => { this.showBackupSheet = true; })
        .bindSheet($$this.showBackupSheet, this.backupSheet(), {
          height: SheetSize.MEDIUM,
          dragBar: true,
          showClose: true,
          title: { title: '身份备份 / 恢复' }
        })
        // 注意：一个组件只能挂一个 bindSheet。管理员弹层挂在钥匙页最外层的 Scroll 上（见 keyTab 结尾），
        // 早先挂在这一行上导致「身份备份」弹不开。

        // ── 提示 ──
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.exclamationmark_circle'))
            .fontSize(Theme.fsSection)
            .fontColor([Theme.noticeText])
          // 【2026-11-15 09:2x】按实际机制改文案：设备私钥存在应用沙箱（Key.ets），
          // 卸载即清 → 设备 ID 变、旧钥匙失效；但备份里带 devicePriDer/devicePubDer/keyData/token，
          // 恢复即可满血回来。主号另有「账号+VIN 判重」的坑（110202），必须写作废不可。
          Text('卸载会清掉本机设备密钥 → 设备 ID 变、已签发的钥匙失效；主号重新签发还会被服务端判重（110202），需先作废旧钥匙。\n'
            + '要重装/换机：先在「身份备份/恢复」备份，装回来用备份名 + 口令恢复，设备 ID 与钥匙都能原样回来。')
            .fontSize(Theme.fsSub)
            .fontColor(Theme.noticeText)
            .layoutWeight(1)
        }
        .width('100%')
        .padding(Theme.sp3)
        .backgroundColor(Theme.noticeBg)
        .borderRadius(Theme.rCard)
        .alignItems(VerticalAlign.Top)
      }
      .width('100%')
      .padding({ left: Theme.padPage, right: Theme.padPage, top: 4, bottom: 20 })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    // 管理员：备份名管理（挂在页面 Scroll 上，避免与「身份备份」行的 bindSheet 冲突）
    .bindSheet($$this.acctOpen, this.acctAdminSheet(), {
      height: SheetSize.MEDIUM,
      dragBar: true,
      showClose: true,
      title: { title: '管理备份名（管理员）' }
    })
  }

  /**
   * 车到底在不在开。
   * 【2026-10-30 10:2x】原来只看 carLoc.speed < 1，而 Traccar 停稳后车机就不再上报，
   * 最后一条位置往往还带着"滑行到停"的速度 → 永远显示行驶中。
   * 现在优先用服务端的 moving 判定（新鲜度 ≤5 分钟 + 近 3 条平均 ≥1.5 节），
   * 服务端是旧版没有该字段时退回老逻辑。
   */
  private carMoving(): boolean {
    if (this.carLoc === null) {
      return false;
    }
    const m = this.carLoc.moving;
    if (m !== undefined && m !== null) {
      return m;
    }
    return this.carLoc.speed >= 1 && this.carLoc.ageSec <= 300;
  }

  /** 「车的蓝牙」一行文案：名字 @ MAC · 最近连接时间（都来自 Store，引擎每次认出车时更新） */
  private bleCarLine(): string {
    const nm = Store.str('carBleName', '');
    const mac = Store.str('carBleMac', '');
    const at = Store.str('carBleAt', '');
    if (nm.length === 0 && mac.length === 0) {
      return '未记录（连上一次就会记住）';
    }
    let s = nm.length > 0 ? nm : '（无名）';
    if (mac.length > 0) {
      s += '  ' + mac;
    }
    if (at.length > 0) {
      s += '  · ' + at;
    }
    return s;
  }

  /** 授权用户摘要文案 */
  private authSummary(): string {
    const n = this.authList().length;
    return n > 0 ? (n + ' 人') : '无';
  }

  /** 授权用户解析成数组 */
  private authList(): Record<string, string>[] {
    if (this.authUsers.length <= 2) {
      return [];
    }
    try {
      return JSON.parse(this.authUsers) as Record<string, string>[];
    } catch (e) {
      return [];
    }
  }

  // ═══════════════════════ 调试 ═══════════════════════
  /** 保存高德 Key 并当场用一个真实坐标验证 */
  private async saveAmapKey(): Promise<void> {
    const k: string = this.amapKeyIn.trim();
    if (k.length < 20) {
      this.amapKeyMsg = 'Key 太短了（高德 Web 服务 Key 一般是 32 位）';
      return;
    }
    this.amapKeyBusy = true;
    this.amapKeyMsg = '正在用这个 Key 解析当前位置…';
    try {
      // 用哪个坐标验证都行：车位置 → 手机位置 → 市中心默认坐标兜底
      const lat: number = this.cloudLat > 0 ? this.cloudLat
        : (this.phoneLocLat > 0 ? this.phoneLocLat : 30.6598);
      const lon: number = this.cloudLon > 0 ? this.cloudLon
        : (this.phoneLocLon > 0 ? this.phoneLocLon : 104.0633);
      let ok: boolean = false;
      let got: string = '';
      const order = CarLocApi.hostOrder();
      for (let oi = 0; oi < order.length && !ok; oi++) {
        const hi = order[oi];
        try {
          const url = CarLocApi.HOSTS[hi] + '/geocode?lat=' + lat.toFixed(6) + '&lon=' + lon.toFixed(6)
            + '&ak=' + encodeURIComponent(k);
          const txt = await CarLocApi.getTextRaw(url, 4000, 15000);
          const o = JSON.parse(txt) as Record<string, Object>;
          if (o['ok'] === true) {
            got = String(o['detail'] !== undefined && o['detail'] !== null ? o['detail'] : (o['address'] ?? ''));
            const hood = o['neighbourhood'];
            if (hood !== undefined && hood !== null && String(hood).length > 0) {
              got = String(hood) + ' · ' + got;
            }
            ok = true;
            CarLocApi.lastOkHost = hi;
          }
        } catch (e) {
          this.log('[geo] Key 验证 ' + CarLocApi.HOSTS[hi] + ' 失败: ' + (e as Error).message);
        }
      }
      if (ok) {
        Store.setStr('amapKey', k);
        this.cloudAddr = got;
        this.amapKeyMsg = '已生效 ✓ ' + got;
        this.log('[geo] 高德 Key 已保存并生效: ' + got);
      } else {
        this.amapKeyMsg = '服务端没接受这个 Key（可能不是「Web服务」类型），暂时仍用免 key 地址解析';
      }
    } catch (e) {
      this.amapKeyMsg = '验证失败: ' + (e as Error).message;
    }
    this.amapKeyBusy = false;
  }

  // ═══════════════ 调试日志：解析 / 过滤 / 着色 ═══════════════

  /** "12:34:56 [bt] xxx" → "12:34:56" */
  private logTimeOf(l: string): string {
    return l.length >= 8 ? l.substring(0, 8) : '';
  }

  /** "12:34:56 [bt] xxx" → "[bt]"；没有 tag 返回空串 */
  private logTagOf(l: string): string {
    const rest = l.length > 9 ? l.substring(9) : l;
    if (!rest.startsWith('[')) {
      return '';
    }
    const j = rest.indexOf(']');
    if (j < 2 || j > 14) {
      return '';
    }
    return rest.substring(0, j + 1);
  }

  /** 去掉时间戳后的正文 */
  private logMsgOf(l: string): string {
    return l.length > 9 ? l.substring(9) : l;
  }

  /** 级别：3 错误 / 2 警告 / 1 成功 / 0 普通 */
  private logLevelOf(l: string): number {
    if (l.indexOf('✗') >= 0 || l.indexOf('失败') >= 0 || l.indexOf('异常') >= 0
      || l.indexOf('错误') >= 0 || l.indexOf('Error') >= 0) {
      return 3;
    }
    if (l.indexOf('⚠') >= 0 || l.indexOf('WARN') >= 0) {
      return 2;
    }
    if (l.indexOf('✅') >= 0 || l.indexOf('成功') >= 0 || l.indexOf('已解锁') >= 0
      || l.indexOf('已闭锁') >= 0) {
      return 1;
    }
    return 0;
  }

  /** 按筛选项匹配一行 */
  private logMatchOf(l: string, f: string): boolean {
    if (f === '全部') {
      return true;
    }
    if (f === '错误') {
      return this.logLevelOf(l) >= 2;
    }
    if (f === '蓝牙') {
      return l.indexOf('[bt') >= 0 || l.indexOf('[ble') >= 0 || l.indexOf('[scan') >= 0;
    }
    if (f === '钥匙') {
      return l.indexOf('[key') >= 0 || l.indexOf('[sign') >= 0 || l.indexOf('[ack') >= 0;
    }
    if (f === '云端') {
      return l.indexOf('[api') >= 0 || l.indexOf('[cloud') >= 0 || l.indexOf('[cmd') >= 0
        || l.indexOf('[rvc') >= 0;
    }
    if (f === '定位') {
      return l.indexOf('[loc') >= 0;
    }
    if (f === '地图') {
      return l.indexOf('[map') >= 0 || l.indexOf('[phoneloc') >= 0;
    }
    return true;
  }

  /** 当前筛选后的日志（保持时间倒序） */
  private logsView(): string[] {
    if (this.logFilter === '全部') {
      return this.logs;
    }
    return this.logs.filter((l: string) => this.logMatchOf(l, this.logFilter));
  }

  /** 一行日志：时间弱化 + tag 胶囊 + 正文按级别着色；点一行复制它 */
  @Builder
  logRow(l: string) {
    Row({ space: 6 }) {
      // 时间固定 46 宽：长消息换行时正文不会被时间挤成锯齿状
      Text(this.logTimeOf(l))
        .fontSize(Theme.fsTag)
        .fontColor(Theme.text3)
        .fontFamily('monospace')
        .width(46)
        .textAlign(TextAlign.Start)
      if (this.logTagOf(l).length > 0) {
        Text(this.logTagOf(l))
          .fontSize(9)
          .fontColor(Theme.brand)
          .backgroundColor(Theme.brandLight)
          .borderRadius(4)
          .padding({ left: 4, right: 4, top: 1, bottom: 1 })
      }
      Text(this.logMsgOf(l))
        .fontSize(11)
        .fontColor(this.logLevelOf(l) === 3 ? Theme.dangerText
          : (this.logLevelOf(l) === 2 ? Theme.warnText
            : (this.logLevelOf(l) === 1 ? Theme.okText : Theme.text1)))
        .fontFamily('monospace')
        .lineHeight(17)
        .layoutWeight(1)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .padding({ top: 4, bottom: 4 })
    .hoverEffect(HoverEffect.Auto).onClick(() => { this.copyLogLine(l); })
  }

  /** 复制当前筛选下的全部日志 */
  private async copyLogs(): Promise<void> {
    const arr = this.logsView();
    if (arr.length === 0) {
      this.toast('没有可复制的日志');
      return;
    }
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, arr.join('\n'));
      await pasteboard.getSystemPasteboard().setData(data);
      this.toast('已复制 ' + arr.length + ' 行');
    } catch (e) {
      this.toast('复制失败: ' + (e as Error).message);
    }
  }

  /** 复制单行 */
  private async copyLogLine(l: string): Promise<void> {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, l);
      await pasteboard.getSystemPasteboard().setData(data);
      this.toast('已复制该行');
    } catch (e) {
      this.toast('复制失败: ' + (e as Error).message);
    }
  }

  /**
   * 【2026-10-29 23:5x】改回系统级 CustomDialog（DialogAlignment.Center），
   * 和「发现新版本」那个弹窗同一套 —— 位置由系统算，不会被页面布局挤到底部。
   */

  /** 直进直出：动作发送定时器（长按期间每 500ms 一帧）与自动停止计时 */
  private parkTimer: number = -1;
  private parkAutoStop: number = -1;
  private parkDir: number = 0;

  /** 长按开始：立刻发一帧，然后每 500ms 重发（官方也是连续发） */
  private parkMoveStart(dir: number): void {
    this.noteCmd();
    const eng = this.unlockEngine;
    if (eng === null || eng === undefined) {
      this.toast('引擎未启动，先在车控页连一次蓝牙');
      return;
    }
    // 距离门限：信号弱于 -90dBm 一律不发（离车太远，误触风险）
    if (this.unlockRssi !== 0 && this.unlockRssi < Rssi.SEND_MIN) {
      this.toast('信号太弱（' + this.unlockRssi + ' dBm），请靠近车辆');
      this.log('[rpa] 拒绝下发：RSSI ' + this.unlockRssi + ' < ' + Rssi.SEND_MIN);
      return;
    }
    this.parkDir = dir;
    this.log('[rpa] 长按开始 方向=' + (dir === 1 ? '前进' : '后退'));
    this.sendParkDirOnce(dir);
    if (this.parkTimer !== -1) {
      clearInterval(this.parkTimer);
    }
    this.parkTimer = setInterval(() => { this.sendParkDirOnce(this.parkDir); }, 500);
    // 兜底：12 秒无论如何自动停（防手指按住忘记松）
    if (this.parkAutoStop !== -1) {
      clearTimeout(this.parkAutoStop);
    }
    this.parkAutoStop = setTimeout(() => { this.parkMoveStop(); }, 12000);
  }

  private sendParkDirOnce(dir: number): void {
    const eng = this.unlockEngine;
    if (eng === null || eng === undefined) {
      return;
    }
    eng.sendParkAction(dir).catch(() => {});
  }

  /** 松手：停定时器 + 发暂停帧（子码 3，官方实测松手就是这条） */
  private parkMoveStop(): void {
    // 只有真的在移动时才补暂停帧（关页面/切后台也会走到这里，不该白发帧）
    const wasMoving = this.parkDir !== 0;
    this.parkDir = 0;
    if (this.parkTimer !== -1) {
      clearInterval(this.parkTimer);
      this.parkTimer = -1;
    }
    if (this.parkAutoStop !== -1) {
      clearTimeout(this.parkAutoStop);
      this.parkAutoStop = -1;
    }
    const eng = this.unlockEngine;
    if (eng === null || eng === undefined) {
      return;
    }
    if (!wasMoving) {
      return;
    }
    this.log('[rpa] 松手 → 发暂停帧');
    eng.sendParkAction(3).catch(() => {});
  }

  /** 急停：显式停止帧（子码 0） */
  private parkHardStop(): void {
    this.parkMoveStop();
    const eng = this.unlockEngine;
    if (eng === null || eng === undefined) {
      return;
    }
    this.log('[rpa] 急停 → 发停止帧');
    eng.sendParkAction(0).catch(() => {});
    this.toast('已发急停');
  }

  /**
   * 车辆能力位图：官方 queryEntryConfiguration 返回的 22 个数字键 → boolean。
   * 键义来自 com/hezhong/vehicle/control/entity/CarEntryConfigInfo.java 的 @SerializedName。
   * 这是「这台车到底有哪些功能」的唯一权威来源 —— 官方 App 的每个入口显不显示，读的就是它。
   */
  private capNameOf(key: string): string {
    if (key === '1') { return '能量流'; }
    if (key === '2') { return '车辆健康'; }
    if (key === '3') { return 'OTA 升级'; }
    if (key === '4') { return '360 寻车'; }
    if (key === '5') { return '行车数据'; }
    if (key === '6') { return '遥控泊车 RPA'; }
    if (key === '7') { return 'NNP 智驾'; }
    if (key === '8') { return '守卫模式'; }
    if (key === '9') { return '发送到车'; }
    if (key === '10') { return '遥控泊入'; }
    if (key === '11') { return '守卫模式(新)'; }
    if (key === '12') { return '车窗控制'; }
    if (key === '13') { return '钥匙校准'; }
    if (key === '14') { return '远程钥匙更新'; }
    // 【12:4x 补】两个常量键已解开：AgooConstants.ACK_PACK_ERROR = "15"、GT_MODE_TYPE = "16"
    if (key === '15') { return '座椅折叠'; }
    if (key === '16') { return '一车一桩'; }
    if (key === '17') { return '远程手表'; }
    if (key === '18') { return '温度舒适停止'; }
    if (key === '19') { return '行程报告'; }
    if (key === '20') { return '代客泊车(新)'; }
    if (key === '21') { return '远程启动'; }
    if (key === '22') { return '副驾独立温度'; }
    return '未知(' + key + ')';
  }

  /** 读一次车辆能力位图并解码成人话 */
  private async dumpCarCapability(): Promise<void> {
    this.toast('正在读取车辆能力…');
    try {
      const r = await Provision.entryConfig(this.token, this.vin, this.serialNo());
      if (!r.ok) {
        this.log('[cap] queryEntryConfiguration 失败 code=' + r.code + ' ' + r.message);
        this.toast('读取失败: ' + r.code + ' ' + r.message);
        return;
      }
      this.log('[cap] 原始: ' + r.data);
      let text = '';
      try {
        const obj = JSON.parse(r.data) as Record<string, boolean>;
        const keys: string[] = [];
        const kk = Object.keys(obj);
        for (let i = 0; i < kk.length; i++) {
          const k = kk[i];
          if ((obj as Record<string, boolean>)[k] === true) {
            keys.push(k);
          }
        }
        keys.sort((a: string, b: string) => Number(a) - Number(b));
        const on: string[] = [];
        const off: string[] = [];
        for (let i = 0; i < kk.length; i++) {
          const k = kk[i];
          const supported = (obj as Record<string, boolean>)[k] === true;
          const line = this.capNameOf(k);
          if (supported) {
            on.push('✔ ' + line);
          } else {
            off.push('✘ ' + line);
          }
        }
        text = '支持 ' + on.length + ' 项：\n' + on.join('  ') + '\n\n不支持：\n' + off.join('  ');
      } catch (e) {
        text = '原始数据: ' + r.data;
      }
      this.log('[cap] 解码: ' + text.replace(/\n/g, ' | '));
      AlertDialog.show({
        title: '车辆能力（本车）',
        message: text,
        autoCancel: true,
        confirm: { value: '知道了', action: () => {} }
      });
    } catch (e) {
      this.log('[cap] 异常: ' + (e as Error).message);
      this.toast('异常: ' + (e as Error).message);
    }
  }

  /** 魔毯座舱控制器（成员变量，勿用局部） */
  private magicDlgController: CustomDialogController | null = null;
  /** 预约空调控制器（云端预约；接口见 core/Booking.ets） */
  private acReserveDlg: CustomDialogController | null = null;

  /**
   * 打开预约空调（云端预约）
   * 官方叫「预约空调」，本质是 booking 接口的 type=1；同一套接口还能做预约充电(type=2)、电池保温(type=3)。
   */
  private openAcReserve(): void {
    this.acReserveDlg = new CustomDialogController({
      builder: AcReserveDialog({
        vinGet: () => this.vin,
        tokenGet: () => this.token,
        uuidGet: () => this.userName,
        deviceGet: () => this.serialNo(),
        pinGet: () => Store.str('acReservePin', ''),
        pinSet: (p: string) => { Store.setStr('acReservePin', p); },
        log: (s: string) => { this.log(s); }
      }),
      autoCancel: true,
      customStyle: true
    });
    this.acReserveDlg.open();
  }

  /** 车况里的电源状态原文（我们还没解出语义，先原样显示，不再替车下结论） */
  private vsText(): string {
    return this.lastVs.length > 0 ? this.lastVs : '未知';
  }

  /** 车况里的充电状态原文 */
  private chgText(): string {
    return this.lastCs.length > 0 ? this.lastCs : '未知';
  }

  private openMagicCockpit(): void {
    this.magicDlgController = new CustomDialogController({
      builder: MagicCockpitDialog({
        acOnInit: () => this.acOnKnown,
        // 【2026-11-05 18:0x】③ 把车况实测的温度喂给面板：设定 / 车内 / 车外
        tempSet: () => this.acTempShowText(),
        cabinTemp: () => this.cabinTemp,
        outTemp: () => this.outTemp,
        acWind: () => (this.acWindShow() > 0 ? String(this.acWindShow()) : ''),
        seatHeatInit: () => this.seatHeat,
        // 【2026-11-07 21:5x】预约空调（云端定时）内嵌在魔毯座舱里，这里把凭据与日志通道传进去
        vinGet: () => this.vin,
        tokenGet: () => this.token,
        uuidGet: () => this.userName,
        deviceGet: () => this.serialNo(),
        pinGet: () => Store.str('acReservePin', ''),
        pinSet: (p: string) => { Store.setStr('acReservePin', p); },
        log: (s: string) => { this.log(s); },
        onCmd: (opr: number, params: string, label: string) => { this.magicCmd(opr, params, label); },
        // ★ 之前没传这个回调：魔毯座舱里「改风量/模式」的按钮点了走默认空实现，等于没反应。
        // 现在接到 magicReopenAc（关 → 等 800ms → 带新风量重开）。
        onReopenAc: (wind: number, temp: number, len: number, mode: number) => {
          this.magicReopenAc(wind, temp, len, mode).catch((e: Error) => this.log('[ac] 重开空调失败: ' + e.message));
        },
        // 【2026-11-15 16:5x】两个面板 + 默认面板偏好
        prefGet: () => Store.str('magicPanel', ''),
        prefSet: (v: string) => { Store.setStr('magicPanel', v); },
        onLocalRefine: (temp: number, wind: number) => {
          this.refineAcByProps(temp, wind).catch((e: Error) => this.log('[ac] 精调失败: ' + e.message));
        },
        // 【2026-11-15 17:0x】预选档位 → 开空调后按「温度 → 风量 → 座椅加热」顺序应用
        onApplyAll: (temp: number, wind: number, seats: number[]) => {
          this.applyAcPreferences(temp, wind, seats).catch((e: Error) => this.log('[ac] 顺序应用失败: ' + e.message));
        },
        // 【2026-11-15 17:0x】座椅加热 / 通风单独应用（预设档位 → 云端逐座下发）
        onApplySeats: (kind: string, levels: number[]) => {
          // 诊断用：先记一行，确认回调真的进来了（b5922 日志里完全没这行 → 回调没被调用）
          this.log('[seat] 回调 kind=' + kind + ' levels=' + levels.join('/'));
          this.applySeatPresets(kind, levels).catch((e: Error) => this.log('[seat] 应用失败: ' + e.message));
        },
        seatVentInit: () => this.seatVent,
        onEnsurePower: () => this.ensureCabinPower(),
        // 【2026-11-15 18:4x】车机真值快照（NAS /car/status → 车机 carpd）：
        //   [空调电源, 主/副/左后/右后 加热档, 主/副 通风档]；空数组 = 车机连不上
        truthSnap: () => {
          const t = this.ct;
          if (t === null || !t.ok || t.hvacPower < 0) {
            return [];
          }
          // 车机下电/离线时这一轮拉取会失败，ct 还留着上一份旧值 → 必须当「连不上」处理
          if (this.ctFail > 0) {
            return [];
          }
          if (this.ctAt > 0 && Date.now() - this.ctAt > 15000) {
            return [];
          }
          const out: number[] = [t.hvacPower];
          for (let i = 0; i < 4; i++) {
            out.push(i < t.seatHeat.length ? t.seatHeat[i] : -1);
          }
          for (let i = 0; i < 2; i++) {
            out.push(i < t.seatVent.length ? t.seatVent[i] : -1);
          }
          out.push(t.hvacAuto);        // [7] AUTO 是否在开（1 开 / 0 关 / -1 未知）
          return out;
        },
        // 开启/关闭之后按车机真值核对，档位不一致就改成面板的设置
        onReconcile: (wantOn: boolean, temp: number, wind: number, heat: number[], vent: number[],
          msAc: boolean, msHeat: boolean, msVent: boolean, mode: number, auto: boolean) => {
          this.reconcileCockpit(wantOn, temp, wind, heat, vent, msAc, msHeat, msVent, mode, auto)
            .catch((e: Error) => this.log('[sync] 核对真值失败: ' + e.message));
        },
      }),
      autoCancel: true,
      alignment: DialogAlignment.Center
    });
    this.magicDlgController.open();
  }

  /**
   * 魔毯座舱发指令。
   *
   * 【2026-10-31 → 11-01 日志实证】opr=23 拿到内层 2005「当前电源模式不支持远程操作」
   *   并不是电源/门锁问题，而是 params 不合法（旧包发的是 {mode:1, blowVol:3, length:0}）。
   *   换成官方参数 {blowVol:240, length:15, modes:0, temp} 后 13:39:35 / 13:48:33 两次都回
   *   20000「功能执行成功」。所以这里不再有任何「先上电再重试」的花招，2005 只如实报错。
   */
  /**
   * 空调运行中改风量/模式：opr=31 单独改风量车端会回 65535「执行异常」，
   * 只能「先关（opr24）→ 再开（opr23，带新风量/模式/温度/时长）」。
   * 由魔毯座舱的「改风量」按钮通过 onReopenAc 调用。
   */
  /** 本地直写开/关空调；成功返回 true（调用方就不用再走云端） */
  private async tryLocalAcFirst(opr: number, params: string): Promise<boolean> {
    try {
      const on = opr === 23;
      // 【2026-11-15 16:3x 实测】锁车状态下直写 hvacPower=1：车端接受调用但回读仍 0，
      // 只有 ac/blower 状态位变成 1（被下电流程回滚一半），属于半生效的脏状态。
      // 所以：车已闭锁 → 一律走云端 opr=23（它带停泊校验，官方路径），本地写只在解锁/上电时用。
      if (on && this.ct !== null && this.ct.lockText === '已闭锁') {
        this.log('[ac] 车已闭锁 → 本地直写不适用，改走云端');
        return false;
      }
      const ok = await localAcPower(on);
      if (!ok) {
        return false;
      }
      this.log('[ac] 本地直写成功（' + (on ? '开' : '关') + '，0.2 秒）');
      this.acOnKnown = on;
      Store.setStr('acOnKnown', on ? '1' : '0');
      this.lastCmd = '空调已' + (on ? '开' : '关') + '（本地 0.2 秒）';
      this.lastCmdOk = true;
      if (on) {
        const t = this.acTempFromParams(params);
        if (t > 0) {
          // 只设主驾温度：座舱里选的是单一温度，副驾跟随由车端策略决定，不硬写
          const tOk = await localSetTemp(t, false, t);
          this.log('[ac] 本地温度设定 ' + t.toFixed(1) + '℃'
            + (tOk ? ' 成功' : ' 失败（车端未确认）'));
        }
      }
      this.toast('空调已' + (on ? '开' : '关') + '（车端 0.2 秒确认）');
      return true;
    } catch (e) {
      this.log('[ac] 本地直写异常: ' + (e as Error).message);
      return false;
    }
  }

  /** 从 opr=23 参数里取温度（缺省用界面上的设定值） */
  private acTempFromParams(params: string): number {
    try {
      const o = JSON.parse(params) as Record<string, Object>;
      const v = o['temp'];
      if (v !== undefined && v !== null) {
        const n = Number(String(v));
        if (!isNaN(n) && n > 10 && n < 40) {
          return n;
        }
      }
    } catch (e) {
      // 参数不是 JSON 就用界面值
    }
    return -1;
  }

  /**
   * 云端开空调成功后的「精调」：车机刚上电时 carpd 可能还没被拉起来，
   * 每 10 秒试一次，最多 6 次，把温度补写成用户要的值。
   */
  private refineAcLocal(params: string): void {
    const t = this.acTempFromParams(params);
    if (t <= 0) {
      return;
    }
    const self = this;
    let n = 0;
    const tick = (): void => {
      n++;
      localSetTemp(t, false, t).then((ok: boolean) => {
        if (ok) {
          self.log('[ac] 云端开启后本地精调温度成功: ' + t.toFixed(1) + '℃（第 ' + n + ' 次）');
          return;
        }
        if (n < 6) {
          setTimeout(tick, 10000);
        } else {
          self.log('[ac] 本地精调 6 次未成功（车机未上线？），温度以云端设定为准');
        }
      }).catch(() => {
        if (n < 6) {
          setTimeout(tick, 10000);
        }
      });
    };
    setTimeout(tick, 8000);
  }

  private async magicReopenAc(wind: number, temp: number, len: number, mode: number): Promise<void> {
    this.log('[ac] 重开空调（风量 ' + wind + ' / 模式 ' + mode + ' / ' + temp + '℃ / ' + len + ' 分钟）');
    await this.magicCmd(24, '', '空调关（为重设风量/模式）');
    await new Promise<void>((r) => setTimeout(() => r(), 800));
    const params = '{"blowVol":' + wind + ',"length":' + len + ',"modes":' + mode
      + ',"temp":' + temp.toFixed(1) + '}';
    await this.magicCmd(23, params, '空调开 · 风量 ' + wind + ' 档');
  }

  private async magicCmd(opr: number, params: string, label: string): Promise<void> {
    if (this.token.length === 0) {
      this.toast('请先登录');
      return;
    }
    // 云端刚回过 42500（云服务异常）→ 冷却期内不再撞，避免越试越久
    if (Date.now() < this.cloudCooldownUntil) {
      const left = Math.ceil((this.cloudCooldownUntil - Date.now()) / 60000);
      this.log('[cloud] 冷却中，跳过「' + label + '」（还剩 ' + left + ' 分钟）');
      this.toast('云端限流冷却中，约 ' + left + ' 分钟后可再试');
      return;
    }
    // 【合二为一 2026-11-15】开/关空调先走本地直写（车机已上电时 0.2 秒生效）；
    // 车机下电/写通道不可用 → 自动回落到云端 opr（云端负责把它叫醒再开）。
    if (opr === 23 || opr === 24) {
      const localOk = await this.tryLocalAcFirst(opr, params);
      if (localOk) {
        return;
      }
      this.log('[ac] 本地写不可用 → 回落云端 opr=' + opr);
    }
    try {
      this.log('云控「' + label + '」opr=' + opr + ' params=' + (params.length > 0 ? params : '(无)'));
      const r = await Provision.rvcAll(this.token, this.vin, opr, this.serialNo(), '', params);
      if (!r.ok) {
        // 【2026-11-15 17:0x】以前只弹 toast 不写日志，云端报「云服务异常」时查不到错误码。
        this.log('云控「' + label + '」下发失败 code=' + r.code + ' msg=' + r.message);
        if (r.code === 42500) {
          this.cloudCooldownUntil = Date.now() + 5 * 60 * 1000;
          this.log('[cloud] 42500 云服务异常 → 云控冷却 5 分钟');
        }
        this.lastCmd = '「' + label + '」下发失败: ' + r.message;
        this.lastCmdOk = false;
        this.toast(label + ' 下发失败: ' + r.message);
        return;
      }
      const ev = r.data;
      this.log('  → 受理 code=' + r.code + ' eventId=' + ev);
      // 自己轮询，才能在内层码 2005 时决定要不要补「上电」
      let inner = -1;
      let desc = '';
      for (let i = 0; i < 12; i++) {
        await new Promise<void>((res) => setTimeout(res, 1500));
        const qr = await Provision.queryResult(this.token, ev, this.serialNo());
        try {
          const obj = JSON.parse(qr.data) as Record<string, Object>;
          const c = obj['code'];
          if (c !== undefined && c !== null) {
            inner = Number(c);
          }
          const d = obj['description'];
          desc = (d === undefined || d === null) ? '' : String(d);
        } catch (e) {
          inner = -1;
        }
        this.log('「' + label + '」结果 #' + (i + 1) + ': 内层=' + inner + (desc.length > 0 ? ' 「' + desc + '」' : ''));
        if (inner !== 20001) {
          break;
        }
      }
      if (inner === 2005) {
        // 【2026-11-01 排障定案】2005 的真实成因是「参数不合法」，不是电源模式/门锁：
        //   13:30 旧参数 {mode:1, blowVol:3, length:0} → 内层 2005；
        //   13:39:35 / 13:48:33 官方参数 {blowVol:240, length:15, modes:0, temp} → 20000「功能执行成功」
        //   （同一台车、同一小时、车锁状态一锁一未锁都成功 → 与上电/落锁无关）。
        // 车端对这条指令的错误文案是固定的「当前电源模式不支持远程操作」，按字面去查电源模式永远查不到。
        // 所以：不再补「一键启动 opr=47」—— 官方开空调流程里没有这一步（前置提示只有
        //   「停泊 + 全车车门关闭且上锁」，见 ve_dialog_start_ac_tips.xml），
        //   而空 params 的 47 等于 StartOption.DEFAULT，官方快捷控制用的是 READY(2)，补发本身也是空发。
        // 只如实报错，并把本次 params 打出来 —— 上一轮就是靠这一行定位到参数错的。
        this.log('[2005] 车端拒绝 desc=' + (desc.length > 0 ? desc : '(空)')
          + ' params=' + (params.length > 0 ? params : '(无)')
          + ' 车况 电源状态=' + this.vsText() + ' 充电状态=' + this.chgText()
          + ' → opr=23 必须带全 blowVol/length/modes/temp 四项，键名是 modes 不是 mode');
        this.lastCmd = '「' + label + '」失败 车端码=2005' + (desc.length > 0 ? ' · ' + desc : '');
        this.lastCmdOk = false;
        this.toast('车端拒绝：' + (desc.length > 0 ? desc : '当前电源模式不支持远程操作'));
        return;
      }
      if (inner === 20000 || inner === -1) {
        this.lastCmd = '「' + label + '」执行成功';
        this.lastCmdOk = true;
        this.toast(label + ' 执行成功');
        // 记住空调开关的成功结果，弹窗和车控页据此高亮
        if (opr === 23) {
          this.acOnKnown = true;
          Store.setStr('acOnKnown', '1');
          // 云端已经把车叫醒并开了空调；等车机上线后把「用户真正想要的温度」补写进去
          this.refineAcLocal(params);
        } else if (opr === 24) {
          this.acOnKnown = false;
          Store.setStr('acOnKnown', '0');
        }
      } else {
        this.lastCmd = '「' + label + '」失败 车端码=' + inner + (desc.length > 0 ? ' · ' + desc : '');
        this.lastCmdOk = false;
        if (inner === 2005) {
          this.toast('车端拒绝：' + (desc.length > 0 ? desc : '电源模式不支持远程操作'));
        } else {
          this.toast(label + ' 失败: ' + (desc.length > 0 ? desc : ('车端码 ' + inner)));
        }
      }
    } catch (e) {
      this.toast('异常: ' + (e as Error).message);
      this.log('魔毯座舱异常: ' + (e as Error).message);
    }
  }

  /**
   * 【2026-11-03 16:0x ②】手机蓝牙钥匙连不上时的排查清单。
   * 文案直接来自《哪吒L 用户手册》· 手机蓝牙钥匙 ·「无法连接时的常用设置方法」8 条，
   * 不自己编：这 8 条是官方给的，用户照着手机设置一项项看最有效。
   */
  private showBleHelp(): void {
    AlertDialog.show({
      title: '蓝牙钥匙连不上？按官方 8 条排查',
      message: '1. 确认「哪吒/本 App」是最新版本\n'
        + '2. 确认已绑车成功\n'
        + '3. 手机蓝牙已开启\n'
        + '4. 手机定位（GPS）已开启\n'
        + '5. 登录后弹出的「获取本机位置信息」要选「始终允许」\n'
        + '6. 弹出的「发现并连接附近的设备」要选「始终允许」\n'
        + '7. 若提示「定位后台运行权限未开启」，去系统设置里改成「始终允许」\n'
        + '8. 系统设置 → 应用 → 本 App → 权限，手动把定位/附近设备设为允许\n\n'
        + '官方提示：携带手机钥匙启动车辆若提示「未找到智能钥匙」，\n'
        + '多为手机钥匙未连上或权限不足所致。',
      autoCancel: true,
      confirm: {
        value: '知道了',
        action: () => {}
      }
    });
    this.log('[ble] 已展示官方 8 条排查清单');
  }

  /** 官方距离参考值（手册：近车解锁<5m，离车闭锁 8~14m） */
  private odometer5: number = 0;
  private odometer14: number = 0;

  /**
   * 【2026-11-03 16:0x ③】RSSI 距离标定：用官方距离反推我们该把门槛设成多少。
   * 为什么需要现场标定：我把 4197 组「GPS 距离 + RSSI」配对做了相关性分析，
   * 结论是几乎没有相关性（1 米处 RSSI 从 -49 到 -99 都出现过）——
   * GPS 在车库/车内不准、车身遮挡让 RSSI 抖得厉害，所以**没法用历史日志反推**，
   * 只能让用户站在官方指定的 5 米 / 14 米各按一下，取当下实测值。
   */
  private calibrateDistance(meters: number): void {
    const rssi = this.unlockRssi;
    if (rssi >= 0) {
      this.toast('先连上蓝牙钥匙再标定（当前未连接）');
      return;
    }
    if (meters === 5) {
      this.odometer5 = rssi;
      Store.setStr('calRssi5', String(rssi));
    } else {
      this.odometer14 = rssi;
      Store.setStr('calRssi14', String(rssi));
    }
    this.log('[cal] ' + meters + ' 米处实测 RSSI = ' + rssi + 'dBm');
    const c5 = Number(Store.str('calRssi5', '0'));
    const c14 = Number(Store.str('calRssi14', '0'));
    if (c5 !== 0 && c14 !== 0) {
      // 建连门槛：官方「近车解锁 <5 米」→ 取 5 米实测值再低 3dB 留余量
      const suggestConnect = c5 - 3;
      // 保持/主动断链：官方「离车闭锁 8~14 米」→ 取 14 米实测值再低 4dB
      const suggestHold = c14 - 4;
      this.log('[cal] 建议阈值：建连 ' + suggestConnect + 'dBm / 保持断开 '
        + suggestHold + 'dBm（5 米 ' + c5 + '，14 米 ' + c14 + '）');
      AlertDialog.show({
        title: '标定完成',
        message: '5 米处：' + c5 + ' dBm\n14 米处：' + c14 + ' dBm\n\n'
          + '按官方距离建议：\n建连门槛 ' + suggestConnect + ' dBm\n'
          + '主动断链 ' + suggestHold + ' dBm\n\n'
          + '要按这个值改，去「解锁阈值」里填；\n不改也能用，只是不会按官方距离生效。',
        autoCancel: true,
        confirm: { value: '知道了', action: () => {} }
      });
    } else {
      this.toast('已记录 ' + meters + ' 米处 ' + rssi + 'dBm，再去另一个距离按一下');
    }
  }

  /** 直进直出页面控制器（必须是成员，局部变量会被回收导致按钮失灵） */
  private parkDlgController: CustomDialogController | null = null;
  /** 会话是否已进入（进页面时链路可能还没连上，要等就绪后自动补进） */
  private parkSessionIn: boolean = false;
  /** 等链路就绪的轮询定时器 */
  private parkEnterTimer: number = -1;

  /** 点「直进直出」→ 先确认，再进页面 */
  private confirmEnterPark(): void {
    AlertDialog.show({
      title: '直进直出',
      // 【2026-11-03 15:5x】文案按官方手册「遥控泊车 RPA」口径：车外 10 米内、蓝牙不可断。
      // 手册明确「蓝牙有响应延迟，松手后可能不会立刻停止」，这句必须提前告知，不能只写在页面底部。
      message: '进入后车辆会按你的长按动作前进或后退。\n'
        + '· 请确认车前后 3 米内无人无障碍\n'
        + '· 请在车外 10 米以内操作，保持蓝牙连接\n'
        + '· 蓝牙有延迟，松手后车辆可能不会立刻停止\n'
        + '（本 App 另有 12 秒自动停、离开页面自动补发暂停的保护请继续观察）',
      autoCancel: true,
      primaryButton: {
        value: '取消',
        action: () => {}
      },
      secondaryButton: {
        value: '进入',
        fontColor: Theme.warn,
        action: () => { this.openParkPage(); }
      }
    });
  }

  /** 打开直进直出页面：自动连车 + 自动进会话 */
  private openParkPage(): void {
    this.parkSessionIn = false;
    this.parkDlgController = new CustomDialogController({
      builder: ParkDialog({
        statusText: () => this.parkStatusText(),
        readyText: () => this.parkReady(),
        onMoveStart: (dir: number) => { this.parkMoveStart(dir); },
        onMoveStop: () => { this.parkMoveStop(); },
        onHardStop: () => { this.parkHardStop(); },
        onClosed: () => { this.parkPageClosed(); }
      }),
      autoCancel: false,
      alignment: DialogAlignment.Center
    });
    this.parkDlgController.open();
    // 自动连车：没连就踢一下引擎扫描
    if (!this.parkReady()) {
      this.unlockEngine?.kick('直进直出');
      this.toast('正在连接车辆…');
    }
    // 【2026-10-31 11:4x】链路可能还没就绪（刚进页面就发必然「链路未就绪」），
    // 改成每 1.5 秒看一次：一旦就绪立刻进会话，进成功后不再重复。
    if (this.parkEnterTimer !== -1) {
      clearInterval(this.parkEnterTimer);
    }
    this.parkEnterTimer = setInterval(() => {
      if (this.parkSessionIn) {
        return;
      }
      if (!this.parkReady()) {
        return;
      }
      this.parkSessionIn = true;
      this.log('[rpa] 链路已就绪 → 自动进入泊车会话');
      this.enterParkSession();
    }, 1500);
    // 若已经连好了，立刻进一次（不用等第一个 tick）
    if (this.parkReady()) {
      this.parkSessionIn = true;
      this.enterParkSession();
    }
  }

  /** 页面关闭：清轮询 + 复位会话标记（下次进页面重新建会话） */
  private parkPageClosed(): void {
    if (this.parkEnterTimer !== -1) {
      clearInterval(this.parkEnterTimer);
      this.parkEnterTimer = -1;
    }
    const was = this.parkSessionIn;
    this.parkSessionIn = false;
    this.log('[rpa] 直进直出页面已关闭（会话标记 ' + (was ? '已复位' : '本来就没进') + '）');
  }

  /** 页面状态文案 */
  private parkStatusText(): string {
    const rs = this.unlockRssi;
    const sig = rs !== 0 ? (' ' + rs + ' dBm') : '';
    if (this.parkReady()) {
      return this.unlockState + sig;
    }
    if (rs !== 0 && rs < Rssi.SEND_MIN) {
      return '信号太弱（' + rs + ' dBm）· 请靠近车辆';
    }
    return this.unlockState + sig;
  }

  /**
   * 能不能开始控制：链路已就绪（复用 headConnOk：armed 或 connState「已连接」）
   * 且信号不弱于 -90 dBm；刚连上还没读到 RSSI（=0）时放行，避免误拦。
   */
  private parkReady(): boolean {
    if (!this.headConnOk()) {
      return false;
    }
    const rs = this.unlockRssi;
    return rs === 0 || rs >= Rssi.SEND_MIN;
  }

  /** 进入直进直出会话（车控17 + msgId12 动作1 子码4），车不会动 */
  private enterParkSession(): void {
    const eng = this.unlockEngine;
    if (eng === null || eng === undefined) {
      this.toast('引擎未启动，先在车控页连一次蓝牙');
      return;
    }
    this.toast('正在进入泊车会话…');
    eng.sendParkEnter().then((ok: boolean) => {
      this.toast(ok ? '泊车会话已发出（看车端反应）' : '发送失败，看日志');
      this.log('[rpa] 进入会话 ' + (ok ? '成功' : '失败'));
    });
  }

  

  /** 车控通道三档之一（自动 / 云端 / 蓝牙） */
  /**
   * 车控通道三档之一（自动 / 云端 / 蓝牙）。
   * ★【2026-10-30 00:4x】不要给 @Builder 传 active —— ArkUI 的 @Builder 参数是按值传的，
   * 状态变了不会重建，点了以后高亮不跟着切（同一个坑之前在卡片图标上踩过）。
   * 这里改成 builder 内部调 isChanActive(label) 读状态，参数只留常量 label。
   */
  @Builder
  chanChip(label: string) {
    Text(label)
      .fontSize(Theme.fsBody)
      .fontColor(this.isChanActive(label) ? Theme.textOnBrand : Theme.text2)
      .backgroundColor(this.isChanActive(label) ? Theme.brand : Theme.fill)
      .padding({ left: 18, right: 18, top: 8, bottom: 8 })
      .borderRadius(Theme.rPill)
      .hoverEffect(HoverEffect.Auto).onClick(() => { this.setChanMode(label); })
  }

  /** 某一档当前是否选中（内部读状态，供 @Builder 用） */
  private isChanActive(label: string): boolean {
    if (label === '自动') {
      return this.cloudCmdOn && this.bleFirstOn;
    }
    if (label === '云端') {
      return this.cloudCmdOn && !this.bleFirstOn;
    }
    return !this.cloudCmdOn;
  }

  /** 三档说明文字 */
  private chanHint(): string {
    if (!this.cloudCmdOn) {
      return '只用蓝牙：人在车边（约 5~20 米）才发得出去，不耗流量';
    }
    if (this.bleFirstOn) {
      return '自动：车已连蓝牙就先走蓝牙（0.5~1 秒车端回推），蓝牙不成功自动改云端';
    }
    return '只用云端：需要联网和登录，车在哪都能发';
  }

  /** 切换车控通道（内部仍是 cloudCmdOn + bleFirstOn 两个持久化开关） */
  private setChanMode(label: string): void {
    if (label === '自动') {
      this.cloudCmdOn = true;
      this.bleFirstOn = true;
    } else if (label === '云端') {
      this.cloudCmdOn = true;
      this.bleFirstOn = false;
    } else {
      this.cloudCmdOn = false;
    }
    Store.setStr('cloudCmdOn', this.cloudCmdOn ? '1' : '0');
    Store.setStr('bleFirstOn', this.bleFirstOn ? '1' : '0');
    this.log('[cfg] 车控通道 → ' + label + '（cloud=' + this.cloudCmdOn + ' bleFirst=' + this.bleFirstOn + '）');
    this.toast('车控通道：' + label);
  }

  @Builder
  debugTab() {
    Column({ space: Theme.gapCard }) {
      // ── 工具按钮 ──
      // 【2026-11-18 22:1x】按用户要求改回原来的横滑一行（Flex 换行会占三四行，太占地方）
      Scroll() {
        Row({ space: 8 }) {
          Button('车辆能力')
            .height(34)
            .fontSize(Theme.fsSub)
            .fontColor(Theme.text2)
            .backgroundColor(Theme.fill)
            .borderRadius(17)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.dumpCarCapability(); })
          Button('云控测试')
            .height(34)
            .fontSize(Theme.fsSub)
            .fontColor(Theme.textOnBrand)
            .backgroundColor(Theme.brand)
            .borderRadius(17)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.showCloudTest = true; })
          Button(this.uploading ? '上传中…' : '上传日志')
            .height(34)
            .fontSize(Theme.fsSub)
            .fontColor(Theme.text1)
            .backgroundColor(Theme.card)
            .borderRadius(17)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.uploadDebugLogs(true); })
          // ★ uploadMsg 原来只赋值、界面上从不显示 → 点「上传日志」后完全没反馈。
          // 现在把最后一条上传状态就显示在按钮旁边。
          if (this.uploadMsg.length > 0) {
            Text(this.uploadMsg)
              .fontSize(Theme.fsTag)
              .fontColor(this.uploadMsg.indexOf('失败') >= 0 ? Theme.dangerText : Theme.text3)
              .maxLines(2)
              .layoutWeight(1)
          }
          // 【2026-10-31 14:0x 用户反馈】"调试页没有导出原始按键" —— 那个按钮原本只在
          // 车况页「车辆状态」卡片右上角。这里再放一个，点一下直接导出原始车况并提示上传。
          Button('导出车况')
            .height(34)
            .fontSize(Theme.fsSub)
            .fontColor(Theme.text1)
            .backgroundColor(Theme.card)
            .borderRadius(17)
            .hoverEffect(HoverEffect.Auto).onClick(() => {
              this.dumpVehicleJson();
              this.toast('已导出原始车况，点「上传日志」发给我');
            })
          Button('胎压诊断')
            .height(34)
            .fontSize(Theme.fsSub)
            .fontColor(Theme.text1)
            .backgroundColor(Theme.card)
            .borderRadius(17)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.diagTires(); })
          Button('蓝牙排查')
            .height(34)
            .fontSize(Theme.fsSub)
            .fontColor(Theme.text1)
            .backgroundColor(Theme.card)
            .borderRadius(17)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.showBleHelp(); })
          Button('标定 5 米')
            .height(34)
            .fontSize(Theme.fsSub)
            .fontColor(Theme.text1)
            .backgroundColor(Theme.card)
            .borderRadius(17)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.calibrateDistance(5); })
          Button('标定 14 米')
            .height(34)
            .fontSize(Theme.fsSub)
            .fontColor(Theme.text1)
            .backgroundColor(Theme.card)
            .borderRadius(17)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.calibrateDistance(14); })
          Button('云控探测')
            .height(34)
            .fontSize(Theme.fsSub)
            .fontColor(Theme.text1)
            .backgroundColor(Theme.card)
            .borderRadius(17)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.askProbeRvc(); })
          Button(this.logPaused ? '继续日志' : '暂停日志')
            .height(34)
            .fontSize(Theme.fsSub)
            .fontColor(this.logPaused ? Theme.warn : Theme.brand)
            .backgroundColor(Theme.card)
            .borderRadius(17)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.toggleLogPause(); })
          Button('清空日志')
            .height(34)
            .fontSize(Theme.fsSub)
            .fontColor(Theme.text1)
            .backgroundColor(Theme.card)
            .borderRadius(17)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.clearLogs(); })
        }
        .padding({ right: 4 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')

      // ── 日志控制台（【2026-10-29 22:2x】等级着色 + tag 胶囊 + 筛选 + 复制）──
      Column({ space: 8 }) {
        Row({ space: 8 }) {
          Text('运行日志')
            .fontSize(Theme.fsSub)
            .fontWeight(FontWeight.Medium)
            .fontColor(Theme.text1)
          Text(this.logFilter === '全部'
            ? (this.logs.length + ' 行')
            : (this.logsView().length + ' / ' + this.logs.length + ' 行'))
            .fontSize(Theme.fsTag)
            .fontColor(Theme.text3)
          if (this.logPaused) {
            Text('已暂停')
              .fontSize(Theme.fsTag)
              .fontColor(Theme.warn)
          }
          Blank()
          Text('复制')
            .fontSize(Theme.fsTag)
            .fontColor(Theme.brand)
            .padding({ left: 6, right: 6, top: 3, bottom: 3 })
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.copyLogs(); })
          Text('清空')
            .fontSize(Theme.fsTag)
            .fontColor(Theme.brand)
            .padding({ left: 6, right: 6, top: 3, bottom: 3 })
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.clearLogs(); })
        }
        .width('100%')

        // 筛选项：点一下只看这一类（错误 = 失败/异常/警告）
        Scroll() {
          Row({ space: 6 }) {
            ForEach(LOG_FILTERS, (f: string) => {
              Text(f + (f === '错误' && this.logs.length > 0 ? '' : ''))
                .fontSize(Theme.fsTag)
                .fontColor(this.logFilter === f ? Theme.textOnBrand : Theme.text2)
                .backgroundColor(this.logFilter === f ? Theme.brand : Theme.fill)
                .borderRadius(Theme.rPill)
                .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                .hoverEffect(HoverEffect.Auto).onClick(() => { this.logFilter = f; })
            }, (f: string) => f)
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')

        if (this.logsView().length === 0) {
          Column({ space: 6 }) {
            Text('没有匹配的日志')
              .fontSize(Theme.fsSub)
              .fontColor(Theme.text2)
            Text('换个筛选，或点右上角「复制 / 清空」')
              .fontSize(Theme.fsTag)
              .fontColor(Theme.text3)
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else {
          List({ space: 0 }) {
            ForEach(this.logsView(), (l: string) => {
              ListItem() {
                this.logRow(l)
              }
            }, (l: string, i: number) => String(i) + l)
          }
          .layoutWeight(1)
          .width('100%')
          .scrollBar(BarState.Off)
        }
      }
      .width('100%')
      .layoutWeight(1)
      .padding(14)
      .backgroundColor(Theme.card)
      .borderRadius(Theme.rCard)
    }
    .width('100%')
    .height('100%')
    .padding({ left: Theme.padPage, right: Theme.padPage, top: 4, bottom: 14 })
  }
}

/**
 * 车门锁 / 尾门磁贴
 *
 * 为什么单独做成 @Component：@Builder 按值传参时，父组件状态变化不会触发刷新
 * （ArkUI 的已知行为：按值传参的 @Builder 相当于编译期内联），
 * 表现就是「车已经解锁了，界面上还写着已解锁，重启 App 才对」。
 * @Prop 是单向同步的响应式属性，值一变立刻重渲染。
 */
@Component
struct TileCard {
  @Prop title: string = '';
  @Prop on: boolean = false;
  @Prop stateText: string = '';
  @Prop hint: string = '';
  imgOn: Resource = $r('app.media.nl_lock_open');
  imgOff: Resource = $r('app.media.nl_lock_closed');
  onTap: () => void = () => {};

  build() {
    Column({ space: 4 }) {
      Image(this.on ? this.imgOn : this.imgOff)
        .width(46)
        .height(46)
      Text(this.title)
        .fontSize(17)
        .fontWeight(FontWeight.Medium)
        .fontColor(Theme.text1)
      Text(this.stateText)
        .fontSize(Theme.fsSub)
        .fontColor(this.on ? Theme.ok : Theme.text3)
      Text(this.hint)
        .fontSize(Theme.fsTag)
        .fontColor(Theme.text3)
        .maxLines(1)
    }
    .layoutWeight(1)
    .height(148)
    .justifyContent(FlexAlign.Center)
    .backgroundColor(Theme.card)
    .borderRadius(Theme.rPage)
    .border({ width: 2, color: this.on ? Theme.ok : '#00000000' })
    .shadow({ radius: 16, color: '#0D000000', offsetX: 0, offsetY: 4 })
    .hoverEffect(HoverEffect.Auto).onClick(() => { this.onTap(); })
  }
}
