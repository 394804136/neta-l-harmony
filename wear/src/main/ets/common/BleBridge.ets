import { deviceInfo } from '@kit.BasicServicesKit';
import { AutoUnlockEngine, AutoUnlockStatus } from '../corelib/AutoUnlock';
import { defaultConfig, AutoUnlockConfig } from '../corelib/UnlockPolicy';
import { KeyData, parseKeyData } from '../corelib/KeyData';
import { DeviceKey } from '../corelib/Key';
import { SessionConfig } from '../corelib/Session';
import { BleVeStatus } from '../corelib/VeStatus';
import { Store } from '../corelib/Store';
import { b64decode, b64encode } from '../corelib/Hex';
import { WatchKeeper } from './WatchKeeper';
import { WearCfg } from './WearCfg';
import { NetaBle } from '../corelib/Ble';
import { common } from '@kit.AbilityKit';
import { fetchPhoneLink, PhoneLink } from './CarApi';
import { hilog } from '@kit.PerformanceAnalysisKit';

/**
 * 手表端蓝牙桥：直连车端钥匙模块，和手机用同一套协议/同一把钥匙。
 * 手表不参与云端签发，钥匙必须先从手机导入（Store.keyData）。
 */
export class BleBridge {
  private eng: AutoUnlockEngine | null = null;
  private ctx: common.UIAbilityContext | null = null;
  private phoneLinked: boolean = false;
  private phoneTimer: number = -1;
  private keeper: WatchKeeper | null = null;

  /** 手机是否已经连着车（从 NAS 读，手机连上/断开都会上报） */
  private pollPhone(): void {
    fetchPhoneLink().then((pl: PhoneLink) => {
      const on: boolean = pl.on;
      if (on !== this.phoneLinked) {
        this.phoneLinked = on;
        this.onLog(on ? '[让位] 手机已连上车 → 手表只扫描' : '[让位] 手机断开 → 手表恢复自主连接');
      }
      if (pl.rssi < 0 && pl.rssi > -99) {
        this.onPhoneRssi(pl.rssi, pl.ts);
      }
    }).catch((e: Error) => {
      // 网络抖动忽略，保持上一次判断
    });
  }

  /** 手表熄屏后系统会挂起进程；长时任务把它保住，扫描才不会被掐 */
  setContext(ctx: common.UIAbilityContext): void {
    this.ctx = ctx;
  }
  onLog: (m: string) => void = (m: string) => {};
  onState: (s: string, rssi: number) => void = (s: string, r: number) => {};
  /** 车端蓝牙车况（含车自己报的位置） */
  onCar: (v: BleVeStatus) => void = (v: BleVeStatus) => {};
  /** 手机侧量到的连接 RSSI（让位时手表拿不到好读数，用手机的） */
  onPhoneRssi: (rssi: number, ts: number) => void = (rssi: number, ts: number) => {};
  private rssiTimer: number = 0;
  private wantRssiWatch: boolean = false;


  hasKey(): boolean {
    return Store.str('keyData', '').length > 0;
  }

  isRunning(): boolean {
    return this.eng !== null;
  }

  private async deviceKey(): Promise<DeviceKey> {
    const savedPri = Store.str('devicePriDer', '');
    const savedPub = Store.str('devicePubDer', '');
    if (savedPri.length > 0 && savedPub.length > 0) {
      const priRaw = b64decode(savedPri);
      const pubRaw = b64decode(savedPub);
      try {
        return await DeviceKey.loadPair(priRaw, pubRaw);
      } catch (e) {
        // 成对恢复失败就退回「只给私钥、公钥由私钥推出」
      }
      try {
        return await DeviceKey.load(priRaw);
      } catch (e) {
        // 都失败继续走新建
      }
    }
    const fresh = await DeviceKey.generate();
    Store.setStr('devicePriDer', b64encode(fresh.priDer));
    Store.setStr('devicePubDer', b64encode(fresh.pubDer));
    this.onLog('[key] 手表新建设备身份密钥');
    return fresh;
  }

  /** 返回空串=已启动；否则是失败原因 */
  async start(): Promise<string> {
    if (this.eng !== null) {
      return '';
    }
    const raw = Store.str('keyData', '');
    if (raw.length === 0) {
      return '手表上还没有钥匙，需要先从手机导入';
    }
    let kd: KeyData;
    try {
      kd = parseKeyData(raw);
    } catch (e) {
      return '钥匙解析失败：' + (e as Error).message;
    }
    const k = await this.deviceKey();
    const cfg: SessionConfig = {
      keyAlias: Store.str('phone', '') + Store.str('deviceId', ''),
      userName: Store.str('phone', ''),
      deviceId: Store.str('deviceId', ''),
      deviceModel: deviceInfo.productModel,
      seid: kd.seid
    };
    // 手表的 ble.startBLEScan([], opts) 直接报 401 Invalid parameter，
    // 过滤扫描（svc+opts）反而能正常工作，所以这里不要改写法。
    NetaBle.forceNoFilter = false;
    const ac: AutoUnlockConfig = defaultConfig();
    // 服务器上的 /wear/cfg.json 优先：手表换包要连电脑，能调的就不该锁在包里
    try {
      const n = await WearCfg.apply(ac);
      if (n > 0) {
        this.onLog('[cfg] 已同步 ' + n + ' 项（连接阈值 ' + ac.minConnectRssi + '/近场 ' + ac.nearRssi + '）');
      }
    } catch (e) {
      this.onLog('[cfg] 拉取失败，用包内默认值');
    }
    WearCfg.newerVersion().then((v: string) => {
      if (v.length > 0) {
        this.onLog('[upd] 手表有新版本 ' + v + '，回家里连电脑再装');
      }
    }).catch((e: Error) => {
      // 拿不到版本号不影响用车
    });
    const bridge: BleBridge = this;
    const eng = new AutoUnlockEngine((t: string, m: string) => {
      if (t === 'state' || t === 'rssi') {
        bridge.emitStatus();
      } else {
        bridge.onLog(m);
      }
    });
    if (this.ctx !== null) {
      // 复用同一个 keeper：每次 start 都 new 一个的话，同一时刻会重复申请长时任务，
      // 系统会回一串「already applied」的 9800005，把真失败盖掉
      if (this.keeper === null) {
        this.keeper = new WatchKeeper(this.ctx);
        this.keeper.onLog = (m: string) => {
          this.onLog(m);
        };
      }
      const keeper: WatchKeeper = this.keeper;
      eng.setKeeper(keeper);
      keeper.begin(true).then((ok: boolean) => {
        hilog.info(0x0000, 'netaWear', 'KEEP result=%{public}s', String(ok));
        keeper.startGeoProbe();
      }).catch((e: Error) => {
        hilog.error(0x0000, 'netaWear', 'KEEP err %{public}s', e.message);
      });
    }
    this.eng = eng;
    // 每 2 秒把「当前状态 + 车信号」推给页面：扫描态下也要有 dBm 才能看靠近/远离
    if (this.rssiTimer !== 0) {
      clearInterval(this.rssiTimer);
    }
    this.rssiTimer = setInterval(() => this.emitStatus(), 2000);

    // 车况帧里的车辆位置：手表近场时直接拿它当停车点，不再依赖手机上报
    eng.onVeStatus = (v: BleVeStatus) => {
      this.onCar(v);
    };
    eng.phoneBusy = () => this.phoneLinked;
    this.pollPhone();
    if (this.phoneTimer < 0) {
      this.phoneTimer = setInterval(() => {
        this.pollPhone();
      }, 15000) as number;
    }
    const err = await eng.start(kd, k, cfg);
    if (err.length > 0 && err.indexOf('已在运行') < 0) {
      this.eng = null;
      return err;
    }
    return '';
  }

  stop(reason: string): void {
    if (this.phoneTimer >= 0) {
      clearInterval(this.phoneTimer);
      this.phoneTimer = -1;
    }
    if (this.rssiTimer !== 0) {
      clearInterval(this.rssiTimer);
      this.rssiTimer = 0;
    }
    if (this.eng !== null) {
      this.eng.stop(reason);
      this.eng = null;
    }
  }

  /** 页面打开/关闭：让引擎把扫描提速到 2.5 秒一轮（并发开扫描器会被系统拒） */
  setRssiWatch(on: boolean): void {
    // 页面可能在引擎还没起来时就调了：记下意愿，引擎一起来就补上
    this.wantRssiWatch = on;
    if (this.eng !== null) {
      this.eng.setRssiWatch(on);
    }
  }

  /** 状态 + 信号：连着就用连接 RSSI，扫描态用车广播强度（没有就是 0） */
  private emitStatus(): void {
    if (this.eng === null) {
      return;
    }
    this.eng.setRssiWatch(this.wantRssiWatch);
    const st: AutoUnlockStatus = this.eng.status();
    let r: number = st.rssi;
    // -99/-100/-127 是"这次读不到"的哨兵，不是信号值；无效就不推，页面保留上一次有效读数
    if (!(r < 0 && r > -99)) {
      r = st.carRssi;
    }
    if (!(r < 0 && r > -99)) {
      this.onState(st.state, 0);
      return;
    }
    this.onState(st.state, r);
  }

  statusText(): string {
    if (this.eng === null) {
      return '未启动';
    }
    const s: AutoUnlockStatus = this.eng.status();
    if (s.state === 'armed') {
      return '已连接 · ' + (s.rssi < 0 ? (s.rssi + 'dBm') : '');
    }
    if (s.state === 'connecting') {
      return '连接中…';
    }
    if (s.state === 'scanning') {
      return '扫描中…';
    }
    return s.state;
  }

  async unlock(): Promise<string> {
    if (this.eng === null) {
      return '先打开蓝牙连接';
    }
    const ok = await this.eng.sendNearLock(true);
    return ok ? '解锁帧已发' : '解锁失败';
  }

  async lock(): Promise<string> {
    if (this.eng === null) {
      return '先打开蓝牙连接';
    }
    const ok = await this.eng.sendNearLock(false);
    return ok ? '上锁帧已发' : '上锁失败';
  }
}
