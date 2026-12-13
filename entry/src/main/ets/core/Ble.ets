import { ble, access } from '@kit.ConnectivityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { TboeConst } from './Tboe';
import { DeviceLike } from './UnlockPolicy';

const STATE_DISCONNECTED = 0;
const STATE_CONNECTED = 2;

export interface ScannedDevice extends DeviceLike {
  /** 广播里的服务 UUID（鸿蒙可能为空）。TBOE 用的是 fff0/fff1/fff2 这一族，可作兜底匹配 */
  uuids?: string[];
}

export type BleLog = (msg: string) => void;

export type DataHandler = (data: Uint8Array) => void;

/**
 * GATT 客户端封装（@ohos.bluetooth.ble）
 * 对应 Android 端 p073y1/o1.java + a1.java 的职责。
 */
export class NetaBle {
  /**
   * 【2026-10-23】连接期间以高功率广播。
   * 依据：鸿蒙只在广播侧暴露发射功率（AdvertiseSetting.txPower / txPowerLevel），
   * 连接侧 TX 功率没有 API。官方 App 本身不广播（HCI 里没有 LE_Set_Adv_Data），
   * 这是鸿蒙端提高"射频存在感"的最后一张牌，属于实验性手段。
   */
  static startAdvertise(log: (m: string) => void): void {
    try {
      const setting: ble.AdvertiseSetting = {
        interval: 100,       // 更密的广播：让控制器持续处于较高发射档
        txPower: 1,          // 该枚举里的最高档
        connectable: false
      };
      const data: ble.AdvertiseData = {
        serviceUuids: ['0000FFF0-0000-1000-8000-00805F9B34FB'],
        manufactureData: [],
        serviceData: [],
        includeDeviceName: false,
        includeTxPower: true
      };
      ble.startAdvertising(setting, data);
      log('已开启高功率广播（interval=100ms txPower=1, 带 TX Power 字段）');
    } catch (e) {
      log('广播开启失败（不影响连接）: ' + (e as Error).message);
    }
  }

  static stopAdvertise(log: (m: string) => void): void {
    try {
      ble.stopAdvertising();
      log('已停止广播');
    } catch (e) {
      // 没在广播时停会抛错，忽略
    }
  }


  private client: ble.GattClientDevice | null = null;
  /** 收通知的特征（2026-10-21 实测为 0xfff1）；老固件单特征时回退到写特征 */
  private notifyChr: ble.BLECharacteristic | null = null;
  /** 写命令的特征（实测为 0xfff2） */
  private writeChr: ble.BLECharacteristic | null = null;
  private mtu: number = 23;
  private connected: boolean = false;
  private writeQueue: Promise<void> = Promise.resolve();
  private onData: DataHandler = () => {};
  private onState: BleLog = () => {};
  private log: BleLog = () => {};

  setLoggers(log: BleLog, onData: DataHandler, onState: BleLog): void {
    this.log = log;
    this.onData = onData;
    this.onState = onState;
  }

  get mtuSize(): number {
    return this.mtu;
  }

  get isConnected(): boolean {
    return this.connected;
  }

  /** 扫描一段时间，按 RSSI 降序返回 */
  /**
   * @param lowPower true → SCAN_MODE_LOW_POWER（低占空，后台静默用）
   *                 false → SCAN_MODE_LOW_LATENCY（高占空，已发现车在附近时用）
   */
  /**
   * 扫描。
   */
  // 【2026-10-25 16:1x 用户要求删掉地理围栏】原 fence / filterDeviceId / earlyExit
  // 三个参数只为围栏上报模式服务，已移除；扫描一律全量。
  static async scan(timeoutMs: number, log: BleLog, lowPower: boolean = false,
    fallbackUnfiltered: boolean = false): Promise<ScannedDevice[]> {
    // 【2026-10-22 现场】蓝牙关闭时四种扫描写法全是 401/2900003，噪音大且看不出真因。
    // 先查适配器状态，关着就请求系统打开，失败给一句人话。
    let btOn = true;
    try {
      btOn = access.getState() === access.BluetoothState.STATE_ON;
    } catch (e) {
      log('读取蓝牙状态失败（忽略）: ' + (e as Error).message);
    }
    if (!btOn) {
      // 【2026-10-24 08:5x 用户反馈】手动点了"否"之后还在一直弹系统提示。
      // 原因：每一轮扫描（空闲档 300ms 一轮）都会调 enableBluetooth()。
      // 现在 5 分钟内最多请求一次；其余时间直接抛错，让引擎按长退避停着。
      const now = Date.now();
      if (now - NetaBle.btPromptAt > 5 * 60 * 1000) {
        NetaBle.btPromptAt = now;
        log('蓝牙未开启，请求系统打开（5 分钟内只请求一次）…');
        try {
          access.enableBluetooth();
        } catch (e) {
          log('请求打开蓝牙失败: ' + (e as BusinessError).message);
        }
        await new Promise<void>((r) => setTimeout(r, 2500));
      } else {
        throw new Error('蓝牙未开启（用户未开启，暂停扫描）');
      }
      try {
        btOn = access.getState() === access.BluetoothState.STATE_ON;
      } catch (e) {
        btOn = false;
      }
      if (!btOn) {
        throw new Error('蓝牙未开启：请在系统设置里打开蓝牙后重试');
      }
      log('蓝牙已开启，继续扫描');
    }
    return new Promise<ScannedDevice[]>((resolve, reject) => {
      const found: Map<string, ScannedDevice> = new Map<string, ScannedDevice>();
      const uuidsOf = (r: ble.ScanResult): string[] => {
        const out: string[] = [];
        try {
          const data: ESObject = r.data;
          if (data !== undefined && data !== null) {
            const list: ESObject = data.serviceUuids;
            if (list !== undefined && list !== null) {
              for (let k = 0; k < list.length; k++) {
                out.push((list[k] as string).toLowerCase());
              }
            }
          }
        } catch (e) {
          // 部分 ROM 的 data 结构不同，取不到就算了
        }
        return out;
      };
      let settled = false;
      const finishEarly = (): void => {
        if (settled) {
          return;
        }
        settled = true;
        try {
          ble.stopBLEScan();
          ble.off('BLEDeviceFind', onFind);
        } catch (e) {
          log('停止扫描异常（忽略）');
        }
        const list: ScannedDevice[] = [];
        found.forEach((v: ScannedDevice) => list.push(v));
        list.sort((a: ScannedDevice, b: ScannedDevice) => b.rssi - a.rssi);
        log('扫描命中，提前结束（' + list.length + ' 个设备）');
        resolve(list);
      };
      const onFind = (results: ble.ScanResult[]): void => {
        for (let i = 0; i < results.length; i++) {
          const r = results[i];
          const prev = found.get(r.deviceId);
          if (prev === undefined || r.rssi > prev.rssi) {
            found.set(r.deviceId, {
              deviceId: r.deviceId,
              name: r.deviceName === undefined ? '' : r.deviceName,
              rssi: r.rssi,
              uuids: uuidsOf(r)
            });
          }
        }
      };
        // 【2026-10-24 15:4x】鸿蒙没有"连接优先级/连接间隔"API（ble.d.ts 只有 setPhy），
        // 但 ScanOptions 还能拧两个旋钮：
        //     广播，我们能更早发现它 → 更早建连 → 车端有更多测距样本。
        //   interval=0 → 扫描结果即时上报，不延迟。
        const opts: ble.ScanOptions = {
          dutyMode: lowPower ? ble.ScanDuty.SCAN_MODE_LOW_POWER : ble.ScanDuty.SCAN_MODE_LOW_LATENCY,
          matchMode: ble.MatchMode.MATCH_MODE_AGGRESSIVE,
          interval: 0
        };
      // 【2026-11-22】每轮扫描都注册一次监听，旧监听没摘 → 同一事件跑两遍
      // （日志里"已连接或正在连接""本地推断"成对出现就是这个原因）。
      // 注册前先摘一次，摘失败也无所谓。
      try {
        ble.off('BLEDeviceFind', onFind);
      } catch (e) {
        // 没注册过，忽略
      }
      ble.on('BLEDeviceFind', onFind);
      // 依次尝试几种合法的「不过滤」写法：不同 ROM 接受的形状不一样，失败原因都记下来
      let ok = false;
      // 【b5825】官方 App 的扫描是按服务 UUID 过滤的（ScanFilter.setServiceUuid(0000fff0)），
      // 我们之前一律空过滤，周围所有设备都要处理一遍。现在先试「fff0 过滤 + 低延迟」，
      // 被 ROM 拒了再退回原来的几种空过滤写法（保持兼容，不会因为过滤失败就扫不了）。
      const attempts: string[] = NetaBle.forceNoFilter
        ? ['[]+opts', 'null+opts', '[]', '[]+lowPower', 'svc+opts']
        : ['svc+opts', 'null+opts', '[]+opts', '[]', '[]+lowPower'];
      for (let i = 0; i < attempts.length; i++) {
        if (ok) {
          break;
        }
        try {
          if (attempts[i] === 'svc+opts') {
            const svcFilter: ble.ScanFilter = { serviceUuid: NetaBle.SVC_UUID };
            ble.startBLEScan([svcFilter], opts);
          } else if (attempts[i] === '[]+opts') {
            ble.startBLEScan([], opts);
          } else if (attempts[i] === '[]') {
            ble.startBLEScan([]);
          } else if (attempts[i] === 'null+opts') {
            const emptyFilter: ESObject = null;
            ble.startBLEScan(emptyFilter as ble.ScanFilter[], opts);
          } else {
            ble.startBLEScan([], { dutyMode: ble.ScanDuty.SCAN_MODE_LOW_POWER });
          }
          ok = true;
          // 【2026-10-25 20:5x】只在"换了写法"时记录一次（原来每 5 秒一条，一天 197 行）
          if (NetaBle.lastScanMode !== attempts[i]) {
            NetaBle.lastScanMode = attempts[i];
            log('扫描已启动（' + attempts[i] + '）');
          }
        } catch (e) {
          const err = e as BusinessError;
          log('扫描尝试 ' + attempts[i] + ' 失败: ' + err.code + ' ' + err.message);
        }
      }
      if (!ok) {
        ble.off('BLEDeviceFind', onFind);
        reject(new Error('启动扫描失败（四种写法都被拒）——日志里若有 2900003 就是蓝牙没开'));
        return;
      }
      setTimeout(() => {
        if (settled) {
          return;
        }
        settled = true;
        try {
          ble.stopBLEScan();
          ble.off('BLEDeviceFind', onFind);
        } catch (e) {
          log('停止扫描异常（忽略）');
        }
        const list: ScannedDevice[] = [];
        found.forEach((v: ScannedDevice) => list.push(v));
        list.sort((a: ScannedDevice, b: ScannedDevice) => b.rssi - a.rssi);
        // 【2026-10-25 21:1x】数量在 6~7 之间来回跳时"不等就记"等于没降噪；
        // 改成变化 ≥3 个 或 距上次记录满 60 秒才记。
        const nowLog = Date.now();
        if (Math.abs(list.length - NetaBle.lastScanCount) >= 3 || nowLog - NetaBle.lastScanAt > 60000) {
          NetaBle.lastScanCount = list.length;
          NetaBle.lastScanAt = nowLog;
          log('扫描结束，共 ' + list.length + ' 个设备');
        }
        // 【2026-11-23 21:2x 用户「今天有时候一直搜不到车的蓝牙」】
        // 今天 112 轮扫描里 110 轮"共 0 个设备"——用的是 fff0 服务过滤（b5825 加的）。
        // 分不清是"车没广播"还是"过滤器把车漏了"，所以过滤扫描空手时，
        // 在有意义的状态（人在车边/在走动/刚扫到过车）补一轮不过滤的对照扫描：
        //   不过滤也是 0 → 真的没有广播（车端问题）
        //   不过滤能看到车端候选（HOZON/NETA 名字或带 FFF0 广播） → 过滤器漏了车（我们自己的问题）
        // 【2026-11-27】复扫捞到的常常只是周边无关 BLE 设备（实测 15 次/夜、距车 253m、
        // 最强 -100dBm），以前一律写「说明是过滤器漏车」，会把人引去查过滤器。
        // 判据必须落在设备本身：只有车端候选才叫漏车，否则记「过滤器正常」。
        if (list.length === 0 && fallbackUnfiltered) {
          log('[scan] 过滤扫描 0 个 → 不过滤复扫 ' + timeoutMs + 'ms（对照）');
          NetaBle.scan(timeoutMs, log, lowPower, false).then((l2: ScannedDevice[]) => {
            let carish = 0;
            const others: string[] = [];
            for (let i = 0; i < l2.length; i++) {
              if (NetaBle.isCarLike(l2[i])) {
                carish++;
              } else {
                others.push((l2[i].name === '' ? '无名' : l2[i].name) + '/' + l2[i].rssi + 'dBm');
              }
            }
            log('[scan] 复扫结果 ' + l2.length + ' 个（过滤=0，车端候选 ' + carish + ' 个）'
              + (carish > 0 ? ' → 过滤器漏车，用这批结果去连'
                : (l2.length === 0 ? ' → 周边确实没有广播'
                  : ' → 过滤器正常，其余是无关设备: ' + others.join(','))));
            resolve(l2);
          }).catch((e: Error) => {
            log('[scan] 复扫失败（忽略）: ' + e.message);
            resolve(list);
          });
          return;
        }
        resolve(list);
      }, timeoutMs);
    });
  }

  /** 连接 + 发现服务 + 开通知 + 协商 MTU */
  async connect(deviceId: string, connTimeoutMs: number = 6000): Promise<void> {
    // 【2026-10-22】日志里必须带 MAC：实测出现过"连上就断 + 订阅通知 2900099"，
    // 没有 MAC 就无法判断连的是目标车还是附近别的 FFF1/FFF2 设备（飞易通模块在别家产品里很常见）。
    this.log('连接目标: ' + deviceId);
    await this.openGatt(deviceId, connTimeoutMs);
    this.client = this.rawClient;
    this.log('GATT 已连接，开始发现服务');
    const services = await this.discover();
    this.pickCharacteristics(services);
    if (this.notifyChr === null && this.writeChr === null) {
      throw new Error('车机没有 FFF1/FFF2 特征，可能不是 TBOE 端点');
    }
    this.log('服务发现完成: ' + services.length + ' 个服务');
    // 【2026-10-22】MTU 协商与订阅必须串行：先协商、等 BLEMtuChange 回调（最多 1.5s），再订阅。
    // 之前是"发完 MTU 立刻订阅"，实测会被对端以 2900099 拒绝，随后整条链路断开。
    // 【2026-10-25 14:0x 现场根因】"沿用上次 MTU（跳过协商等待）"是个坑：
    // 每条 **新的 GATT 连接** 的 MTU 都退回默认值，不重新协商就用 247 直接写/订阅，
    // 车端会以 2900099 拒绝并断链 —— 14:00:45 那条日志正是「沿用上次 MTU=247」之后
    // 3 秒就 disconnected，接着 2900099/2901003 无限循环。
    // 必须每条连接都重新协商并等 BLEMtuChange 回调。
    NetaBle.mtuKnown = 0;
    await this.negotiateMtu(TboeConst.WANT_MTU);
    // 【2026-12-09 20:3x 手表实测】PHY 步骤在手表上会卡 10 秒（setPhy 不回、随后
    // "Inner error"），把订阅和握手全拖过期，车端 3 秒就主动断链。顺序改成：
    // 先订阅（握手必需），PHY 放后面且不阻塞。
    await this.enableNotifyWithRetry(this.notifyChr!);
    if (!NetaBle.phyDone) {
      this.trySetPhyLongRange(deviceId);
    }
    this.connected = true;
    this.onState('connected');
  }

  /** GATT server 实例（仅用于 setPhy/readPhy：鸿蒙把 PHY 控制放在 server 接口上） */
  /**
   * 连接参数缓存：同一台车重复连接时省掉"等 MTU 回调 + 切 PHY"两步。
   * 鸿蒙拿 BLECharacteristic 必须先 getServices()，所以"跳过服务发现"做不到；
   * 但 MTU 协商要等回调（最多 1.5s）、PHY 设置也要一次往返 —— 这两步第二次起可跳过。
   */
  private static mtuKnown: number = 0;
  /** 日志降噪：上次用的扫描写法 / 上次扫到的设备数 */
  private static lastScanMode: string = '';
  /** 手表的 BLE 控制器对 fff0 服务过滤不买账（实测过滤扫描长期 0 个设备），由调用方置 true 走不过滤 */
  static forceNoFilter: boolean = false;
  static lastScanCount: number = -1;
  static lastScanAt: number = 0;
  /** 车门服务的固定 UUID（FFF1 通知 / FFF2 写入都在它下面）。注：客户端 API 只有 getServices，没有 getService，所以发现服务无法加速 */
  /**
   * 【2026-11-25】断开原因枚举 → 中文。取值来自 SDK GattDisconnectReason：
   * 1 CONN_TIMEOUT 超时 / 2 CONN_TERMINATE_PEER_USER 对端(车机)断开 /
   * 3 CONN_TERMINATE_LOCAL_HOST 本机断开 / 4 CONN_UNKNOWN 未知。
   */
  static reasonText(r?: number): string {
    if (r === undefined) {
      return '未上报';
    }
    if (r === 1) {
      return '1-超时(车端没应答)';
    }
    if (r === 2) {
      return '2-对端断开(车机主动)';
    }
    if (r === 3) {
      return '3-本机断开';
    }
    if (r === 4) {
      return '4-未知';
    }
    return String(r);
  }

  /**
   * 【2026-11-25】2900099 是个"垃圾袋"错误码：OpenHarmony 源码里
   * napi_bluetooth_error.cpp 把 25 种内部错误都塌缩成它（未连接 / 上一笔异步未回 /
   * 写队列满 / 后台受限 / 车端返回错误 …），光看码分不清。
   * 这里按系统文案把最常见几种分开，只用于日志可读性，不参与任何判定。
   */
  static errKind(code: number, msg: string): string {
    if (code !== 2900099) {
      return '';
    }
    if (msg.indexOf('Remote device has an error') >= 0) {
      return '车端拒绝';
    }
    if (msg.indexOf('not established') >= 0) {
      return '链路未建立';
    }
    if (msg.indexOf('busy') >= 0 || msg.indexOf('not complete') >= 0) {
      return '上一笔未完成';
    }
    if (msg.indexOf('not encrypted') >= 0) {
      return '链路未加密';
    }
    if (msg.indexOf('not authenticated') >= 0) {
      return '未认证';
    }
    if (msg.indexOf('not authorized') >= 0) {
      return '未授权';
    }
    if (msg.indexOf('queue') >= 0) {
      return '写队列满';
    }
    // 【2026-11-25】源码实证：AdapterManager::EnableBluetoothFromOffToRestrictMode()
    // 会把蓝牙置为"受限模式"，此后只有系统应用/native 应用能连 GATT，
    // 第三方 App 一律拿到 BT_ERR_RESTRICT_STATE（也塌缩成 2900099）。
    if (msg.indexOf('restrict') >= 0) {
      return '蓝牙受限(省电/协同模式)';
    }
    return '其它内部错误';
  }

  static readonly SVC_UUID: string = '0000FFF0-0000-1000-8000-00805F9B34FB';

  /**
   * 【2026-11-27】这轮扫到的设备算不算「车端候选」。
   * 用途只有一个：判断「过滤扫描空手、不过滤复扫有货」到底是过滤器漏车，还是只是
   * 捞到了周边无关 BLE 设备（耳机/手环/别人家的飞易通模块）。
   * 判据取名字（HOZON/NETA）或广播里的 FFF0 族 UUID，两者都没有就不许叫漏车。
   */
  static isCarLike(d: ScannedDevice): boolean {
    const nm: string = d.name === undefined || d.name === null ? '' : d.name.toUpperCase();
    if (nm.indexOf('HOZON') >= 0 || nm.indexOf('NETA') >= 0) {
      return true;
    }
    const uu: string[] | undefined = d.uuids;
    if (uu !== undefined && uu !== null) {
      for (let i = 0; i < uu.length; i++) {
        const u: string = uu[i].toUpperCase();
        if (u === NetaBle.SVC_UUID || u.indexOf('FFF0') >= 0) {
          return true;
        }
      }
    }
    return false;
  }

  /** 上次弹"请打开蓝牙"的时间：用户点了否就不要每一轮扫描都再弹 */
  private static btPromptAt: number = 0;
  private static phyDone: boolean = false;
  /** 【2026-10-24 16:4x】最后一次收到车端帧的时刻（判断车端是否还在正常应答） */
  static lastRxAt: number = 0;

  private phyServer: ble.GattServer | null = null;

  /** 尝试把这条连接切到长距 PHY；CODED 不被支持时回退 2M，最后记录实际 PHY */
  private async trySetPhyLongRange(deviceId: string): Promise<void> {
    try {
      if (this.phyServer === null) {
        this.phyServer = ble.createGattServer();
      }
      // setPhy 在部分设备上永不回调，给 1.5 秒上限，超时就放弃并标记完成
      const guard = new Promise<void>((r: () => void) => {
        setTimeout(() => r(), 1500);
      });
      // 【2026-10-23 06:52】官方 App 用的是 1M PHY。上一版强制 CODED 反而偏离官方，
      // 且车端模块对 CODED 的功率/测距估计可能不准。这里显式锁定 1M。
      const want: ble.PhyValue = { txPhy: 1, rxPhy: 1 };   // BLE_PHY_1M
      const work = async (): Promise<void> => {
        await this.phyServer!.setPhy(deviceId, want);
        const got = await this.phyServer!.readPhy(deviceId);
        this.log('PHY 锁定 1M 完成，实际 tx=' + got.txPhy + ' rx=' + got.rxPhy + '（1=1M 2=2M 3=CODED）');
      };
      await Promise.race([work(), guard]);
      NetaBle.phyDone = true;
    } catch (e) {
      NetaBle.phyDone = true;
      this.log('切 PHY 失败（可忽略，可能芯片不支持）: ' + (e as Error).message);
    }
  }

  /** 协商 MTU 并等回调落地（超时也继续，只是记日志） */
  /**
   * MTU 协商。
   * 【2026-10-25 20:1x】API 26 新增 setBLEMtu(mtu): Promise<number>，直接返回协商结果，
   * 不必再注册 BLEMtuChange 监听、也不必白等最多 1500ms 的回调超时
   * （日志里出现过"MTU 回调超时，按 23 继续"，用默认 23 写 84 字节握手体会被分片）。
   * 失败自动退回老接口（事件 + 1.5 秒超时）。
   */
  private async negotiateMtu(want: number): Promise<void> {
    const t0 = Date.now();
    try {
      const mtu: number = await this.client!.setBLEMtu(want);
      if (mtu > 0) {
        this.mtu = mtu;
        NetaBle.mtuKnown = mtu;
        this.log('[mtu] setBLEMtu(' + want + ') → 实际 ' + mtu + '，用时 ' + (Date.now() - t0) + 'ms');
        return;
      }
      this.log('[mtu] setBLEMtu 返回 0，退回事件等待');
    } catch (e) {
      this.log('[mtu] setBLEMtu 不可用（' + (e as Error).message + '），退回事件等待');
    }
    await this.negotiateMtuLegacy(want);
  }

  /** 老路子：发请求 + 等 BLEMtuChange 事件（最多 1.5 秒） */
  private negotiateMtuLegacy(want: number): Promise<void> {
    return new Promise<void>((resolve) => {
      let done = false;
      const finish = (): void => {
        if (done) {
          return;
        }
        done = true;
        resolve();
      };
      try {
        this.client!.on('BLEMtuChange', (mtu: number) => {
          this.mtu = mtu;
          NetaBle.mtuKnown = mtu;
          this.log('MTU 协商结果 = ' + mtu);
          finish();
        });
        this.client!.setBLEMtuSize(want);
      } catch (e) {
        this.log('MTU 协商调用异常（忽略）: ' + (e as Error).message);
        finish();
        return;
      }
      setTimeout(() => {
        if (!done) {
          this.log('MTU 回调超时，按 ' + this.mtu + ' 继续');
          finish();
        }
      }, 1500);
    });
  }

  /** 订阅失败重试一次（对端刚连上时偶发拒绝） */
  /**
   * 【2026-11-02 16:1x】不断链、原地重新订阅通知。
   * 日志实证：车端首次连接常常不推挑战码，断开重连一次就必推 —— 但断开重连要付
   * 1 秒 GATT + 1 秒服务发现。重新订阅 CCCD 只是写一小包，能触发车端重推，
   * 代价几乎为零。调用方拿不到挑战码时先用它，再考虑断开重连。
   */
  async reSubscribe(): Promise<boolean> {
    if (this.rawClient === null || this.notifyChr === null) {
      return false;
    }
    try {
      await this.enableNotify(this.notifyChr);
      this.log('[link] 已原地重新订阅通知（触发车端重推挑战码）');
      return true;
    } catch (e) {
      this.log('[link] 重新订阅失败: ' + (e as Error).message);
      return false;
    }
  }

  private async enableNotifyWithRetry(chr: ble.BLECharacteristic): Promise<void> {
    try {
      await this.enableNotify(chr);
    } catch (e) {
      this.log('首次订阅失败，300ms 后重试: ' + (e as Error).message);
      await new Promise<void>((r) => setTimeout(r, 300));
      await this.enableNotify(chr);
    }
  }

  /**
   * 选特征。2026-10-21 HCI 实测：通知在 0xfff1、写入在 0xfff2，是两个不同特征。
   * 老固件/其他车型可能只有单个 0xfff2 复用，所以保留回退。
   */
  private pickCharacteristics(services: ble.GattService[]): void {
    let notifyInSvc: ble.BLECharacteristic | null = null;
    let writeInSvc: ble.BLECharacteristic | null = null;
    let notifyAny: ble.BLECharacteristic | null = null;
    let writeAny: ble.BLECharacteristic | null = null;
    for (let i = 0; i < services.length; i++) {
      const svc = services[i];
      const inTargetSvc = svc.serviceUuid.toLowerCase() === TboeConst.SERVICE_UUID;
      for (let j = 0; j < svc.characteristics.length; j++) {
        const c = svc.characteristics[j];
        const uuid = c.characteristicUuid.toLowerCase();
        if (uuid === TboeConst.NOTIFY_CHAR_UUID) {
          if (inTargetSvc) {
            notifyInSvc = c;
          } else if (notifyAny === null) {
            notifyAny = c;
          }
        } else if (uuid === TboeConst.WRITE_CHAR_UUID || uuid === TboeConst.CHAR_UUID) {
          if (inTargetSvc) {
            writeInSvc = c;
          } else if (writeAny === null) {
            writeAny = c;
          }
        }
      }
    }
    this.notifyChr = notifyInSvc !== null ? notifyInSvc : notifyAny;
    this.writeChr = writeInSvc !== null ? writeInSvc : writeAny;
    if (this.notifyChr === null) {
      this.notifyChr = this.writeChr;
    }
    if (this.writeChr === null) {
      this.writeChr = this.notifyChr;
    }
    this.log('特征选定: notify=' +
      (this.notifyChr !== null ? this.notifyChr.characteristicUuid : 'none') + ' write=' +
      (this.writeChr !== null ? this.writeChr.characteristicUuid : 'none'));
  }

  private rawClient: ble.GattClientDevice | null = null;

  private openGatt(deviceId: string, connTimeoutMs: number = 6000): Promise<void> {
    return new Promise<void>((resolve, reject) => {
      let settled = false;
      // 【2026-10-23 06:46】改用带 GattSetting 的重载并显式 autoConnect=false。
      // 单参数重载的默认值不保证是"直连"；autoConnect=true 在部分实现里意味着后台慢速连接
      // （连接间隔更长、优先级更低），这正好能解释"连接正常但车端测到的信号弱、不触发解锁"。
      let client: ble.GattClientDevice;
      try {
        const setting: ble.GattSetting = { autoConnect: false };
        client = ble.createGattClientDevice(deviceId, setting);
        this.log('GATT 客户端已创建（autoConnect=false 直连模式）');
      } catch (e) {
        client = ble.createGattClientDevice(deviceId);
        this.log('带 GattSetting 的创建失败，回退默认重载: ' + (e as Error).message);
      }
      this.rawClient = client;
      client.on('BLEConnectionStateChange', (s: ble.BLEConnectionChangeState) => {
        if (s.state === STATE_CONNECTED && !settled) {
          settled = true;
          resolve();
        } else if (s.state === STATE_DISCONNECTED) {
          this.connected = false;
          // 【2026-10-22】把状态码打出来：现场握手成功后约 1 秒就断开，需要状态码判断
          // 是对端主动断还是本机栈回收（ArkTS 该类型只有 deviceId/state，没有 preState）。
          // 【2026-11-25 17:0x】断开的真实原因一直靠猜（上面注释写过"对端主动断还是本机栈回收"）。
          // 系统给了结构化字段（API 20+）：reason 枚举 + reasonMessage，
          // 比按 2900099 文案猜准得多，见 @ohos.bluetooth.ble.d.ts 的 GattDisconnectReason。
          this.log('链路断开 state=' + s.state
            + ' reason=' + NetaBle.reasonText(s.reason)
            + ((s.reasonMessage !== undefined && s.reasonMessage.length > 0)
                ? ' 说明=' + s.reasonMessage : '')
            + ' dev=' + s.deviceId);
          this.onState('disconnected');
          if (!settled) {
            settled = true;
            reject(new Error('GATT 连接失败（状态回落到断开）'));
          }
        }
      });
      client.on('BLECharacteristicChange', (c: ble.BLECharacteristic) => {
        const buf = new Uint8Array(c.characteristicValue);
        // 【2026-10-22】记录来源特征 + 长度：现场出现过"收到非法帧"，必须确认这一帧是从 FFF1 上来的，
        // 而不是别的服务混进来的（也用于对比真车 27B/30B 这些基准长度）。
        this.log('通知 ← ' + c.characteristicUuid + ' (' + buf.length + 'B)');
        NetaBle.lastRxAt = Date.now();
        this.onData(new Uint8Array(buf));
      });
      // 【2026-10-24 18:1x】系统默认连接超时太长（现场 30 秒才失败，这期间不扫描，
      // 用户体感就是"打开 App 好久才开始扫蓝牙"）。这里加 6 秒硬超时，
      // 超时立刻失败交给扫描兜底。
      // 【b6047】超时改成可传参：已知信号弱（< 建连阈值）时给 2.5 秒，别再干等 6 秒。
      //   2026-11-28 10:14 实证：并行扫描 0 个设备、直连仍连试 4 次，每次 6 秒 → 白等 25 秒。
      const connTimer = setTimeout(() => {
        if (!settled) {
          settled = true;
          reject(new Error('GATT 连接超时（' + (connTimeoutMs / 1000) + ' 秒）'));
        }
      }, connTimeoutMs) as number;
      try {
        client.connect();
      } catch (e) {
        const err = e as BusinessError;
        settled = true;
        clearTimeout(connTimer);
        reject(new Error('connect 调用失败: ' + err.code + ' ' + err.message));
      }
    });
  }

  private discover(): Promise<ble.GattService[]> {
    return new Promise<ble.GattService[]>((resolve, reject) => {
      // 【b6048】原来这里没有任何超时：2026-11-28 10:23 车边实测，GATT 1 秒就连上了，
      //   但 getServices 回调 8 秒都没回来（日志里干脆没有「服务发现完成」这一行），
      //   最后是外层 8 秒 race 兜的底 —— 白白站了 8 秒。正常服务发现 <1 秒。
      let done = false;
      // 【b6094】1.5 秒 → 4 秒。车熄屏/车机下电时 BLE 处在低占空，GATT 连上了但服务列表
      //   要 3~4 秒才回来：12-07 10:36~10:37 连上 5 次全在 1.5 秒判死，白退避了 4 分钟。
      //   4 秒能盖住车端唤醒，正常场景仍然是秒回（10:38 那次 553ms 走完握手）。
      const timer = setTimeout(() => {
        if (!done) {
          done = true;
          reject(new Error('发现服务超时（4 秒）'));
        }
      }, 4000) as number;
      this.rawClient!.getServices((err: BusinessError, services: ble.GattService[]) => {
        if (done) {
          return;
        }
        done = true;
        clearTimeout(timer);
        if (err) {
          reject(new Error('发现服务失败: ' + err.code + ' ' + err.message));
        } else {
          resolve(services);
        }
      });
    });
  }

  private enableNotify(chr: ble.BLECharacteristic): Promise<void> {
    return new Promise<void>((resolve, reject) => {
      this.rawClient!.setCharacteristicChangeNotification(chr, true, (err: BusinessError) => {
        if (err) {
          const kind2 = NetaBle.errKind(err.code, err.message);
          reject(new Error('订阅通知失败: ' + err.code
            + (kind2.length > 0 ? '（' + kind2 + '）' : '') + ' ' + err.message));
        } else {
          this.log('通知已订阅');
          resolve();
        }
      });
    });
  }

  /** 写一个已经分好片的帧；串行化，避免并发写 */
  writeFrame(frame: Uint8Array): Promise<void> {
    // 【2026-10-22 修】原来这里只做 this.writeQueue = ... 却**没有 return**，
    // 导致 await writeFrame() 等于没等（错误也被静默吞掉），而且一旦某次写失败，
    // writeQueue 变成 rejected，后续 .then() 全部短路 —— 表面"发了"，实际一帧都没出去。
    const run = (): Promise<void> => {
      return new Promise<void>((resolve, reject) => {
        if (this.rawClient === null || this.writeChr === null) {
          reject(new Error('GATT 未就绪'));
          return;
        }
        const payload: ble.BLECharacteristic = {
          serviceUuid: this.writeChr.serviceUuid,
          characteristicUuid: this.writeChr.characteristicUuid,
          characteristicValue: frame.buffer.slice(0, frame.byteLength) as ArrayBuffer,
          descriptors: []
        };
        // 【2026-10-23 00:16】官方抓包里手机→车的写全是 ATT_WRITE_REQ（0x52，带响应），
        // 我们原本用 WRITE_NO_RESPONSE。逐项对齐官方行为，改为带响应。
        this.rawClient.writeCharacteristicValue(payload, ble.GattWriteType.WRITE,
          (err: BusinessError) => {
            if (err) {
              const kind = NetaBle.errKind(err.code, err.message);
              reject(new Error('写特征值失败: ' + err.code
                + (kind.length > 0 ? '（' + kind + '）' : '') + ' ' + err.message));
            } else {
              resolve();
            }
          });
      });
    };
    // 【2026-10-23 21:4x】单次写失败（2900099）以前直接判死，导致整条链路被弃。
    // 车端刚连上时偶发拒绝很常见，这里退避重试 2 次再放弃。
    const runWithRetry = async (): Promise<void> => {
      let lastErr: Error | null = null;
      for (let i = 0; i < 3; i++) {
        try {
          await run();
          if (i > 0) {
            this.log('写帧重试第 ' + i + ' 次成功（' + frame.byteLength + ' 字节）');
          }
          return;
        } catch (e) {
          lastErr = e as Error;
          this.log('写帧失败(第 ' + (i + 1) + ' 次): ' + lastErr.message);
          await new Promise<void>((r) => setTimeout(r, 250));
        }
      }
      throw lastErr !== null ? lastErr : new Error('写帧失败');
    };
    // 队列自愈：前一次失败不影响后续写
    const chained = this.writeQueue.then(runWithRetry, runWithRetry);
    this.writeQueue = chained.then((): void => {}, (): void => {});
    return chained;
  }

  async readRssi(): Promise<number> {
    return new Promise<number>((resolve, reject) => {
      if (this.rawClient === null) {
        reject(new Error('GATT 未就绪'));
        return;
      }
      this.rawClient.getRssiValue((err: BusinessError, rssi: number) => {
        if (err) {
          reject(new Error('读取 RSSI 失败: ' + err.code));
        } else {
          resolve(rssi);
        }
      });
    });
  }

  disconnect(): void {
    try {
      if (this.rawClient !== null) {
        this.rawClient.disconnect();
        this.rawClient.close();
      }
    } catch (e) {
      this.log('断开异常（忽略）');
    }
    this.client = null;
    this.rawClient = null;
    this.notifyChr = null;
    this.writeChr = null;
    this.connected = false;
  }
}
