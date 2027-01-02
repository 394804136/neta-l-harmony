import { PbWriter, PbReader, PbField } from './Pb';
import { parseVehicleStatus, BleVeStatus, bleStatusSummary } from './VeStatus';
import { b64encode, md5Hex, fromUtf8 } from './Hex';
import { Rssi } from './RssiCfg';
import { DeviceKey } from './Key';
import { KeyData } from './KeyData';
import { NetaBle, BleLog } from './Ble';
import { buildFrames, parseFrame, FrameAssembler, TboeFrame } from './Tboe';

/**
 * ── RPA（直进直出 / 遥控泊车）信号索引 ──
 * 来源：官方 6.4.4 反编译
 *   com/hezhong/vehicle/ui/rpa/complex/model/RpaSignal.java 里的 @BlueDataType(index=…)
 *   0     len3  functionMode     功能模式
 *   1127  len2  gear             msgArray {"", "D", "R"} → 1=前进 D · 2=后退 R
 *   1153  len8  功能状态
 *   1829  len4  failStatus/failInfo  msgArray 14 条（摄像头故障/系统故障/雷达故障/未启动/…）
 *   1834~1843   checkList 自检：坡度超限·胎压异常·EPB未拉起·非P挡·车辆非静止·车门未关·
 *               RPA系统异常·关联系统异常·engineSts·actGear
 * 车端下发结构与车况同一套（msgId 0 主动上报：类别 → 条目 id → 子字段），
 * 所以这里只做「按索引取值 + 打日志」的只读解析，一个控制帧都不发。
 */
const RPA_ID_MODE = 0;
const RPA_ID_GEAR = 1127;
const RPA_ID_STATE = 1153;
const RPA_ID_FAIL = 1829;
/** 1829 failStatus → 官方 msgArray 原文（下标即取值） */
const RPA_FAIL_MSG: string[] = [
  '正常', '摄像头故障，功能无法开启', '系统故障，功能无法开启', '雷达故障，功能无法开启',
  '请在车辆启动下使用此功能', '关联件系统故障，功能无法开启', '后视镜折叠，功能无法开启',
  '请保持速度＜30km/h下使用此功能', 'NNP已开启，无法使用此功能', '续航能力低，无法使用此功能',
  '当前环境无法使用此功能', '车辆未挂P挡，无法使用此功能', '蓝牙连接异常，无法使用此功能',
  '当前环境无法开启路线学习', '请检查车门/后备箱/机舱盖是否关闭'
];
/** 1834~1843 自检项 → 官方文案 */
const RPA_CHECK_MSG: string[] = [
  '坡度超限', '胎压异常', 'EPB未拉起', '车辆非P挡', '车辆非静止',
  '车门或前舱盖/后备箱未关', '关联系统异常', 'RPA系统异常', '发动机状态异常', '挡位异常'
];

/** 握手成功后业务轮询周期：官方 App 的 msgId 1 latency 就是 20s */
const KEEPALIVE_MS = 20000;

/** 近场控制类型（对应 SDK 里 TBOELockParam 的位域打包） */
export class NearKind {
  static readonly Unlock: number = 0;
  static readonly Lock: number = 1;
  static readonly TrunkOpen: number = 2;
  static readonly TrunkClose: number = 3;
  static readonly TrunkStop: number = 4;
}

export interface SessionConfig {
  /** AndroidKeyStore alias 的等价物：userName + deviceID */
  keyAlias: string;
  userName: string;
  deviceId: string;
  deviceModel: string;
  /** KEY_DATA.seid */
  seid: string;
}

interface Pending {
  rid: number;
  msgId: number;
  resolve: (payload: Uint8Array) => void;
  reject: (e: Error) => void;
  timer: number;
}

/**
 * 车端 msgId 2 推送：挑战码（真车日志 32 次，payload 19 字节）
 */
interface ChallengePush {
  code: string;
  timestamp: number;
}

/**
 * msgId 0 应答（CONNECT_CERTIFICATION_ACK，真车日志 31 次，payload 22 字节）。
 * 字段号来自 TextFormat 打印顺序的推断（1..6 连续），解析时会把实际字段号打进日志，首连即可确认。
 */
export interface ConnectAck {
  statusCode: number;
  whiteListVersion: number;
  responseData: number;
  timestamp: number;
  keyVersion: number;
  calibrationStatus: number;
  dump: string;
}

/** true = 回到旧的 7 字段握手体（91 字节）用于对比排查；真车实测应保持 false（81 字节） */
// 【2026-10-22 现场 HCI 抓包实证】官方 App 的握手体是 **7 个字段**：
//   1=29  2=ts(ms)  3=挑战码(8位数字!)  4=md5(keyID+挑战码)  5=deviceId  6=deviceModel  7=256
//   2026-10-22 哈希实证：md5(keyID+"挑战码") 与官方抓包 field4 完全一致 ⇒ field3 就是挑战码
// 之前只发 5 字段（少了 model 和 256），车端验签通过但认不出钥匙：
//   返回 14 字节 ACK status=0x1003（无白名单版本/钥匙版本），约 1 秒后断链。
// 官方 App 同一次握手拿到的是 22 字节 ACK：status=0x1000 + 白名单版本 29 + 钥匙版本 46 + 自校准 0x10000。
const HANDSHAKE_WITH_MODEL: boolean = true;

/**
 * 构造 msgId 0 握手体（纯函数，便于单独验证字节布局）。
 * 默认 5 字段 = 81 字节，与 Android SDK 打印的 in.length = 81 一致。
 */
/**
 * 上车用的 seid。
 * 【2026-10-22 抓包对比】官方 App 的握手 field3 是 **8 位数字**（如 "12345678"）；
 * 我们 KEY_DATA 解析出的 seid 是 18 字符 → 说明 wire 上只要末尾那段数字。
 * 末尾 8 位若全为数字就取它，否则原样发（并打日志，便于再校正）。
 */
export function wireSeid(seid: string): string {
  if (seid.length > 8) {
    const tail = seid.substring(seid.length - 8);
    let allDigit = true;
    for (let i = 0; i < tail.length; i++) {
      const c = tail.charCodeAt(i);
      if (c < 0x30 || c > 0x39) {
        allDigit = false;
        break;
      }
    }
    if (allDigit) {
      return tail;
    }
  }
  return seid;
}

export function buildHandshakeBody(ts: number, md5: string, cfg: SessionConfig, withModel: boolean, challenge: string): Uint8Array {
  let w = new PbWriter()
    .uint(1, 29)
    .uint(2, ts)
    .str(3, challenge)
    .str(4, md5)
    .str(5, cfg.deviceId);
  if (withModel) {
    w = w.str(6, cfg.deviceModel).uint(7, 256);
  }
  return w.done();
}

/**
 * TBOE 会话 —— 对应 Android 端 p073y1/M0.java
 * 已实现：msgId 0 握手（含双向 ECDSA 验签）、任意 msgId 的收发。
 * 待补：车控指令帧的 msgId 与字段语义（需真车抓一帧对齐），sendRaw 已留好口子。
 */
export class NetaSession {
  /** 【b6067】等链路断开的人（建连 / 等挑战码期间用，断链立刻返回，不白等超时） */
  private linkDownWaiters: Array<() => void> = [];

  private link: NetaBle = new NetaBle();
  private ridCounter: number = 1;
  private pending: Map<number, Pending> = new Map<number, Pending>();
  private asm: FrameAssembler = new FrameAssembler();
  private log: BleLog = () => {};
  /** 车端推送的车况回调（category 1279 里的 电量/里程/状态/充电） */
  onCarStatus: ((summary: string) => void) | null = null;
  /**
   * 【2026-10-25 12:2x 纯蓝牙锁态】车端主动推送的锁态事件。
   * 实测对照（同一天三组，间隔均 1 秒内）：
   * 【2026-11-15 12:1x 更正】10-23 曾按「云端关锁→cat8、开锁→cat9」定为
   * cat8=上锁、cat9=解锁。今天用车端毫秒日志（VEHICLE_POWER 生命周期事件）
   * 对了四组，结论正好相反：
   *   12:05:33.791 vehicle_unlocked → 12:05:36.159 收到 cat8
   *   12:06:24.843 vehicle_locked   → 12:06:26.888 收到 cat9
   *   12:07:04.778 vehicle_unlocked → 12:07:06.111 收到 cat8
   *   12:11:43.941 vehicle_unlocked → 12:11:45.989 收到 cat8
   * → cat8 = 已解锁，cat9 = 已闭锁。以车端事件为准，10-23 的推断作废。
   */
  onBleLock: ((open: boolean, cat: number) => void) | null = null;
  /** 【2026-10-28 18:4x】车端下发的结构化车况（电量/续航/胎压/位置） */
  onVeStatus: ((s: BleVeStatus) => void) | null = null;
  private lastCarStatus: string = '';
  /** 【2026-10-25 11:2x】位图差分：同长度的车端上报，逐字节对比并把变化的字节打出来。
   *  目的：不依赖云端，纯 BLE 找出"解锁/上锁/把手"对应的位。 */
  private lastRawByLen: Map<number, Uint8Array> = new Map();
  /** 每个类别最近一次写差分日志的时间：高频推送（cat3 每秒一条）会把日志刷满 */
  private lastDiffLogAt: Map<string, number> = new Map();
  /** 车况位图（msgId 1 应答）是否已经落过全量 hex —— 每次连接记一次，用于定位门锁位 */

  private diffRaw(tag: string, bytes: Uint8Array): void {
    if (bytes.length < 8) {
      return;
    }
    const prev = this.lastRawByLen.get(bytes.length);
    this.lastRawByLen.set(bytes.length, bytes.slice());
    if (prev === undefined) {
      this.log('[' + tag + '] 位图基线 ' + bytes.length + ' 字节 hex=' + this.hexFull(bytes));
      return;
    }
    let diff = '';
    let cnt = 0;
    const n = Math.min(prev.length, bytes.length);
    for (let i = 0; i < n && cnt < 10; i++) {
      if (prev[i] !== bytes[i]) {
        diff += (diff.length > 0 ? ' ' : '') + '#' + i + ':' + prev[i] + '→' + bytes[i];
        cnt++;
      }
    }
    // 【2026-10-25 13:3x】现场 cat3 每秒一条推送、每条差分 6~9 字节 → 55 行噪音。
    // 同一类别 10 秒内只记一条差分，其余静默（真要逐帧看，把这里调小即可）。
    const nowMs = Date.now();
    const lastAt = this.lastDiffLogAt.get(tag);
    if (lastAt !== undefined && nowMs - lastAt < 10000) {
      return;
    }
    this.lastDiffLogAt.set(tag, nowMs);
    // 变化超过 8 个字节的报文一律当作"含动态字段"（时间戳/计数器），
    // 只记一句，不铺开字节 —— 否则日志被噪音淹没，看不出真正的状态位。
    if (cnt > 8) {
      this.log('[' + tag + '] 位图大幅变化 ' + cnt + '+ 字节（含动态字段，跳过）');
    } else if (diff.length > 0) {
      this.log('[' + tag + '] 位图变化 ' + diff);
    }
  }
  private state: string = 'idle';

  /** 车端下发的挑战码；握手字段 4 = md5(keyID + 挑战码) */
  private challenge: string = '';
  /**
   * 【b5827】深度催醒闸门：车在休眠时「重新订阅 + 反复等挑战码」会持续占用 BLE，
   * 人离车远或没在走动就没必要这么催。由外层（AutoUnlock）注入：
   *   返回 true  = 靠近（≤20m）或刚扫到车或正在走动 → 允许催到 12 秒
   *   返回 false = 离得远且在静止 → 只等首轮 4 秒，不做后面三轮催醒
   */
  wakeGate: (() => boolean) | null = null;
  /** 本轮的催醒轮次（0 表示没进过深度催醒循环） */
  wakeRounds: number = 0;
  /** 【b6048】本次连接判定为强信号（人在车边）→ 催醒阶梯缩短 */
  private strongSignal: boolean = false;
  private challengeWaiters: ((code: string) => void)[] = [];
  /** 最近一次握手的车端应答，供 UI 显示版本号/校准状态 */
  ackInfo: ConnectAck | null = null;

  /** 最近一次车控指令的执行回执（车端 msgId 2 短帧 RemoteControlResponse.status_code；-1 = 还没收到）
   *  0=已下发待执行 1=执行成功 2=下发失败 3=执行失败(原因在 lastExecData) 4101/4102/4109=钥匙无效类 */
  lastExecCode: number = -1;
  /** 执行失败原因码（status=3 时有效，对应官方 BleCodeMsg：5 通讯异常 / 6 执行超时 …） */
  lastExecData: number = -1;
  /** 最近一次回执到达时刻（用来判断这条回执是否属于刚才那一帧） */
  lastExecAt: number = 0;

  /** 回执码 → 人话（官方 6.4.4 Ebsp.RemoteControlResponse + BleCodeMsg 错误码表） */
  execReasonText(code: number, data: number): string {
    if (code === 0) {
      return '已下发,待执行';
    }
    if (code === 1) {
      return '执行成功';
    }
    if (code === 2) {
      return '下发失败';
    }
    if (code === 4101) {
      return '钥匙不在白名单';
    }
    if (code === 4102) {
      return '钥匙无效';
    }
    if (code === 4109) {
      return '钥匙已过期';
    }
    if (code === 3) {
      switch (data) {
        case 1: return '执行失败:车辆处于启动状态';
        case 9: return '执行失败:车辆行驶中';
        case 12: return '执行失败:车辆系统升级中';
        case 13: return '执行失败:车辆未上锁';
        case 14: return '执行失败:车门未关';
        case 28: return '执行失败:车辆非P挡';
        case 29: return '执行失败:车辆未上电';
        case 33: return '执行失败:车辆未成功唤醒';
        case 35: return '执行失败:车控部分执行失败';
        case 37: return '执行失败:操作未成功';
        case 38: return '执行失败:车辆已休眠或网络不畅';
        case 48: return '执行失败:执行条件不满足';
        case 5: return '执行失败:通讯异常';
        case 6: return '执行失败:执行超时';
        default: return '执行失败(原因码' + data + ')';
      }
    }
    return '回执码' + code + (data >= 0 ? '(' + data + ')' : '');
  }

  /**
   * 车控指令回执：`08 01 18 <ts>` → field1=1、field3=时间戳，没有挑战码字符串。
   * 命中返回 field1（0/1 等），不是这种帧返回 -1。
   */
  private execReceipt(bytes: Uint8Array): number {
    if (bytes.length > 16 || bytes.length < 6) {
      return -1;
    }
    let i = 0;
    let f1 = -1;
    let f2 = -1;
    let hasTs = false;
    while (i < bytes.length) {
      const key = bytes[i];
      i++;
      const field = key >> 3;
      const wt = key & 7;
      if (wt === 0) {
        let v = 0;
        let shift = 0;
        while (i < bytes.length) {
          const b = bytes[i];
          i++;
          v |= (b & 0x7f) << shift;
          shift += 7;
          if ((b & 0x80) === 0) {
            break;
          }
        }
        if (field === 1) {
          f1 = v;
        } else if (field === 2) {
          f2 = v;
        } else if (field === 3) {
          hasTs = true;
        }
      } else {
        return -1;   // 有变长字段（挑战码/签名）→ 不是回执
      }
      if (i > bytes.length) {
        return -1;
      }
    }
    if (f1 >= 0 && hasTs) {
      this.lastExecData = f2;
      return f1;
    }
    return -1;
  }

  /** 车端是否已明确授权（收到含 0x1000 位且带白名单版本的应答或推送） */
  authorized: boolean = false;
  /** 【2026-10-25 23:0x】本次运行内成功握手次数（用来数"用了几次"） */
  private ackCount: number = 0;
  /** 已记录过的未解释推送签名（去重，最多 40 条） */
  private pushSeen: string[] = [];
  /** 【直进直出只读】RPA 信号快照：索引 → 值（只读，不参与任何控制） */
  private rpaVals: Map<number, number> = new Map<number, number>();
  private rpaSeenAt: number = 0;
  /** 等授权完成的等待者 */
  private authWaiters: (() => void)[] = [];

  /** 握手成功后车端用于识别本机的 keyID */
  keyId: string = '';
  /** 【2026-10-26 19:2x】钥匙原文（base64 DER）—— 车端要 msgId 4 同步一次才认完整权限 */
  private keyRaw: string = '';
  /** 本次连接是否已经做过"钥匙同步" */
  private keySynced: boolean = false;
  /** 握手/轮询签名要用的设备私钥（sendStatusQuery 里用） */
  private devKeyRef: DeviceKey | null = null;

  /**
   * 解析车端主动上报的车况（msgId 0）。
   * payload：field1 = 车况类别(category)，field2 = 该类别条目表(item id → 子字段)。
   * 【2026-10-22 抓包实证】category 1279 的 item1 = {6:183840, 9:47, 2:2, 3:3, 7:3539}，
   * 与云端同时刻「里程 183840 / 电量 47% / 状态 2 / 充电 3」完全吻合 ⇒ 语义确认。
   */
  private parseCarStatus(len: number, full: Uint8Array): void {
    try {
      const r = new PbReader(full);
      let cat = -1;
      let items: Uint8Array = new Uint8Array(0);
      // 【2026-11-15 12:0x】顺手收集顶层整数字段：锁事件（cat8/9）如果带时间戳，
      // 就能直接得到车端执行/发出的准确时刻。先只记录，不改任何判定。
      const uints: string[] = [];
      r.each((f: PbField) => {
        if (f.wire === 0) {
          uints.push('f' + f.field + '=' + f.num);
          if (f.field === 1) {
            cat = f.num;
          }
        } else if (f.wire === 2 && f.field === 2) {
          items = f.bytes;
        }
        return true;
      });
      // 【2026-10-25 12:0x】差分 key 必须带类别：不同类别会撞同一长度，
      // 只按长度比对会把"A 类报文"和"B 类报文"混着比，出现整段变化的假噪音。
      this.diffRaw('cat' + cat + '/' + len, full);
      if ((cat === 8 || cat === 9) && this.onBleLock !== null) {
        // 【2026-11-15 12:0x】锁事件打点：手机时刻 + 顶层整数字段（找车端时间戳）
        this.log('[ts] 锁事件 cat' + cat + ' phoneMs=' + Date.now()
          + ' len=' + len + ' uints=' + uints.join(','));
        // 【2026-11-15 12:2x 定案：cat 不能用来判锁向】又抓到一组反例：
        //   12:22:25.629 vehicle_unlocked → 12:22:27 收到 cat9（按"cat9=已闭锁"会标反）。
        // 把今天五组对照排在一起，cat8/cat9 与"开锁/闭锁"没有一一对应：
        //   unlock→cat8、lock→cat9、unlock→cat8、unlock→cat8、unlock→cat9
        // → 它是上报类别（位图 mask），不是锁事件。锁态改由：
        //   ① 链路断开 5 秒（上锁强信号）② RSSI 区间持续 4 秒（仅解锁方向）③ 云端车况
        // 这里只记日志，不改图标。
        this.log('[lock] 车端推送 cat' + cat + '（仅记录，不用于锁态判定）');
      }
      if (cat !== 1279 || items.length === 0) {
        // 【2026-10-25 23:0x】未解释类别把原始 hex 也记下来（同一类别同样内容只记一次）。
        // 目的：查车端有没有下发「离线使用次数」这类计数（offlineCount 语义待定）。
        const sig = 'cat' + cat + ':' + len + ':' + this.toHexShort(full);
        if (this.pushSeen.indexOf(sig) < 0) {
          if (this.pushSeen.length > 40) {
            this.pushSeen.shift();
          }
          this.pushSeen.push(sig);
          this.log('msgId 0 主动上报 ' + len + ' 字节（类别 ' + cat + '，未解释）hex='
            + this.toHexShort(full));
        } else {
          this.log('msgId 0 主动上报 ' + len + ' 字节（类别 ' + cat + '，未解释·同内容已记录）');
        }
        return;
      }
      let soc = -1;
      let mil = -1;
      let vs = -1;
      let chg = -1;
      let rng = -1;
      const it = new PbReader(items);
      it.each((item: PbField) => {
        // 【直进直出只读】RPA 信号：索引 → 取第一个整数字段的值
        if (item.wire === 2 && this.isRpaIndex(item.field)) {
          this.noteRpa(item.field, item.bytes);
        }
        if (item.wire === 2 && item.field === 1) {
          const sub = new PbReader(item.bytes);
          sub.each((f: PbField) => {
            if (f.wire !== 0) {
              return true;
            }
            if (f.field === 6) {
              mil = f.num;
            } else if (f.field === 9) {
              soc = f.num;
            } else if (f.field === 2) {
              vs = f.num;
            } else if (f.field === 3) {
              chg = f.num;
            } else if (f.field === 7) {
              rng = f.num;
            }
            return true;
          });
        }
        return true;
      });
      if (soc < 0 && mil < 0) {
        this.log('msgId 0 主动上报 ' + len + ' 字节（类别 1279，无关键字段）');
        return;
      }
      const parts: string[] = [];
      if (soc >= 0) {
        parts.push('电量 ' + soc + '%');
      }
      if (mil >= 0) {
        parts.push('里程 ' + mil);
      }
      if (vs >= 0) {
        parts.push('状态 ' + vs);
      }
      if (chg >= 0) {
        parts.push('充电 ' + chg);
      }
      // 注：field7（实测 3539，电量 47% 时）单位未确认，先不进界面，只留在调试日志
      const summary = parts.join(' · ');
      if (summary !== this.lastCarStatus) {
        this.lastCarStatus = summary;
        this.log('车况（蓝牙）: ' + summary + (rng >= 0 ? '｜附加 f7=' + rng + '(单位待确认)' : ''));
        if (this.onCarStatus !== null) {
          this.onCarStatus(summary);
        }
      }
    } catch (e) {
      this.log('msgId 0 主动上报 ' + len + ' 字节（解析失败 ' + (e as Error).message + '）');
    }
  }

  setLog(fn: BleLog): void {
    this.log = fn;
    this.link.setLoggers(fn, (data: Uint8Array) => this.onRaw(data), (s: string) => {
      this.state = s;
      if (s === 'disconnected') {
        // 链路断了就别再发保活，否则日志会被"发送失败"刷屏
        this.stopKeepAlive();
        // 【b6067】把"断了"立刻告诉正在等的人，别让他们等满超时（12-18 车里实测白等 13 秒）
        const ws = this.linkDownWaiters;
        this.linkDownWaiters = [];
        for (let i = 0; i < ws.length; i++) {
          ws[i]();
        }
      }
      fn('[链路] ' + s);
    });
  }

  get linkState(): string {
    return this.state;
  }

  async connect(deviceId: string, key: KeyData, devKey: DeviceKey, cfg: SessionConfig,
    connTimeoutMs: number = 6000, strongSignal: boolean = false): Promise<void> {
    // 【b6048】strongSignal：本次连接时判定「信号很强、车醒着」→ 催醒阶梯缩短
    this.strongSignal = strongSignal;
    // 先清空再连接：车端可能在通知订阅完成后立刻推挑战码，晚清会把已收到的抹掉
    this.challenge = '';
    this.challengeWaiters = [];
    // 【b6067】车端可能在建连 4 秒后主动掐链路（12-18 12:18:12 reason=2 对端断开），
    //   原来要等满 8000ms 直连超时才重试 → 白等 4 秒。这里让断链直接判这次连接失败。
    let downSettled = false;
    const downP = new Promise<void>((_ok, bad) => {
      this.linkDownWaiters.push(() => {
        if (!downSettled) {
          downSettled = true;
          bad(new Error('车端主动断开（建连阶段）'));
        }
      });
    });
    try {
      await Promise.race([this.link.connect(deviceId, connTimeoutMs), downP]);
      downSettled = true;
      this.linkDownWaiters = [];
    } catch (e) {
      downSettled = true;
      this.linkDownWaiters = [];
      throw e as Error;
    }
    this.keyId = key.keyID;
    this.keyRaw = key.raw;
    this.keySynced = false;
    this.devKeyRef = devKey;
    // 真车时序（2026-09-14 日志）：连上后车端先推 msgId 2 挑战码，手机才能算握手的字段 4。
    // 2026-10-22 实测：车端约在连上后 1 秒推挑战码；等 5 秒会把握手拖进车端空闲断链窗口。
    // 【2026-10-28 10:3x 日志实测】第一次连接经常是「订阅通知后 2 秒内挑战码还没到」：
    //   10:33:11 通知已订阅 → 10:33:13 挑战码="" → 握手体 74 字节（真车 84）
    //   → 车端直接 disconnected → 后面三连「写特征值失败 2901003」
    //   → 12 秒后第二轮才成功（那时挑战码 83716689 到了，握手体 84 字节，一次通过）
    // 所以：等待放宽到 3.5 秒；仍然没有就不发畸形帧，直接判本次失败交给重连。
    // 【2026-11-02 08:4x】3500 → 2800ms：日志实测首次连接常拿不到挑战码，
    // 缩短等待能早 0.7 秒进入重连（第二次基本必成），整体更快。
    // 【2026-11-27 14:1x 铁律·最快连上】2800 → 1800ms，重订阅后再等 1500 → 1000ms：
    //   实测车醒着时挑战码 476~511ms 就到；车睡着时多等这几秒也等不到（4.4s 全白等）。
    //   省下的 1.6 秒直接交给"立刻重连"。
    // 【2026-11-27 14:2x 再压】首等 1800 → 1200ms：车醒着时挑战码 425~557ms 就到，
    //   睡着时等多久都等不到（实测 14:18 那次 2.37 秒全白等，重连后 425ms 就拿到）。
    // 【2026-11-27 14:1x】重订阅后再等 1000 → 500ms，重连间隔 1200 → 400ms：
    //   车醒着时重订阅后挑战码通常 0.5 秒内就到；再等就是在赌，不如直接重连（重连后 557ms 拿到）。
    // 【2026-11-07 22:3x】加耗时量化：先测出"首连拿不到挑战码"到底白等了多少，
    // 再决定要不要缩短（不留没有证据支撑的改动）。
    const tCh0 = Date.now();
    // 【b6068】首连等挑战码 1200+500 → 600+300（用户批准）。
    //   依据：12-18/12-22 实测车端「首连不推、重连就推」，重连只要 0.4s；
    //   赌错最多多花 0.4s，赌对省 1.1s。总等待上限 12s 与催醒阶梯不变。
    let ch = await this.waitChallenge(600);
    if (ch.length === 0) {
      // 【2026-11-02 12:4x】日志实证：首连失败几乎都是"车端第一次唤醒慢"，
      // 12:41:22 那次断开重连后又多花 2 秒。这里先在**同一条链路**上再等 1.2 秒
      // （不做任何写操作，不会打扰车端），拿到就直接握手；仍没有才断开重连。
      // 【2026-11-02 16:1x】比"干等"更有效：原地重新订阅通知让车端重推挑战码。
      // 15:50 日志里干等 1.2 秒没救回来（车端要在重新订阅/重连后才推）。
      const re = await this.reSubscribeNotify();
      if (re) {
        this.log('⚠ 600ms 内未收到挑战码 → 已原地重新订阅，再等 300ms'
          + '（到此刻已耗 ' + (Date.now() - tCh0) + 'ms）');
        ch = await this.waitChallenge(300);
      } else {
        this.log('⚠ 900ms 内未收到挑战码 → 重新订阅不可用，同一链路再等 600ms');
        ch = await this.waitChallenge(600);
      }
    }
    // 【b5826】★ 2026-11-12 12:52 车机取证：dumpsys power 显示 mWakefulness=Asleep、
    // dumpsys bluetooth_manager 显示 state: OFF —— 车在睡眠时，BLE 模块照样能被连上、
    // 能发现 5 个服务、能订阅成功，但业务层要等车机被唤醒之后才推挑战码。
    // 我们原来总共只等 4 秒（2.8+1.2）就放弃 → 睡眠中的车永远连不上（今天 09:36 之后全失败）。
    // 现在：总等待上限拉到 12 秒，中间反复「重新订阅」把车端催醒（订阅事件本身就是唤醒源）。
    // 【b6076】弱场（非强信号）首连 600+300ms 没拿到挑战码：深度催醒实测是白等。
    //   13:35:52 → 13:36:11 这 19 秒就花在 3 轮催醒 + 自己断开重连上，而重连后
    //   0.5 秒就拿到了挑战码（11-28 10:23、12-05 13:36 两次实测一致）。
    //   所以弱场直接放弃本次握手交给重连；强信号仍保留短阶梯（1200+1000ms）。
    if (ch.length === 0 && !this.strongSignal) {
      this.log('⚠ 弱场 900ms 内未收到挑战码 → 跳过深度催醒，直接重连（重连通常 0.5 秒拿到）');
      throw new Error('弱场本次未推挑战码，改重连');
    }
    let rounds = 0;
    this.wakeRounds = 0;
    while (ch.length === 0 && rounds < 3 && Date.now() - tCh0 < 12000) {
      // 每轮重新判闸门：等的这几秒里定位/走动状态可能已经变了（人正在走近）
      const gateOk = this.wakeGate === null ? true : this.wakeGate();
      if (!gateOk) {
        if (rounds === 0) {
          this.log('[b5827] 离车较远且在静止 → 不做深度催醒（只等首轮 ~4 秒）');
        }
        break;
      }
      rounds += 1;
      this.wakeRounds = rounds;
      const re2 = await this.reSubscribeNotify();
      // 【b6048】强信号（人在车边、-70 以上）时车端已经醒着，催醒不用等 2.5 秒；
      //   2026-11-28 10:23 车边实测：阶梯干等 6.8 秒仍没挑战码，断开重连后 495ms 就拿到了。
      const wait = rounds === 1 ? (this.strongSignal ? 1200 : 3000)
        : (this.strongSignal ? 1000 : 2500);
      // 【b6066】措辞修正：实测车下电后 BLE 端点不休眠（11-27 14:39~14:46 闭锁下电期间
      //   7 次握手全部成功）。首连拿不到挑战码是车端本次未推/订阅未就绪，重连即可，
      //   与休眠无关——旧文案会把人带偏，改成事实描述。
      this.log('⚠ 仍未收到挑战码（已耗 ' + (Date.now() - tCh0) + 'ms）→ 第 ' + rounds
        + ' 轮' + (re2 ? '重新订阅' : '干等') + ' ' + wait + ' 毫秒（车端本次未推，准备重连）');
      ch = await this.waitChallenge(wait);
    }
    if (ch.length === 0) {
      this.log('⚠ 未收到挑战码（共耗 ' + (Date.now() - tCh0) + 'ms）→ 不发空挑战码的握手帧，直接重连');
      throw new Error('车端本次未推挑战码，本次握手放弃，改重连');
    }
    await this.handshake(key, devKey, cfg, ch);
    this.log('握手完成，keyID=' + key.keyID + '（挑战码阶段共耗 ' + (Date.now() - tCh0) + 'ms）');
    // 【2026-10-26 19:2x 手表 App 反编译确认的关键步骤】
    // 车端接受「近场车控」前，手机必须先用 msgId 4 把 KEY_DATA 原文同步给它：
    //   payload = { 1: 时间戳, 2: KEY_DATA 原文 }（**不签名、不套外层**）
    // 手表逻辑：发完等 msgId 4 的应答，3 秒没应答也照样往下走。
    // 我们之前从未发过这一步 → 车控被车端拒（结果码 13）。
    await this.syncKeyToCar();
    // 【2026-10-22 回滚】实测：22 字节授权帧是车端**在收到我们业务帧之后**才推的，
    // 不是前置条件。20:46 那版（握手后立刻发业务帧）车就开了；20:50 那版等授权 → 车端等不到动作就断链 → 一直开不了。
    // 所以这里恢复"握手成功即开始业务轮询"，授权帧只用于打点和退避决策。
    this.startKeepAlive(KEEPALIVE_MS);
    }

  private nextRid(): number {
    this.ridCounter = (this.ridCounter + 1) & 0xffff;
    if (this.ridCounter === 0) {
      this.ridCounter = 1;
    }
    return this.ridCounter;
  }

  /**
   * msgId 0 握手体。字段 4 = MD5(keyID+挑战码) 大写 —— 2026-10-20 用 32 组真车挑战码逐组复算，32/32 命中。
   *
   * 字段集合按真车日志的「签名输入长度」反推：
   *   Android SDK 打印 getEccSignature in.length = 81（32 次握手全部 81）
   *   实测 {1:29, 2:ts(ms), 3:seid(18), 4:md5(32), 5:deviceId(16)} 编码后 **正好 81 字节**
   *   若再带 {6: deviceModel} 和 {7: 256} 则是 91 字节 —— 与真车不符
   *   交叉验证：帧 totalLength = 181 = (1+1+81) + (1+1+96)，96 = Base64(71B DER 签名)，完全吻合
   * 结论：deviceModel 与 256 不在这条消息里（设备型号单独走 0x500D 设备信息命令）。
   * 若首连仍被拒，把 HANDSHAKE_WITH_MODEL 打开即可回到 7 字段版本对比。
   */
  private async handshake(key: KeyData, devKey: DeviceKey, cfg: SessionConfig, challenge: string): Promise<void> {
    const ts = Date.now();
    const md5 = (await md5Hex(key.keyID + challenge)).toUpperCase();
    this.log('字段4 = md5(keyID+' + (challenge.length > 0 ? challenge : '<空>') + ') = ' + md5);
    this.log('握手字段: field3=挑战码"' + challenge + '"；deviceId="' + cfg.deviceId +
      '"；model="' + cfg.deviceModel + '"（seid="' + cfg.seid + '" 不上车，仅参考）');
    const body = buildHandshakeBody(ts, md5, cfg, HANDSHAKE_WITH_MODEL, challenge);
    this.log('握手体 ' + body.length + ' 字节（真车基准 84 · 含 model 字段）' +
      (body.length !== 84 ? ' ⚠ 与真车基准不一致' : ''));
    const sig = await devKey.signDer(body);
    const frame = new PbWriter().raw(1, body).str(2, b64encode(sig)).done();

    this.log('连接请求 → ' + frame.length + ' 字节（真车基准 181）');
    // 【2026-10-25 16:0x 现场】15:5x/16:02 出现「msgId 0 等待应答超时（3000ms）」后立刻 state=0 断开。
    // 实测握手应答 1~6 秒（16:03 那次成功用了 3 秒整），3 秒太紧，放宽到 6 秒。
    const resp = await this.send(0, frame, 6000);
    if (resp.length === 0) {
      throw new Error('车端没有回连接应答（3 秒超时）');
    }

    // 真车应答是 CONNECT_CERTIFICATION_ACK（22 字节），里面没有签名，靠 status_code 位标志判断。
    this.log('[ack] 解析输入 ' + resp.length + ' 字节 hex=' + this.hexFull(resp));
    let ack = this.parseConnectAck(resp);
    if (ack === null) {
      // 兜底：前面多出 1~4 个字节（帧头没剥干净）时，逐个偏移再试
      for (let off = 1; off <= 4 && off < resp.length; off++) {
        const shifted = await this.parseConnectAckAt(resp, off);
        if (shifted !== null) {
          this.log('[ack] 跳过前 ' + off + ' 字节后才解析出 ACK：' + shifted.dump);
          ack = shifted;
          break;
        }
      }
    }
    if (ack !== null) {
      this.ackInfo = ack;
      this.log('车端应答字段: ' + ack.dump);
      if ((ack.statusCode & 0x1000) === 0) {
        throw new Error('车端拒绝握手：status_code=' + ack.statusCode +
          '（0x' + ack.statusCode.toString(16) + '），期望含 0x1000 位');
      }
      // 【2026-10-24 15:1x 定案】statusCode 语义随车端固件变过，别再按"必须含 bit0"判断：
      //   旧固件 0x1003（bit12 验签 + bit0 执行成功），应答 3 个字段
      //   新固件 0x1000（只 bit12），执行态挪到独立字段 #3（=1 表示成功），应答 6 个字段
      //   官方 App 抓包同样是 0x1000（见文件顶部注释）
      //   ⇒ bit0 缺失属正常，与钥匙授权无关（实测缺 bit0 时照样能走近解锁、能开走车）
      const execState = ack.responseData;
      this.log('[ack] 验签通过 · 执行态(#3)=' + execState + ' · 白名单 v' + ack.whiteListVersion
        + ' · 钥匙 v' + ack.keyVersion
        + ' · 自校准 ' + (((ack.calibrationStatus & 0x10000) !== 0) ? '已完成' : '未完成'));
      // 握手应答里就带着白名单/钥匙版本，这里必须置 authorized（否则解锁门禁永远 false）
      this.authorized = true;
      this.ackCount = this.ackCount + 1;
      this.log('[ack] 本次运行第 ' + this.ackCount + ' 次握手成功'
        + '（钥匙 v' + ack.keyVersion + ' · 白名单 v' + ack.whiteListVersion + '）');
      const ws = this.authWaiters;
      this.authWaiters = [];
      for (let i = 0; i < ws.length; i++) {
        ws[i]();
      }
      return;
    }
    throw new Error('连接应答验签失败（结构未识别为 ACK，且没有可用签名）');
  }

  /**
   * 【2026-10-25 21:2x】握手应答摘要，给界面显示用。
   * 万一又出现「验签通过但没执行」（旧 0x1000 那种），用户自己一眼能看出来，
   * 不用再翻日志找 [ack] 那行。
   */
  /** 帧内容转短 hex（最多 60 字节，够看结构） */
  private toHexShort(b: Uint8Array): string {
    let out = '';
    const n = b.length > 60 ? 60 : b.length;
    for (let i = 0; i < n; i++) {
      const v = b[i] & 0xff;
      out += (v < 16 ? '0' : '') + v.toString(16);
    }
    return out;
  }

  /** 是不是 RPA 相关的条目索引 */
  private isRpaIndex(id: number): boolean {
    if (id === RPA_ID_MODE || id === RPA_ID_GEAR || id === RPA_ID_STATE || id === RPA_ID_FAIL) {
      return true;
    }
    // 1834~1843 自检 / 1846 挡位有效位
    return (id >= 1834 && id <= 1846);
  }

  /** 收一条 RPA 信号：取子字段里第一个整数，落进快照并打一行日志 */
  private noteRpa(id: number, bytes: Uint8Array): void {
    let val = -1;
    try {
      const sub = new PbReader(bytes);
      sub.each((f: PbField) => {
        if (f.wire === 0) {
          val = f.num;
          return false;   // 只取第一个
        }
        return true;
      });
    } catch (e) {
      return;
    }
    if (val < 0) {
      return;
    }
    const before = this.rpaVals.get(id);
    this.rpaVals.set(id, val);
    this.rpaSeenAt = Date.now();
    if (before === val) {
      return;   // 值没变就不刷日志
    }
    this.log('[rpa] ' + id + ' = ' + val + (id === RPA_ID_GEAR ? ('（' + (val === 1 ? 'D 前进' : (val === 2 ? 'R 后退' : '—')) + '）')
      : (id === RPA_ID_FAIL ? ('（' + (val < RPA_FAIL_MSG.length ? RPA_FAIL_MSG[val] : '未知') + '）') : '')));
  }

  /**
   * ── RPA 泊车同步帧（13 字节）──
   * 来源：官方 com/ingeek/key/ble/bean/send/BleParkDataSyncRequest.java（明文 UDP 通道）
   *
   * 字节布局（官方 packageData 原样搬）：
   *   [0]=0x11  [1]=0x0B            固定头
   *   [2]=(rpaDeviceStatus<<5)|direction       方向
   *   [3]=batteryCapacity            手机电量
   *   [4]=(rpaFailureReason<<4)|(rpaCheckRequest<<1)
   *   [5]=(initGesture<<4)|(cancelValid<<3)|(cancel<<2)|(btnValid<<1)|btn
   *   [6][7]=0 0   [8][9]=0 0   [10]=0
   *   [11]=(beatHeart<<7)|msgCounter
   *   [12]=~(sum([5..11])) & 0xFF    校验：低 7 字节求和取反
   *
   * 这一版**只发心跳**（不按任何键、方向=0、按钮无效），目的是让车端进入 RPA 会话、
   * 开始推 1127/1829 这些信号。前进后退留给下一步。
   */
  buildParkSyncFrame(direction: number, btn: number, btnValid: number, cancel: number,
    cancelValid: number, gesture: number, devStatus: number, failReason: number,
    checkReq: number, battery: number, msgCounter: number, beatHeart: number): Uint8Array {
    const f = new Uint8Array(13);
    f[0] = 0x11;
    f[1] = 0x0B;
    f[2] = ((devStatus << 5) + direction) & 0xFF;
    f[3] = battery & 0xFF;
    f[4] = ((failReason << 4) + (checkReq << 1)) & 0xFF;
    f[5] = ((gesture << 4) + (cancelValid << 3) + (cancel << 2) + (btnValid << 1) + btn) & 0xFF;
    f[6] = 0;
    f[7] = 0;
    f[8] = 0;
    f[9] = 0;
    f[10] = 0;
    f[11] = ((beatHeart << 7) + msgCounter) & 0xFF;
    let sum = 0;
    for (let i = 5; i <= 11; i++) {
      sum = (sum + f[i]) & 0xFF;
    }
    f[12] = (~sum) & 0xFF;
    return f;
  }

  /** 发一帧泊车心跳（不含任何按键动作） */
  async sendParkHeartbeat(battery: number, msgCounter: number): Promise<void> {
    const f = this.buildParkSyncFrame(0, 0, 0, 0, 0, 0, 0, 0, 0, battery, msgCounter, 1);
    this.log('[rpa] 发心跳帧 hex=' + this.hexFull(f));
    await this.sendRaw(1, f);
  }

  /**
   * 【直进直出只读】RPA 状态摘要，给界面显示用。
   * 只报「车端推了什么」，不代表功能可用 —— 要判断可不可开还得看 1829 与 1834~1843 自检。
   */
  rpaSummary(): string {
    if (this.rpaVals.size === 0) {
      return '未收到 RPA 数据（车端还没推，或本车不支持）';
    }
    const g = this.rpaVals.get(RPA_ID_GEAR);
    const f = this.rpaVals.get(RPA_ID_FAIL);
    const parts: string[] = [];
    if (g !== undefined) {
      parts.push('挡位 ' + (g === 1 ? 'D 前进' : (g === 2 ? 'R 后退' : String(g))));
    }
    if (f !== undefined) {
      parts.push('前置检查 ' + (f < RPA_FAIL_MSG.length ? RPA_FAIL_MSG[f] : ('#' + f)));
    }
    const checks: string[] = [];
    this.rpaVals.forEach((v: number, k: number) => {
      if (k >= 1834 && k <= 1843 && v !== 0) {
        const idx = k - 1834;
        checks.push(idx < RPA_CHECK_MSG.length ? RPA_CHECK_MSG[idx] : ('#' + k));
      }
    });
    if (checks.length > 0) {
      parts.push('自检: ' + checks.join('/'));
    }
    const secs = Math.floor((Date.now() - this.rpaSeenAt) / 1000);
    return parts.join(' · ') + '（' + secs + 's 前）';
  }

  ackSummary(): string {
    const a = this.ackInfo;
    if (a === null) {
      return '';
    }
    const ex = a.responseData;
    const cal = ((a.calibrationStatus & 0x10000) !== 0) ? '已校准' : '未校准';
    return '白名单 v' + a.whiteListVersion + ' · 钥匙 v' + a.keyVersion
      + ' · 执行态 ' + ex + ' · ' + cal;
  }

  /** 从 raw[off..] 开始尝试解析 ACK（用于帧头没剥净的情况） */
  private async parseConnectAckAt(raw: Uint8Array, off: number): Promise<ConnectAck | null> {
    const sub = raw.slice(off);
    if (sub.length === 0) {
      return null;
    }
    return this.parseConnectAck(sub);
  }

  /**
   * 解析 msgId 0 应答。
   *
   * 【2026-10-22 现场实测】真车应答是【嵌套一层】：
   *   payload = 0a 0c | 08 83 20 18 01 20 dc cb e5 9a 96 34
   *   → field1{ field1: 0x1003(status), field3: 1, field4: 1792668165596(设备时间) }
   *   0x1003 = bit12 验签通过 + bit0 执行成功 ⇒ 握手其实是成功的，旧代码只是没认出来。
   * 同时保留扁平结构（老固件/其他车型）的解析。
   */
  private parseConnectAck(raw: Uint8Array): ConnectAck | null {
    const ack: ConnectAck = {
      statusCode: -1, whiteListVersion: -1, responseData: -1,
      timestamp: -1, keyVersion: -1, calibrationStatus: -1, dump: ''
    };
    const parts: string[] = [];
    let hasBigBytes = false;

    /** 把一层 protobuf 的字段塞进 ack；nested=true 时字段整体降一级 */
    const absorb = (r: PbReader, nested: boolean): void => {
      r.each((f: PbField) => {
        if (f.wire === 2) {
          if (f.bytes.length > 60) {
            hasBigBytes = true;
          }
          parts.push('#' + f.field + '=bytes(' + f.bytes.length + ')');
          // 嵌套子消息：真车把 status/version 全放在 field1 里面
          if (f.field === 1 && f.bytes.length > 0 && f.bytes.length <= 60) {
            try {
              absorb(new PbReader(f.bytes), true);
            } catch (e) {
              // 不是合法子消息就按纯字节处理
            }
          }
          return true;
        }
        parts.push((nested ? '·' : '') + '#' + f.field + '=' + f.num);
        if (f.field === 1) {
          ack.statusCode = f.num;
        } else if (f.field === 2) {
          ack.whiteListVersion = f.num;
        } else if (f.field === 3) {
          ack.responseData = f.num;
        } else if (f.field === 4) {
          ack.timestamp = f.num;
        } else if (f.field === 5) {
          ack.keyVersion = f.num;
        } else if (f.field === 6) {
          ack.calibrationStatus = f.num;
        }
        return true;
      });
    };

    try {
      absorb(new PbReader(raw), false);
    } catch (e) {
      this.log('应答 protobuf 解析失败：' + (e as Error).message);
      return null;
    }
    ack.dump = parts.join(' ');
    if (hasBigBytes || ack.statusCode < 0) {
      return null;
    }
    return ack;
  }

  /** msgId 2 推送：{1: 挑战码} 或 {1: {1: 挑战码, 2: 时间戳}}（现场实测是嵌套一层） */
  private parseChallenge(raw: Uint8Array): ChallengePush | null {
    let code = '';
    let ts = 0;
    try {
      const r = new PbReader(raw);
      r.each((f: PbField) => {
        if (f.field === 1 && f.wire === 2) {
          const asText = fromUtf8(f.bytes);
          if (this.isCode(asText)) {
            code = asText;
          } else {
            // 嵌套一层：2026-10-22 实测载荷 = 0a 11 0a 08 "78923531" …
            try {
              const inner = new PbReader(f.bytes);
              inner.each((g: PbField) => {
                if (g.field === 1 && g.wire === 2) {
                  const t = fromUtf8(g.bytes);
                  if (this.isCode(t)) {
                    code = t;
                  }
                } else if (g.field === 2) {
                  ts = g.num;
                }
                return true;
              });
            } catch (e2) {
              // 内层不是 protobuf，走下面的兜底扫描
            }
          }
        } else if (f.field === 2) {
          ts = f.num;
        }
        return true;
      });
    } catch (e) {
      this.log('挑战码结构解析失败（转字节扫描）：' + (e as Error).message);
    }
    if (code.length === 0) {
      code = this.scanDigitRun(raw);
      if (code.length > 0) {
        this.log('挑战码按字节扫描得到: ' + code);
      }
    }
    if (code.length === 0) {
      return null;
    }
    return { code: code, timestamp: ts };
  }

  /** 挑战码判据：6 位以上纯数字（真车是 8 位，如 45070409 / 78923531） */
  private isCode(s: string): boolean {
    if (s.length < 6) {
      return false;
    }
    for (let i = 0; i < s.length; i++) {
      const c = s.charCodeAt(i);
      if (c < 0x30 || c > 0x39) {
        return false;
      }
    }
    return true;
  }

  /** 兜底：在原始字节里找最长的连续 ASCII 数字串 */
  private scanDigitRun(b: Uint8Array): string {
    let best = '';
    let cur = '';
    for (let i = 0; i < b.length; i++) {
      const c = b[i];
      if (c >= 0x30 && c <= 0x39) {
        cur += String.fromCharCode(c);
        if (cur.length > best.length) {
          best = cur;
        }
      } else {
        cur = '';
      }
    }
    return best.length >= 6 && best.length <= 16 ? best : '';
  }
  /** 等挑战码；已经收到则立刻返回，超时返回空串 */
  /** 让车端重推挑战码：不断链、原地重订阅（Ble 不支持时返回 false） */
  private async reSubscribeNotify(): Promise<boolean> {
    try {
      return await this.link.reSubscribe();
    } catch (e) {
      return false;
    }
  }

  private waitChallenge(timeoutMs: number): Promise<string> {
    if (this.challenge.length > 0) {
      return Promise.resolve(this.challenge);
    }
    return new Promise<string>((resolve) => {
      let done = false;
      let tick = 0;
      const finish = (code: string): void => {
        if (done) {
          return;
        }
        done = true;
        clearTimeout(timer);
        if (tick !== 0) {
          clearInterval(tick);
        }
        resolve(code);
      };
      const timer = setTimeout(() => finish(''), timeoutMs) as number;
      // 【b6067】链路已经断了就别干等：12-18 车里实测被车端踢掉后还在干等 2×2500ms。
      tick = setInterval(() => {
        if (this.state === 'disconnected') {
          finish('');
        }
      }, 100) as number;
      this.challengeWaiters.push((code: string) => finish(code));
    });
  }
  private onRaw(data: Uint8Array): void {
    let frame: TboeFrame;
    try {
      frame = parseFrame(data);
    } catch (e) {
      // 【2026-10-22 现场实测】19:00:01 收到过"不是有效的 TBOE 帧"：车确实回了数据，
      // 但没有原始 hex 就无法判断是①header 假设不对 ②分包/粘包 ③还是这一段已被加密。
      // 所以解析失败一律留全量字节（含首字节），供与 Android 侧抓到的真车帧对比。
      const head = data.length > 0 ? ('0x' + (data[0] < 16 ? '0' : '') + data[0].toString(16)) : '(空)';
      this.log('收到非法帧 len=' + data.length + ' 首字节=' + head + ' 原文=' + this.hexPreview(data) +
        ' :: ' + (e as Error).message);
      this.logRaw(data);
      return;
    }
    const full = this.asm.feed(frame);
    if (full === null) {
      return;
    }
    this.log('← dir=' + frame.dir + ' msgId=' + frame.msgId + ' rid=' + frame.rid +
      (frame.isResponse ? ' [应答]' : ' [推送]') +
      ' len=' + full.length + ' hex=' +
      ((frame.msgId === 0 || frame.msgId === 2) ? this.hexFull(full) : this.hexPreview(full)));
    // 【2026-10-23 21:0x】收到的帧 hex 会被日志换行截断；base64 单行完整，
    // 车端主动上报（类别 1/2/8/128/130）与车况应答都要能离线逐字节解析，才能定位门锁位。
    this.log('[rx] msgId=' + frame.msgId + ' rid=' + frame.rid +
      (frame.isResponse ? ' 应答' : ' 推送') + ' b64=' + b64encode(full) + ' len=' + full.length);

    // 应答优先：有请求在等这个 rid 就直接交付（不依赖 flags 方向，避免位定义猜错）
    const p = this.pending.get(frame.rid);
    if (p !== undefined && p.msgId === frame.msgId) {
      this.pending.delete(frame.rid);
      clearTimeout(p.timer);
      p.resolve(full);
      return;
    }
    if (frame.msgId === 2) {
      // 挑战码推送 —— 握手字段 4 的输入，必须先拿到
      const ch = this.parseChallenge(full);
      if (ch !== null && ch.code.length > 0) {
        this.challenge = ch.code;
        this.log('挑战码 ' + ch.code + '（ts=' + ch.timestamp + '）');
        const waiters = this.challengeWaiters;
        this.challengeWaiters = [];
        for (let i = 0; i < waiters.length; i++) {
          waiters[i](ch.code);
        }
      } else if (this.execReceipt(full) >= 0) {
        // 【2026-10-28 20:4x】车端对车控指令的回执：短帧 `08 01 18 <时间戳>`（9 字节）。
        // 以前这里走"挑战码解析"必然失败，每次控制都刷一条「msgId 2 推送解析失败」，
        // 真正的信息（执行回执=1）反而丢了。现在认出来并记下来。
        const code = this.execReceipt(full);
        this.lastExecCode = code;
        this.lastExecAt = Date.now();
        this.log('[ack] 车控回执 = ' + code + '（' + this.execReasonText(code, this.lastExecData) + '）'
          + ' · ' + this.hexPreview(full));
      } else {
        this.log('msgId 2 推送解析失败（' + this.hexPreview(full) + '）');
      }
      return;
    }
    if (frame.msgId === 0) {
      // 【2026-10-22】msgId 0 的「推送」(rid=0) 里可能是**完整授权结果**：现场解出 22 字节 =
      // field1{1=0x1000 验签通过, 2=31 白名单版本, 3=1, 4=时间, 5=14 钥匙版本, 6=0x10000 自校准}
      // 之前一律当"车况类"丢掉，日志里看不出车端到底认没认这把钥匙。
      const push = this.parseConnectAck(full);
      if (push !== null && push.statusCode >= 0 && (push.statusCode & 0x1000) !== 0) {
        this.ackInfo = push;
        this.log('车端授权推送: ' + push.dump);
        this.log('AUTHORIZED (bit12) ｜ 白名单版本 ' + push.whiteListVersion +
          ' ｜ 钥匙版本 ' + push.keyVersion +
          ' ｜ 自校准 ' + (((push.calibrationStatus & 0x10000) !== 0) ? '已完成' : '未完成'));
        this.authorized = true;
        const ws = this.authWaiters;
        this.authWaiters = [];
        for (let i = 0; i < ws.length; i++) {
          ws[i]();
        }
        return;
      }
      this.parseCarStatus(full.length, full);
      return;
    }
    // 【2026-10-22】msgId 1 的应答/推送之前只打"未处理"，看不出车端对业务帧的态度。
    // 这里把它解成字段列表：短应答（7 字节）通常只带一个状态码/时间戳，长应答是车况数据。
    if (frame.msgId === 1) {
      const parts: string[] = [];
      try {
        const r = new PbReader(full);
        r.each((f: PbField) => {
          if (f.wire === 0) {
            parts.push('#' + f.field + '=' + f.num + '(0x' + f.num.toString(16) + ')');
          } else if (f.wire === 2) {
            parts.push('#' + f.field + '=bytes(' + f.bytes.length + ')');
          }
          return true;
        });
      } catch (e) {
        parts.push('解字段失败');
      }
      this.log('msgId 1 ' + (frame.isResponse ? '应答' : '推送') + ' ' + full.length +
        ' 字节: ' + parts.join(' ') + (full.length <= 12 ? ' hex=' + this.hexFull(full) : ''));
      // 【2026-10-25 13:3x】车况位图每次连接落一次全量 hex：
      // 下一步靠"锁车时的位图 vs 解锁时的位图"对比来找门锁/把手位（纯蓝牙）。
      // 【2026-10-25 13:4x】改成"每条都记"：只记第一条的版本错过了解锁窗口
      // （13:36:22 那条是 50 字节心跳，而真正的车况位图 128~136 字节那条没记到）。
      // 车况轮询 20 秒一次，每条一行不至于刷屏。
      if (full.length > 40) {
        this.log('[车况位图] ' + full.length + ' 字节 hex=' + this.hexFull(full));
      }
      // 【2026-10-28 18:4x】按官方 protobuf 结构解析：电量/续航/胎压/位置/空调都能拿到
      const vs = parseVehicleStatus(full);
      if (vs !== null && this.onVeStatus !== null) {
        const st = vs as BleVeStatus;
        this.log('[ble] 车况 ' + bleStatusSummary(st) + '（category=' + st.category + '）');
        // 【2026-11-15 12:0x】车端帧自带字段 3 的时间戳（VeStatus.ts）。
        // 打出来 + 手机本地时刻，用两次采样就能定标它到底是秒/毫秒/开机单调时钟，
        // 之后就能算出「车端发出 → 手机收到」的真实延迟。
        this.log('[ts] 车况帧 frameTs=' + st.ts + ' phoneMs=' + Date.now()
          + ' len=' + full.length + ' cat=' + st.category);
        this.onVeStatus(st);
      }
      return;
    }
    this.log('未处理的 msgId ' + frame.msgId + '，' + full.length + ' 字节');
  }

  /** 全量 hex 落日志（不截断），用于现场取证对比 */
  private logRaw(b: Uint8Array): void {
    let s = '';
    for (let i = 0; i < b.length; i++) {
      s += (b[i] < 16 ? '0' : '') + b[i].toString(16);
    }
    this.log('RAW(' + b.length + 'B) ' + s);
  }

  /** 全量 hex（不截断），用于与 HCI 抓到的官方向量逐字节对比 */
  private hexFull(b: Uint8Array): string {
    let s = '';
    for (let i = 0; i < b.length; i++) {
      s += (b[i] < 16 ? '0' : '') + b[i].toString(16);
    }
    return s;
  }

  private hexPreview(b: Uint8Array): string {
    const n = Math.min(b.length, 48);
    let s = '';
    for (let i = 0; i < n; i++) {
      s += (b[i] < 16 ? '0' : '') + b[i].toString(16);
    }
    return b.length > n ? s + '…' : s;
  }

  /** 发一帧并等同一 rid 的应答 */
  async send(msgId: number, payload: Uint8Array, timeoutMs: number): Promise<Uint8Array> {
    const rid = this.nextRid();
    const frames = buildFrames(msgId, rid, payload, false, this.link.mtuSize);
    this.log('发送 → msgId=' + msgId + ' rid=' + rid + ' len=' + payload.length + ' 分片=' + frames.length +
      ' hex=' + this.hexFull(payload));
    // hex 太长会被日志换行截断，base64 单行完整，方便离线逐字节解析（车况位解析用）
    if (msgId === 0 || msgId === 1) {
      this.log('[vs] msgId=' + msgId + ' b64=' + b64encode(payload) + ' len=' + payload.length);
    }
    const result = new Promise<Uint8Array>((resolve, reject) => {
      const timer = setTimeout(() => {
        this.pending.delete(rid);
        reject(new Error('msgId ' + msgId + ' 等待应答超时（' + timeoutMs + 'ms）'));
      }, timeoutMs) as number;
      this.pending.set(rid, { rid: rid, msgId: msgId, resolve: resolve, reject: reject, timer: timer });
    });
    for (let i = 0; i < frames.length; i++) {
      await this.link.writeFrame(frames[i]);
    }
    return result;
  }

  /** 只发不等（车端不一定回） */
  async sendRaw(msgId: number, payload: Uint8Array): Promise<void> {
    const rid = this.nextRid();
    const frames = buildFrames(msgId, rid, payload, false, this.link.mtuSize);
    // 【2026-10-22】发送侧必须留痕：之前 writeFrame 不返回 Promise，导致"发没发出去"完全不可见。
    const hex = (msgId === 0 || msgId === 1) ? this.hexFull(payload) : this.hexPreview(payload);
    this.log('发送 → msgId=' + msgId + ' rid=' + rid + ' len=' + payload.length +
      ' 分片=' + frames.length + ' hex=' + hex);
    for (let i = 0; i < frames.length; i++) {
      await this.link.writeFrame(frames[i]);
    }
  }

  async rssi(): Promise<number> {
    return this.link.readRssi();
  }

  /** 心跳开关：>0 时握手成功后按此周期发保活帧 */
  private keepAliveTimer: number = -1;
  private keepAliveSent: number = 0;
  /** 最近 3 次 RSSI（滑动均值用，抵掉单次抖动） */
  private rssiHist: number[] = [];

  /**
   * 【2026-10-22 现场实测】握手成功后链路约 1 秒就被对端断开 —— 怀疑对端要求持续有业务帧。
   * 真车 Android 时序里握手成功后 0.25 秒就发「车况查询(msgId 1)」，之后每 20 秒一次。
   * 这里先用 msgId 1 空载荷做保活探针：即使车端回错误码，也能验证「有流量就不掉线」这个假设。
   */
  /**
   * 车况查询 / 业务轮询（msgId 1）—— 官方 App 握手成功后 0.25s 就发这一帧，之后每 20s 一次。
   *
   * 【2026-10-22 现场 HCI 抓包实证】真实 payload（144 字节）：
   *   field1{1: 8191(0x1fff), 2: 时间戳(ms), 3: md5(keyID) 大写}
   *   field2: Base64(DER 签名)，签名输入 = field1 的那 44 字节内容（与握手同一套签名方式）
   * 注意 field3 的 md5 与「挑战码为空时的握手字段 4」完全一致（现场比对：C173BE6A…）。
   */
  private async sendStatusQuery(): Promise<void> {
    if (this.devKeyRef === null) {
      return;
    }
    const ts = Date.now();
    const md5 = (await md5Hex(this.keyId)).toUpperCase();
    // 【2026-10-22 抓包校正】查询类别位图是 **4095 (0x0FFF)**，不是 8191(0x1FFF)——
    // 之前把 varint 0xFF 0x1F 读错成 0x1FFF，发出去是非法位图，车端直接掐链路（现场：每次发完 msgId 1 就 disconnected）。
    const inner = new PbWriter().uint(1, 4095).uint(2, ts).str(3, md5).done();
    const sig = await this.devKeyRef.signDer(inner);
    const payload = new PbWriter().raw(1, inner).str(2, b64encode(sig)).done();
    await this.sendRaw(1, payload);
    if (this.keepAliveSent <= 3 || this.keepAliveSent % 10 === 0) {
      this.log('车况轮询 #' + this.keepAliveSent + ' 已发（msgId 1，' + payload.length + ' 字节）');
    }
  }

  /**
   * 业务轮询（自适应）。
   * 【2026-10-22】官方 App 是固定 20s；但如果车端靠链路 RSSI 判距离，稀疏的帧不够采样。
   * 这里改成自调度：读一次链路 RSSI，靠近（>nearRssi）就 2s 一帧，远离就 20s 一帧。
   */
  private startKeepAlive(ms: number): void {
    this.stopKeepAlive();
    if (ms <= 0) {
      return;
    }
    this.keepAliveSent = 0;
    const tick = (): void => {
      if (this.state !== 'connected') {
        return;
      }
      this.keepAliveSent++;
      this.sendStatusQuery().catch((e: Error) => {
        this.log('车况轮询发送失败: ' + e.message);
      });
      // 【2026-10-26 20:3x 精简】这一拍只做两件事：读 RSSI 求 3 样本均值、按均值决定下一拍间隔。
      // 原来这里还套着一整套旧接近判定（-70/-50/-80/-85/-92 字面量 + unlockA/unlockB +
      // farTicks/lastRssi/lockSent/unlockTried/lockCooldownUntil），那是发假 BLE 指令年代的产物：
      // 假指令删掉后它只剩一个副作用——往日志里写「近车边但未解锁」「已远离车辆」这类
      // 与 AutoUnlock 的锁态真值互相矛盾的结论，锁态只认车端推送 cat8/cat9 与云端车况。
      this.link.readRssi().then((raw: number) => {
        this.rssiHist.push(raw);
        while (this.rssiHist.length > 3) {
          this.rssiHist.shift();
        }
        let sum = 0;
        for (let i = 0; i < this.rssiHist.length; i++) {
          sum += this.rssiHist[i];
        }
        const v = Math.round(sum / this.rssiHist.length);
        // 接近时"环境静默"：车端靠它自己收我们的包测距，空口越干净它测得越准。
        // RSSI 进入 -80 以内就把车况查询间隔从 20 秒拉到 45 秒 —— 这条是活的，别删。
        const nearAir = v >= Rssi.NEAR;
        const next = nearAir ? 45000 : 20000;
        if (this.keepAliveSent <= 5 || this.keepAliveSent % 10 === 0) {
          this.log('轮询间隔: ' + next + 'ms（RSSI=' + raw + ' 均值=' + v + (nearAir ? '，靠得近' : '，离得远') + '）');
        }
        this.keepAliveTimer = setTimeout(tick, next) as number;
      }).catch((e: Error) => {
        // 读 RSSI 失败（链路刚断/车端拒接）不能让轮询链断掉，按原节奏继续
        this.log('读 RSSI 失败: ' + e.message);
        this.keepAliveTimer = setTimeout(tick, ms) as number;
      });
    };
    this.log('业务轮询已启动（自适应 20s / 近车 45s）');
    this.keepAliveTimer = setTimeout(tick, 50) as number;
  }

  /**
   * 蓝牙近场「锁车/解锁」—— 帧格式来自 2026-10-26 22:5x 官方 App 空口实测
   *
   * 实测方法：frida 调官方 SDK
   *   TBOECommand{ commandType=2, param=TBOELockParam{allDoorsLock=3|1} }
   *   → com.hezhong.vtboe.control.HzTboeConnect.sendCmd(cmd)
   * 再用 HCI 空口抓包（/sdcard/btsnoop_hci.log）拿到真实帧，逐字段比对两次：
   *
   *   解锁  inner = 08 01  10 <ts>  18 04  22 20 <MD5(keyID) 32字符>
   *   锁车  inner = 08 01  10 <ts>  18 0c  22 20 <MD5(keyID) 32字符>
   *                 └field1=1 └field2=ts └f3=参数 └f4=MD5(keyID)
   *   outer = { 1: inner, 2: base64(签名) }
   *
   * 与车况查询的差别（车况 inner = {1:4095, 2:ts, 3:MD5}）：
   *   车控把 MD5 挪到 field4，field3 放参数；参数 = allDoorsLock << 2
   *     allDoorsLock=3（锁）→ 12 (0x0c)      allDoorsLock=1（解锁）→ 4
   *
   * 现场验证（2026-10-26 22:4x / 22:5x）：锁车、解锁都让车真的动作了。
   */
  async sendNearLock(open: boolean): Promise<boolean> {
    return this.sendNearCtrl(open ? NearKind.Unlock : NearKind.Lock);
  }

  /**
   * 蓝牙近场控制（统一入口）：锁/解锁 + 后备箱开/关。
   *
   * 参数编码来自官方 SDK 反编译（p000case/Cdo.java:2324~2344，commandType=2 的打包规则）：
   *   rawParam = defaultLock
   *            + (allDoorsLock << 2)
   *            + (frontHatchLock << 12)
   *            + (trunkLock << 14)          ← 后备箱在这里
   *            + (chargingCoverLock << 16) …
   *   取值 1 = 解锁/开，3 = 上锁/关（与 allDoorsLock 的 3=锁 1=解锁一致）
   *
   * 所以：
   *   解锁   allDoorsLock=1 → 1<<2  = 4
   *   上锁   allDoorsLock=3 → 3<<2  = 12
   *   开后备箱 trunkLock=1  → 1<<14 = 16384
   *   关后备箱 trunkLock=3  → 3<<14 = 49152
   */
  async sendNearCtrl(kind: number): Promise<boolean> {
    if (this.devKeyRef === null || this.state !== 'connected' || !this.authorized) {
      this.log('[nearlock] 链路未就绪（state=' + this.state + ' 授权=' + this.authorized + '）');
      return false;
    }
    try {
      const ts = Date.now();
      const md5 = (await md5Hex(this.keyId)).toUpperCase();
      let param = 4;
      let label = '解锁';
      // inner 字段 1 = RCCOMMAND 指令类别（ebsp/Ebsp.java:14423）
      //   0=空调 1=锁车 2=车窗 3=车门/尾门 4=启动 …
      let command = 1;
      if (kind === NearKind.Lock) {
        param = 12;
        label = '锁车';
      } else if (kind === NearKind.TrunkOpen) {
        command = 3;
        // 门动作编码（p000case/Cdo.java case 4）：trunkDoorAction << 28，100=开
        param = 100 * 268435456;
        label = '开后备箱';
      } else if (kind === NearKind.TrunkClose) {
        command = 3;
        param = 101 * 268435456;   // 101=关
        label = '关后备箱';
      } else if (kind === NearKind.TrunkStop) {
        command = 3;
        param = 102 * 268435456;   // 102=停
        label = '后备箱停止';
      }
      const inner = new PbWriter().uint(1, command).uint(2, ts).uint(3, param).str(4, md5).done();
      const sig = await this.devKeyRef.signDer(inner);
      const payload = new PbWriter().raw(1, inner).str(2, b64encode(sig)).done();
      this.log('[nearlock] 下发「' + label + '」inner=' + inner.length
        + ' 字节 payload=' + payload.length + ' 字节 param=' + param
        + ' command=' + command + ' keyID=' + this.keyId + ' md5=' + md5
        + ' innerHex=' + this.hexFull(inner));
      const resp = await this.send(2, payload, 8000);
      this.log('[nearlock] 车端应答 ' + resp.length + ' 字节 hex=' + this.hexFull(resp));
      return resp.length > 0;
    } catch (e) {
      this.log('[nearlock] 异常: ' + (e as Error).message);
      return false;
    }
  }

  /**
   * ── 直进直出 / 遥控泊车（RPA）──
   *
   * 帧形来源：2026-10-31 10:3x 官方 App（5s 机器）HCI 空口抓包，逐帧比对得出：
   *   进入会话   msgId 2  {1:17, 2:ts, 3:1, 4:md5}     ← 车控类别 17（泊车）
   *              msgId 12 {1:1,  2:ts, 3:4, 4:md5}     ← 动作1 + 子码4 = 官方 function 4「直进直出」
   *   前进       msgId 12 {1:2,  2:ts, 3:1, 4:md5}     ← 实测：按下前进就是这条
   *   后退       msgId 12 {1:2,  2:ts, 3:2, 4:md5}     ← 官方 RPACmd.LINE_PARKING.RETREAT
   *   暂停/松手  msgId 12 {1:2,  2:ts, 3:3, 4:md5}     ← 实测：松手就是这条
   *   停止       msgId 12 {1:2,  2:ts, 3:0, 4:md5}     ← 官方 STOP_LINE
   *
   * 签名与车控同一套：inner = {1:动作, 2:ts, 3:子码, 4:md5(keyID) 大写}，outer = {1:inner, 2:base64(签名)}。
   * ★ 方向位只有在 act=2 时才有效；act=1（进会话）不会让车动。
   */
  async sendParkFrame(msgId: number, act: number, sub: number, timeoutMs: number): Promise<boolean> {
    if (this.devKeyRef === null || this.state !== 'connected' || !this.authorized) {
      this.log('[rpa] 链路未就绪（state=' + this.state + ' 授权=' + this.authorized + '）');
      return false;
    }
    try {
      const ts = Date.now();
      const md5 = (await md5Hex(this.keyId)).toUpperCase();
      // ★ field3 的编码按 msgId 区分（2026-10-31 10:4x 实测）：
      //   msgId 2  → field3 是整数 wire0（18 01），官方抓包与我们一致
      //   msgId 12 → field3 是字节串 wire2（1a 01 04），写成整数车端会回错误码 13
      const w3 = new PbWriter();
      let inner: Uint8Array;
      if (msgId === 12) {
        inner = new PbWriter().uint(1, act).uint(2, ts).raw(3, new Uint8Array([sub & 0xFF])).str(4, md5).done();
      } else {
        inner = new PbWriter().uint(1, act).uint(2, ts).uint(3, sub).str(4, md5).done();
      }
      w3.done();
      const sig = await this.devKeyRef.signDer(inner);
      const payload = new PbWriter().raw(1, inner).str(2, b64encode(sig)).done();
      this.log('[rpa] 下发 msgId=' + msgId + ' 动作=' + act + ' 子码=' + sub
        + ' inner=' + inner.length + 'B payload=' + payload.length + 'B innerHex=' + this.hexFull(inner));
      const resp = await this.send(msgId, payload, timeoutMs);
      this.log('[rpa] 车端应答 ' + resp.length + ' 字节 hex=' + this.hexFull(resp));
      // 应答里出现 field1 就是车端给的错误码（官方正常应答只有 field3=时间戳，7 字节）
      if (resp.length > 2 && resp[0] === 0x08) {
        this.log('[rpa] ⚠ 车端回错误码 field1=' + resp[1] + '（正常应为 7 字节纯时间戳）');
      }
      return true;
    } catch (e) {
      this.log('[rpa] 异常: ' + (e as Error).message);
      return false;
    }
  }

  /**
   * 进入直进直出会话（两步，都不动方向盘也不会让车走）：
   *   ① 车控 msgId 2 类别 17 参数 1
   *   ② msgId 12 动作 1 子码 4
   * 返回两步是否都发出去了。
   */
  async sendParkEnter(): Promise<boolean> {
    this.log('[rpa] 进入直进直出会话…');
    const a = await this.sendParkFrame(2, 17, 1, 6000);
    await new Promise<void>((r) => setTimeout(r, 500));
    const b = await this.sendParkFrame(12, 1, 4, 6000);
    this.log('[rpa] 进入会话结果: 车控17=' + a + ' msgId12=' + b);
    return a && b;
  }

  /**
   * 钥匙同步（msgId 4）—— 手表 App 里在每轮解锁前都会做的一步。
   * 反编译原文（D2/d.java）：
   *     f5859x = 4;                                  // 状态置 4
   *     f5846k = elapsedRealtime() + 3000;           // 3 秒超时
   *     Z1.f.i(1, System.currentTimeMillis(), out);  // field 1 = 时间戳
   *     Z1.f.h(out, 2, key_data.getBytes());         // field 2 = KEY_DATA 原文
   *     d4.i(4, out.toByteArray());                  // 发 msgId 4
   * 之后状态 3 收到 msgId 4 的应答就继续发解锁指令；3 秒没应答也继续（不阻断）。
   */
  async syncKeyToCar(): Promise<void> {
    if (this.keySynced || this.keyRaw.length === 0) {
      return;
    }
    this.keySynced = true;
    const ts = Date.now();
    const payload = new PbWriter().uint(1, ts).str(2, this.keyRaw).done();
    this.log('[sync] 钥匙同步 msgId=4（' + payload.length + ' 字节）');
    try {
      const r = await this.send(4, payload, 3000);
      this.log('[sync] 钥匙同步应答 ' + r.length + ' 字节 hex=' + this.hexFull(r));
    } catch (e) {
      this.log('[sync] 钥匙同步无应答（' + (e as Error).message + '），继续下发指令');
    }
  }




  private stopKeepAlive(): void {
    if (this.keepAliveTimer !== -1) {
      clearInterval(this.keepAliveTimer);
      this.keepAliveTimer = -1;
    }
  }

  disconnect(): void {
    this.stopKeepAlive();
    this.pending.forEach((p: Pending) => {
      clearTimeout(p.timer);
      p.reject(new Error('会话已关闭'));
    });
    this.pending.clear();
    this.challenge = '';
    this.challengeWaiters = [];
    this.ackInfo = null;
    this.link.disconnect();
    this.state = 'idle';
  }
}
