import { fetchStatus, fetchParkDetail, CarStatus, FetchResult, ParkDetail } from '../common/CarApi';
import { BleVeStatus } from '../corelib/VeStatus';
import { BleBridge } from '../common/BleBridge';
import { KeyImporter } from '../common/KeyImport';
import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { geoLocationManager } from '@kit.LocationKit';
import { window } from '@kit.ArkUI';
import { preferences } from '@kit.ArkData';
import { formBindingData, formProvider } from '@kit.FormKit';
import { WatchLog } from '../common/WatchLog';
import { wakePhone } from '../common/CarApi';
import { Store } from '../corelib/Store';
import { deviceInfo, BusinessError } from '@kit.BasicServicesKit';
import { sensor } from '@kit.SensorServiceKit';

function norm360(deg: number): number {
  return ((deg % 360) + 360) % 360;
}

/** 角度插值（走最短那边，避免 359→1 时指针绕一圈） */
function blendAngle(a: number, b: number, t: number): number {
  const d = ((b - a + 540) % 360) - 180;
  return norm360(a + d * t);
}

function ago(ts: number): string {
  if (ts <= 0) {
    return '—';
  }
  const s = Math.floor((Date.now() - ts) / 1000);
  if (s < 60) {
    return s + ' 秒前';
  }
  if (s < 3600) {
    return Math.floor(s / 60) + ' 分钟前';
  }
  if (s < 86400) {
    return Math.floor(s / 3600) + ' 小时前';
  }
  return Math.floor(s / 86400) + ' 天前';
}

function distText(m: number, acc: number = 0): string {
  // 定位精度 ±30 米时还报「137 米」是假精确：按误差量级取整，并带上约等号
  const step: number = acc >= 100 ? 100 : (acc >= 30 ? 50 : (acc >= 15 ? 10 : 5));
  const v: number = Math.max(step, Math.round(m / step) * step);
  const s: string = v < 1000 ? v + ' 米' : (v / 1000).toFixed(1) + ' 公里';
  return (acc >= 20 ? '≈ ' : '') + s;
}

/** 方位角 → 八方位中文 */
function bearingText(deg: number): string {
  const names: string[] = ['北', '东北', '东', '东南', '南', '西南', '西', '西北'];
  const i = Math.round(((deg % 360) + 360) % 360 / 45) % 8;
  return names[i];
}

@Entry
@Component
struct WatchHome {
  @State st: CarStatus | null = null;
  @State park: ParkDetail | null = null;
  @State err: string = '';
  @State busy: boolean = false;
  @State lastOkAt: number = 0;
  @State tick: number = 0;
  @State bleOn: boolean = false;
  @State bleState: string = '未启动';
  @State bleMsg: string = '';
  @State bleBusy: boolean = false;
  @State logs: string[] = [];
  @State distM: number = -1;
  @State distDir: string = '';
  @State compassDeg: number = -1;   // 表盘朝向（0=北，顺时针），-1=罗盘不可用
  @State needle: number = 0;        // 指向车的箭头角度：车方位 - 表盘朝向
  @State bleRssi: number = 0;       // 车机蓝牙信号（负值有效，0=没扫到）
  @State nearCar: boolean = false;  // 蓝牙已连且够近
  /** 信号趋势：+1 靠近 / -1 远离 / 0 稳定（dBm 平滑后 10 秒比较） */
  @State rssiTrend: number = 0;
  @State rssiShow: number = 0;      // 平滑后的 dBm，用来显示
  private rssiEma: number = 0;
  private rssiPrev: number = 0;
  private rssiAt: number = 0;
  private rssiLogAt: number = 0;
  private rssiAt2: number = 0;
  private phoneRssi: number = 0;
  private phoneAt: number = 0;
  private plainDeg: number = -1;    // ORIENTATION 朝向
  private lastLocLog: number = 0;
  private posLat: number = 0;       // 平滑后的自身位置
  private posLon: number = 0;
  private posInit: boolean = false;
  /** 首点精度差时先攒 3 拍再画箭头，别拿 50 米精度的点当锚 */
  private fixTries: number = 0;
  private bestLat: number = 0;
  private bestLon: number = 0;
  private bestAcc: number = 9999;
  private accPrev: number = 0;
  /** 车端蓝牙报的位置（车自己说的，近场比手机上报更可信） */
  private bleLat: number = 0;
  private bleLon: number = 0;
  private bleAt: number = 0;
  /** 前台 3 秒补一次单次定位（系统把连续定位节流到 10~21 秒） */
  private fastLocTimer: number = 0;
  private brgLat: number = 0;       // 上次更新方位时的位置（走够 2 米才重算方位）
  private brgLon: number = 0;
  @State accM: number = 0;          // 当前定位精度（米）
  @State tilt: number = 0;          // 表盘相对水平面的倾角（度）
  private courseAt: number = 0;
  private locStreamOn: boolean = false;
  private brgToCar: number = -1;
  private compassOn: boolean = false;
  private lastCompassLog: number = 0;
  private cSin: number = 0;
  private cCos: number = 0;
  private cInit: boolean = false;
  private timer: number = -1;
  private keepOn: boolean = false;
  private armedAt: number = 0;
  private wokePhone: number = 0;
  private lastWakeAt: number = 0;
  private formAt: number = 0;
  private formText: string = '';
  private lastAutoUp: number = 0;
  private bridge: BleBridge = new BleBridge();
  private importer: KeyImporter = new KeyImporter();

  aboutToAppear(): void {
    this.bridge.setContext(getContext(this) as common.UIAbilityContext);
    this.refresh();
    this.startCompass();
    this.askPerms().then(() => {
      this.autoStart();
      this.locate();
      // 每次回到 App 都叫一次手机（60 秒节流）；进程首次启动和切出再回来都覆盖
      if (Date.now() - this.lastWakeAt > 60000) {
        this.lastWakeAt = Date.now();
        wakePhone();
      }
    });
    this.bridge.onLog = (m: string) => {
      if ((m.indexOf('连接/握手失败') >= 0 || m.indexOf('没有钥匙') >= 0)
        && Date.now() - this.lastAutoUp > 300000) {
        this.lastAutoUp = Date.now();
        setTimeout(() => {
          this.uploadLogs(true);
        }, 1500);
      }
      this.bleMsg = m;
      const t = new Date().toTimeString().substring(0, 8);
      this.logs = this.logs.concat([t + ' ' + m]).slice(-80);
    };
    this.bridge.onCar = (v: BleVeStatus) => {
      if (v.lat > 0 && v.lon > 0) {
        const moved = this.bleAt === 0 ? 999 : this.distance(this.bleLat, this.bleLon, v.lat, v.lon).dist;
        this.bleLat = v.lat;
        this.bleLon = v.lon;
        this.bleAt = Date.now();
        // 位置变了就把距离/方位立刻重算，不等下一拍手表定位
        if (moved > 1 && this.posInit) {
          this.posRef(this.posLat, this.posLon);
        }
      }
    };
    // 让位时手表只扫描、读不到连接强度；手机连着车，它量的 -55 才是真的近
    this.bridge.onPhoneRssi = (rssi: number, ts: number) => {
      this.phoneRssi = rssi;
      this.phoneAt = Date.now();
      if (!this.nearCar) {
        this.feedRssi(rssi);   // 手机量到的连接强度比广播准，趋势也用它
      }
    };
    this.bridge.onState = (st: string, rssi: number) => {
      this.bleState = st === 'armed'
        ? ('已连接' + (rssi < 0 ? (' · ' + rssi + 'dBm') : ''))
        : (st === 'scanning' ? '扫描中…' : (st === 'connecting' ? '连接中…' : st));
      // 车机蓝牙在握手里（rssi 负值有效）且够近 → 车就在眼前，指针转绿
      if (rssi < 0 && rssi > -99) {
        this.bleRssi = rssi;
        this.rssiAt2 = Date.now();
        this.feedRssi(rssi);
      }
      // 「已连」必须真的是 armed 且有有效读数：扫描到广播、或读到哨兵值都不能冒充
      this.nearCar = st === 'armed' && this.rssiValid() && this.bleRssi >= -80;
      // 车端约 60 秒判一次钥匙在不在；页面在前台时屏幕常亮，检测不会断
      if (st === 'armed') {
        // 每次连上都叫一次手机（60 秒节流）：手机如果是后启动的，也能被叫起来
        if (Date.now() - this.lastWakeAt > 60000) {
          this.lastWakeAt = Date.now();
          wakePhone();
        }
        if (this.armedAt === 0) {
          this.armedAt = Date.now();
        }
      } else if (st !== 'connecting') {
        this.armedAt = 0;
      }
    };
    // 【2026-12-12】实时性对齐手机端：1 秒刷一次车况（原来是 5 秒一拍、两拍才刷 = 10 秒）。
    //   定位仍是低频，避免手表耗电：每 4 秒一次。
    this.timer = setInterval(() => {
      this.tick = this.tick + 1;
      this.refresh();
      if (this.tick % 4 === 0 && !this.locStreamOn) {
        this.locate();
      }
    }, 1000);
  }

  aboutToDisappear(): void {
    this.bridge.stop('手表页关闭');
    this.stopCompass();
    this.stopLocStream();
    this.stopFastLoc();
    this.bleOn = false;
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
    this.keepScreen(false);
  }

  /** 页在前台就不许熄屏；退到后台立刻放开，别在表盘上白耗电 */
  onPageShow(): void {
    this.applyScreenPolicy();
    this.startLocStream();
    this.startFastLoc();
    this.bridge.setRssiWatch(true);
  }

  /** 常亮策略：看车/停车时保持亮屏；车在 D/R 且真的在动时放开，交给系统自动熄屏 */
  private applyScreenPolicy(): void {
    let driving = false;
    if (this.st !== null) {
      const g = this.st.drive.gearText.toUpperCase();
      driving = (g === 'D' || g === 'R') && this.st.drive.speed > 1.0;
    }
    this.keepScreen(!driving);
  }

  onPageHide(): void {
    this.stopFastLoc();
    this.bridge.setRssiWatch(false);
    this.keepScreen(false);
    this.stopLocStream();
  }

  async refresh(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    const r: FetchResult = await fetchStatus();
    const pd: ParkDetail = await fetchParkDetail();
    this.busy = false;
    if (r.ok && r.status !== null) {
      this.st = r.status;
      this.err = '';
      this.lastOkAt = Date.now();
    } else {
      this.err = r.err;
    }
    if (pd.ok) {
      this.park = pd;
    }
    this.applyScreenPolicy();
    this.pushForm();
    // 首次拿到停车点就立刻定位一次，不等 15 秒轮询
    if (this.park !== null && this.park.ok && this.brgToCar < 0) {
      this.locate();
    }
  }

  /** 把最新锁态推给表盘卡片：锁态变了或满 60 秒推一次，别把系统的刷新配额刷爆 */
  async pushForm(): Promise<void> {
    const text = this.st !== null ? this.st.lock.text : '';
    if (text.length === 0) {
      return;
    }
    if (text === this.formText && Date.now() - this.formAt < 60000) {
      return;
    }
    try {
      const p = await preferences.getPreferences(getContext(this), 'neta_form');
      const raw = await p.get('ids', '') as string;
      if (raw.length === 0) {
        return;
      }
      const ids: string[] = raw.split(',');
      const data = formBindingData.createFormBindingData({
        'title': text,
        'hint': this.lastOkAt > 0 ? (ago(this.lastOkAt) + ' · 点一下') : '点一下进车控'
      });
      for (let i = 0; i < ids.length; i++) {
        await formProvider.updateForm(ids[i], data);
      }
      this.formText = text;
      this.formAt = Date.now();
    } catch (e) {
      // 卡片没添加或系统限流，忽略
    }
  }

  /**
   * 信号趋势：EMA 平滑后每 10 秒和上一次比，差 2.5dB 以上算靠近/远离。
   * 站着不动时 dBm 也会抖 ±3，所以必须带死区，否则箭头一直翻。
   */
  private feedRssi(r: number): void {
    const now = Date.now();
    if (this.rssiEma === 0) {
      this.rssiEma = r;
      this.rssiPrev = r;
      this.rssiAt = now;
    } else {
      this.rssiEma = this.rssiEma * 0.7 + r * 0.3;
    }
    if (now - this.rssiAt >= 10000) {
      const d = this.rssiEma - this.rssiPrev;
      this.rssiTrend = d >= 2.5 ? 1 : (d <= -2.5 ? -1 : 0);
      this.rssiPrev = this.rssiEma;
      this.rssiAt = now;
      console.info('[rssi] ema=' + Math.round(this.rssiEma) + ' trend=' + this.rssiTrend);
    }
    this.rssiShow = Math.round(r);   // 显示用原始值（EMA 只用于趋势判断，否则数字看着像卡住）
    if (now - this.rssiLogAt > 3000) {
      this.rssiLogAt = now;
      console.info('[rssi] raw=' + r + ' shown=' + this.rssiShow);
    }
  }

  /** RSSI → 粗略距离（1m 处 -59dBm、路径损耗 2.2；只在小范围内有意义） */
  /** 45 秒内有有效读数才算数：哨兵值/读不到时页面显示"— dBm"，不拿旧数字冒充实时 */
  rssiValid(): boolean {
    return this.bleRssi < 0 && this.bleRssi > -99 && this.rssiAt2 > 0
      && Date.now() - this.rssiAt2 < 45000;
  }

  /** 手机上报的连接 RSSI，20 秒内算新鲜 */
  phoneFresh(): boolean {
    return this.phoneRssi < 0 && this.phoneRssi > -99 && this.phoneAt > 0
      && Date.now() - this.phoneAt < 20000;
  }

  /** 显示哪一路的信号：连接 > 手机 > 广播 */
  rssiLabel(): string {
    if (this.nearCar && this.rssiValid()) {
      return '连接';
    }
    if (this.phoneFresh()) {
      return '手机';
    }
    if (this.rssiValid()) {
      return '广播';
    }
    return '';
  }

  rssiValue(): number {
    if (this.nearCar && this.rssiValid()) {
      return this.rssiShow;
    }
    if (this.phoneFresh()) {
      return this.phoneRssi;
    }
    if (this.rssiValid()) {
      return this.rssiShow;
    }
    return 0;
  }

  trendColor(): string {
    if (this.rssiTrend > 0) {
      return '#34D399';
    }
    return this.rssiTrend < 0 ? '#F59E0B' : '#9CA3AF';
  }

  rssiMeters(): number {
    if (this.bleRssi >= 0) {
      return -1;
    }
    const d = Math.pow(10, (-59 - this.bleRssi) / 22);
    return Math.round(Math.max(1, Math.min(60, d)));
  }

  /** 罗盘：用系统 ORIENTATION 的 alpha（华为自己的指南针也是这套；ROTATION_VECTOR 在本表上差 150° 且漂，别用） */
  startCompass(): void {
    if (this.compassOn) {
      return;
    }
    try {
      sensor.on(sensor.SensorId.ORIENTATION, (d: sensor.OrientationResponse) => {
        this.plainDeg = norm360(d.alpha);
        this.applyHeading();
      }, { interval: 100000000 });
      // 加速度判「表盘是否放平」：平放时重力压在 z 轴，抬腕竖直时 z 分量趋近 0
      sensor.on(sensor.SensorId.ACCELEROMETER, (a: sensor.AccelerometerResponse) => {
        const g = Math.sqrt(a.x * a.x + a.y * a.y + a.z * a.z);
        if (g > 0.1) {
          const c = Math.min(1, Math.abs(a.z) / g);
          this.tilt = Math.acos(c) * 180 / Math.PI;
        }
      }, { interval: 200000000 });
      this.compassOn = true;
    } catch (e) {
      const err = e as BusinessError;
      this.compassDeg = -1;
      this.bleMsg = '罗盘不可用(' + err.code + ')，只显示方位';
    }
  }

  /** 朝向：系统值 → 走动时用 GPS 航向纠偏 → 圆形低通 → 指针 */
  applyHeading(): void {
    let h = this.plainDeg;
    if (h < 0) {
      return;
    }
    const rad = h * Math.PI / 180;
    // 圆形低通：磁力计单拍抖动很常见，直接跟会让箭头乱跳
    if (!this.cInit) {
      this.cInit = true;
      this.cSin = Math.sin(rad);
      this.cCos = Math.cos(rad);
    } else {
      this.cSin = this.cSin * 0.8 + Math.sin(rad) * 0.2;
      this.cCos = this.cCos * 0.8 + Math.cos(rad) * 0.2;
    }
    const deg = norm360(Math.atan2(this.cSin, this.cCos) * 180 / Math.PI);
    this.compassDeg = deg;
    if (this.brgToCar >= 0) {
      this.needle = blendAngle(this.needle, this.brgToCar - deg, 0.35);
    }
    if (Date.now() - this.lastCompassLog > 2000) {
      this.lastCompassLog = Date.now();
      console.info('[compass] raw=' + this.plainDeg.toFixed(0) + ' → ' + deg.toFixed(0));
    }
  }

  stopCompass(): void {
    if (!this.compassOn) {
      return;
    }
    this.compassOn = false;
    try {
      sensor.off(sensor.SensorId.ORIENTATION);
    } catch (e) {
      // 已经停了
    }
    try {
      sensor.off(sensor.SensorId.ACCELEROMETER);
    } catch (e) {
      // 已经停了
    }
  }

  /** 手表自己的定位：只用来算「车在哪边、多远」 */
  async locate(): Promise<void> {
    if (this.park === null) {
      return;
    }
    try {
      const loc = await geoLocationManager.getCurrentLocation({
        priority: geoLocationManager.LocationRequestPriority.FIRST_FIX,
        scenario: geoLocationManager.LocationRequestScenario.UNSET,
        timeoutMs: 4000
      });
      this.onLoc(loc);
    } catch (e) {
      // 室内单次定位失败常见，保留上一拍的距离，别让指针消失
    }
  }

  /** 一次定位结果：按精度加权平滑位置 → 距离每拍都更新，方位走够 2 米才重算 */
  private onLoc(loc: geoLocationManager.Location): void {
    if (this.park === null || !this.park.ok) {
      return;
    }
    // 【b6119】loc.direction 的单位 SDK 没写明，之前按度混进罗盘会把方位带偏；
    // 现在只记日志、不参与计算，等实测确认单位再说
    if (loc.speed > 0.5 && Date.now() - this.lastLocLog > 3000) {
      this.lastLocLog = Date.now();
      console.info('[loc] speed=' + loc.speed.toFixed(2) + ' dir=' + loc.direction.toFixed(1)
        + ' acc=' + loc.accuracy.toFixed(0) + ' brg=' + this.brgToCar.toFixed(0)
        + ' heading=' + this.compassDeg.toFixed(0) + ' needle=' + this.needle.toFixed(0));
    }
    this.accM = loc.accuracy;
    if (Date.now() - this.lastLocLog > 5000) {
      this.lastLocLog = Date.now();
      console.info('[park] dist=' + this.distM.toFixed(0) + ' acc=' + loc.accuracy.toFixed(0)
        + ' src=' + (this.blePos() ? 'ble' : (this.park !== null ? this.park.src : '')));
    }
    // 精度 40 米以上的点一律不要（原来 50 米还收，锚点能被带偏 40 米）
    if (loc.accuracy > 40) {
      return;
    }
    if (!this.posInit) {
      // 首点：≤25 米立刻用；不够好就记下最好的一拍、最多等 3 拍，别拿粗定位当起点
      this.fixTries++;
      if (loc.accuracy < this.bestAcc) {
        this.bestAcc = loc.accuracy;
        this.bestLat = loc.latitude;
        this.bestLon = loc.longitude;
      }
      if (loc.accuracy > 25 && this.fixTries < 3) {
        return;
      }
      this.posInit = true;
      if (this.bestAcc < loc.accuracy) {
        this.posLat = this.bestLat;
        this.posLon = this.bestLon;
      } else {
        this.posLat = loc.latitude;
        this.posLon = loc.longitude;
      }
      this.brgLat = this.posLat;
      this.brgLon = this.posLon;
    } else {
      // 精度越好权重越大、收敛越快；比上一拍差一半以上时压到 0.15，不被粗定位拽走
      let w = Math.min(0.8, Math.max(0.2, 25 / Math.max(loc.accuracy, 5)));
      if (this.accPrev > 0 && loc.accuracy > this.accPrev * 1.5) {
        w = 0.15;
      }
      this.accPrev = loc.accuracy;
      this.posLat = this.posLat + (loc.latitude - this.posLat) * w;
      this.posLon = this.posLon + (loc.longitude - this.posLon) * w;
    }
    this.posRef(this.posLat, this.posLon);
  }

  /** 车点用的是哪一路：车端蓝牙 5 分钟内有位置就用它，否则用服务器停车点 */
  private carLat(): number {
    if (this.bleAt > 0 && Date.now() - this.bleAt < 300000) {
      return this.bleLat;
    }
    return this.park !== null ? this.park.lat : 0;
  }

  private carLon(): number {
    if (this.bleAt > 0 && Date.now() - this.bleAt < 300000) {
      return this.bleLon;
    }
    return this.park !== null ? this.park.lon : 0;
  }

  private blePos(): boolean {
    return this.bleAt > 0 && Date.now() - this.bleAt < 300000;
  }

  private posRef(lat: number, lon: number): void {
    if (this.park === null || !this.park.ok) {
      return;
    }
    const d = this.distance(lat, lon, this.carLat(), this.carLon());
    this.distM = d.dist;
    // 站着不动时坐标噪声会让方位疯狂摆，走够 2 米才更新方位
    const moved = this.distance(this.brgLat, this.brgLon, this.posLat, this.posLon).dist;
    if (this.brgToCar < 0 || moved > 2) {
      this.brgLat = this.posLat;
      this.brgLon = this.posLon;
      this.brgToCar = d.bearing;
      this.distDir = bearingText(d.bearing);
    }
    if (this.compassDeg >= 0 && this.brgToCar >= 0) {
      this.needle = blendAngle(this.needle, this.brgToCar - this.compassDeg, 0.35);
    }
  }

  /** 页面在前台时用 1 秒连续定位，指针距离跟着人走；退后台就退订 */
  startLocStream(): void {
    if (this.locStreamOn) {
      return;
    }
    try {
      const req: geoLocationManager.ContinuousLocationRequest = {
        interval: 1,
        locationScenario: geoLocationManager.UserActivityScenario.NAVIGATION
      };
      geoLocationManager.on('locationChange', req, (loc: geoLocationManager.Location) => {
        this.onLoc(loc);
      });
      this.locStreamOn = true;
      console.info('[loc] 连续定位已订阅（1 秒）');
    } catch (e) {
      const err = e as BusinessError;
      console.info('[loc] 连续定位订阅失败 ' + err.code + '，退回 10 秒轮询');
      this.locStreamOn = false;
    }
  }

  /** 每 3 秒一次单次定位：连续定位被系统压到 10~21 秒，靠这个把距离刷新拉回 3 秒级 */
  private startFastLoc(): void {
    if (this.fastLocTimer !== 0) {
      return;
    }
    this.fastLocTimer = setInterval(() => {
      this.quickFix();
    }, 3000);
  }

  private stopFastLoc(): void {
    if (this.fastLocTimer !== 0) {
      clearInterval(this.fastLocTimer);
      this.fastLocTimer = 0;
    }
  }

  /** 单次定位走缓存优先，2.5 秒拿不到就放弃，不阻塞界面 */
  private async quickFix(): Promise<void> {
    try {
      const loc = await geoLocationManager.getCurrentLocation({
        priority: geoLocationManager.LocationRequestPriority.FIRST_FIX,
        scenario: geoLocationManager.LocationRequestScenario.UNSET,
        timeoutMs: 2500
      });
      if (loc !== undefined && loc !== null) {
        this.onLoc(loc);
      }
    } catch (e) {
      // 室内单次定位失败很常见，等下一拍
    }
  }

  stopLocStream(): void {
    if (!this.locStreamOn) {
      return;
    }
    this.locStreamOn = false;
    try {
      geoLocationManager.off('locationChange');
    } catch (e) {
      // 已经停了
    }
  }

  distance(lat1: number, lon1: number, lat2: number, lon2: number): DistResult {
    const R = 6371000;
    const rad = Math.PI / 180;
    const dLat = (lat2 - lat1) * rad;
    const dLon = (lon2 - lon1) * rad;
    const a = Math.sin(dLat / 2) * Math.sin(dLat / 2)
      + Math.cos(lat1 * rad) * Math.cos(lat2 * rad) * Math.sin(dLon / 2) * Math.sin(dLon / 2);
    const dist = 2 * R * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
    const y = Math.sin(dLon) * Math.cos(lat2 * rad);
    const x = Math.cos(lat1 * rad) * Math.sin(lat2 * rad)
      - Math.sin(lat1 * rad) * Math.cos(lat2 * rad) * Math.cos(dLon);
    const brg = (Math.atan2(y, x) / rad + 360) % 360;
    return { dist: dist, bearing: brg };
  }

  keepScreen(on: boolean): void {
    if (this.keepOn === on) {
      return;
    }
    this.keepOn = on;
    console.info('[keep] 屏幕常亮=' + on);
    const ctx = getContext(this);
    window.getLastWindow(ctx).then((w: window.Window) => {
      w.setWindowKeepScreenOn(on);
    }).catch(() => {
      // 拿不到窗口就算了，不影响主流程
    });
  }

  async askPerms(): Promise<void> {
    try {
      const at = abilityAccessCtrl.createAtManager();
      const perms: Permissions[] = ['ohos.permission.ACCESS_BLUETOOTH',
        'ohos.permission.APPROXIMATELY_LOCATION', 'ohos.permission.LOCATION',
        'ohos.permission.ACCESS_NEARLINK'];
      const ctx = getContext(this) as common.UIAbilityContext;
      await at.requestPermissionsFromUser(ctx, perms);
    } catch (e) {
      this.bleMsg = '权限申请失败: ' + (e as Error).message;
    }
  }

  async autoStart(): Promise<void> {
    if (this.bleOn || this.bleBusy) {
      return;
    }
    if (!this.bridge.hasKey()) {
      this.bleState = '未启动 · 缺钥匙';
      return;
    }
    this.bleBusy = true;
    const err = await this.bridge.start();
    this.bleBusy = false;
    if (err.length > 0) {
      this.bleState = '启动失败';
      this.bleMsg = err;
      return;
    }
    this.bleOn = true;
    this.bleState = '扫描中…';
  }

  async importKey(): Promise<void> {
    const put = (m: string): void => {
      this.bleMsg = m;
      const t = new Date().toTimeString().substring(0, 8);
      this.logs = this.logs.concat([t + ' ' + m]).slice(-80);
    };
    this.importer.onLog = put;
    put('找手机中（手机要停在手表钥匙页）');
    const err = await this.importer.run();
    if (err.length > 0) {
      put('✗ ' + err);
    } else {
      const dev: string = Store.str('deviceId', '');
      if (dev.length === 0) {
        // 没有设备号 → 握手体会比真车短 18 字节，车端认但会话绑不上，sync 会被无视
        put('✗ 导入不完整：缺设备号，请用手机最新版重新导入');
        return;
      }
      put('✓ 钥匙已导入 · 设备号 ' + dev.substring(0, 6) + '…');
      // 引擎已经把旧钥匙读进内存了：不停掉重启，新设备号要等下次开 App 才生效
      this.bridge.stop('换钥匙重启');
      this.bleOn = false;
      this.autoStart();
    }
  }

  async uploadLogs(auto: boolean): Promise<void> {
    const st = this.st;
    const head: string[] = [
      '# 哪吒手表日志',
      '# 型号: ' + deviceInfo.productModel,
      '# 系统: ' + deviceInfo.osFullName,
      '# 时间: ' + new Date().toISOString(),
      '# 钥匙: ' + (this.bridge.hasKey() ? '已导入' : '未导入'),
      '# 蓝牙: ' + this.bleState,
      '# 车况: ' + (st !== null ? st.lock.text : '无'),
      ''
    ];
    const text = head.concat(this.logs).join('\n');
    if (!auto) {
      this.bleMsg = '上传中…';
    }
    const ok: boolean = await WatchLog.autoUpload(text);
    if (!auto) {
      this.bleMsg = ok ? '✓ 日志已上传' : '✗ 上传失败（网络不通？）';
    }
    if (ok) {
      this.logs = this.logs.concat([new Date().toTimeString().substring(0, 8) + ' 日志已上传']).slice(-80);
    }
  }

  lockColor(): ResourceColor {
    if (this.st === null) {
      return '#8A8A8E';
    }
    if (this.st.lock.text.indexOf('已闭锁') >= 0) {
      return '#34D399';
    }
    if (this.st.lock.text.indexOf('已解锁') >= 0) {
      return '#FBBF24';
    }
    return '#8A8A8E';
  }

  @Builder
  pageStatus() {
    Column({ space: 5 }) {
      Text(this.st !== null ? this.st.lock.text : (this.err.length > 0 ? '离线' : '读取中'))
        .fontSize(26)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.lockColor())
      Row({ space: 8 }) {
        Text(this.st !== null ? this.st.drive.gearText : '—').fontSize(12).fontColor('#E5E7EB')
        Text(this.st !== null
          ? (this.st.drive.speed > 0.5 ? (this.st.drive.speed.toFixed(0) + ' km/h') : '静止')
          : '')
          .fontSize(12).fontColor('#9CA3AF')
        if (this.st !== null && this.st.charge.charging) {
          Text('充电中').fontSize(12).fontColor('#60A5FA')
        }
      }
      // 解锁/上锁放在首页：抬腕就能按，不用再滑到第 3 页
      Row({ space: 10 }) {
        Button('解 锁')
          .fontSize(17).fontWeight(FontWeight.Medium)
          .height(56).width('46%')
          .backgroundColor('#047857')
          .enabled(this.bleOn)
          .onClick(() => {
            this.bridge.unlock().then((m: string) => {
              this.bleMsg = m;
            });
          })
        Button('上 锁')
          .fontSize(17).fontWeight(FontWeight.Medium)
          .height(56).width('46%')
          .backgroundColor('#9A3412')
          .enabled(this.bleOn)
          .onClick(() => {
            this.bridge.lock().then((m: string) => {
              this.bleMsg = m;
            });
          })
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      if (this.st !== null) {
        Text('车外 ' + this.st.env.outsideTemp.toFixed(0) + '° · 车内 '
          + this.st.env.insideTemp.toFixed(0) + '°')
          .fontSize(11).fontColor('#9CA3AF')
      }
      Text(this.lastOkAt > 0 ? (this.bleState + ' · 更新 ' + ago(this.lastOkAt)) : this.bleState)
        .fontSize(10).fontColor('#6B7280')
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%').height('100%')
    .padding({ left: '14%', right: '14%', top: '10%', bottom: '20%' })
    .justifyContent(FlexAlign.Center)
    .onClick(() => {
      this.refresh();
    })
  }

  @Builder
  pagePark() {
    Column() {
      Row() {
        Text('停车位置').fontSize(9).fontColor('#9CA3AF')
        Blank()
        if (this.park !== null && this.park.ok) {
          Text(ago(this.park.ts * 1000)).fontSize(11).fontColor('#F3F4F6')
        }
      }
      .width('66%')

      if (this.park !== null && this.park.ok) {
        Text(this.park.detail.length > 0 ? this.park.detail : this.park.address)
          .fontSize(9).fontColor('#9CA3AF')
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%').textAlign(TextAlign.Center)
          .margin({ top: 2 })
        if (this.blePos()) {
          Text('定位·车端蓝牙').fontSize(8).fontColor('#60A5FA')
        }

        if (this.distM >= 0) {
          if (!this.nearCar && this.compassDeg >= 0 && this.distM >= Math.max(12, this.accM * 0.8)) {
            Stack() {
              Circle({ width: 86, height: 86 })
                .fillOpacity(0)
                .stroke('#1F2937')
                .strokeWidth(1)
              SymbolGlyph($r('sys.symbol.location_north_up_right_fill'))
                .fontSize(56)
                .fontColor(['#60A5FA'])
                .translate({ x: -2.85, y: 3.45 })
            }
            .width(86).height(86)
            .rotate({ x: 0, y: 0, z: 1, angle: this.needle - 45 })
            .margin({ top: 6, bottom: 4 })
          } else if (this.nearCar) {
            Stack() {
              Circle({ width: 82, height: 82 })
                .fillOpacity(0)
                .stroke('#34D399')
                .strokeWidth(3)
              Text('就在车边').fontSize(12).fontColor('#34D399')
            }
            .width(86).height(86)
            .margin({ top: 6, bottom: 4 })
          } else {
            Stack() {
              Circle({ width: 82, height: 82 })
                .fillOpacity(0)
                .stroke('#34D399')
                .strokeWidth(2)
              Text('往四周找').fontSize(12).fontColor('#34D399')
            }
            .width(86).height(86)
            .margin({ top: 6, bottom: 4 })
          }
        }

        Row() {
          Column({ space: 1 }) {
            if (this.distM < 0) {
              Text('定位中…').fontSize(11).fontColor('#6B7280')
            } else if (this.nearCar) {
              Text('约 ' + this.rssiMeters() + ' 米')
                .fontSize(18).fontWeight(FontWeight.Medium).fontColor('#34D399')
              Text('蓝牙').fontSize(9).fontColor('#6B7280')
            } else {
              Text(distText(this.distM, this.accM))
                .fontSize(18).fontWeight(FontWeight.Medium).fontColor('#60A5FA')
              Text(this.distM >= Math.max(12, this.accM * 0.8)
                ? (this.compassDeg >= 0 ? this.distDir + '方向' : this.distDir)
                : (this.accM >= 15 ? '精度 ±' + Math.round(this.accM) + ' 米' : 'GPS'))
                .fontSize(9).fontColor('#9CA3AF')
            }
          }
          .alignItems(HorizontalAlign.Start)

          Blank()

          Column({ space: 1 }) {
            if (this.rssiValue() < 0) {
              Text(this.rssiLabel() + ' ' + this.rssiValue() + ' dBm')
                .fontSize(13).fontColor(this.trendColor())
              Text(this.rssiTrend > 0 ? '▲ 靠近' : (this.rssiTrend < 0 ? '▼ 远离' : '· 稳定'))
                .fontSize(9).fontColor(this.trendColor())
            } else if (this.tilt > 45) {
              Text('放平手腕').fontSize(10).fontColor('#6B7280')
              Text('更准').fontSize(9).fontColor('#6B7280')
            } else {
              Text('— dBm').fontSize(14).fontColor('#4B5563')
              Text('无读数').fontSize(9).fontColor('#4B5563')
            }
          }
          .alignItems(HorizontalAlign.End)
        }
        .width('74%')
        .padding({ left: 2, right: 2 })
      } else {
        Text('暂无停车记录').fontSize(14).fontColor('#6B7280')
      }
    }
    .width('100%').height('100%')
    .padding({ left: '9%', right: '9%', top: '7%', bottom: '7%' })
    .justifyContent(FlexAlign.Center)
    .onClick(() => {
      this.refresh();
      this.locate();
    })
  }

  @Builder
  pageKey() {
    Column({ space: 6 }) {
      Text('钥匙').fontSize(11).fontColor('#9CA3AF')
      Text(this.bridge.hasKey() ? '已导入' : '未导入')
        .fontSize(15).fontColor(this.bridge.hasKey() ? '#34D399' : '#FBBF24')
      Button(this.bridge.hasKey() ? '重新导入' : '从手机导入')
        .fontSize(12).height(32).width('72%')
        .backgroundColor('#1F2937')
        .onClick(() => {
          this.importKey();
        })
      Button('上传日志')
        .fontSize(12).height(32).width('72%')
        .backgroundColor('#111827')
        .onClick(() => {
          this.uploadLogs(false);
        })
      if (this.bleMsg.length > 0) {
        Text(this.bleMsg)
          .fontSize(9)
          .fontColor(this.bleMsg.indexOf('✓') === 0 ? '#34D399' : '#FBBF24')
          .maxLines(2)
          .width('100%')
      }
      Column({ space: 2 }) {
        ForEach(this.logs.slice(-4), (l: string) => {
          Text(l).fontSize(9).fontColor('#6B7280')
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }, (l: string) => l)
      }
      .width('100%').alignItems(HorizontalAlign.Start)
    }
    .width('100%').height('100%')
    .padding({ left: '12%', right: '12%', top: '10%', bottom: '20%' })
    .justifyContent(FlexAlign.Center)
  }

  build() {
    Swiper() {
      this.pageStatus()
      this.pagePark()
      this.pageKey()
    }
    .indicator(new DotIndicator().color('#4B5563').selectedColor('#E5E7EB'))
    .loop(false)
    .width('100%')
    .height('100%')
    .backgroundColor('#000000')
  }
}

interface DistResult {
  dist: number;
  bearing: number;
}
