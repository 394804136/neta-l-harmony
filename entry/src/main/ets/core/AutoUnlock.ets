/**
 * AutoUnlock —— 接近自动解锁引擎(系统能力接线层)
 *
 * 设计依据(2026-10-21 小米 MI 5s HCI 抓包 + 2026-09 真车 SDK 日志交叉验证):
 *   手机侧全程不存在"开锁/上锁"BLE 指令帧。车端判定 = 握手鉴权通过 + 本机信号强度落在阈值内,
 *   门锁由车端自己驱动。因此 App 侧要做的是"维持一条持续有效的鉴权会话",而不是发命令。
 *
 * 状态机:
 *   idle → scanning → connecting(GATT + msgId0 握手,一体不可分) → armed
 *                        ↑                                      │
 *                        └──── backoff ←──── 掉线/失败 ─────────┘
 *   paused(用户停止) / error(不可恢复)
 *
 * 纯决策逻辑在 UnlockPolicy.ets(无 @kit 依赖,可被 node 直接测);
 * 本文件只负责把 NetaBle / NetaSession / 长时任务接起来。
 */

import { ScannedDevice, NetaBle } from './Ble';
import { NetaSession, SessionConfig, NearKind } from './Session';
import { KeyData } from './KeyData';
import { BleVeStatus } from './VeStatus';
import { DeviceKey } from './Key';
import { Store } from './Store';
import { Rssi } from './RssiCfg';
import { thermal } from '@kit.BasicServicesKit';
import {
  UnlockState, AutoUnlockConfig, DeviceLike, defaultConfig, backoffMs, pickTarget,
  isNear, displayName, normalizeId
} from './UnlockPolicy';


/** 【b6090】发解锁帧的信号门槛：12-06 全天 21 次发帧的 RSSI 均值 -74.8dBm，取 -77 */
const UNLOCK_NEAR_RSSI: number = -77;   // 出厂默认，界面可改（实时生效）

export interface AutoUnlockStatus {
  state: UnlockState;
  deviceName: string;
  rssi: number;
  /** 扫描时看到车的广播强度（没连上也有效，0=最近几轮没扫到） */
  carRssi: number;
  attempt: number;
  since: number;
  lastEvent: string;
}

export type EventSink = (type: string, message: string) => void;

/** 长时任务由 UI 层注入(引擎本身不依赖 @kit,便于 node 下测) */
export interface BackgroundKeeper {
  begin(force?: boolean): Promise<boolean>;
  end(): Promise<void>;
}

const TICK_MIN_MS = 500;

/**
 * 引擎主体。一个实例管一辆车的一次完整接近周期。
 */
/** 「在车边」判定半径（米）：手机与车辆当前位置距离小于它才开高占空扫描 */
// 【2026-10-24 20:5x】原来只有一个 300m 阈值：离车 248m 也判"在车边"→ 一直高占空扫描（日志实测
// 每 5 秒一轮，白耗电）。BLE 有效距离只有 10~30m，所以再分一档：
//   ≤80m   在车边   → 高占空（原来的行为）
//   80~300m 中间档   → 仍扫描但不加高占空
//   >300m  不在车边 → 低功耗
const AT_CAR_M = 80;
// 【2026-10-25 00:3x 用户要求】走动提速只在"离车够近"时生效：
// 否则人在别处走动（在家、在公司）也会一直高频扫描，白耗电。

export class AutoUnlockEngine {
  private cfg: AutoUnlockConfig = defaultConfig();
  private sink: EventSink = (t: string, m: string) => {};
  private keeper: BackgroundKeeper | null = null;
  /** 【2026-10-25 11:1x 现场】单飞锁：同一时刻只允许一条建链。
   *  上午 11:08 出现过"抢先直连"和"扫描后连接"同时打到同一台车 →
   *  车端只收一条，另一条被踢（state=0）→ 订阅通知 2900099/2901003 → 永远握不上手。 */
  private linkBusy: boolean = false;
  /** 连接期间是否临时持有长时任务 */
  private linkTaskHeld: boolean = false;
  private session: NetaSession | null = null;
  private keyData: KeyData | null = null;
  private devKey: DeviceKey | null = null;
  private sessionCfg: SessionConfig | null = null;

  private state: UnlockState = 'idle';
  private stateMsg: string = '';
  private attempt: number = 0;
  private rssi: number = 0;
  /** 【b6089】最近一次「信号达到解锁发射门槛」的时刻；超过 20 秒没再达到就不发帧 */
  private strongAt: number = 0;
  /** 【b6105】最近一次收到车端车况帧的时间：链路活着就等于人在可用范围内 */
  private lastRxAt: number = 0;
  /** 【b6106】连续无效 RSSI 读数计数（-99/-100 哨兵值，只用于节流日志） */
  private rssiSkips: number = 0;
  /** 【b6106】解锁真正生效的时间：60 秒内不再发帧，防车端自动回锁引发的反复开关 */
  private lastUnlockOkAt: number = 0;
  /** 解锁之后信号是否真的离开过车边（掉到 holdRssi 以下）。只有离开过才允许下一次自动解锁 */
  private awaySinceUnlock: boolean = true;
  /** 【b6091】发解锁帧的信号门槛，界面可调，默认 -77dBm */
  private unlockSendRssi: number = UNLOCK_NEAR_RSSI;
  /** 【开门即检】打开 App 后放行开关：保持到 App 结束；车锁已解锁时跳过，车锁变回已闭锁自动重置再跑（不再用 120 秒时间窗） */
  private doorCheckArmed: boolean = false;
  /** 【b6093】「信号未到」日志节流 */
  private rssiSkipLogAt: number = 0;
  /** 【b6094】服务发现超时的快速重连计数（成功握手时清零） */
  private svcRetry: number = 0;
  private deviceName: string = '';
  private lastEvent: string = '';
  private since: number = 0;
  private timer: number = -1;
  /** 下一次该跑的截止时刻；后台 setTimeout 会被系统延后，靠 1 秒心跳补跑 */
  private dueAt: number = 0;
  private hbTimer: number = -1;
  private hbLogAt: number = 0;
  private lowTicks: number = 0;
  /** 上一次是否在车边（只在翻转时打点） */
  private wasNear: boolean = false;
  /** 上一次会话是否已获车端授权（决定掉线后的退避策略） */
  private sessionWasAuthorized: boolean = false;
  private tickBusy: boolean = false;
  private running: boolean = false;
  /** 外部闸门：返回 true 表示「另一台设备（手机）已经连上车」，本机只扫描不建链。
   *  车端只接受一条 BLE 连接，两边同时连会互相踢；手表用它给手机让位。 */
  phoneBusy: (() => boolean) | null = null;

  constructor(sink: EventSink) {
    this.sink = sink;
  }

  /** 云控钩子：靠近 → 云端解锁；走远 → 云端上锁（BLE 解锁码还没找到时的兜底） */
  /** 仅蓝牙解锁：true 时云端完全不参与（用于验证车端能否自己开） */
  private bleOnly: boolean = false;
  /** 车端推送的车况（蓝牙来源），透传给界面 */
  onCarStatus: ((summary: string) => void) | null = null;
  /** 【2026-10-28 18:4x】车端结构化车况透传 */
  onVeStatus: ((s: BleVeStatus) => void) | null = null;
  /** 车端 BLE 推送的锁态（纯蓝牙） */
  onBleLock: ((open: boolean, cat: number) => void) | null = null;
  /** 【2026-10-26 19:2x】车端连续拒绝握手时的回调（用于自动回滚钥匙） */
  onKeyRejected: ((why: string) => void) | null = null;
  private reject13: number = 0;
  /** 连接期间继续扫描（对齐官方 App 行为：它全程开着扫描） */
  // 【2026-10-23 06:28】静默复刻官方节奏：官方 App 连上后几乎不发东西，却能被车端判定为"钥匙在场"。
  // 我们一直很"吵"（4 包/秒 + 持续扫描 + 广播），可能被车端当成"App 数据会话"而非"钥匙在场"。
  /** 【2026-11-22】扫描体检计数：每 60 秒输出一条，用来区分
   *  ①手机扫不到任何广播（权限/系统压制） ②扫得到广播但车没在广播（车机休眠） */
  private statAt: number = 0;
  private statRounds: number = 0;
  private statDevs: number = 0;
  private statMatch: number = 0;
  private statBest: number = -127;
  /** 最近一轮扫到的车广播强度（页面用它显示靠近/远离） */
  private carRssiNow: number = 0;
  private carMiss: number = 0;
  private rssiWatch: boolean = false;
  private keepScanOn: boolean = false;
  /** 关闭开关前的 keepScan 状态，重新开启时恢复 */
  private keepScanOnSaved: boolean = false;
  /** 「车端没推挑战码」的快速重连计数：这类失败 1 秒内重连往往就能拿到 */
  private challengeRetry: number = 0;
  /** 车端"掐链"计数（60 秒窗口）与冷却截止：连续被掐就长时间退避，别再撞 */
  private kickCount: number = 0;

  /** 【2026-10-24 16:4x】给外部（云端兜底判定）读最近掐链次数 */
  staticKicked(): number {
    return this.kickCount;
  }
  private kickWindowStart: number = 0;
  private carCooldownUntil: number = 0;
  // 【2026-10-23 06:54】autoConnect=false 已把信号从 -65 拉到 -45 但仍不弹门把手。
  // 下一个物理层手段：持续高功率广播 —— 鸿蒙只在广播侧暴露发射功率，可能连带抬高连接 TX 档位。
  // 【2026-10-23 06:56 定稿】顶格广播实测无收益（三张牌同时生效仍未解锁），关掉省电。
  private advertiseOn: boolean = false;
  /**
   * 近距离断开重连（churn）。
   * 【2026-10-23 07:10】06:57 成功一次、07:05 又失败 ⇒ 说明车端判定是**间歇性**的
   * （很可能是钥匙模块定时唤醒采样，只有采样窗口撞上我们的连接才解锁）。
   * 在 autoConnect=false + PHY 1M + 关广播这套配置下，churn 之前从未组合测试过，重新启用。
   */
  // 【2026-10-23 07:27】关掉：用户实测"解锁后马上又关" —— 每 8 秒断连一次，
  // 车端把"钥匙消失"判成离开，立即重新上锁。churn 必须关闭，连接要一直保持。
  private churnOn: boolean = false;
  private scanLoopBusy: boolean = false;
  private lastChurn: number = 0;
  private churnCount: number = 0;
  private cloudUnlockFn: (() => Promise<void>) | null = null;
  private cloudLockFn: (() => Promise<void>) | null = null;
  private cloudOpened: boolean = false;
  private cloudCooldownUntil: number = 0;
  /** 【b6077】车端 BLE 推来的锁态真值（true=已闭锁）；站车前主动解锁的判据 */
  private carLocked: boolean = false;
  private carLockTs: number = 0;
  /** 本次到达已发过几次近场解锁（到达中最多 3 次，成功或离开即清零） */
  private autoUnlockTries: number = 0;
  private autoUnlockAt: number = 0;
  /** 【b6080】本次到达解锁已完成（车机自己开 / 我方帧生效，谁先到算谁）→ 后面一律不再发 */
  private unlockDoneAt: number = 0;
  /** 我方帧已被车端受理、等锁态回读的时间（回读 5 秒没变则允许补发） */
  private unlockAckAt: number = 0;

  setBleOnly(v: boolean): void {
    this.bleOnly = v;
  }

  setCloudHooks(u: () => Promise<void>, l: () => Promise<void>): void {
    this.cloudUnlockFn = u;
    this.cloudLockFn = l;
  }

  setConfig(cfg: AutoUnlockConfig): void {
    this.cfg = cfg;
  }

  /** 连接前临时拿长时任务；失败不影响连接（只记日志） */
  private acquireTaskForLink(when: string): void {
    if (this.keeper === null || this.linkTaskHeld) {
      return;
    }
    this.linkTaskHeld = true;
    // force=true：正在连车 = 真实蓝牙业务，允许突破 90 秒闸门
    this.keeper.begin(true).then((ok: boolean) => {
      this.sink('log', '[keep] ' + when + '临时持有长时任务: ' + (ok ? '成功' : '失败'));
    }).catch((e: Error) => {
      this.sink('log', '[keep] ' + when + '临时申请异常: ' + e.message);
    });
  }

  setKeeper(k: BackgroundKeeper): void {
    this.keeper = k;
  }

  status(): AutoUnlockStatus {
    return {
      state: this.state,
      deviceName: this.deviceName,
      rssi: this.rssi,
      carRssi: this.carRssiNow,
      attempt: this.attempt,
      since: this.since,
      lastEvent: this.lastEvent
    };
  }

  get isRunning(): boolean {
    return this.running;
  }

  /** 启动:开长时任务 → 进入扫描。返回空串表示成功 */
  /** 【直进直出】发一个动作帧：act=2 时 sub 表示方向（1前进 2后退 3暂停 0停止） */
  async sendParkAction(sub: number): Promise<boolean> {
    if (this.session === null) {
      return false;
    }
    try {
      return await this.session.sendParkFrame(12, 2, sub, 3000);
    } catch (e) {
      return false;
    }
  }

  /** 【直进直出】进入泊车会话（两步：车控17 + msgId12 动作1子码4），车不会动 */
  async sendParkEnter(): Promise<boolean> {
    if (this.session === null) {
      return false;
    }
    try {
      return await this.session.sendParkEnter();
    } catch (e) {
      return false;
    }
  }

  /** 【直进直出】引擎侧发一帧泊车心跳（不按键，只为让车端进 RPA 会话） */
  async sendParkHeartbeat(): Promise<boolean> {
    if (this.session === null) {
      return false;
    }
    try {
      await this.session.sendParkHeartbeat(88, 1);
      return true;
    } catch (e) {
      return false;
    }
  }

  /** 【直进直出只读】引擎当前会话收到的 RPA 信号摘要（没连接就是空） */
  rpaSummary(): string {
    if (this.session === null) {
      return '引擎未连接';
    }
    return this.session.rpaSummary();
  }

  async start(keyData: KeyData, devKey: DeviceKey, cfg: SessionConfig): Promise<string> {
    try {
      const raw = Store.str('carMacList', '');
      if (raw.length > 0) {
        this.knownMacs = raw.split(',').filter((m: string) => m.length > 0).slice(0, 3);
      }
      // 记住过的名字也当关键字（车端 MAC 轮换后仍能认出来）
      const learned = Store.str('carBleName', '');
      if (learned.length >= 3) {
        let has = false;
        for (let i = 0; i < this.cfg.keywords.length; i++) {
          if (this.cfg.keywords[i].toLowerCase() === learned.toLowerCase()) {
            has = true;
            break;
          }
        }
        if (!has) {
          this.cfg.keywords.push(learned);
          this.sink('log', '[scan] 匹配关键字加上记住的车名：' + learned);
        }
      }
    } catch (e) {
      // 读不到就算了
    }
    this.checkThermal();
    this.thermalTimer = setInterval(() => {
      this.checkThermal();
    }, 5 * 60 * 1000) as number;
    if (this.running) {
      return '自动解锁已在运行';
    }
    this.coldT0 = Date.now();
    this.coldRounds = 0;
    this.coldDirectTried = false;
    this.coldLog('引擎启动（开始计时）');
    this.keyData = keyData;
    this.devKey = devKey;
    this.sessionCfg = cfg;
    this.running = true;
    this.startHeartbeat();
    // 重新开启：把开关关闭前的扫描状态恢复回来（不擅自改已验证的静默节奏）
    this.keepScanOn = this.keepScanOnSaved;
    this.sink('log', '[scan] 恢复扫描（开关已开启，keepScan=' + (this.keepScanOn ? 'on' : 'off') + '）');
    this.attempt = 0;
    this.challengeRetry = 0;
    this.lowTicks = 0;
    // 【2026-10-25 13:5x 用户定调：只保证"打开 App 就立即连上"，其它先不管】
    // ① 所有会挡住"打开就连"的状态一律清零（冷却/计数不跨进程继承）
    this.carCooldownUntil = 0;
    this.subFailCount = 0;
    this.coldScanResult = [];
    this.linkBusy = false;
    // ② 长时任务改成后台申请，不再 await —— 以前要等它返回才去连，平白多花时间
    if (this.keeper !== null) {
      this.keeper.begin().then((ok: boolean) => {
        if (!ok) {
          this.sink('warn', '长时任务申请失败（不影响连接）');
        }
      }).catch((e: Error) => this.sink('warn', '长时任务异常:' + e.message));
    }
    // 【2026-10-24 12:1x】车旁冷启动提速：已知车辆 MAC 时不必等扫描发现，
    // 立刻并行直连（扫描留给失败兜底）。扫描发现通常要 1~3 秒，这段省掉。
    // ③ 立刻直连：探测轮彻底删掉（它只会让"打开就等 400~700ms"）
    this.coldDirectTried = true;
    let target = this.bestKnownMac();
    if (target.length === 0 && this.carMac.length > 0
      && !AutoUnlockEngine.isRandomAddr(this.carMac)) {
      target = this.carMac;
    }
    if (target.length > 0) {
      this.carMac = target;
      const fresh = this.isFreshMac(target) ? '2 小时内连成功过' : '未验证过的新地址';
      this.coldLog('[打开即连] 直连 ' + target + '（' + fresh + '，不等扫描、不等长时任务）');
      this.connectGuarded('打开即连');
      return '';
    }
    this.coldLog('[打开即连] 没有可用的公共地址 → 立刻扫一轮');
    this.setState('scanning', '扫描中…');
    this.schedule(0);
    return '';
  }

  stop(reason: string): void {
    if (!this.running) {
      return;
    }
    this.running = false;
    // 【2026-10-24 13:3x 用户要求】关掉「接近自动解锁」= 立刻停掉一切射频动作：
    // 扫描循环、连接期间的后台扫描、广播全部停，等重新开启再继续。
    if (this.thermalTimer >= 0) {
      clearInterval(this.thermalTimer);
      this.thermalTimer = -1;
    }
    this.keepScanOnSaved = this.keepScanOn;
    this.keepScanOn = false;
    if (this.advertiseOn) {
      NetaBle.stopAdvertise((m: string) => this.sink('log', m));
    }
    this.sink('log', '[scan] 已暂停全部扫描与广播（开关关闭）');
    this.clearTimer();
    if (this.hbTimer >= 0) {
      clearInterval(this.hbTimer);
      this.hbTimer = -1;
    }
    if (this.session !== null) {
      this.session.disconnect();
      this.session = null;
    }
    // 【b6086】关掉开关 = 这一轮结束。原来只停了射频，到达态和解锁进度原样留着：
    //   再打开时 unlockDoneAt 还是「本次到达已解锁」，tryAutoUnlock 第一行就 return，
    //   主动解锁一帧都发不出去 —— 只能杀进程重启 App 才恢复。这里一起清零。
    this.setAtCar(false);
    this.lastTargetAt = 0;
    this.unlockDoneAt = 0;
    this.unlockAckAt = 0;
    this.autoUnlockTries = 0;
    this.autoUnlockAt = 0;
    this.carLocked = false;
    this.carLockTs = 0;
    this.strongAt = 0;
    this.setState('paused', '自动解锁已停止' + (reason.length > 0 ? '(' + reason + ')' : ''));
    if (this.keeper !== null) {
      this.keeper.end();
    }
  }

  private clearTimer(): void {
    if (this.timer >= 0) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
    this.dueAt = 0;
  }

  /** 停车页打开时轮间隔不超过 2.5 秒（dBm 要实时；同一个扫描器，不额外开一路） */
  private gap(ms: number): number {
    return this.rssiWatch ? Math.min(ms, 2500) : ms;
  }

  private schedule(ms: number): void {
    this.clearTimer();
    if (!this.running) {
      return;
    }
    // 【2026-10-24 20:0x】冷启动前 3 轮允许 120ms 间隔（日志实测每轮之间有 504ms 空档，
    // 就是被 TICK_MIN_MS 夹住的）。冷启动阶段一秒都关键，先连着扫。
    const floor = this.coldRounds <= 3 ? 120 : TICK_MIN_MS;
    const wait = ms < floor ? floor : ms;
    this.dueAt = Date.now() + wait;
    this.timer = setTimeout(() => {
      this.timer = -1;
      if (!this.running) {
        return;
      }
      if (this.tickBusy) {
        return;   // 上一拍还没跑完：保留 dueAt，心跳或下一拍补跑
      }
      this.dueAt = 0;
      this.tick();
    }, wait) as number;
  }

  /**
   * 1 秒心跳：息屏后台时系统会把 setTimeout 延后（实测 16 秒拖到 29 秒、60 秒拖到 123~182 秒），
   * 主循环就停在那条被拖住的定时器上，直到有外部事件（定位/亮屏）来踢。
   * 这里到点检查 dueAt，迟到超过 1 秒就补跑一次 tick。
   */
  private startHeartbeat(): void {
    if (this.hbTimer >= 0) {
      return;
    }
    this.hbTimer = setInterval(() => {
      this.heartbeat();
    }, 1000) as number;
  }

  private heartbeat(): void {
    if (!this.running || this.tickBusy || this.dueAt === 0) {
      return;
    }
    const now = Date.now();
    const late = now - this.dueAt;
    if (late < 1000) {
      return;
    }
    if (now - this.hbLogAt > 60000) {
      this.hbLogAt = now;
      this.sink('log', '[hb] 定时器迟到 ' + late + 'ms → 心跳补跑');
    }
    this.clearTimer();
    this.tick();
  }

  private setState(s: UnlockState, msg: string): void {
    // 【2026-10-25 20:5x】状态没变就不重复记日志（"扫描中…"一轮一条，一天 190 行）
    if (s === this.state && msg === this.stateMsg) {
      return;
    }
    this.stateMsg = msg;

    this.state = s;
    this.since = Date.now();
    if (msg.length > 0) {
      this.lastEvent = msg;
      this.sink('state', msg);
    }
  }

  /** 状态机单步推进 */
  private async tick(): Promise<void> {
    if (!this.running || this.tickBusy) {
      return;
    }
    this.tickBusy = true;
    // 【b6046】25 → 12 秒：今天 13 次卡死在「连接中」，每次白等 25 秒（共 5.4 分钟）。
    //   GATT 已连接但服务发现卡住时，12 秒足够判死（正常服务发现 <1 秒）。
    // 【b5829】卡死看门狗：state 停在 'connecting' 但已经没有会话、也不忙，超过 25 秒就强制复位。
    // 今天 14:47~15:26 就是被这种卡死拖住（人站在车边 39 分钟，一次连接尝试都没有）。
    if (this.state === 'connecting' && this.session === null && !this.linkBusy
      && Date.now() - this.since > 12000) {
      this.coldLog('[b5829] 看门狗：卡在「连接中」已 ' + Math.round((Date.now() - this.since) / 1000)
        + ' 秒且无会话 → 复位到扫描');
      this.setState('scanning', '连接卡住，重新扫描');
    }
    // 车端冷却期内不连接（避免越试越糟）
    // 【2026-11-24 09:0x 实测死锁】这个 return 在 try/finally 之外，
    // tickBusy 已经置 true 却没被 finally 清掉 →
    // 08:20:40 车端拒接冷却 10 分钟，08:27:47 的 tick 撞进这里直接返回，
    // 之后 tickBusy 永远是 true：每个 kick 只打「正在扫描」，主循环再也不动，
    // 表现就是「一直在搜索、连不上车」，等冷却过了也不会恢复。
    if (this.inCarCooldown()) {
      this.tickBusy = false;
      const leftMs = Math.max(3000, this.carCooldownUntil - Date.now());
      this.schedule(Math.min(leftMs, 15000));   // 冷却中每 15 秒回来看一眼
      return;
    }
    try {
      if (this.state === 'scanning' || this.state === 'idle' || this.state === 'backoff') {
        await this.doScanRound();
      } else if (this.state === 'armed') {
        await this.doPoll();
      } else {
        this.schedule(TICK_MIN_MS);
      }
    } catch (e) {
      const msg = (e as Error).message;
      // 【b5814】「蓝牙未开启」时每 60 秒都记一条 error（一夜 27 条）→ 5 分钟一条
      const offNow = this.bleIsOff(msg);
      if (!offNow || Date.now() - this.lastBleOffLogAt > 5 * 60 * 1000) {
        if (offNow) {
          this.lastBleOffLogAt = Date.now();
        }
        this.sink('error', '自动解锁异常:' + msg);
      }
      // 蓝牙没开时不要按普通退避（几秒一轮）反复重试，直接停 60 秒；
      // 否则系统会在后台不停弹"是否打开蓝牙"。
      if (offNow) {
        this.setState('backoff', '蓝牙未开启，暂停 60 秒');
        this.schedule(60000);
        return;
      }
      // 【2026-10-28 10:4x 实测】首次连接时车端常在订阅通知 3.5 秒内还没推挑战码，
      // 第二轮（隔 8 秒）就一定能拿到。这类失败没必要走 8 秒退避：
      // 直接 800ms 后原地重连，最多接连 2 次，之后才回到正常退避。
      if (msg.indexOf('未推挑战码') >= 0 && this.challengeRetry < 2) {
        this.challengeRetry++;
        this.setState('backoff', '挑战码未到 → ' + this.challengeRetry + ' 次快速重连');
        this.sink('log', '[link] 挑战码缺失，800ms 后快速重连（第 ' + this.challengeRetry + ' 次）');
        this.schedule(800);
        return;
      }
      this.challengeRetry = 0;
      this.attempt++;
      this.setState('backoff', '异常后退避(第 ' + this.attempt + ' 次)');
      this.schedule(backoffMs(this.attempt, this.cfg.maxBackoffMs));
    } finally {
      this.tickBusy = false;
      if (this.pendingKick.length > 0) {
        const tag = this.pendingKick;
        this.pendingKick = '';
        this.sink('log', '[' + tag + '] 补扫一轮（等本轮结束）');
        this.schedule(0);
      }
    }
  }

  private async doScanRound(): Promise<void> {
    this.sameMacAbortUsed = false;
    // 【2026-10-30 08:0x】人在车边 + 记着的新鲜地址 → 先直连（不再等一轮广播）
    // directConnect 内部本来就并行扫一轮，连不上会立刻用扫描结果切过去，失败代价只有 2.5s。
    // 实测收益：省掉"等这一轮扫描窗口"的中位 3.5s（最坏 5s）。
    // 【b5811】★ 车机 BLE 配对后不再广播，扫描永远扫不到它（实测：已配对列表里有
    // HOZON_KEY_00000(AA:BB:CC:DD:EE:FF)，但每轮扫描只有 1~6 个无关设备）。
    // 所以「人在车边」（定位 ≤120m 的 geoNear 也算）就应该直接连记住的 MAC，不等广播。
    // 【连接重试】★ 2026-11-12 实证：车端蓝牙地址变成 RPA（AA:BB:CC:DD:EE:01，高两位=01），
    // 一天重试 1591 次全部 GATT 超时、握手 0 次 —— 因为这条快速通道不做地址类型判断，
    // 拿一个已经轮换掉的临时地址反复直连，且 atCar 一直为 true，永远不再扫描，死循环。
    // 现在：随机/RPA 地址只有在 90 秒内真的扫到过才可信；否则必须先扫一轮拿当前地址。
    // 【b5825】官方 App 从不拿缓存地址直连，一律「扫到就立刻连刚扫到的设备」。
    // 我们保留公有地址（永久有效）的直连提速，但临时/RPA 地址只认 5 秒内扫到的 ——
    // 扫描在车边是连续跑的（轮间隔 250~600ms），5 秒窗口几乎总能命中，命中就零等待直连。
    const macTrusted = !AutoUnlockEngine.isRandomAddr(this.carMac)
      || (Date.now() - this.lastTargetAt < 30000);
    // 【b6044】GPS 说「在车边」不等于车在广播：2026-11-27 15:57~16:29 实测 127 次直连
    // 全部 GATT 超时，同期扫描体检「周边广播 0 个」，[fast] 每 15 秒抢回一次、35 分钟只跑了
    // 12 轮真扫描。所以连续 4 次直连失败后开一段「只扫描」窗口（见 directFailStreak≥4 分支）：
    // 此时直连已被证明无效，扫描一圈（1.2 秒）既能拿到真实广播、又能扫到就立刻连。
    // 【b6046】窗口也要拦住 atCar：2026-11-28 05:00~09:59 统计，人到屋里（-95~-101dBm）后
    //   直连失败 148 次、纯等待 20.7 分钟，只扫描窗口开了 18 次却解除 11 次 —— 因为 atCar 直接
    //   绕过窗口，且「扫到广播」不看信号强弱就解除（-100dBm 也解除），窗口等于没开。
    const fastOk = (this.atCar || this.nearBy()) && Date.now() >= this.fastPauseUntil;
    if (fastOk && this.session === null && !this.linkBusy
      && this.carMac.length > 0 && macTrusted && this.canFastConnect()) {
      this.sink('log', '[fast] ' + (this.atCar ? '扫到车' : '定位在车边')
        + ' + 记住的地址（' + this.carMac + '）→ 直连优先，跳过等广播');
      await this.directConnect();
      return;
    }
    // 【b6041】上一轮刚因"车端不推挑战码"失败：链路证明地址可用，别再花 1.2 秒扫一轮，直接重连
    if (this.forceDirectNext && this.carMac.length > 0) {
      this.forceDirectNext = false;
      this.coldLog('[b6041] 直接重连记住的地址（跳过扫描）');
      await this.directConnect();
      return;
    }
    this.setState('scanning', '扫描中…');
    const list = await this.scan();
    const target = pickTarget(this.filterBad(list), this.cfg);
    if (target === null) {
      // 【2026-10-22】把最近的前 5 个设备打出来：鸿蒙常常不给 deviceName，
      // 没有这份清单就无法判断该按 MAC 还是按名字匹配（实测"未发现目标车辆"就是匹配失败，不是扫描失败）。
      let hint = '';
      const top = list.slice(0, 5);
      for (let i = 0; i < top.length; i++) {
        if (i > 0) {
          hint += ' / ';
        }
        hint += displayName(top[i]) + '(' + top[i].rssi + ')';
      }
      // 【2026-10-24 21:0x】只有"人在车边（≤80m）却连续扫不到"才提示去拉门把手 ——
      // 不在车边时扫不到是正常的（BLE 就 10~30m），提示反而让人困惑
      this.noTargetRounds++;
      if (this.atCar && this.lastTargetAt > 0 && Date.now() - this.lastTargetAt > 5 * 60 * 1000) {
        this.setAtCar(false);
      }
      if (this.atCar && this.noTargetRounds >= 8
        && Date.now() - this.lastNoTargetHintAt > 10 * 60 * 1000) {
        this.lastNoTargetHintAt = Date.now();
        // 【2026-10-24 21:1x 用户明确】解锁全靠蓝牙，而哪吒 L 拉门把手唤不醒车端、
        // 又不该引导用户去用云端 → 这条只写日志，不再弹提示（避免给出做不到的建议）
        this.sink('log', '连续 ' + this.noTargetRounds + ' 轮没收到车的广播（可能距离外或车端休眠），'
          + '保持低功耗监听，走近会自动重连');
      }
      this.hunting = false;   // 完全没看到 → 回到低功耗静默
      // 【b5810】人在车附近（定位 ≤120m）时不能按 5 分钟一轮去等：那样就是"一直搜索中"
      this.schedule(this.gap((this.nearBy() || this.walking) ? this.cfg.nearScanGapMs : this.idleGap()));
      return;
    }
    this.noTargetRounds = 0;   // 看到车了，计数清零
    this.lastTargetAt = Date.now();
    this.setAtCar(true);       // 扫到车 = 人在附近，升全速档
    // 【b6046】解除窗口必须信号够强：弱信号（< 建连阈值 -88）扫到也连不上，
    //   解除只会回到「直连 6 秒超时 ×4」的老路。阈值沿用既有值，未改。
    // 【b6063】fastPauseUntil 是时间戳不是布尔：60 秒窗口到期后必须清零，否则每轮
    //   扫描都进这里刷一条「保持只扫描」。实测 11-28 12:00–13:00 连刷 688 条，
    //   且窗口已过期仍在说「保持」，把 1500 行环形日志挤成 ~12 分钟历史。
    if (this.fastPauseUntil > 0) {
      if (Date.now() >= this.fastPauseUntil) {
        this.fastPauseUntil = 0;
        this.coldLog('[b6063] 「只扫描」窗口已到期 → 恢复直连优先');
      } else if (target.rssi >= this.cfg.minConnectRssi) {
        this.fastPauseUntil = 0;
        this.coldLog('[b6046] 扫到车 ' + target.rssi + 'dBm（≥ 建连阈值 '
          + this.cfg.minConnectRssi + '）→ 解除「只扫描」窗口，恢复直连优先');
      } else {
        this.coldLog('[b6046] 扫到车但只有 ' + target.rssi + 'dBm（< 建连阈值 '
          + this.cfg.minConnectRssi + '）→ 保持「只扫描」，不解除');
      }
    }
    this.rememberBleName(target);
    // 【2026-10-23 08:40】分级策略：信号还不够强就先不连，只把扫描切到高占空盯着。
    // 好处：① 不会在远处就建连（车端第一次采样就很弱）；② 省电；③ 走近后立刻连上。
    // 【2026-10-23 21:3x】minConnectRssi 放宽到 -88 后，路过 8~10 米也会连上。
    // 这里加一条"靠近速度"判据：-88~-80 这个弱信号带里，只有读数在变强才连，
    // 一直不变强（只是路过/停着不动）就继续高占空跟踪，不建连。
    const improving = this.lastSeenRssi === 0 || target.rssi >= this.lastSeenRssi - 1;
    const prevSeen = this.lastSeenRssi;
    this.prevSeenRssi = prevSeen;
    this.lastSeenRssi = target.rssi;
    this.seenRssiAt = Date.now();
    // 【蓝牙为主】收到车的广播 → 立刻解除 GPS 的远距省电（原来 GPS 说 250 米就 30 秒一轮，明明听得到车）
    if (this.farThrottle) {
      this.farThrottle = false;
      this.sink('log', '[far] 收到车的广播（' + target.rssi + 'dBm）→ 解除远距省电，按蓝牙节奏扫描');
    }
    if (target.rssi < Rssi.PASSING && !improving) {
      this.hunting = true;
      this.sink('scan', '信号 ' + target.rssi + 'dBm 但没在变强（上次 ' + prevSeen
        + '，可能只是路过），先不连');
      // 2026-11-02：冷启动/车边把轮间隔压到 250ms（原来 300~1200ms），相当于近乎连续扫描
      this.schedule(this.gap((this.atCar || this.nearBy() || this.coldRounds <= 3) ? 250 : this.cfg.nearScanGapMs));
      return;
    }
    if (target.rssi < this.cfg.minConnectRssi) {
      // 【2026-11-02 08:0x 日志实证】07:37 冷启动扫到车（8/12/3/9 个设备）却一次都没连：
      // 门槛 -70dBm 卡住了 —— 车端广播常常只有 -80~-95，永远等不到 -70 就只会一直扫。
      // 「发现即连接」的正确做法：冷启动前 3 轮 / 人在车边时，弱信号也先试一次，
      // 连得上说明车就在旁边（连上后 RSSI 由真实链路刷新），连不上立刻退回跟踪，代价≈1 秒。
      const relax = (this.coldRounds <= 3) || this.atCar;
      if (relax) {
        // 【2026-11-24 15:0x 实测】b6031 只堵住了"快速通道"的抢跑，
        // 扫描路径这里还有一条 atCar 放宽：-97dBm 也"先试连一次"，
        // 于是 15:00 那 8 分钟里仍然 30 秒一轮连/断。
        // 现在给试连加节流：同一分钟内只试一次，除非信号明显变强（≥5dB）。
        const improved = target.rssi >= this.lastWeakProbeRssi + 5;
        const cooled = Date.now() - this.lastWeakProbeAt > 60000;
        if (!cooled && !improved) {
          this.hunting = true;
          this.sink('scan', '看到车 ' + target.rssi + 'dBm（低于阈值，1 分钟内已试连过 '
            + this.lastWeakProbeRssi + 'dBm）→ 继续跟踪，不重复试连');
          this.schedule(this.gap((this.atCar || this.nearBy()) ? 500 : this.cfg.nearScanGapMs));
          return;
        }
        this.lastWeakProbeAt = Date.now();
        this.lastWeakProbeRssi = target.rssi;
        this.sink('scan', '看到车 ' + target.rssi + 'dBm（低于阈值 ' + this.cfg.minConnectRssi
          + 'dBm，但' + (this.atCar ? '人在车边' : '冷启动前 3 轮') + '）→ 先试连一次');
        this.hunting = false;
        await this.attemptConnect(target);
        return;
      }
      this.hunting = true;
      this.sink('scan', '看到车但信号 ' + target.rssi + 'dBm < ' + this.cfg.minConnectRssi +
        '，先不连（高占空跟踪）');
      this.schedule(this.gap(this.cfg.nearScanGapMs));
      return;
    }
    this.hunting = false;
    this.deviceName = displayName(target);
    this.rssi = target.rssi;
    if (target.rssi >= this.unlockSendRssi) {
      this.strongAt = Date.now();
    }
    if (this.carMac.length === 0) {
      this.carMac = target.deviceId;
    this.rememberMac(target.deviceId, target.rssi);
      this.sink('log', '记住车辆 MAC：' + target.deviceId + '（之后冷启动直连用它监听）');
      if (this.onTargetSeen !== null) {
        this.onTargetSeen(target.deviceId);
      }
    }
    this.sink('scan', '发现 ' + this.deviceName + ' ' + target.rssi + 'dBm' +
      (isNear(target.rssi, this.cfg) ? ' [已在车边]' : ''));
    await this.attemptConnect(target);
  }

  /** 扫描:走 NetaBle.scan;抽成方法是为了测试能注入假数据 */
  /** 最近是否已发现过车（用于在"低功耗静默"和"高占空猎捕"之间切换） */
  private hunting: boolean = false;
  /** 目标车 MAC（学会一次就记住，冷启动直连用它） */
  private carMac: string = '';

  // ── 冷启动计时（量化提速：每阶段相对 start() 的毫秒）──
  private coldT0: number = 0;
  private coldRounds: number = 0;
  private coldDirectTried: boolean = false;
  /** 【连接重试】连续直连失败次数（≥2 → 作废地址并改扫描） */
  private directFailStreak: number = 0;
  /** 【b6041】下一次 tick 跳过扫描、直接连记住的地址（无挑战码重试用） */
  private forceDirectNext: boolean = false;
  /** 【b6044】连续直连失败后的「只扫描」窗口截止时刻（0=无）。只在 ≥4 次失败后设置 */
  private fastPauseUntil: number = 0;
  /** 【b5826】连续「车端不推挑战码」次数（≥3 → 冷却 5 分钟） */
  private chTimeoutStreak: number = 0;
  /**
   * 【2026-10-27】严格按阈值建连。
   * 开：所有建连都必须先有「达阈值的近期读数」——打开 App、断链重连、复位后
   *     都先扫一轮，确认真的走到设置的距离才连。代价：打开 App 多等 1~3 秒。
   * 关：保留原来的「抢先直连」（知道 MAC 就立刻连，不等扫描）。
   */
  private strictGate: boolean = true;
  /** 【2026-11-24 14:4x 用户批准 A：只加迟滞】
   *  弱信号断开后，重连不再"立刻抢跑"：有新鲜读数必须达建连阈值(-88)，
   *  没读数则弱断后 90 秒内不抢跑（保留"走近了能连上"的能力，又不 30 秒一抖）。 */
  private weakDropAt: number = 0;
  /** 最近一次「扫到车并读到 RSSI」的时刻（lastSeenAt 从未被赋值，别复用） */
  private seenRssiAt: number = 0;
  /** 【b6051】边缘抖动冷却截止时刻（0=无）：连上不到 1 分钟就被弱信号断开 ≥2 次 → 冷却 5 分钟 */
  private weakFlapUntil: number = 0;
  /** 【b6051】连续「连上不足 1 分钟被弱信号自己断开」的次数 */
  private weakFlapStreak: number = 0;
  /** 弱信号"试连"节流：atCar 放宽允许 -97dBm 试连，不节流就是 30 秒一轮 */
  private lastWeakProbeAt: number = 0;
  private lastWeakProbeRssi: number = 0;
  /** 上一次扫到车的时刻（配合 lastSeenRssi 判断"近期读数"是否可用） */
  private lastSeenAt: number = 0;

  setStrictGate(on: boolean): void {
    this.strictGate = on;
    this.sink('log', '[gate] 严格按阈值建连 = ' + (on ? '开（打开 App 也先扫描）' : '关（允许抢先直连）'));
  }

  /**
   * 【2026-11-24】迟滞：现在允不允许"抢跑直连"。
   *   有 60 秒内的读数 → 必须 ≥ 建连阈值（-88），弱信号不硬连；
   *   没有读数       → 刚弱断 90 秒内先扫描，超过 90 秒恢复正常（人走近照样能连）。
   */
  private canFastConnect(): boolean {
    // 【b6051】2026-11-28 10:46~10:49 实测：人在屋里、信号卡在 -95~-98，连接本身正常
    //   （每次 327~828ms 握手成功），但「4 拍低于保持阈值就断开」每 30 秒触发一次 →
    //   一上午握手 38 次、自己断开 27 次。这里给边缘抖动一个更长的冷却，
    //   扫到 ≥ 建连阈值（-88）的读数立刻解除（人真走近不拖慢）。
    if (this.weakFlapUntil > Date.now()) {
      // 【b6076】人在车边时不认这个冷却：5 分钟是给"屋里隔着墙 -95 抖动"用的，
      //   人已经站在车旁再等 5 分钟就是「走到车边不解锁」。13:23–13:35 实测：
      //   冷却期里 3 次连上，13:35 信号已 -66dBm，仍被剩余冷却挡着。
      if (this.atCar) {
        this.weakFlapUntil = 0;
        this.coldLog('[b6076] 人在车边 → 解除边缘抖动冷却，立刻试连（不让人在车旁干等）');
      } else {
      const strongFresh = this.seenRssiAt > 0 && Date.now() - this.seenRssiAt < 60000
        && this.lastSeenRssi >= this.cfg.minConnectRssi;
      if (!strongFresh) {
        this.sink('log', '[b6051] 边缘抖动冷却中（还剩 '
          + Math.round((this.weakFlapUntil - Date.now()) / 1000) + ' 秒）→ 本轮先扫描，不硬连');
        return false;
      }
      this.weakFlapUntil = 0;
      this.coldLog('[b6051] 扫到 ' + this.lastSeenRssi + 'dBm（≥ 建连阈值 '
        + this.cfg.minConnectRssi + '）→ 解除抖动冷却，恢复直连');
      }
    }
    if (this.seenRssiAt > 0 && Date.now() - this.seenRssiAt < 60000) {
      if (this.lastSeenRssi < this.cfg.minConnectRssi) {
        this.sink('log', '[fast] 近期读数 ' + this.lastSeenRssi + 'dBm < 建连阈值 '
          + this.cfg.minConnectRssi + ' → 本轮先扫描，不硬连');
        return false;
      }
      return true;
    }
    if (this.weakDropAt > 0 && Date.now() - this.weakDropAt < 90000) {
      const left = Math.round((90000 - (Date.now() - this.weakDropAt)) / 1000);
      this.sink('log', '[fast] 弱信号断开不久（还有 ' + left + ' 秒冷却）→ 本轮先扫描');
      return false;
    }
    return true;
  }

  /** 建连前的门槛检查：没有达阈值的近期读数就先扫一轮 */
  private connectGuarded(tag: string): void {
    if (!this.strictGate) {
      this.directConnect();
      return;
    }
    const fresh = this.lastSeenAt > 0 && (Date.now() - this.lastSeenAt) < 60000;
    if (fresh && this.lastSeenRssi >= this.cfg.minConnectRssi) {
      this.sink('log', '[gate] ' + tag + '：近期读数 ' + this.lastSeenRssi
        + 'dBm ≥ 阈值 ' + this.cfg.minConnectRssi + ' → 直接连');
      this.directConnect();
      return;
    }
    // 【2026-11-02】人在车边（定位 <60 米）时不再强制等一轮扫描：
    // 有可用历史地址就直接连，把「打开 App 到握上手」压到 1~2 秒。
    const usable = this.usableMacs();
    const freshMac = usable.length > 0 && this.isFreshMac(usable[0]);
    if (usable.length > 0 && (this.atCar || freshMac)) {
      this.sink('log', '[gate] ' + tag + '：' + (this.atCar ? '人在车边' : '地址近 15 分钟验证过')
        + ' → 跳过阈值等待，直接连 ' + usable[0]);
      this.directConnect().catch(() => {
        this.setState('scanning', '直连失败，退回扫描');
        this.schedule(0);
      });
      return;
    }
    this.sink('log', '[gate] ' + tag + '：没有达阈值的近期读数（上次 '
      + (fresh ? (this.lastSeenRssi + 'dBm') : '无') + '）→ 先扫一轮，够近才连');
    this.setState('scanning', '按阈值建连：先扫描');
    this.schedule(0);
  }
  /** 【2026-10-25 09:3x】最近见过的车端地址（最多 3 个）。车端 MAC 会轮换，
   *  亮屏时先拿最新那个直接连，不用等扫描。 */
  private knownMacs: string[] = [];
  /** 冷启动时与直连并行抓到的扫描结果（直连失败可立刻用） */
  private coldScanResult: ScannedDevice[] = [];
  /**
   * 【2026-10-25 18:5x 用户反馈：车端蓝牙地址一直在变，连「已有的」那个有时会拖慢速度】
   * 记住每个地址最近一次"连上并握手成功"的时间。
   * 用刚成功过（15 分钟内）的地址 → 给足 8 秒；
   * 用的是很久没成功过、甚至从没成功过的旧地址 → 只给 2.5 秒，尽快失败改走扫描结果。
   */
  /** 【2026-10-25 20:1x】并行扫描发现更合适的车端地址时，用它主动打断当前直连等待 */
  private abortDirect: (() => void) | null = null;
  private macOkAt: Map<string, number> = new Map();
  private macOkLoaded: boolean = false;

  /**
   * 【2026-10-27】界面可调阈值：一次把 6 个数字全应用上。
   *   unlockDb   建连门槛（决定"多远开始连" → 车端何时看到钥匙）
   *   holdDb     保持门槛（低于它连续 holdTicks 拍 → 主动断链 → 车端闭锁）
   *   holdTicks  抖动拍数
   *   samples    RSSI 平滑样本数
   */
  /** 【b6091】界面「发送解锁帧门槛」改动后立即生效（下一个 tick 就按新值判） */
  setUnlockSendRssi(db: number): void {
    this.setUnlockSendRssiQuiet(db);
    this.sink('log', '[cfg] 蓝牙解锁发射门槛 = ' + db + 'dBm（信号达到才发解锁帧）');
  }

  /** 【b6093】拖动过程中每格都调它：只改值，不写日志（不然一次拖动几十行） */
  setUnlockSendRssiQuiet(db: number): void {
    this.unlockSendRssi = db;
    this.strongAt = 0;
    this.syncConnectLead();
  }

  /**
   * 【b6120】建连要比「发送解锁门槛」早 7dB（约 5~8 米）。
   *   需求：车端先按它自己的判定自动解锁；走到设定值还没解锁，我们才补一帧。
   *   车端要能自己解锁，前提是握手早就完成 —— 所以建链必须提前，而发帧门槛一格不动。
   *   下限 -100：再弱就没有连接价值，只会换来频繁重连。
   *   保持门槛跟着放宽到建连以下 2dB，否则连上就被"偏弱 4 拍"踢掉，来回振荡。
   */
  private syncConnectLead(): void {
    if (this.unlockSendRssi >= -1) {
      return;
    }
    const want: number = Math.max(this.unlockSendRssi - 7, -100);
    if (this.cfg.minConnectRssi <= want) {
      return;
    }
    this.cfg.minConnectRssi = want;
    if (this.cfg.holdRssi > want - 2) {
      this.cfg.holdRssi = Math.max(want - 2, -115);
    }
    this.sink('log', '[b6120] 建连提前到 ' + want + 'dBm（发送门槛 ' + this.unlockSendRssi
      + 'dBm 再早 7dB）· 保持 ' + this.cfg.holdRssi + 'dBm → 车端可先自动解锁，到门槛未解锁才发帧');
  }

  applyThresholds(unlockDb: number, holdDb: number, holdTicks: number,
    samples: number): void {
    // 【2026-10-27 兜底保护】保持门槛不得比建连门槛高太多，否则必然"连上→4 拍偏弱→断链→重连"自我振荡
    let holdFixed: number = holdDb;
    if (holdDb > unlockDb + 10) {
      holdFixed = Math.max(unlockDb - 5, -115);
      this.sink('log', '[cfg] 保持门槛 ' + holdDb + 'dBm 比建连门槛 ' + unlockDb
        + 'dBm 高太多（会导致反复断链重连）→ 自动对齐到 ' + holdFixed + 'dBm');
    }
    this.cfg.minConnectRssi = unlockDb;
    this.cfg.holdRssi = holdFixed;
    this.cfg.holdTicks = holdTicks < 1 ? 1 : holdTicks;
    this.cfg.rssiSamples = samples < 1 ? 1 : samples;
    if (unlockDb < -100) {
      this.sink('log', '[cfg] 提醒：建连门槛 ' + unlockDb + 'dBm 过于宽松（约 25~30 米外就会连），'
        + '想按距离控锁建议 -85 ~ -95');
    }
    this.sink('log', '[cfg] 阈值已应用：建连 ' + unlockDb + ' / 保持 ' + holdFixed
      + ' × ' + this.cfg.holdTicks + ' 拍 / 平滑 ' + this.cfg.rssiSamples + ' 样本');
    this.syncConnectLead();
  }

  private subFailCount: number = 0;
  /** 【2026-10-25 20:4x 用户要求：只治抖动，不动阈值】最近 3 次 RSSI 原始读数 */
  private rssiHist: number[] = [];

  /** 记住地址 + 当时信号，按 RSSI 从强到弱排（车端有多个模块，弱的那侧要排后面） */
  private rememberMac(mac: string, rssi: number = -127): void {
    if (mac.length === 0) {
      return;
    }
    const rest: string[] = this.knownMacs.filter((m: string) => m.toUpperCase() !== mac.toUpperCase());
    rest.push(mac);
    // 用"记得的最强信号"排序：这里用当前 rssi 覆盖同名项的信息
    const scored: string[] = rest;
    scored.sort((a: string, b: string) => {
      const ra = a.toUpperCase() === mac.toUpperCase() ? rssi : -100;
      const rb = b.toUpperCase() === mac.toUpperCase() ? rssi : -100;
      return rb - ra;
    });
    this.knownMacs = scored.slice(0, 3);
    try {
      Store.setStr('carMacList', this.knownMacs.join(','));
    } catch (e) {
      // 存不下不影响使用
    }
  }

  /**
   * 【2026-10-30 07:5x】记住车的蓝牙名字（用户要求）。
   * 为什么要记：鸿蒙有的机型扫描结果不给 deviceName，而车的地址(随机 MAC)一直在轮换；
   * 只按名字匹配的机型在地址变了以后会失败。把"确认是车的那个设备"的名字+MAC+时间存下来，
   * 下次启动就把它当关键字一起匹配，界面上也能直接看到"连的是哪台车"。
   */
  private rememberBleName(d: DeviceLike): void {
    const nm = displayName(d);
    const mac = d.deviceId;
    const prevName = Store.str('carBleName', '');
    const prevMac = Store.str('carBleMac', '');
    try {
      // 名字只在"看起来是真名"时覆盖（displayName 在拿不到名字时会返回 deviceId）
      if (nm.length > 0 && normalizeId(nm) !== normalizeId(mac)) {
        Store.setStr('carBleName', nm);
      }
      Store.setStr('carBleMac', mac);
      const dt = new Date();
      Store.setStr('carBleAt', ('0' + dt.getHours()).slice(-2) + ':' + ('0' + dt.getMinutes()).slice(-2)
        + ' ' + (dt.getMonth() + 1) + '/' + dt.getDate());
    } catch (e) {
      return;
    }
    if (nm !== prevName || mac !== prevMac) {
      this.sink('log', '[scan] 记住车的蓝牙：' + (nm.length > 0 ? nm : '(无名字)') + ' @ ' + mac);
    }
  }

  /**
   * 【2026-10-25 18:5x】选连接目标：优先"最近真的连成功过"的地址（15 分钟内），
   * 其次才按 RSSI 排名挑。车端地址一直在轮换，光看 RSSI 会是过期的旧地址。
   */
  private bestKnownMac(): string {
    this.loadMacOk();
    let best = '';
    let bestTs = 0;
    this.macOkAt.forEach((ts: number, m: string) => {
      if (Date.now() - ts < 15 * 60 * 1000 && ts > bestTs && !AutoUnlockEngine.isRandomAddr(m)) {
        best = m;
        bestTs = ts;
      }
    });
    if (best.length > 0) {
      return best;
    }
    return this.strongestKnownMac();
  }

  /** 已知地址里排在最前的（rememberMac 按 RSSI 强弱排序，第一个就是最强） */
  private strongestKnownMac(): string {
    for (let i = 0; i < this.knownMacs.length; i++) {
      if (!AutoUnlockEngine.isRandomAddr(this.knownMacs[i])) {
        return this.knownMacs[i];
      }
    }
    return '';
  }

  /** 当前连的地址信号太弱时，换另一个已知地址再试（30 秒最多一次） */
  private weakSwapAt: number = 0;
  private tryNextMacOnWeak(): boolean {
    if (Date.now() - this.weakSwapAt < 30000) {
      return false;
    }
    // 【2026-11-02 12:4x 日志实证】12:21 那次 swap 到了 AA:BB:CC:DD:EE:01，
    // 那个地址根本不是 TBOE 端点（GATT 连接直接 6 秒超时），白扔 6 秒。
    // 规则改成：只换到「近 15 分钟握手成功过」的地址；没有验证过的就不换，直接走扫描。
    for (let i = 0; i < this.knownMacs.length; i++) {
      if (this.knownMacs[i].toUpperCase() !== this.carMac.toUpperCase()
        && this.isFreshMac(this.knownMacs[i])) {
        this.weakSwapAt = Date.now();
        const next = this.knownMacs[i];
        this.sink('log', '[swap] ' + this.carMac + ' 信号太弱 → 换已验证过的 ' + next + ' 再试');
        this.carMac = next;
        this.directConnect().catch(() => {
          // 失败就交给下一轮扫描
        });
        return true;
      }
    }
    return false;
  }

  /**
   * 亮屏/解锁后的"抢先直连"：不等扫描，直接用最近的地址连一次；
   * 连不上再退回常规 kick（立刻扫一轮）。目的：把解锁时间再压 1~2 秒。
   */
  async fastDirect(reason: string): Promise<void> {
    if (!this.running) {
      return;
    }
    if (this.state === 'armed' || this.state === 'connecting') {
      this.sink('log', '[' + reason + '] 已连接或正在连接，不重复直连');
      return;
    }
    // 【2026-11-02 07:5x】历史地址里剔除已拉黑的干扰设备。
    // 【2026-11-07 22:3x 更正】之前这里把 AA:BB:CC:DD:EE:FF 当成"同名但不是车端"的干扰设备，
    // **这是错的**：vc5746 日志 22:20:41 明确显示连上它（广告名 HOZON_KEY_00000）后
    // 拿到挑战码 62359900、握手成功、keyID=5d2b41…。它就是本车。
    // 真正的干扰设备是别的没有 FFF1/FFF2 的地址；别再把它拉黑 ——
    // 现有 isFreshMac() 会保护"曾经握手成功过"的地址，但注释误导会害下一个人。
    const macs: string[] = this.usableMacs();
    if (macs.length === 0) {
      this.sink('log', '[' + reason + '] 没有可用历史地址（全是黑名单/为空）→ 直接扫描');
      this.kick(reason);
      return;
    }
      if (this.strictGate && !this.atCar) {
        const fresh = this.lastSeenAt > 0 && (Date.now() - this.lastSeenAt) < 60000;
        if (!fresh || this.lastSeenRssi < this.cfg.minConnectRssi) {
          this.sink('log', '[' + reason + '] 严格门槛：没有达阈值的近期读数 → 不抢先直连，改扫描');
          this.setState('scanning', '按阈值建连：先扫描');
          this.schedule(0);
          return;
        }
      } else if (this.strictGate && this.atCar) {
        // 【2026-11-02】定位显示人在车边（<60 米）时不再等阈值读数：
        // 直接连已知地址，成功后车端自己会在 1 秒内推锁态；失败才退回扫描。
        this.sink('log', '[' + reason + '] 人在车边 → 跳过阈值等待，直接连 ' + macs[0]);
      }
    // 【b6078】抢先直连也要认"信号在变弱"：16:19 亮屏那一刻读数 -95（上一次 -78，
    //   且低于 -85），扫描路径已经判"可能只是路过，先不连"，但抢先直连不看这条
    //   → 硬连 4.19 秒、服务发现 3 秒超时、还白掐了车端一次，最后靠扫描才连上。
    //   这里补上同一判据：读数在往下掉就交给扫描，扫到车那一刻顺带拿到最新读数。
    const seenFresh = this.seenRssiAt > 0 && Date.now() - this.seenRssiAt < 120000;
    // 16:44:22 那次读数 -96（上一次也是 -96，不算"变弱"）→ 仍硬连，2.5 秒 GATT 超时白等。
    // 低于 -92 属于"连上也摸不到服务"的距离，直接扫描更划算。
    const fading = (this.prevSeenRssi !== 0 && this.lastSeenRssi < Rssi.FADING
      && this.lastSeenRssi <= this.prevSeenRssi - 1 && seenFresh)
      || (seenFresh && this.lastSeenRssi < Rssi.FADING_FRESH);
    if (fading) {
      this.sink('log', '[' + reason + '] 读数 ' + this.lastSeenRssi + 'dBm 且比上次 '
        + this.prevSeenRssi + ' 更弱（没在变强）→ 不抢先直连，改扫描');
      this.kick(reason);
      return;
    }
    const mac = macs[0];
    this.sink('log', '[' + reason + '] 抢先直连 ' + mac + '（跳过扫描等待）');
    this.carMac = mac;
    const t0 = Date.now();
    try {
      await this.directConnect();
      // 【b6078】directConnect 内部失败是自己吞掉再排重试的，这里不能一律报"成功"：
      //   16:19:24 明明服务发现超时、已排 1 秒重试，日志却写着「抢先直连成功，用时 4190ms」。
      const stAfter: string = this.state;   // 类型收窄挡住了直接比较，放宽成 string 再看
      if (stAfter !== 'armed') {
        this.sink('log', '[' + reason + '] 抢先直连未握手，用时 ' + (Date.now() - t0) + 'ms（已排重试/扫描）');
        return;
      }
      this.sink('log', '[' + reason + '] 抢先直连成功，用时 ' + (Date.now() - t0) + 'ms');
    } catch (e) {
      this.sink('log', '[' + reason + '] 抢先直连失败(' + (Date.now() - t0) + 'ms) → 退回扫描');
      this.kick(reason);
    }
  }

  private coldLog(stage: string): void {
    if (this.coldT0 <= 0) {
      return;
    }
    this.sink('log', '[cold] +' + (Date.now() - this.coldT0) + 'ms ' + stage);
  }
  /** 本轮扫描档位标记（日志措辞用） */
  /** 保护期截止时间（此之前不因信号弱而主动断开） */
  private presenceUntil: number = 0;
  /** 上一轮扫描看到车的 RSSI（用来判断是在靠近还是只是路过） */
  private lastSeenRssi: number = 0;
  /** 【b6078】上一次扫描读数：判断"信号在变弱（只是路过）"，抢先直连也要认这条 */
  private prevSeenRssi: number = 0;
  /** 第一次认出车时通知外层（用来持久化 MAC） */
  onTargetSeen: ((deviceId: string) => void) | null = null;
  /**
   * 【b5807】「人在车边」信号：扫到目标车广播 → true；连续 5 分钟没扫到 → false。
   * 之前 atCar 字段声明了、从来没赋过值（一直 false），
   * 导致引擎里几条「人在车边」快路径（直连优先、放宽连接阈值、免提示）全是死逻辑。
   */
  onAtCar: ((atCar: boolean) => void) | null = null;
  /** 最近一次扫到目标车的时间（判断 atCar 何时该退回 false） */
  private lastTargetAt: number = 0;
  /** 【b5812】「已连接，不打断」日志节流 */
  private lastBusyLogAt: number = 0;
  /**
   * 【2026-11-15 19:1x】用户手动关蓝牙后，直连失败信息是
   * 「connect 调用失败: 2900003 BussinessError 2900003: Bluetooth disabled.」
   * 不含「蓝牙未开启」四个字，所以老的节流/退避全没命中 → 1 秒重试一次，
   * 实测 90 秒打了 170 行、约 80 行/分钟。这里统一识别。
   */
  private bleIsOff(msg: string): boolean {
    return msg.indexOf('蓝牙未开启') >= 0 || msg.indexOf('2900003') >= 0
      || msg.indexOf('Bluetooth disabled') >= 0;
  }

  /** 【b5814】「蓝牙未开启」异常日志节流 */
  private lastBleOffLogAt: number = 0;
  /** 【b5813】本轮是否已经用过「同地址扫描结果提前切换直连」 */
  private sameMacAbortUsed: boolean = false;
  /**
   * 【b5810】定位判定「人在车附近」（≤120m 由外层喂进来）。
   * 修「一直在搜索中」：代码注释早就写了「人在车边（定位 <80m）也按热态处理」，
   * 但 hot 条件里挂的是 atCar —— 而 atCar 从来没有被赋值，等于这段高占空扫描一直没生效。
   * 结果：距车 20 米时仍在用 LOW_POWER 低占空 + 2.5 秒窗口 → 收不到车的广播 → 永远匹配不上 → 一直「扫描中」。
   */
  private geoNear: boolean = false;
  /** 【b5827】最近一次定位算出的距车距离（米）。9999 = 未知 */
  private lastDistM: number = 9999;
  /** 【b5827】当前是否在走动（外层运动检测喂进来） */
  private walking: boolean = false;

  /**
   * 【2026-11-27 用户定调 · 蓝牙为主 GPS 为辅】
   * 只要最近 60 秒内能扫到车（收得到它的广播），远近判断一律以 BLE 实测为准；
   * 完全收不到车广播时才退回去看 GPS。理由：车边 GPS 经常还没定位/漂到 30 米外，
   * 而 BLE 读数本身就是「够不够得着」的直接证据。
   */
  private bleSeen(): boolean {
    return this.seenRssiAt > 0 && Date.now() - this.seenRssiAt < 60000;
  }

  /** 蓝牙信号判定的「在车边」（≥ -70dBm 且 60 秒内有读数） */
  private bleNear(): boolean {
    return this.bleSeen() && this.lastSeenRssi >= Rssi.AT_CAR;
  }

  /** 远近的唯一口径：能收到车广播看 BLE，收不到才看 GPS。 */
  private nearBy(): boolean {
    return this.bleSeen() ? this.bleNear() : this.geoNear;
  }

  /**
   * 【b6044】最近一次「扫到车」的 RSSI（超过 maxAgeMs 视为未知 → 0）。
   * 给外层提醒做判据用：status().rssi 只在「看到车且够强」那条分支里赋值，
   * 弱信号试连失败时它是 0，外层把 0 当「在车边」，于是 -92~-101dBm 也弹「刷新钥匙」。
   */
  recentScanRssi(maxAgeMs: number = 5 * 60 * 1000): number {
    if (this.seenRssiAt > 0 && Date.now() - this.seenRssiAt <= maxAgeMs) {
      return this.lastSeenRssi;
    }
    return 0;
  }

  /** 外层（定位回调）喂进来的「人在车附近」 */
  setGeoNear(v: boolean): void {
    if (this.geoNear === v) {
      return;
    }
    this.geoNear = v;
    const by = this.bleSeen()
      ? ('蓝牙在优先（最近读数 ' + this.lastSeenRssi + 'dBm），GPS 只做参考')
      : '没有蓝牙读数，本次按 GPS 判';
    this.sink('log', '[geo] 定位' + (v ? '靠近车辆（≤120m）→ 切高占空扫描' : '远离车辆 → 回低功耗扫描')
      + '｜' + by);
  }

  /** 【b5827】外层喂距离（定位回调里拿到的真实米数） */
  setDistance(d: number): void {
    this.lastDistM = d;
    // 【远距省电】实测 17:12~19:32 人在 250 米外，2.5 小时扫了 516 轮、全部 0 设备，
    // 直连也照样每轮试一次（68 次 GATT 超时）。250 米外不可能连上，连续扫纯属耗电。
    // 这里只做「远距离降频」，不改车边行为：>150m 时轮间隔放到 30 秒
    // （不彻底停扫 —— 长时任务靠"蓝牙持续在用"判活，30 秒碰一次仍然算在用），
    // 走到 150m 以内立刻回到 300ms 连续扫，接近过程一秒都不耽误。
    // 【蓝牙为主】只要还能收到车的广播，就不按 GPS 的远距省电降频（地库/定位漂移经常误判成很远）
    // 【b6104】GPS 只负责「唤醒/省电」，不能决定连不连。人在走动时一律不降频：
    //   定位漂移把车判成 200 米外，人其实正走到车前，30 秒一轮就是站着不动。
    const far = d > 150 && !this.bleSeen() && !this.walking;
    if (far !== this.farThrottle) {
      this.farThrottle = far;
      this.sink('log', '[far] 距车 ' + Math.round(d) + ' 米 → '
        + (far ? '远距省电：扫描 30 秒一轮（原 300ms）' : '进入 150 米 → 恢复连续扫描'));
    }
  }

  /** 【完善】是否处于「远距离省电」状态（>150m） */
  private farThrottle: boolean = false;

  /** 【b5827】外层喂「是否在走动」（运动检测） */
  setWalking(v: boolean): void {
    this.walking = v;
  }

  /**
   * 【b5827】车休眠时要不要深度催醒（重新订阅+反复等挑战码，最多 12 秒）：
   * 只有「≤20 米」或「刚扫到车」或「正在走动」才值得催 —— 人离得远又在静止时，
   * 催也催不醒，只会白耗电、白占 BLE。
   */
  private shouldWakeCar(): boolean {
    return this.atCar || this.bleNear() || this.lastDistM <= 20 || this.walking;
  }

  /** 设置已知的车辆 MAC（启动时从存储读回） */
  setCarMac(mac: string): void {
    this.carMac = mac;
  }

  /** 屏幕亮着 → 扫描更密（恢复更快）；灭屏 → 放松（更省电） */
  private screenOn: boolean = true;

  setScreenOn(on: boolean): void {
    if (this.screenOn !== on) {
      this.screenOn = on;
      this.sink('log', '[screen] ' + (on ? '亮屏 → 扫描更密' : '灭屏 → 扫描放松'));
    }
  }

  /** 人是否真的在车旁（按到车辆当前位置的距离判断） */
  /** 80m 内：真的在车边（高占空）；80~300m：中档 */
  private atCar: boolean = false;
  /** 【2026-10-24 21:0x】连续扫不到车的轮数 + 上次提示时间（只在"人在车边却扫不到"时才提示） */
  private noTargetRounds: number = 0;
  /** 扫描进行中被要求重扫（等本轮结束再执行） */
  private pendingKick: string = '';
  /** 【2026-10-24 21:5x】走动检测：走动期间提高扫描占空（提前发现车端广播） */
  /** 【2026-10-25 09:4x】接近窗口截止时间：人正在靠近的一两分钟里全程高占空 */
  /** 【2026-10-24 23:1x】在车内（插车载充电 / 连车载蓝牙音频）—— 系统联动判断 */
  /** 【2026-10-24 23:2x】热保护：热等级 ≥ WARM 时主动降扫描密度，
   *  避免手机发烫后系统限制蓝牙（那种情况下解锁会莫名失败） */
  private thermalLevel: number = 0;
  private thermalTimer: number = -1;
  private lastNoTargetHintAt: number = 0;
  /**
   * 【2026-10-24 13:2x 用户要求】按「人离车的真实距离」决定是否高速扫描。
   * 之前只看「手机在不在某个位置范围内」：车在一处、人在另一处时
   * 也判成在车边，白白高占空空扫。现在以车辆当前位置为准（云端 lat/lng 或 Traccar），
   * 超过 NEAR_CAR_M 就退回低功耗。
   */
  /** 当前是否已连上车 */
  /** 【b5807】「人在车边」状态切换（只在真正变化时通知） */
  private setAtCar(v: boolean): void {
    if (this.atCar === v) {
      return;
    }
    this.atCar = v;
    if (!v) {
      this.unlockDoneAt = 0;      // 【b6080】离开车边 → 本次到达的解锁状态清零，下次到车边重新开始
      this.unlockAckAt = 0;
      this.autoUnlockTries = 0;
      // 5 分钟没扫到车 = 人确实走了（不是抖动），允许下次靠近再自动解锁
      this.awaySinceUnlock = true;
    }
    this.sink('log', '[atCar] 人在车边=' + v + (v ? '（扫到车 → 切全速档）' : '（5 分钟没扫到 → 交回距离判定）'));
    if (this.onAtCar !== null) {
      this.onAtCar(v);
    }
  }

  /** 空闲扫描间隔：走动时压到 1.2 秒，停下恢复原值 */
  /** 每 5 分钟查一次热等级（0 COOL / 1 NORMAL / 2 WARM / 3 HOT / 4 OVERHEATED / 5 WARNING） */
  private checkThermal(): void {
    try {
      // 【2026-10-29 21:0x】SDK 26.0.0 里没有 getThermalLevelSync（只有 getThermalLevel），
      // 只能保留这个已废弃接口；显式标类型避免 arkts-no-any-unknown。
      const lv: number = thermal.getThermalLevel();
      if (lv !== this.thermalLevel) {
        this.thermalLevel = lv;
        this.sink('log', '[thermal] 热等级 → ' + lv + (lv >= 2 ? '（降档，保护射频）' : '（正常）'));
      }
    } catch (e) {
      // 平台不支持就算了
    }
  }

  /** 走动提速是否该生效：必须在离车 100m 内（距离未知时不提速） */
  private idleGap(): number {
    // 发烫时至少 5 秒一轮，避免系统因过热限制蓝牙
    if (this.thermalLevel >= 3) {
      return Math.max(this.cfg.idleScanGapMs, 5000);
    }
    // 【完善】远距离（>150m）降频到 30 秒一轮，见 setDistance 注释
    if (this.farThrottle) {
      return 30000;
    }
    return this.cfg.idleScanGapMs;
  }

  /** 打开/关闭"接近窗口" */
  /** 外部踢一脚（亮屏/解锁/插电时调用）：立刻扫一轮，已连接则不动 */
  kick(reason: string): void {
    if (!this.running) {
      return;
    }
    if (this.state === 'armed' || this.state === 'connecting') {
      // 【b5812】节流：连接期间定位每 20 秒就踢一次，原来每踢一次刷一条日志（实测一天上千条）
      if (Date.now() - this.lastBusyLogAt > 60000) {
        this.lastBusyLogAt = Date.now();
        this.sink('log', '[' + reason + '] 已连接或正在连接，不打断');
      }
      return;
    }
    if (this.tickBusy) {
      // 【2026-10-25 08:1x】原来一律跳过：人在车边触发走动/亮屏时，正好撞上长窗口扫描，
      // 只能等它跑完。扫描窗口已缩到 8 秒，这里再给一次"抢跑"机会。
      this.sink('log', '[' + reason + '] 正在扫描 → 记一笔，本轮结束后立刻重扫');
      this.pendingKick = reason;
      return;
    }
    this.sink('log', '[' + reason + '] 立刻扫一轮');
    this.schedule(0);
  }

  /**
   * 页面要看实时 dBm：单独补一轮 600ms 短扫描，只更新 carRssi，不触发连接。
   * 主循环在远处是 30 秒一轮，拿它显示信号会几十秒不动。
   */
  /** 停车页打开时把扫描提速到 2.5 秒一轮（同一个扫描器，不并发第二路） */
  setRssiWatch(on: boolean): void {
    if (this.rssiWatch === on) {
      return;
    }
    this.rssiWatch = on;
    if (on && this.running) {
      this.schedule(0);
    }
  }

  protected async scan(): Promise<ScannedDevice[]> {

    // 【2026-10-24 12:1x】冷启动前 3 轮：短窗口(1.2s)+高占空。

    this.coldRounds++;

    const cold = this.coldRounds <= 3;

    // 【2026-10-24 19:4x】冷启动 1200 → 900ms：车端广播 20~100ms 一包，
    // 900ms 能收 9~45 包，足够；省下的时间用来多轮一次
    // 【2026-10-25 00:2x 用户要求"留着让解锁快点"】走动中也按热态处理：
    // 窗口 900 → 1500ms（多收 50%~100% 广播包），并且不用低功耗档
    // 【2026-10-30 08:0x 实测优化】原来只有 cold/hunting 用短窗口，稳态是 5000ms 满窗。
    // 实测 254 次连接周期：扫描单轮中位 3.49s，而"发现→链路就绪"只要 2.0s
    // → 等人走到车边时，绝大部分等待都耗在"等这一轮扫描窗口结束"上。
    // 所以人在车边（定位 <80m）时也按热态处理：窗口 5000 → 1500ms。
    const hot = cold || this.hunting || this.atCar || this.nearBy() || this.walking;
    // 【完善】远距省电：>150m 又非冷启动时用 1.2 秒短窗口（250 米外满窗 5 秒也扫不到车）。
    // 轮间隔 30 秒 + 窗口 1.2 秒 → 射频占空 ≈ 4%，走近进 150m 立刻恢复原窗口。
    const farWin = this.farThrottle && !cold && !this.hunting && !this.atCar && !this.nearBy()
      && !this.walking;
    const win = this.rssiWatch ? 700 : (cold ? 1200 : (farWin ? 1200 : (hot ? 1500 : this.cfg.scanTimeoutMs)));   // 2026-11-02：冷启动 900→1200ms，多收 30% 广播

    if (cold) {

      this.coldLog('第 ' + this.coldRounds + ' 轮扫描（' + win + 'ms，高占空）');

    }

    // 【2026-11-23】过滤扫描空手且人在附近时，补一轮不过滤对照（见 Ble.scan 注释）
    const fallback = this.atCar || this.nearBy() || this.walking || this.hunting;
    const list = await NetaBle.scan(win, (m: string) => this.sink('log', m),
      hot ? false : !this.hunting, fallback);

    // 【2026-11-22 16:0x 用户「走车边不解锁」】加一次扫描体检：
    // 日志里 13:00~15:43 一条"发现"都没有，无法判断是手机没扫到广播，还是车没在广播。
    // 这里每 60 秒把"扫到几个设备、最强的多少 dBm、里面有几个像车钥匙"报一次。
    this.statRounds++;
    this.statDevs += list.length;
    let scanCarBest = -127;
    for (let si = 0; si < list.length; si++) {
      const d0 = list[si];
      if (d0.rssi > this.statBest) {
        this.statBest = d0.rssi;
      }
      let hitCar = d0.name.indexOf('HOZON') >= 0 || d0.name.indexOf('NETA') >= 0;
      if (!hitCar) {
        const uu: string[] | undefined = d0.uuids;
        if (uu !== undefined && uu !== null) {
          for (let ui = 0; ui < uu.length; ui++) {
            if (uu[ui].toUpperCase() === NetaBle.SVC_UUID) {
              hitCar = true;
            }
          }
        }
      }
      if (hitCar) {
        this.statMatch++;
        if (d0.rssi > scanCarBest && d0.rssi > -99) {
          scanCarBest = d0.rssi;
        }
      }
    }
    // 页面要的是「现在离车近不近」：扫到就用，连续 3 轮没扫到再归零
    if (scanCarBest > -99) {
      if (scanCarBest !== this.carRssiNow) {
        this.sink('log', '[rssi] 车广播 ' + scanCarBest + 'dBm（上一轮 ' + this.carRssiNow + '）');
      }
      this.carRssiNow = scanCarBest;
      this.carMiss = 0;
    } else if (this.carRssiNow !== 0 && ++this.carMiss >= 3) {
      this.carRssiNow = 0;
    }
    const statNow = Date.now();
    if (this.statAt === 0) {
      this.statAt = statNow;
    }
    if (statNow - this.statAt >= 60000) {
      this.sink('scan', '扫描体检 60s：' + this.statRounds + ' 轮 · 周边广播 ' + this.statDevs
        + ' 个 · 最强 ' + this.statBest + 'dBm · 匹配车 ' + this.statMatch + ' 个');
      this.statAt = statNow;
      this.statRounds = 0;
      this.statDevs = 0;
      this.statBest = -127;
      this.statMatch = 0;
    }

    if (cold) {

      this.coldLog('第 ' + this.coldRounds + ' 轮结束，' + list.length + ' 个设备');

    }

    return list;
  }

  /**
   * 连接期间保持后台扫描（对齐官方 App 的"全程扫描"行为）。
   * 结果全部丢弃，只为在车端留下"这台手机还在扫我"的信号。
   * 失败只记一次日志，不影响主流程。
   */
  private startKeepScan(): void {
    if (!this.keepScanOn || this.scanLoopBusy) {
      return;
    }
    this.scanLoopBusy = true;
    const loop = async (): Promise<void> => {
      let errOnce = false;
      while (this.running && this.keepScanOn) {
        try {
          await NetaBle.scan(4000, () => {});
        } catch (e) {
          if (!errOnce) {
            errOnce = true;
            this.sink('log', '持续扫描不可用（不影响连接）: ' + (e as Error).message);
          }
        }
        // 短暂让出，避免把 CPU/射频占满
        await new Promise<void>((r) => setTimeout(r, 300));
      }
      this.scanLoopBusy = false;
    };
    loop().catch((e: Error) => {
      this.scanLoopBusy = false;
      this.sink('warn', '持续扫描循环退出: ' + e.message);
    });
  }

  /**
   * 冷启动直连：已知 MAC 就不扫描直接连。失败不进退避（扫描接着兜底），
   * 避免"直连失败 → 退避 5 秒 → 才允许扫描"这种自坑顺序。
   */
  /**
   * BLE 地址是不是「随机地址」：蓝牙规范里地址首字节 bit1..0 = 00 才是公共地址，
   * 01/11 = 随机（且会变）。实测车端会在公共/随机之间切换，所以只有公共地址能直连。
   */
  static isRandomAddr(mac: string): boolean {
    const head = mac.substring(0, 2);
    const v = Number.parseInt(head, 16);
    if (isNaN(v)) {
      return true;
    }
    return (v & 0x03) !== 0x00;
  }

  /**
   * 【2026-10-24 14:1x】纯蓝牙方案：主动断开一次再立刻重连，
   * 相当于对车端制造一次「钥匙重新出现」的事件。
   * 车端只认"信号由弱变强"的接近过程，而站在车边开 App 时信号一开始就很强，
   * 它看不到这个过程 → 主动断开重连去触发它的判定。
   * 每次靠近只做一次，失败就退回正常 armed 轮询，不反复折腾。
   */
  reconnectOnce(reason: string): void {
    // 【2026-11-15 10:4x 重设计】原实现在 session === null 时直接 return —— 也就是
    // 「链已经断了」这个最需要重连的场景反而不重连，只有「连着没解锁」才动手。
    // 现在两种情况都处理：连着 → 主动断开再重连；已断 → 直接重连。
    const hadSession = this.session !== null;
    if (hadSession) {
      this.sink('log', '[near] 车边重连（' + reason + '）：主动断开，1.5 秒后重连');
      const s = this.session;
      if (s !== null) {
        try {
          s.disconnect();
        } catch (e) {
          // 忽略
        }
      }
      this.session = null;
    } else {
      this.sink('log', '[near] 车边重连（' + reason + '）：当前无连接，直接重连');
    }
    this.attempt = 0;
    this.lowTicks = 0;
    // 【2026-10-24 14:1x 实测】原来 300ms 就重连：14:15:16 连上，车端 4 秒后自己掐链。
    // 现在断开后留 1.5 秒的空档（不扫描/不广播/不重连），实测 3 天 21 次掐链全部是
    // 「60 秒内第 1 次」，没有一次升级到冷却，说明这个窗口车端能接受。
    this.setState('scanning', '重连中…');
    this.clearTimer();
    this.presenceUntil = 0;
    this.timer = setTimeout(() => {
      this.timer = -1;
      if (!this.running) {
        return;
      }
      this.sink('log', '[near] 重连窗口结束 → 重新连接（' + reason + '）');
      this.connectGuarded('重连窗口结束');
    }, hadSession ? 1500 : 0) as number;
  }
  /**
   * 【2026-10-24 14:2x 现场】反复断开重连把车端"惹毛"了：连上 4 秒就被掐，
   * 掐完再连再掐。这里统计 60 秒窗口内的掐链次数，达到 3 次就强制冷却 5 分钟，
   * 免得越试越糟（历史经验：车端高频重连后会进入冷却，2~15 分钟才恢复）。
   */
  private noteKick(why: string): boolean {
    const now = Date.now();
    if (this.kickWindowStart === 0 || now - this.kickWindowStart > 60000) {
      this.kickWindowStart = now;
      this.kickCount = 0;
    }
    this.kickCount++;
    this.sink('warn', '[link] 被车端掐链（' + why + '），60 秒内第 ' + this.kickCount + ' 次');
    if (this.kickCount >= 3) {
      this.carCooldownUntil = now + 5 * 60 * 1000;
      this.kickCount = 0;
      this.kickWindowStart = 0;
      this.sink('warn', '[link] 车端进入冷却 → 停 5 分钟再试（别再连着猛撞）');
      this.setState('backoff', '车端冷却中，5 分钟后再试');
      this.schedule(5 * 60 * 1000);
      return true;
    }
    return false;
  }

  /** 冷却中就直接等，别去连 */

  /**
   * 【2026-10-25 13:1x 现场】车端主动拒接的止损。
   * 实测 13:16:30 `订阅通知失败: 2900099 Operation failed. Remote device has an error`
   * —— 这是**车端**回的错误，不是我们的超时；随后每一轮都同样失败。
   * 起因：过去十几分钟我们反复"连上 → 超时掐掉 → 再连"。
   * 唯一解法是停下来冷却，让车端把账忘掉。冷却期内不扫描、不连接。
   */
  /** 连上却没有 FFF1/FFF2 的同名干扰设备 MAC（24 小时内不再尝试） */
  private badMacs: string[] = [];

  private loadBadMacs(): void {
    try {
      const raw = Store.str('badMacs', '');
      if (raw.length === 0) {
        this.badMacs = [];
        return;
      }
      const arr = JSON.parse(raw) as string[];
      const now = Date.now();
      const keep: string[] = [];
      for (let i = 0; i < arr.length; i++) {
        const parts = arr[i].split('|');
        if (parts.length >= 2 && now - Number(parts[1]) < 2 * 3600 * 1000) {   // 24h → 2h：宁可多试一次也别把车关在门外
          keep.push(arr[i]);
        }
      }
      this.badMacs = keep;
    } catch (e) {
      this.badMacs = [];
    }
  }

  /**
   * 【2026-11-02 08:2x 严重修正】昨天我把 AA:BB:CC:DD:EE:FF 当成"同名干扰设备"拉黑了，
   * 但今早的日志证明它就是车端的数字钥匙模块（配对名 HOZON_KEY_00000，
   * 08:17:58 连它 → 08:18:02 拿到 FFF1/FFF2 → 08:18:04 握手成功）。
   * 所以拉黑必须极保守，否则会把车本身关在门外：
   *   ① 同一个地址必须连续失败 2 次才拉黑（偶发一次不算）
   *   ② 只在 2 小时内有效（不是 24 小时）
   *   ③ 曾经握手成功过的地址（isFreshMac 认得）永不拉黑
   */
  private addBadMac(mac: string): boolean {
    const m = mac.toUpperCase();
    if (m.length === 0) {
      return false;
    }
    if (this.isFreshMac(m)) {
      this.sink('warn', '[scan] ' + m + ' 曾经握手成功过 → 不拉黑（可能是车端偶发未响应）');
      return false;
    }
    this.loadBadMacs();
    // 统计 10 分钟内的失败次数
    let hits = 0;
    for (let i = 0; i < this.badMacs.length; i++) {
      const parts = this.badMacs[i].split('|');
      if (parts[0] === m && parts.length >= 3 && Date.now() - Number(parts[2]) < 10 * 60 * 1000) {
        hits++;
      }
    }
    this.badMacs = this.badMacs.filter((x: string) => x.split('|')[0] !== m);
    this.badMacs.push(m + '|' + Date.now() + '|' + Date.now());
    if (hits + 1 < 2) {
      Store.setStr('badMacs', JSON.stringify(this.badMacs));
      this.sink('warn', '[scan] ' + m + ' 第 1 次没有 FFF1/FFF2（暂不拉黑，再失败一次才避开）');
      return false;
    }
    while (this.badMacs.length > 20) {
      this.badMacs.shift();
    }
    Store.setStr('badMacs', JSON.stringify(this.badMacs));
    this.sink('warn', '[scan] 已临时避开 ' + m + '（连续 2 次无 FFF1/FFF2，2 小时后自动解除）');
    return true;
  }

  private isBadMac(mac: string): boolean {
    const m = mac.toUpperCase();
    for (let i = 0; i < this.badMacs.length; i++) {
      if (this.badMacs[i].split('|')[0] === m) {
        return true;
      }
    }
    return false;
  }

  /** 从历史地址里挑出可用目标：剔除已拉黑的同 TBOE 名干扰设备 */
  private usableMacs(): string[] {
    this.loadBadMacs();
    const out: string[] = [];
    const push = (m: string): void => {
      if (m.length === 0 || this.isBadMac(m)) {
        return;
      }
      if (out.indexOf(m.toUpperCase()) < 0) {
        out.push(m.toUpperCase());
      }
    };
    for (let i = 0; i < this.knownMacs.length; i++) {
      push(this.knownMacs[i]);
    }
    push(this.carMac);
    // 【b6049】随机/RPA 地址只有在 30 秒内真扫到过才拿来直连。
    //   2026-11-28 09:43:44 现场：亮屏路径（fastDirect）绕过主路径的 macTrusted 判断，
    //   直接连历史里的 RPA AA:BB:CC:DD:EE:01，6 秒后 state=0 断开，纯白等。
    //   11-12 那 1591 次超时也是这个地址；主路径早已拦截，这里漏了。
    const freshEvidence = Date.now() - this.lastTargetAt < 30000;
    const keep: string[] = [];
    for (let i = 0; i < out.length; i++) {
      if (AutoUnlockEngine.isRandomAddr(out[i]) && !freshEvidence) {
        this.sink('log', '[b6049] 跳过随机地址 ' + out[i]
          + '（30 秒内没扫到过，直连它只会干等超时）');
      } else {
        keep.push(out[i]);
      }
    }
    return keep;
  }

  private filterBad(list: DeviceLike[]): DeviceLike[] {
    this.loadBadMacs();
    const out: DeviceLike[] = [];
    for (let i = 0; i < list.length; i++) {
      if (!this.isBadMac(list[i].deviceId)) {
        out.push(list[i]);
      }
    }
    return out;
  }

  private noteCarReject(msg: string): boolean {
    // 【2026-11-01 16:1x 日志实证】"车机没有 FFF1/FFF2 特征" 不是车端拒接，
    //   是我们连上了另一台同名设备（16:02:15 连的是 AA:BB:CC:DD:EE:FF，
    //   而车端是 AA:BB:CC:DD:EE:02）。原来把它当拒接 → 冷却 10 分钟 →
    //   界面就一直卡在「搜索中」。这类失败改为拉黑该 MAC 并立刻重扫。
    if (msg.indexOf('FFF1/FFF2') >= 0) {
      return false;
    }
    if (msg.indexOf('Remote device has an error') < 0
      && msg.indexOf('2900099') < 0) {
      return false;
    }
    this.carCooldownUntil = Date.now() + 10 * 60 * 1000;
    return true;
  }


  /** 把一次 RSSI 读数压进窗口，返回平均值（舍入到整数 dBm）。
   *  【b6121】窗口长度改成读面板的「平滑样本」——原来写死 3，面板选 4/5 只写进配置、
   *  判定时根本不看，等于摆设。 */
  private pushRssi(v: number): number {
    this.rssiHist.push(v);
    const win: number = this.cfg.rssiSamples < 1 ? 1 : Math.floor(this.cfg.rssiSamples);
    while (this.rssiHist.length > win) {
      this.rssiHist.shift();
    }
    let sum = 0;
    for (let i = 0; i < this.rssiHist.length; i++) {
      sum += this.rssiHist[i];
    }
    return Math.round(sum / this.rssiHist.length);
  }

  /**
   * 【2026-10-25 13:4x 现场】"退到后台再回页面就一直连不上"：
   * 后台期间链路掉了，但 GATT 句柄可能没真正释放 → 车端认为还连着 →
   * 新连接被拒（订阅通知 2900099），然后我们每 18 秒敲一次，越敲越糟。
   * 彻底复位：断开、清空会话、清锁、清计数，再让调用方延迟重连。
   */
  /** 链路是否健康（已握手且会话还在）：回前台时用它决定要不要复位 */

  /** 【2026-10-25 21:2x】握手应答摘要（给界面显示白名单/钥匙版本/执行态） */
  /**
   * 【b6079】外部（车端快照桥接，NAS 0.2 秒新鲜）告知车端锁态真值。
   *   b6077 只从 BLE cat8 取锁态，可 cat8 被"仅记录"、真正的"已闭锁"是 16:44:59 的快照给的，
   *   引擎一直不知道车锁着 → 站在车前那 10 秒一次主动解锁都没发。
   *   锁态一到就地触发，不等下一个 tick。
   */
  noteCarLock(locked: boolean): void {
    const relocked = locked && this.carLockTs > 0 && !this.carLocked;   // 上一次是已解锁 → 这次变回已闭锁
    this.carLocked = locked;
    this.carLockTs = Date.now();
    if (!locked) {
      this.markUnlockDone('车端锁态=已解锁');
      return;
    }
    // 【开门即检】车锁从已解锁变回已闭锁 → 重置本轮标志，锁车后又能跑（不用等离开车边或 120 秒）；
    //   每 0.5 秒重复喂同一状态不重置，否则计数永远清不掉会反复发帧。
    if (relocked) {
      this.unlockDoneAt = 0;
      this.autoUnlockTries = 0;
      this.awaySinceUnlock = true;
    }
    this.tryAutoUnlock('b6077');
  }

  /** 本次到达解锁完成（任一路径先到）→ 取消后续所有补发 */
  private markUnlockDone(why: string): void {
    if (this.unlockDoneAt > 0) {
      return;
    }
    this.unlockDoneAt = Date.now();
    this.lastUnlockOkAt = Date.now();
    this.awaySinceUnlock = false;   // 车自己开的也算"还在车边"
    this.unlockAckAt = 0;
    this.sink('log', '[b6080] 解锁已完成：' + why
      + (this.autoUnlockTries === 0 ? '（我方未发帧，车机自己开的）' : '（我方帧生效）')
      + ' → 本次到达不再发任何解锁帧');
  }

  /**
   * 【开门即检】前台打开 App 时调用：车已经在跟前（扫到车）但信号还没到发送门槛/没有「从远到近」的动作时，
   * 放行一次解锁判断（不看强信号、不看 atCar、锁态未知也发）；每次打开 App 最多发一帧。
   */
  onAppOpen(): void {
    if (!this.running) {
      return;
    }
    this.doorCheckArmed = true;
    this.coldLog('[开门即检] 打开 App → 已连蓝牙且信号到 ' + Rssi.DOOR_CHECK + ' 以内就检车锁：已解锁跳过，车锁变回已闭锁自动可再解锁');
    if (this.session === null) {
      this.kick('开门即检');   // 没连蓝牙发不了蓝牙指令 → 先发起扫描/连接，连上握手后才判断并下发
    }
  }

  /** 【开门即检】是否放行：打开过 App + 已连蓝牙（有会话）+ 有效 RSSI 且 ≥ -65（65 以内）；锁态由调用方查实时的 */
  private openCheckActive(): boolean {
    if (!this.doorCheckArmed) {
      return false;
    }
    if (this.session === null || this.rssi > -1 || this.rssi <= -100) {
      return false;
    }
    if (this.rssi < Rssi.DOOR_CHECK) {
      return false;   // 信号还没到 -65 以内（如 -80）不算在门边
    }
    return true;
  }

  /** 车端最新锁态 = 已解锁（且拿到过锁态） */
  private lockIsOpen(): boolean {
    return this.carLockTs > 0 && !this.carLocked;
  }

  /** 站车前主动解锁：条件齐了才发；已解锁、已受理待回读、离开车边一律不发 */
  private tryAutoUnlock(tag: string): void {
    // 【统一闸门】两条触发（走近 -71 / 开 App -65）共用：车端锁态=已解锁 → 谁都不再发，
    //   直到车锁变回已闭锁（noteCarLock 重置）才有新一轮。
    if (this.lockIsOpen()) {
      return;
    }
    // 车端已回执「执行成功」→ 视同已解锁（锁态回读可能滞后几十秒），立刻收口，另一条也不许再发。
    if (this.session !== null && this.unlockAckAt > 0
      && this.session.lastExecCode === 1 && this.session.lastExecAt >= this.autoUnlockAt) {
      this.markUnlockDone('车端回执=执行成功');
      return;
    }
    const openCheck = this.openCheckActive();
    if (this.unlockDoneAt > 0) {
      return;
    }
    // 【2026-12-09】改成看信号：解锁过之后，只要信号还在车边强度就不再来第二帧，
    // 只有掉到 holdRssi 以下（人真的走远）再变强才算"再次到达"。
    if (this.unlockDoneAt > 0 && !this.awaySinceUnlock) {
      return;
    }
    // 【2026-12-09 用户要求：不用时间节流，用 dBm 判断】
    //   原来的「解锁后 60 秒内不再发帧」撤掉，改由上面的 awaySinceUnlock（信号判断）负责。
    if (this.unlockAckAt > 0) {
      // 车端回执=1（执行成功）→ 不再 8 秒补发：解锁到锁态能回读要等车机上电+桥接/云端刷新（实测几十秒），
      //   期间再发只会多发帧；45 秒锁态还没变才允许再补一帧。
      const execOk = this.session !== null && this.session.lastExecCode === 1
        && this.session.lastExecAt >= this.autoUnlockAt;
      if (execOk) {
        if (Date.now() - this.unlockAckAt < 45000) {
          return;
        }
        this.unlockAckAt = 0;
        this.coldLog('[回执] 近场解锁回执=执行成功但 45 秒锁态仍没变 → 允许补发');
      }
      // 车端明确回了「执行失败」（status=3，实测多为 5 通讯异常 / 6 执行超时）→ 4 秒就补发；
      //   否则照旧等 8 秒（车端受理后锁态回读实测 3~9 秒）。
      const failFast = this.session !== null && this.session.lastExecCode === 3
        && this.session.lastExecAt >= this.autoUnlockAt;
      const waitMs = failFast ? 4000 : 8000;
      if (Date.now() - this.unlockAckAt < waitMs) {
        return;
      }
      this.unlockAckAt = 0;
      this.coldLog('[b6093] 近场解锁已受理但 ' + (waitMs / 1000) + ' 秒内锁态没变'
        + (failFast ? '（车端回执执行失败）' : '') + ' → 允许补发');
    }
    if (!this.running || this.session === null) {
      return;
    }
    // 【b6088】没握手就发锁帧必被车端踢掉（14:40:09 / 15:01:09 各白费一次）：
    //   等 state=armed（握手完成）再发。
    if (this.state !== 'armed') {
      return;
    }
    // 【b6089/b6091】只有信号到「车边该有的强度」才发解锁帧。实测 12-06 全天 21 次发帧的 RSSI
    //   均值 -74.8dBm（真正走到车门处是 -41~-52），而 -95/-97 那两次是人在楼里、车在院里，
    //   车照样开了 —— 不该开。门槛默认 -77dBm，界面可改，并要求 20 秒内出现过：
    //   抖动掉到 -90 不影响，一直没靠近就不发。
    // 【b6105】只认瞬时 RSSI 会让人在车门口罚站：09:44:26 就握手完成、车况帧每几秒来一趟，
    //   但读数在 -99/-94/-84 之间跳，-77 门槛一直没过，硬等 29 秒到 09:44:55 才发帧。
    //   补一条「链路健康」通道：已握手 + 30 秒内收到过车端帧 + 读数 ≥-88 就发。
    //   -95/-97（人在楼里、车在院里）那两次照旧拦下。
    // 【b6121】「链路健康」只放宽时间窗，不放宽信号：原来这条固定按 -88 判，
    //   面板把发射门槛调到 -71 时它照样在 -88 发帧（11:56 实测：设定 -80，实际 -88 就发了），
    //   等于把门槛偷偷提前。现在一律按 unlockSendRssi 判，设定值才真正生效。
    const linkHealthy = this.atCar && this.lastRxAt > 0
      && Date.now() - this.lastRxAt < 30000 && this.rssi <= -1
      && this.rssi >= this.unlockSendRssi;
    if (!openCheck && Date.now() - this.strongAt > 20000 && !linkHealthy) {
      // 【b6093】这句原来每 4 秒一条（17:12–17:14 写了 20 多条），30 秒一次足够
      if (this.autoUnlockTries === 0 && Date.now() - this.rssiSkipLogAt > 30000) {
        this.rssiSkipLogAt = Date.now();
        this.coldLog('[b6093] 信号未到 ' + this.unlockSendRssi + 'dBm（当前 '
          + this.rssi + 'dBm），等靠近再发解锁帧');
      }
      return;
    }
    if (!openCheck && (!this.atCar || Date.now() - this.lastTargetAt > 60000)) {
      return;
    }
    // 走近路径要求「120 秒内明确拿到过已闭锁」；开 App 路径允许锁态未知（车机离线拿不到锁态时也能发）
    if (!openCheck && (!this.carLocked || Date.now() - this.carLockTs > 120000)) {
      return;
    }
    if (this.autoUnlockTries >= 5 || Date.now() - this.autoUnlockAt < 3000) {
      return;
    }
    this.autoUnlockTries++;
    this.autoUnlockAt = Date.now();
    this.awaySinceUnlock = false;   // 发过帧就算"还在车边"，等信号掉下去才允许下一次
    if (openCheck) {
      this.sink('log', '[开门即检] 打开 App 时车在跟前（' + this.rssi + 'dBm，连上='
        + (this.session !== null) + '，锁态=' + (this.carLocked ? '已闭锁' : '未确认')
        + '）→ 自动发一次蓝牙解锁');
    } else {
      this.sink('log', '[' + tag + '] 人在车边 + 车端已闭锁 → 主动发近场解锁（第 '
        + this.autoUnlockTries + ' 次，不等车端采样）');
    }
    this.sendNearLock(true).then((ok: boolean) => {
      if (ok) {
        this.unlockAckAt = Date.now();
      }
      this.sink('log', '[b6077] 近场解锁帧 ' + (ok ? '车端已收到(ACK)，等执行回执+锁态回读' : '发送失败，稍后重试'));
    }).catch((e: Error) => this.sink('warn', '[b6077] 近场解锁异常:' + e.message));
  }

  /** 蓝牙近场锁车/解锁（帧格式见 Session.sendNearLock 注释，2026-10-26 空口实测） */
  async sendNearLock(open: boolean): Promise<boolean> {
    if (this.session === null) {
      return false;
    }
    const ok = await this.session.sendNearLock(open);
    this.reportExecReceipt('锁');
    return ok;
  }

  /** 车控回执（车端 msgId 2 短帧 field1）打一行日志，便于判断"到底执行没执行" */
  private reportExecReceipt(what: string): void {
    if (this.session === null) {
      return;
    }
    const code = this.session.lastExecCode;
    if (code >= 0) {
      this.sink('log', '[ack] ' + what + '指令回执=' + code
        + '（' + this.session.execReasonText(code, this.session.lastExecData) + '）');
    }
  }

  /** 蓝牙近场开/关后备箱（param 位域见 Session.sendNearCtrl 注释） */
  async sendNearTrunk(open: boolean): Promise<boolean> {
    if (this.session === null) {
      return false;
    }
    return this.session.sendNearCtrl(open ? NearKind.TrunkOpen : NearKind.TrunkClose);
  }

  /** 蓝牙近场后备箱停止（door 编码 102<<28） */
  async sendNearTrunkStop(): Promise<boolean> {
    if (this.session === null) {
      return false;
    }
    return this.session.sendNearCtrl(NearKind.TrunkStop);
  }

  ackSummary(): string {
    return this.session === null ? '' : this.session.ackSummary();
  }

  isHealthy(): boolean {
    // 【2026-10-25 15:5x 现场】原来只看 state==='armed'，于是"正在连接"时
    // 回前台会被判成不健康 → resetLink 把进行中的连接掐掉 → 两条连接并存 →
    // 界面在"已连接/连接中"之间反复跳。建链过程中一律不许动。
    return this.linkBusy || (this.session !== null && this.state === 'armed');
  }

  resetLink(reason: string): void {
    if (this.linkBusy) {
      this.sink('log', '[reset] 正在建链，跳过复位（' + reason + '）');
      return;
    }
    const had = this.session !== null;
    try {
      if (this.session !== null) {
        this.session.disconnect();
      }
    } catch (e) {
      // 忽略
    }
    this.session = null;
    this.linkBusy = false;
    this.lowTicks = 0;
    this.attempt = 0;
    this.subFailCount = 0;
    if (had) {
      this.sink('log', '[reset] 链路彻底复位（' + reason + '）→ 300ms 后立刻重连');
      this.setState('connecting', '复位后重连');
      setTimeout(() => {
        if (!this.running) {
          return;
        }
        // 优先直连已知公共地址，没有就走一轮扫描
        const t = this.strongestKnownMac();
        if (t.length > 0) {
          this.carMac = t;
          this.connectGuarded('复位后重连');
        } else {
          this.schedule(0);
        }
      }, 300);
    } else {
      this.setState('scanning', '复位中（' + reason + '）');
    }
  }

  private loadMacOk(): void {
    if (this.macOkLoaded) {
      return;
    }
    this.macOkLoaded = true;
    try {
      const raw = Store.str('macOkAt', '');
      if (raw.length === 0) {
        return;
      }
      const parts: string[] = raw.split(',');
      for (let i = 0; i < parts.length; i++) {
        const kv: string[] = parts[i].split('=');
        if (kv.length === 2) {
          this.macOkAt.set(kv[0].toUpperCase(), Number(kv[1]));
        }
      }
    } catch (e) {
      // 读不出来就当空表
    }
  }

  private saveMacOk(mac: string): void {
    this.macOkAt.set(mac.toUpperCase(), Date.now());
    let out = '';
    this.macOkAt.forEach((ts: number, m: string) => {
      if (Date.now() - ts < 30 * 24 * 60 * 60 * 1000) {
        out += (out.length > 0 ? ',' : '') + m + '=' + ts;
      }
    });
    try {
      Store.setStr('macOkAt', out);
    } catch (e) {
      // 存不下不影响使用
    }
  }

  /**
   * 这个地址是否"验证过"（握手成功过）。
   * 【2026-11-02 16:0x】窗口 15 分钟 → 2 小时。日志实证：车端 MAC 是固定的
   * （全天都是 AA:BB:CC:DD:EE:FF），15 分钟窗口导致中午之后再打开 App 就判"未验证过"，
   * 于是又被阈值门槛拦下、白扫一轮（15:50:46 那次就是这样，多花 2 秒）。
   * 放宽到 2 小时不会连错：连错会立刻超时退回扫描，且 swap 只换验证过的地址。
   */
  private isFreshMac(mac: string): boolean {
    this.loadMacOk();
    const ts = this.macOkAt.get(mac.toUpperCase());
    // 【b6045】2 小时 → 12 小时：2026-11-28 08:04 隔夜后首次打开，
    //   因为超过 2 小时被判「未验证」→ 被「严格按阈值」门槛按住先扫 1.2 秒才连，
    //   而实测车端 MAC 一整天都是 AA:BB:CC:DD:EE:FF（今天隔夜后也没变）。
    //   放宽到 12 小时仍安全：地址真变了有并行扫描兜底（扫到车立刻打断直连切地址），
    //   随机地址照旧不直连，swap 也只在验证过的地址之间换。
    return ts !== undefined && (Date.now() - ts < 12 * 3600 * 1000);
  }

  private inCarCooldown(): boolean {
    if (this.carCooldownUntil > Date.now()) {
      this.schedule(this.carCooldownUntil - Date.now() + 1000);
      return true;
    }
    return false;
  }

  private async directConnect(): Promise<void> {
    if (!this.running) {
      return;
    }
    if (this.keyData === null || this.devKey === null || this.sessionCfg === null) {
      this.setState('error', '缺少钥匙或会话配置,无法自动解锁');
      this.running = false;
      return;
    }
    // 【2026-10-25 08:5x 现场】后台连接时订阅通知连续失败（2900099 / 2901003），
    // 而前台同一条链路一次成功 —— 差别就是后台没有长时任务、进程随时被限。
    // 做法：连接前临时申请长时任务（"正在连车"= 真实蓝牙业务），连完再还回去。
    if (this.linkBusy) {
      this.sink('log', '[直连] 已有连接动作在进行，本次跳过（防双连）');
      return;
    }
    if (this.phoneBusy !== null && this.phoneBusy()) {
      // 手机已经连着车：车端只留一条连接，这里再连只会把手机踢掉，来回抢
      this.sink('log', '[让位] 手机已连上车 → 本机只扫描，不抢连接');
      this.schedule(2000);
      return;
    }
    this.linkBusy = true;
    this.acquireTaskForLink('直连前');
    this.setState('connecting', '直连 ' + this.carMac + '…');
    const s = new NetaSession();
    s.wakeGate = () => this.shouldWakeCar();   // 【b5827】休眠深度催醒闸门
    s.setLog((m: string) => this.sink('log', m));
    s.onBleLock = (open: boolean, cat: number) => {
      this.carLocked = !open;
      this.carLockTs = Date.now();
      if (open) {
        this.markUnlockDone('车端 cat8 已解锁');
      }
      if (this.onBleLock !== null) {
        this.onBleLock(open, cat);
      }
    };
    s.onCarStatus = (summary: string) => {
      if (this.onCarStatus !== null) {
        this.onCarStatus(summary);
      }
    };
    s.onVeStatus = (st: BleVeStatus) => {
      this.lastRxAt = Date.now();
      if (this.onVeStatus !== null) {
        this.onVeStatus(st);
      }
    };
    this.session = s;
    this.coldLog('直连开始');
    // 【2026-10-25 13:0x 现场】13:05:19 已知 MAC C8:1B:BE… 直连干等 2.2 秒失败，
    // 之后才开始扫描 → 白扔 2.5 秒。扫描和连接走的是不同通道，可以并行：
    // 直连的同时先扫一轮，失败时手里已经有正确的车端地址，立刻能连。
    if (this.coldScanResult.length === 0) {
      this.coldScanResult = [];
      NetaBle.scan(900, (m: string) => this.sink('log', m), false).then((l: ScannedDevice[]) => {
        this.coldScanResult = l;
        this.coldLog('并行扫描完成，' + l.length + ' 个设备（供直连失败时立刻使用）');
        // 【2026-10-25 20:1x 现场】18:59 那次：连的是车端已不再使用的旧地址，
        // 干等 2.5 秒超时，而并行扫描 942ms 就已经拿到 14 个设备。
        // 所以扫到"另一台车端地址"且当前目标不是新鲜地址时 → 立刻放弃当前尝试改连它。
        const better = pickTarget(this.filterBad(l), this.cfg);
        const cur = this.carMac.toUpperCase();
        // 【b5813】★ 15:15 现场：并行扫描 917ms 就扫到车了，但直连那条一直在等挑战码，
        // 6.3 秒后才放弃（车端未推挑战码）→ 打开到握手完成拖了 13 秒。
        // 现在：只要扫描拿到车（同 MAC 也算，因为同 MAC 重连实测能握手成功），
        // 而直连还没建立会话，就立刻掐掉直连、用扫描结果重连，最多用一次避免抖动。
        if (better !== null && this.abortDirect !== null) {
          const sameMac = better.deviceId.toUpperCase() === cur;
          // 【b6104】能扫到车本身就说明人在附近，GPS 说什么都不该拦住切换。
          const canAbort = !sameMac ? true : (!this.sameMacAbortUsed && this.session === null);
          if (canAbort) {
            if (sameMac) {
              this.sameMacAbortUsed = true;
            }
            this.coldLog('扫描已拿到车 ' + better.deviceId + '（' + better.rssi + 'dBm'
              + (sameMac ? '，同地址重连' : '，更合适的地址') + '）→ 放弃当前直连，立刻切换（省掉剩余等待）');
            const fn = this.abortDirect;
            this.abortDirect = null;
            fn();
          }
        }
      }).catch((e: Error) => this.coldLog('并行扫描失败: ' + e.message));
    }
    try {
      // 实测 GATT 连不上时会干等 30 秒。这里 1.5 秒还没连上就放弃，
      // 【2026-10-25 13:0x】2.2 → 1.5 秒：配合并行扫描，失败代价更小
      // 【b6047】已知信号弱（2 分钟内有读数且 < 建连阈值）→ 连接超时压到 2.5 秒；
      //   没有读数时保持 6 秒（不拿"未知"当"弱"，避免正常走近被误掐）。
      const recentRssi = this.recentScanRssi(2 * 60 * 1000);
      const connTmo = (this.directFailStreak > 0
        || (recentRssi !== 0 && recentRssi < this.cfg.minConnectRssi)) ? 2500 : 6000;
      if (connTmo !== 6000) {
        this.coldLog('[b6047] 最近读数 ' + recentRssi + 'dBm < 建连阈值 '
          + this.cfg.minConnectRssi + ' → 本次连接超时压到 2.5 秒');
      }
      // 【b6048】信号 ≥ -70 说明人就站在车边、车醒着 → 催醒阶梯给短等待
      const strongSignal = recentRssi >= Rssi.AT_CAR;
      const conn = s.connect(this.carMac, this.keyData, this.devKey, this.sessionCfg,
        connTmo, strongSignal);
      await Promise.race([
        conn,
        new Promise<void>((_, rej) => {
          // 【2026-10-25 13:1x 现场，重要】这条超时原来 2.2 秒，但它覆盖的是
          // "GATT 连接 + 握手应答"两段。13:13:39 日志显示：已经 connected、
          // 握手体 84 字节已经发出，只是车端 2.2 秒内没回 ack
          // → 我们把刚建好的链路掐掉重连 → 车端被反复掐链 → 订阅通知 2900099。
          // 连接本身通常 <500ms，握手应答实测 1~6 秒，所以放到 8 秒。
          // 【2026-10-25 18:5x】但车端地址会变：旧地址根本没在广播，连它只会干等。
          // 所以只有"15 分钟内成功过"的地址才给 8 秒，其余给 2.5 秒尽快跳车。
          // 【b5812】人在车边（geoNear/atCar）就给足 8 秒：实测 14:21 三次直连都在 2500ms 超时，
          // 第三次才握手成功（14:21:19 连上、14:21:21 握手字段到达）→ 白等 10 秒。
          // 【b6104】只要近期（2 分钟）扫到过车，就给足 8 秒 —— 之前这里看 GPS，
          //   定位漂移让人被判"远"，连接超时被压到 2.5 秒，握手应答本来就 1~6 秒，
          //   等于每次都掐在半路。位置不参与这个决定。
          const tmoClick = (this.isFreshMac(this.carMac) || this.nearBy() || this.atCar
            || this.recentScanRssi(2 * 60 * 1000) !== 0) ? 8000 : 2500;
          setTimeout(() => rej(new Error('直连超时 ' + tmoClick + 'ms（连接或握手应答没回来）')), tmoClick);
        }),
        new Promise<void>((_, rej) => {
          // 并行扫描一旦发现更合适的地址就由它打断（见上面的 scan().then）
          this.abortDirect = () => rej(new Error('并行扫描发现更合适的车端地址，主动切换'));
        })
      ]);
      this.coldLog('直连 + 握手完成');
      this.saveMacOk(this.carMac);
      this.rememberMac(this.carMac, this.rssi);
      this.rssiHist = [];
      this.lowTicks = 0;
      this.attempt = 0;
      this.setState('armed', '握手完成(直连),车端已识别本机 —— 现在靠近即可解锁');
      this.challengeRetry = 0;   // 握手成功 → 清零快速重连计数
      this.directFailStreak = 0;   // 【连接重试】连上了 → 失败计数清零
      this.weakDropAt = 0;         // 连上了 → 迟滞打点清零
      this.startKeepScan();
      if (this.advertiseOn) {
        NetaBle.startAdvertise((m: string) => this.sink('log', m));
      }
      this.schedule(isNear(this.rssi, this.cfg) ? 1000 : this.cfg.armedPollMs);
    } catch (e) {
      const em = (e as Error).message;
      this.coldLog('直连失败（改扫描兜底）: ' + em);
      // 【b5826】车端不推挑战码 = 车在休眠（12:52 车机取证 mWakefulness=Asleep / BT OFF）。
      // 这种情况不能 1 秒一锤：今天 10~12 点锤了 1479 次，全白费还可能让车端限流我们。
      //   → 单次超时：冷却 60 秒
      //   → 连续 3 次超时：冷却 5 分钟，提示车主按一下钥匙/拉门把手唤醒车
      if (em.indexOf('未推挑战码') >= 0) {
        this.chTimeoutStreak += 1;
        this.directFailStreak = 0;
        s.disconnect();
        // 【b5829】同上的清理：否则 60 秒冷却期间 state 仍是 connecting，走近也踢不动
        this.session = null;
        this.abortDirect = null;
        this.linkBusy = false;
        this.setState('scanning', '车端没应答，稍后重试');
        // 【b5829】冷却按「人在不在车边」分级：原来一律 60 秒 / 5 分钟，人已经走到车门前
        // 还要干等，体验比前天版本差很多（那时失败只等 6 秒就重试）。
        // 【2026-11-27 铁律：一切围绕最快连上】车边判定加上 BLE 实测信号：
        // 13:51 的日志里人在车上（-52dBm），但 lastDistM（GPS）>30m，被判成"远"→ 白等 12 秒。
        const rssiNear = this.lastSeenRssi >= Rssi.AT_CAR && (Date.now() - this.seenRssiAt < 60000);
        const nearMove = this.walking || this.atCar || this.nearBy() || this.lastDistM <= 30 || rssiNear;
        if (this.chTimeoutStreak >= 3) {
          this.chTimeoutStreak = 0;
          const cd = nearMove ? 10000 : 90000;
          this.sink('warn', '[休眠] 连续 3 次车端不推挑战码 → 冷却 ' + Math.round(cd / 1000) + ' 秒');
          this.setState('scanning', '车可能在休眠，' + Math.round(cd / 1000) + ' 秒后再试');
          this.schedule(cd);
        } else if (this.chTimeoutStreak === 1) {
          // 【b6039】这一支不再看 GPS/走动：能走到"等挑战码"这一步，说明 GATT 已经连上车（物理上就在旁边），
          // 这就是最硬的"人在车边"证据。14:00 的日志里 GPS 还没定位到（14:00:44 才拿到定位），
          // 于是 nearMove=false → 又白等 12 秒。
          // 【b6038】第一次"车端不推挑战码"多半是我们这次连接刚把车机 BLE 唤醒（实测：失败后 13 秒
          // 再连，挑战码 0.5 秒就推）。既然已经唤醒了，就 1.2 秒后立刻重连一次，别再白等 3~12 秒。
          this.forceDirectNext = true;   // 【b6041】重连别再等一轮扫描，记住的地址刚刚连通过
          this.coldLog('[b6038] 车端没推挑战码（第 1 次）→ 0.4 秒后立刻重连（这次连接已把车机唤醒）');
          this.setState('scanning', '车端刚被唤醒，马上重试');
          // 【b6042】1200 → 400ms：链路刚通过、地址刚验证，没必要隔 1.2 秒才试
          this.schedule(400);
        } else {
          const cd = nearMove ? 3000 : 12000;
          this.coldLog('[b5826] 车端不推挑战码（第 ' + this.chTimeoutStreak + ' 次）→ 冷却 '
            + Math.round(cd / 1000) + ' 秒' + (nearMove ? '（人在车边/在走动，尽快重试）' : ''));
          this.schedule(cd);
        }
        return;
      }
      // 【连接重试】连续 2 次直连失败 → 这个地址已经不可信（RPA 轮换/车端换了地址），
      // 作废它并退出「车边」快速通道，逼下一轮老实扫一轮广播拿当前地址。
      this.directFailStreak += 1;
      // 【b5825】官方做法：GATT 报 133（车端蓝牙栈忙/地址刚轮换）时不立刻放弃，
      // 而是 1 秒后重连，最多 3 次。我们现在失败一次就要等 6 秒超时再退回扫描，
      // 单次失败代价 6s；改成 1 秒重试后，抖动能在一秒内救回来。
      // 蓝牙被用户关掉时，1 秒重试没有任何意义（还会刷 ~80 行/分钟日志）→ 冷静 60 秒
      if (this.bleIsOff(em)) {
        if (Date.now() - this.lastBleOffLogAt > 5 * 60 * 1000) {
          this.lastBleOffLogAt = Date.now();
          this.coldLog('[ble] 蓝牙已关闭 → 暂停连接尝试，60 秒后再探（不再每秒重试）');
        }
        s.disconnect();
        this.session = null;
        this.abortDirect = null;
        this.linkBusy = false;
        this.directFailStreak = 0;
        this.setState('backoff', '蓝牙未开启，暂停 60 秒');
        this.schedule(60000);
        return;
      }
      // 【b6047】并行扫描同一时刻 0 个设备 → 车不在近场广播范围，重试同一地址只会再等一个超时。
      //   2026-11-28 10:14 实证：直连失败 4 次共白等 25 秒，同期并行扫描全程 0 个设备。
      // 【b6105】原来是「并行扫描 0 个设备」，可 09:42 那轮扫到 1 个无关设备（-101dBm 的
      //   SMP4392）就骗过了这条，于是同一地址连试 4 次、每次干等 6 秒，26 秒没了。
      //   判据改成「一个车端候选都没有」。
      const seenCar = pickTarget(this.filterBad(this.coldScanResult), this.cfg) !== null;
      if (this.directFailStreak === 1 && !seenCar) {
        this.setAtCar(false);
        this.fastPauseUntil = Date.now() + 60000;
        this.coldLog('[b6047] 第 1 次直连失败 + 并行扫描 ' + this.coldScanResult.length
          + ' 个设备（车端候选 0 个）→ 立刻「只扫描」60 秒（不再空试 3 次）');
        this.directFailStreak = 0;
        s.disconnect();
        this.session = null;
        this.abortDirect = null;
        this.linkBusy = false;
        this.setState('scanning', '车没在广播，先扫描…');
        this.schedule(this.gap((this.nearBy() || this.walking) ? this.cfg.nearScanGapMs : this.idleGap()));
        return;
      }
      const retryTrusted = this.carMac.length > 0
        && (!AutoUnlockEngine.isRandomAddr(this.carMac) || Date.now() - this.lastTargetAt < 30000);
      if (this.directFailStreak <= 3 && retryTrusted) {
        this.coldLog('[b5825] 第 ' + this.directFailStreak + ' 次连接失败（' + em
          + '）→ 1 秒后重试同一地址');
        // 【b5829】★ 回归修复：原来直接 return，没清 session / 没改 state，于是
        //   state 卡在 'connecting'、session 还指着断掉的链路
        //   → 之后每次 kick（定位接近/亮屏/走动）都被「已连接或正在连接，不打断」挡掉
        //   → 人走到车边 39 分钟一次都没重连。实测 14:47~15:26 距车 0~12 米、零连接尝试。
        s.disconnect();
        this.session = null;
        this.abortDirect = null;
        this.linkBusy = false;
        this.setState('scanning', '连接失败，0.4 秒后重试…');
        // 【b6078】1 秒 → 0.4 秒：同址重连实测 0.5 秒内就能拿挑战码，等满 1 秒是白等
        this.schedule(400);
        return;
      }
      if (this.directFailStreak >= 4) {
        const randomAddr = AutoUnlockEngine.isRandomAddr(this.carMac);
        if (randomAddr) {
          this.coldLog('[b5824] 地址 ' + this.carMac + ' 是临时地址且连续 '
            + this.directFailStreak + ' 次连不上 → 作废，改扫描找当前地址');
          this.carMac = '';
        } else {
          this.coldLog('[b5824] 地址 ' + this.carMac + ' 连续 ' + this.directFailStreak
            + ' 次连不上 → 先扫一轮确认车在不在');
        }
        this.setAtCar(false);
        // 【b6044】把「先扫一轮」变成真的：60 秒内不走 [fast] 直连（扫到车会立刻解除）。
        // 只有连续 4 次失败才进来，正常走近/连上的路径一次都不会被这条挡住。
        this.fastPauseUntil = Date.now() + 60000;
        this.coldLog('[b6044] 连续直连失败 → 60 秒只扫描（等车的广播/更强的读数）');
        this.directFailStreak = 0;
      }
      s.disconnect();
      // 【2026-10-25 15:5x】如果这条连接已经被更新的连接取代（session 不是它了），
      // 它的失败不该把状态改回"扫描中" —— 否则会出现"已连上又跳回连接中"的抖动。
      if (this.session !== s && this.session !== null) {
        this.coldLog('（这是旧连接的失败，忽略，状态保持）');
        return;
      }
      this.session = null;
      if (this.noteCarReject(em)) {
        this.setState('backoff', '车端拒接（Remote device has an error）→ 冷却 10 分钟');
        this.sink('warn', '[cooldown] 车端拒接：暂停扫描/连接 10 分钟（反复掐链会让车端把我们记住）');
        this.schedule(10 * 60 * 1000);
        return;
      }
      // 【2026-10-25 13:0x】并行扫描若已经抓到车，直接用它连，不再白等一整轮
      const cached = pickTarget(this.filterBad(this.coldScanResult), this.cfg);
      if (cached !== null && cached.deviceId.toUpperCase() !== this.carMac.toUpperCase()) {
        this.coldLog('直连失败但并行扫描已抓到车 ' + cached.deviceId + '（' + cached.rssi
          + 'dBm）→ 立刻连接，省一轮扫描');
        this.coldScanResult = [];
        this.linkBusy = false;
        await this.attemptConnect(cached);
        return;
      }
      this.setState('scanning', '直连没成功，改扫描找车');
      // 【2026-10-25 13:1x】超时多半是"链路已建立但握手应答慢"：这时立刻重连
      // 只会让车端看到反复掐链（2900099/2901003）。给 3 秒喘息再重试。
      const m2 = (e as Error).message;
      this.schedule(this.walking ? this.gap(250) : (m2.indexOf('超时') >= 0 ? 3000 : TICK_MIN_MS));
    } finally {
      this.abortDirect = null;
      this.linkBusy = false;
    }
  }

  private async attemptConnect(dev: DeviceLike): Promise<void> {
    if (this.keyData === null || this.devKey === null || this.sessionCfg === null) {
      this.setState('error', '缺少钥匙或会话配置,无法自动解锁');
      this.running = false;
      return;
    }
    if (this.linkBusy) {
      this.sink('log', '[连接] 已有连接动作在进行，本次跳过（防双连）');
      return;
    }
    this.linkBusy = true;
    this.acquireTaskForLink('连接前');
    this.setState('connecting', '连接 ' + displayName(dev) + '…');
    const s = new NetaSession();
    s.wakeGate = () => this.shouldWakeCar();   // 【b5827】休眠深度催醒闸门
    s.setLog((m: string) => this.sink('log', m));
    // 【2026-10-26 11:2x 现场】这一条漏接了：扫描后连接（attemptConnect）的会话
    // 没有 onBleLock，于是车端 cat8/cat9 锁态推送全被丢掉。
    // 昨天 14:52 那次能显示「车端确认：已闭锁」，是因为走的直连（directConnect）；
    // 今天所有连接都走扫描，纯蓝牙锁态一次都没生效。
    s.onBleLock = (open: boolean, cat: number) => {
      this.carLocked = !open;
      this.carLockTs = Date.now();
      if (open) {
        this.markUnlockDone('车端 cat8 已解锁');
      }
      if (this.onBleLock !== null) {
        this.onBleLock(open, cat);
      }
    };
    s.onCarStatus = (summary: string) => {
      if (this.onCarStatus !== null) {
        this.onCarStatus(summary);
      }
    };
    s.onVeStatus = (st: BleVeStatus) => {
      this.lastRxAt = Date.now();
      if (this.onVeStatus !== null) {
        this.onVeStatus(st);
      }
    };
    this.session = s;
    try {
      await s.connect(dev.deviceId, this.keyData, this.devKey, this.sessionCfg);
      // 注意：握手成功 ≠ 获得授权。attempt 不在这里清零，否则秒断后会一直以 0.1s 猛连。
      this.lowTicks = 0;
      // 连上就以真实地址为准（存下来的可能是旧/随机地址，会让下次冷启动白等）
      if (dev.deviceId !== this.carMac) {
        this.carMac = dev.deviceId;
        if (this.onTargetSeen !== null) {
          this.onTargetSeen(dev.deviceId);
        }
        this.sink('log', '[scan] 更新车辆 MAC：' + dev.deviceId);
      }
      // 【2026-10-25 18:5x】扫描路径连成功也要记账：车端地址轮换后，
      // 下次打开 App 才能优先用这个"刚刚成功过"的地址（给足 8 秒超时）。
      this.saveMacOk(dev.deviceId);
      this.rememberMac(dev.deviceId, dev.rssi);
      this.svcRetry = 0;
      this.rssiHist = [];
      this.setState('armed', '握手完成,车端已识别本机 —— 现在靠近即可解锁');
      // 【2026-10-23 00:45】官方 App 的 HCI 里全程都有 LE_Set_Scan_ENABLE（186 次），
      // 也就是它一直扫着；我们连上就停扫。如果车端靠"手机在扫我"测距离，停扫=消失。
      this.startKeepScan();
      // 同时以最大广播功率"刷存在感"（鸿蒙只在广播侧给了 TX 功率）
      if (this.advertiseOn) {
        NetaBle.startAdvertise((m: string) => this.sink('log', m));
      }
      // 靠得近时加密采样（1s），远离时省电（armedPollMs）
    this.schedule(isNear(this.rssi, this.cfg) ? 1000 : this.cfg.armedPollMs);
    } catch (e) {
      const em2 = (e as Error).message;
      this.sink('warn', '连接/握手失败:' + em2);
      // 【2026-10-26 19:2x】车端拒绝握手（status_code=13）连续 3 次 → 上报，让界面回滚钥匙
      if (em2.indexOf('status_code=13') >= 0) {
        this.reject13 = this.reject13 + 1;
        if (this.reject13 === 3 && this.onKeyRejected !== null) {
          this.onKeyRejected('车端连续 3 次拒绝握手 status_code=13');
        }
      } else {
        this.reject13 = 0;
      }
      s.disconnect();
      this.session = null;
      // 【2026-11-01 16:1x】连上却没有 FFF1/FFF2 = 连错了同名设备：
      //   拉黑它、立刻重扫（不进 10 分钟冷却），否则界面会一直卡"搜索中"
      if (em2.indexOf('FFF1/FFF2') >= 0) {
        // 【b6052】弱信号下服务发现常常只回来一部分服务（-102dBm 时实测连上却看不到 FFF1/FFF2），
        //   2026-11-28 11:16:25 就把本车真地址 AA:BB:CC:DD:EE:FF 误拉黑了。
        //   判据：最近读数 >= 建连阈值（-88）才认为「设备真不是车端」；弱信号只记一笔，不拉黑。
        const rr2 = this.recentScanRssi(2 * 60 * 1000);
        if (rr2 !== 0 && rr2 < this.cfg.minConnectRssi) {
          this.sink('log', '[b6052] ' + this.carMac + ' 连上但看不到 FFF1/FFF2，最近读数 ' + rr2
            + 'dBm < 建连阈值 ' + this.cfg.minConnectRssi + ' → 判为弱信号服务发现不全，不拉黑');
        } else {
          const blacked = this.addBadMac(this.carMac);
          this.sink('log', '[scan] ' + this.carMac + ' 连上但没有 FFF1/FFF2 → '
            + (blacked ? '已拉黑，立刻重扫' : '被保护规则拦下，未拉黑（继续观察）'));
        }
        this.schedule(1500);
        return;
      }
      // 【2026-10-25 13:4x】订阅类失败（2900099/2901003）：车端链路残留我们这边的旧连接。
      // 连错 3 次就彻底复位一次并冷却 3 分钟，别每 18 秒敲一次把车端惹毛。
      if (em2.indexOf('订阅') >= 0) {
        this.subFailCount++;
        if (this.subFailCount >= 3) {
          this.sink('warn', '[cooldown] 订阅连续失败 ' + this.subFailCount + ' 次 → 复位链路 + 冷却 3 分钟');
          this.subFailCount = 0;
          this.resetLink('订阅连续失败');
          this.schedule(3 * 60 * 1000);   // 复位后再等 3 分钟，别立刻撞上去
          return;
        }
      } else {
        this.subFailCount = 0;
      }
      if (this.noteCarReject(em2)) {
        this.setState('backoff', '车端拒接 → 冷却 10 分钟');
        this.sink('warn', '[cooldown] 车端拒接：暂停扫描/连接 10 分钟');
        this.schedule(10 * 60 * 1000);
        return;
      }
      // 【b6094】链路已建好、只是服务列表慢半拍（车端低功耗态）：断掉重连要重新排队，
      //   原地隔 2 秒直连一次往往就成。12-07 10:36~10:37 一串「发现服务超时」被
      //   16s/32s/60s 退避拖成 4 分钟，人在车边开不了门。
      if (em2.indexOf('发现服务超时') >= 0 && this.svcRetry < 3) {
        this.svcRetry++;
        this.setState('backoff', '服务发现超时 → ' + this.svcRetry + ' 次快速重连');
        this.schedule(2000);
        return;
      }
      if (em2.indexOf('发现服务超时') < 0) {
        this.svcRetry = 0;
      }
      // 【2026-10-28 11:3x】★ 真正的连接/握手失败是在这个 catch 里（我的快速重连接口
      // 之前加到了外层 catch，那里根本收不到 → 日志里还是「退避 4s 后重试」）。
      // 挑战码没到是可立即重试的失败：车端首次 GATT 连接后唤醒较慢，隔 1~2 秒再连就有。
      if (em2.indexOf('未推挑战码') >= 0 && this.challengeRetry < 2) {
        this.challengeRetry++;
        this.setState('backoff', '挑战码未到 → ' + this.challengeRetry + ' 次快速重连');
        this.sink('log', '[link] 挑战码缺失，800ms 后快速重连（第 ' + this.challengeRetry + ' 次）');
        this.schedule(800);
        return;
      }
      this.challengeRetry = 0;
      // 走动中连接失败不退避：失败多半是还远/信号弱，4/8/16 秒退避会把整段接近过程睡掉
      // （12-26 16:11:46 人走到门口，16 秒退避被系统拖到 29 秒，到门前才开始从零建链）。
      // 直接回全速扫描；弱信号不重复试连仍由扫描路径的「1 分钟内不重复试连」把关。
      if (this.walking) {
        this.attempt = 0;
        this.setState('scanning', '走动中连接失败 → 立刻回扫描');
        this.schedule(this.gap(250));
        return;
      }
      this.attempt++;
      const wait = backoffMs(this.attempt, this.cfg.maxBackoffMs);
      this.setState('backoff', '退避 ' + Math.round(wait / 1000) + 's 后重试(第 ' + this.attempt + ' 次)');
      this.schedule(wait);
    } finally {
      this.linkBusy = false;
    }
  }

  /** armed 状态下的心跳:采样 RSSI,掉线则回到扫描 */
  /**
   * 延长"保护期"：这段时间内即使 RSSI 一直偏弱也不主动断开。
   * 场景：刚解锁、人站在门边还没开门 —— 断链会让车端立刻重锁，
   * 而车端重锁后再靠近它不会自己开（用户必须走开再回来）。
   */
  extendPresence(ms: number): void {
    if (ms <= 0) {
      return;
    }
    this.presenceUntil = Date.now() + ms;
  }


  private async doPoll(): Promise<void> {
    if (this.session === null || this.session.linkState === 'disconnected') {
      this.sessionWasAuthorized = this.session !== null && this.session.authorized;   // 仅用于日志
      // 被车端掐链：统计次数，短时间内反复被掐就强制冷却
      if (this.noteKick('会话断开')) {
        return;
      }
      this.sink('warn', '会话已断开,回到扫描' + (this.sessionWasAuthorized ? '(车端已授权过)' : ''));
      if (this.session !== null) {
        this.session.disconnect();
        this.session = null;
      }
      this.attempt++;
      // 【2026-10-22】握手完成后掉线是"功亏一篑"，前 3 次不再等 8/16 秒，800ms 就重连
      // 2026-10-22：第一次掉线立刻重连（车端会话刚断时窗口很短），之后逐步放宽
      // 2026-10-22：车端授权后的断开是「车开完就断」的正常行为，别猛敲模块；
      // 只有握手都没成功时才用 0.1s 抢窗口。
      // 【A/B 回退】早期版本不看授权状态，掉线即快速重连
      const wait = this.attempt === 1 ? 100 : (this.attempt <= 3 ? 800 * (this.attempt - 1) : backoffMs(this.attempt, this.cfg.maxBackoffMs));
      this.setState('backoff', '掉线,退避重连(第 ' + this.attempt + ' 次,' + Math.round(wait / 1000 * 10) / 10 + 's)');
      this.schedule(wait);
      return;
    }
    try {
      const v = await this.session.rssi();
      // 【b6106】-99/-100/-127 是「这次读不到」的哨兵值（readRemoteRssi 失败/车端没回包），
      //   不是真的信号弱。之前拿它当真：near=false + v<=-85 → 云控上锁；车锁上 → 又解锁 → 反复开关。
      //   现在无效读数直接跳过这一拍的所有判定，保留上一次有效值。
      if (v <= -99) {
        this.rssiSkips++;
        if (this.rssiSkips % 20 === 1) {
          this.coldLog('[b6106] RSSI 读数无效（' + v + '）→ 本拍不判定，沿用上次有效值 '
            + (this.rssi < 0 ? String(this.rssi) : '无') + 'dBm');
        }
        this.schedule(this.gap(this.cfg.armedPollMs));
        return;
      }
      this.rssiSkips = 0;
      this.rssi = v;
      if (v >= this.unlockSendRssi) {
        this.strongAt = Date.now();
      }
      if (v < this.cfg.holdRssi) {
        this.lowTicks++;
        this.sink('rssi', '信号偏弱 ' + v + 'dBm(' + this.lowTicks + '/' + this.cfg.holdTicks + '，阈值 ' + this.cfg.holdRssi + ')');
        if (this.lowTicks >= this.cfg.holdTicks) {
          // 连续多拍都弱才算"真的离开车边"（单拍抖动不算，避免来回解锁）
          if (!this.awaySinceUnlock) {
            this.awaySinceUnlock = true;
            this.coldLog('[away] 连续 ' + this.lowTicks + ' 拍低于 ' + this.cfg.holdRssi
              + 'dBm（当前 ' + v + '）→ 记为已离开车边');
          }
          if (this.presenceUntil > Date.now()) {
            this.sink('rssi', '保护期内不主动断开（还剩 ' + Math.ceil((this.presenceUntil - Date.now())/1000) + ' 秒）');
          } else {
            this.session.disconnect();
            this.session = null;
            this.lowTicks = 0;
            // 【2026-10-25 10:5x】现场：4 米处只有 -84/-97dBm，说明连的是车端弱的那一侧模块。
            // 断开后先换另一个已知地址试一次，别傻等扫描。
            if (this.tryNextMacOnWeak()) {
              this.setState('connecting', '信号太弱,换地址重连');
              return;
            }
            this.weakDropAt = Date.now();   // 迟滞起点：弱断后一段时间内不抢跑
            // 【b6051】连上不到 1 分钟就被弱信号断开 → 记一次抖动；连续 2 次冷却 5 分钟
            const heldMs = this.state === 'armed' ? Date.now() - this.since : 0;
            if (heldMs > 0 && heldMs < 60000) {
              this.weakFlapStreak += 1;
            } else {
              this.weakFlapStreak = 0;
            }
            if (this.weakFlapStreak >= 2) {
              // 【b6076】人不在车边才给 5 分钟；人在车边只压 30 秒，别让人在车旁干等
              const cdMs = this.atCar ? 30000 : 300000;
              this.weakFlapUntil = Date.now() + cdMs;
              this.coldLog('[b6051] 连续 ' + this.weakFlapStreak
                + ' 次「连上不到 1 分钟就被弱信号断开」（信号在保持阈值 '
                + this.cfg.holdRssi + ' 附近抖动）→ 冷却 ' + Math.round(cdMs / 1000)
                + ' 秒再试，扫到 ≥ ' + this.cfg.minConnectRssi + 'dBm 立刻恢复');
              this.weakFlapStreak = 0;
            }
            this.setState('scanning', '已远离,恢复扫描');
            this.schedule(this.cfg.scanGapMs);
            return;
          }
        }
      } else {
        this.lowTicks = 0;
        const near = isNear(v, this.cfg);
        const nowMs = Date.now();
        // 【2026-10-22 22:47 关键发现】官方 App 离线开锁时 BLE 上并不发解锁指令
        // （三次抓包+一次真实离线开锁，只有 开通知/握手/车况查询），车是「看到授权钥匙在新连接上」自己开的。
        // 而官方 App 的会话一直在掉线重连（抓包见 94 次 LE_Create_Conn、DISC reason=62/8）；
        // 我们的会话一挂就挂着不动 ⇒ 走到车边也不产生新的连接事件 ⇒ 车不解锁。
        // 对策：靠近时每 9 秒主动断一次再立刻重连，制造一次「钥匙上台」。
        // 【2026-10-23 06:15】关掉 churn：这个"每 9 秒断开重连"是 22:46 的假设，从未被证据支持，
        // 而且很可能破坏车端需要的"连续在场"判定（06:01-06:13 站车边 12 分钟、刷新到第 7 次仍未开）。
        // 改由开关控制，默认关闭。
        if (this.churnOn && near && nowMs - this.lastChurn > 8000) {
          this.lastChurn = nowMs;
          this.churnCount++;
          this.sink('log', '近距离刷新连接（第 ' + this.churnCount + ' 次）RSSI=' + v);
          this.session.disconnect();
          this.session = null;
          this.attempt = 0;
          this.wasNear = true;
          this.setState('scanning', '刷新连接');
          this.schedule(200);
          return;
        }
        // 【2026-10-22 22:57 回退】之前给蓝牙留 36 秒机会，导致用户体感「车打不开了」。
        // 改回：靠近立刻云控解锁（保证一定能开），刷新连接继续并行跑（可能额外触发车端自己解锁）。
        if (near && !this.cloudOpened && !this.bleOnly && nowMs > this.cloudCooldownUntil && this.cloudUnlockFn !== null) {
          this.cloudOpened = true;
          this.sink('log', '靠近车辆（' + v + 'dBm），云控解锁');
          this.cloudUnlockFn().catch((e: Error) => this.sink('warn', '云控解锁失败:' + e.message));
        } else if (!near && v <= Rssi.FADING && this.cloudOpened && !this.bleOnly && this.cloudLockFn !== null) {
          this.cloudOpened = false;
          this.cloudCooldownUntil = nowMs + 60000;
          this.sink('log', '已远离（' + v + 'dBm），云控上锁');
          this.cloudLockFn().catch((e: Error) => this.sink('warn', '云控上锁失败:' + e.message));
        }
        // 【b6077】站车前罚站：车端钥匙模块是定时采样，采样窗口没撞上就只能干等。
        //   16:19 实测握手完成时读数 -97dBm（连上却在 -100 附近跳），near 判据(-70)永远不成立，
        //   云端又被 bleOnly 关掉，于是只剩"等车端采样"这一条路。改为主动发近场解锁帧
        //   （和界面手动开锁同一条帧，2026-10-26 空口实测过），条件全部来自车端真值：
        //     定位在车边 atCar + 链路已握手 + 车端在 120 秒内明确推过"已闭锁"。
        //   车端受理后会推锁态 cat8 → carLocked=false → 本次到达不再发；失败最多补 3 次。
        if (this.carLocked) {
          this.tryAutoUnlock('b6077');
        } else if (this.doorCheckArmed) {
          // 【开门即检】没拿到锁态（不在线/未知）时也走一次解锁判断，不依赖强信号或从远到近
          this.tryAutoUnlock('开门即检');
        } else if (this.atCar && this.session !== null
          && this.carLockTs > 0 && nowMs - this.carLockTs < 120000) {
          // 【b6087】必须「确实拿到过 120 秒内的锁态=已解锁」才算已解锁。
          //   原来只要 atCar + 有会话、carLocked 还是默认 false（锁态根本没取到）就置
          //   「本次到达已解锁」→ 之后锁态真值推来是「已闭锁」，tryAutoUnlock 第一行就 return，
          //   一帧都不发。11:29 现场 + 12:26 启动即置位，都是这一行造成的。
          this.markUnlockDone('车端锁态=已解锁');
        }
        if (near !== this.wasNear) {
          this.wasNear = near;
          this.sink('rssi', near ? ('已靠近车辆 ' + v + 'dBm') : ('已离开车边 ' + v + 'dBm'));
        } else {
          this.sink('rssi', '信号 ' + v + 'dBm' + (near ? '(在车边)' : ''));
        }
      }
    } catch (e) {
      this.sink('log', '[rssi] 读 RSSI 偶发失败（忽略）:' + (e as Error).message);
    }
    this.schedule(this.gap(this.cfg.armedPollMs));
  }
}
