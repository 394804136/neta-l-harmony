/**
 * 车辆当前位置（数据来自 NAS 上的 Traccar 采集服务 /car）
 *
 * 服务端：GET http://neta.example.com:2999/car
 * 返回：最新一条位置 + 逆地理地址 + 最近的常停车点
 * 说明：车机熄火断电 → 位置是"最后一次上报"，也就是停车位置，够用。
 */
import { http } from '@kit.NetworkKit';
import { Store } from './Store';

export interface NearestSpot {
  idx: number;
  name: string;
  distance: number;
  inFence: boolean;
}

export interface CarLoc {
  ok: boolean;
  time: string;
  lat: number;
  lon: number;
  /** 速度（km/h，服务端已从 Traccar 的"节"换算过来） */
  speed: number;
  /** 是否真的在行驶（服务端按"新鲜度 + 近几条均值"判定；老服务端没有这个字段） */
  moving?: boolean;
  accuracy: number;
  address: string;
  ageSec: number;
  nearest: NearestSpot | null;
}

/** 手机上报位置（服务端 /phoneloc 的返回） */
export interface PhoneLoc {
  ok: boolean;
  lat: number;
  lon: number;
  detail: string;
  address: string;
  kind: string;
  ageSec: number;
  acc: number;      // 精度半径（米），0 = 未知
  src: string;      // cache = 系统缓存位置 / fresh = 现取
}

export class CarLocApi {
  // 【2026-10-24 18:2x】公网放最前：LAN/EasyTier 不在家时必然超时（现场每次启动白等 8 秒）
  static HOSTS: string[] = ['https://neta.example.com:10845', 'http://192.168.1.10:2999', 'http://10.0.0.1:2999'];

    /** 上次成功的 host 下标（粘住，别每次都先撞家里 LAN 浪费 4 秒） */
    static lastOkHost: number = CarLocApi.loadHost();

  static async getTextRaw(url: string, connectMs: number = 4000,
      readMs: number = 8000): Promise<string> {
    const req = http.createHttp();
    try {
      const r = await req.request(url, {
        method: http.RequestMethod.GET,
        connectTimeout: connectMs,
        readTimeout: readMs,
        expectDataType: http.HttpDataType.STRING,
        // 【2026-10-24 17:4x】强制 IPv4：域名 AAAA 指向过期地址，
        // 手机双栈优先 IPv6 → 现场三个地址全 Operation timeout
        addressFamily: http.AddressFamily.ONLY_V4,
      });
      if (r.responseCode !== 200) {
        throw new Error('HTTP ' + r.responseCode);
      }
      return r.result as string;
    } finally {
      req.destroy();
    }
  }

  /** POST JSON（用于上报手机定位）；成功返回响应文本，失败抛错 */
  static async postJson(pathAndQuery: string, body: string): Promise<string> {
    const order = CarLocApi.hostOrder();
    let lastErr = '';
    for (let oi = 0; oi < order.length; oi++) {
      const hi = order[oi];
      const req = http.createHttp();
      try {
        const r = await req.request(CarLocApi.HOSTS[hi] + pathAndQuery, {
          method: http.RequestMethod.POST,
          header: { 'Content-Type': 'application/json' } as Record<string, string>,
          extraData: body,
          connectTimeout: 4000,
          readTimeout: 8000,
          expectDataType: http.HttpDataType.STRING,
          addressFamily: http.AddressFamily.ONLY_V4,
        });
        if (r.responseCode === 200) {
          CarLocApi.lastOkHost = hi;
          return r.result as string;
        }
        lastErr = 'HTTP ' + r.responseCode;
      } catch (e) {
        lastErr = (e as Error).message;
      } finally {
        req.destroy();
      }
    }
    throw new Error(lastErr);
  }

  /** 拉「手机上报位置」的完整信息（用于车况页显示 + 本机地图打开） */
  static async getPhoneLocInfo(): Promise<PhoneLoc> {
    const empty: PhoneLoc = { ok: false, lat: 0, lon: 0, detail: '', address: '', kind: '', ageSec: 0, acc: 0, src: '' };
    const order = CarLocApi.hostOrder();
    for (let oi = 0; oi < order.length; oi++) {
      const hi = order[oi];
      try {
        const txt = await CarLocApi.getTextRaw(CarLocApi.HOSTS[hi] + '/phoneloc', 4000, 8000);
        const o = JSON.parse(txt) as Record<string, Object>;
        if (o['ok'] !== true) {
          return empty;
        }
        CarLocApi.lastOkHost = hi;
        return {
          ok: true,
          lat: Number(o['lat']),
          lon: Number(o['lon']),
          detail: o['detail'] !== undefined ? String(o['detail']) : '',
          address: o['address'] !== undefined ? String(o['address']) : '',
          kind: o['kind'] !== undefined ? String(o['kind']) : '',
          ageSec: o['ageSec'] !== undefined ? Number(o['ageSec']) : 0,
          acc: o['acc'] !== undefined ? Number(o['acc']) : 0,
          src: o['src'] !== undefined ? String(o['src']) : '',
        };
      } catch (e) {
        // 换下一个地址
      }
    }
    return empty;
  }

  /** 最近一次手机上报的位置（服务端已带详细地址） */
  /** 拉当前位置；失败时退回缓存 */
  /** HOSTS 访问顺序：上次成功的排最前，其余保持原序（别每次都从家里 LAN 先撞 4 秒） */
    /** 上次成功的 host 从 Store 读回（跨启动也记住，别每次先撞家里 LAN） */
    static loadHost(): number {
      // 【2026-10-24 18:2x】存 URL 而非下标（HOSTS 顺序调整过，旧下标会指到错误地址）
      const u = Store.str('carLocHostUrl', '');
      if (u.length === 0) {
        return -1;
      }
      for (let i = 0; i < CarLocApi.HOSTS.length; i++) {
        if (CarLocApi.HOSTS[i] === u) {
          return i;
        }
      }
      return -1;
    }

    static saveHost(idx: number): void {
      if (idx >= 0 && idx < CarLocApi.HOSTS.length) {
        Store.setStr('carLocHostUrl', CarLocApi.HOSTS[idx]);
      }
    }

  /**
   * 【2026-10-28 20:3x】失败的 host 记一段时间黑名单，别再排在前面白等 4~8 秒。
   * 依据：日志里 `拉取位置失败 …Operation timeout` 出现 46 次，全是公网/LAN 切换时
   * 对不可达地址的固定超时；每次都要等满 connectTimeout 才换下一个，位置显示明显变慢。
   */
  static deadUntil: number[] = [0, 0, 0];
  /**
   * 【2026-11-06 11:1x 日志实证】手机侧每 60 秒拉一次 /car，内网两个地址常常不可达
   * （手机在移动数据、EasyTier 没起），却每轮都被试一遍 → 一小时 127 条「拉取位置失败」，
   * 每条背后还白等 4 秒 connectTimeout，位置显示被拖慢，日志也被噪音淹没。
   * 现在：连续失败 >= 3 次的地址在 DEAD_MS 内直接跳过（不试、不记），到期后再试一次；
   *      失败日志只在第 1 次与第 10/20/30… 次时打，降噪 10 倍。
   */
  static failCount: number[] = [0, 0, 0];
  static DEAD_MS: number = 30 * 60 * 1000;

  static markDead(i: number): void {
    if (i >= 0 && i < CarLocApi.deadUntil.length) {
      CarLocApi.deadUntil[i] = Date.now() + CarLocApi.DEAD_MS;
    }
  }

  static markAlive(i: number): void {
    if (i >= 0 && i < CarLocApi.deadUntil.length) {
      CarLocApi.deadUntil[i] = 0;
    }
  }

  static hostOrder(): number[] {
    const out: number[] = [];
    const dead: number[] = [];
    // ① 上次成功的那个排第一 —— 但【2026-11-06 06:4x】必须过黑名单：
    //    日志实证 10 份上传日志 449 次「拉取位置失败 http://10.0.0.1:2999」、
    //    零成功：手机不在 EasyTier 时该地址必然超时，而它正被存成 lastOkHost，
    //    每次拉位置都先白等一个 connectTimeout（4~8 秒）。死掉的 lastOkHost 不再插队。
    if (CarLocApi.lastOkHost >= 0 && CarLocApi.lastOkHost < CarLocApi.HOSTS.length) {
      if (CarLocApi.deadUntil[CarLocApi.lastOkHost] > Date.now()) {
        dead.push(CarLocApi.lastOkHost);
      } else {
        out.push(CarLocApi.lastOkHost);
      }
    }
    // ② 其余可用的（没进黑名单的）
    for (let i = 0; i < CarLocApi.HOSTS.length; i++) {
      if (i === CarLocApi.lastOkHost) {
        continue;
      }
      if (CarLocApi.deadUntil[i] > Date.now()) {
        dead.push(i);
      } else {
        out.push(i);
      }
    }
    // ③ 黑名单里的垫在最后（万一全挂，还是得试一遍）
    for (let i = 0; i < dead.length; i++) {
      out.push(dead[i]);
    }
    return out;
  }

  static async fetch(log: (m: string) => void): Promise<CarLoc | null> {
      const order = CarLocApi.hostOrder();
      for (let oi = 0; oi < order.length; oi++) {
        const i = order[oi];
      if (CarLocApi.failCount[i] >= 3 && CarLocApi.deadUntil[i] > Date.now()) {
        continue;   // 已判定不可达：这轮不试、不打日志、不白等超时
      }
      try {
        const txt = await CarLocApi.getTextRaw(CarLocApi.HOSTS[i] + '/car');
        const loc = JSON.parse(txt) as CarLoc;
        if (loc.ok) {
          Store.setStr('carLocJson', txt);
            CarLocApi.lastOkHost = i;
            CarLocApi.markAlive(i);
            CarLocApi.failCount[i] = 0;
            CarLocApi.saveHost(i);
          log('[loc] 车辆位置: ' + loc.address + '（' + Math.floor(loc.ageSec / 60) + ' 分钟前）');
          return loc;
        }
      } catch (e) {
        CarLocApi.markDead(i);
        CarLocApi.failCount[i] = CarLocApi.failCount[i] + 1;
        const n = CarLocApi.failCount[i];
        if (n === 1 || n % 10 === 0) {
          log('[loc] 拉取位置失败 ' + CarLocApi.HOSTS[i] + '（连续 ' + n + ' 次）: ' + (e as Error).message);
          if (n >= 3) {
            log('[loc] ' + CarLocApi.HOSTS[i] + ' 连续 ' + n + ' 次不可达 → 30 分钟内不再尝试');
          }
        }
      }
    }
    const cached = CarLocApi.cached();
    if (cached !== null) {
      log('[loc] 用缓存的位置');
    }
    return cached;
  }

  static cached(): CarLoc | null {
    const raw = Store.str('carLocJson', '');
    if (raw.length === 0) {
      return null;
    }
    try {
      return JSON.parse(raw) as CarLoc;
    } catch (e) {
      return null;
    }
  }
}
