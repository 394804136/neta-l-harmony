import { http } from '@kit.NetworkKit';

/** 手表端只读取 NAS 已经算好的车况快照，不碰蓝牙、不碰云控签名 */
const HOSTS: string[] = [
  'https://neta.example.com:10845',
  'http://192.168.1.10:2999'
];

export interface LockInfo {
  all: boolean;
  text: string;
}

export interface DriveInfo {
  gear: number;
  gearText: string;
  speed: number;
  odo: number;
}

export interface EnvInfo {
  insideTemp: number;
  outsideTemp: number;
}

export interface ChargeInfo {
  charging: boolean;
  gun: boolean;
}

export interface ParkLoc {
  lat: number;
  lon: number;
  acc: number;
  ts: number;
  kind: string;
}

export interface CarStatus {
  ok: boolean;
  ts: number;
  ageMs: number;
  truthOk: boolean;
  lock: LockInfo;
  drive: DriveInfo;
  env: EnvInfo;
  charge: ChargeInfo;
  parkTs: number;
  parkLoc: ParkLoc | null;
}

export interface FetchResult {
  ok: boolean;
  status: CarStatus | null;
  err: string;
  ms: number;
}

function num(o: Record<string, Object>, k: string, dft: number): number {
  const v = o[k];
  if (typeof v === 'number') {
    return v as number;
  }
  return dft;
}

function str(o: Record<string, Object>, k: string, dft: string): string {
  const v = o[k];
  if (typeof v === 'string') {
    return v as string;
  }
  return dft;
}

function sub(o: Record<string, Object>, k: string): Record<string, Object> {
  const v = o[k];
  if (v !== null && v !== undefined && typeof v === 'object') {
    return v as Record<string, Object>;
  }
  return {};
}

function parse(text: string): CarStatus | null {
  try {
    const root = JSON.parse(text) as Record<string, Object>;
    const lock = sub(root, 'lock');
    const drive = sub(root, 'drive');
    const env = sub(root, 'env');
    const charge = sub(root, 'charge');
    const plRaw = root['parkLoc'];
    let pl: ParkLoc | null = null;
    if (plRaw !== null && plRaw !== undefined && typeof plRaw === 'object') {
      const p = plRaw as Record<string, Object>;
      pl = {
        lat: num(p, 'lat', 0),
        lon: num(p, 'lon', 0),
        acc: num(p, 'acc', 0),
        ts: num(p, 'ts', 0),
        kind: str(p, 'kind', '')
      };
    }
    const st: CarStatus = {
      ok: root['ok'] === true,
      ts: num(root, 'ts', 0),
      ageMs: num(root, 'ageMs', 0),
      truthOk: root['truthOk'] === true,
      lock: { all: lock['all'] === true, text: str(lock, 'text', '未知') },
      drive: {
        gear: num(drive, 'gear', 0),
        gearText: str(drive, 'gearText', '—'),
        speed: num(drive, 'speed', 0),
        odo: num(drive, 'odo', 0)
      },
      env: { insideTemp: num(env, 'insideTemp', 0), outsideTemp: num(env, 'outsideTemp', 0) },
      charge: { charging: charge['charging'] === true, gun: charge['gun'] === true },
      parkTs: num(root, 'parkTs', 0),
      parkLoc: pl
    };
    return st;
  } catch (e) {
    return null;
  }
}

export interface ParkDetail {
  ok: boolean;
  lat: number;
  lon: number;
  ts: number;
  acc: number;
  kind: string;
  src: string;      // spot=吸附到常停车点 / median=同簇中位 / single=单点
  detail: string;
  address: string;
}

/** 停车位置详情：地址是 NAS 逆地理出来的，比坐标好认 */
export async function fetchParkDetail(): Promise<ParkDetail> {
  let lastErr = '';
  for (const host of HOSTS) {
    const req = http.createHttp();
    try {
      const resp = await req.request(host + '/phoneloc', {
        method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 4000,
        readTimeout: 4000,
        header: { 'Accept': 'application/json' }
      });
      if (resp.responseCode === 200 && typeof resp.result === 'string') {
        const o = JSON.parse(resp.result as string) as Record<string, Object>;
        const d: ParkDetail = {
          ok: o['ok'] === true,
          lat: typeof o['lat'] === 'number' ? (o['lat'] as number) : 0,
          lon: typeof o['lon'] === 'number' ? (o['lon'] as number) : 0,
          ts: typeof o['ts'] === 'number' ? (o['ts'] as number) : 0,
          acc: typeof o['acc'] === 'number' ? (o['acc'] as number) : 0,
          kind: typeof o['kind'] === 'string' ? (o['kind'] as string) : '',
          src: typeof o['src'] === 'string' ? (o['src'] as string) : '',
          detail: typeof o['detail'] === 'string' ? (o['detail'] as string) : '',
          address: typeof o['address'] === 'string' ? (o['address'] as string) : ''
        };
        if (d.ok) {
          return d;
        }
        lastErr = '无停车记录';
      } else {
        lastErr = 'HTTP ' + resp.responseCode;
      }
    } catch (e) {
      lastErr = (e as Error).message;
    } finally {
      req.destroy();
    }
  }
  return { ok: false, lat: 0, lon: 0, ts: 0, acc: 0, kind: '', src: '', detail: lastErr, address: '' };
}

export async function fetchStatus(): Promise<FetchResult> {
  const t0 = Date.now();
  let lastErr = '';
  for (const host of HOSTS) {
    const req = http.createHttp();
    try {
      const resp = await req.request(host + '/car/status', {
        method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 4000,
        readTimeout: 4000,
        header: { 'Accept': 'application/json' }
      });
      if (resp.responseCode === 200 && typeof resp.result === 'string') {
        const st = parse(resp.result as string);
        // 服务器自己都说 ok=false（车机离线时就是这形态）→ 不能当成拿到了车况，
        // 否则界面会显示「未知 / 车外 0°」这种假数据
        if (st !== null && st.ok) {
          return { ok: true, status: st, err: '', ms: Date.now() - t0 };
        }
        lastErr = st === null ? '解析失败' : '车况不可用（车机离线）';
      } else {
        lastErr = 'HTTP ' + resp.responseCode;
      }
    } catch (e) {
      lastErr = (e as Error).message;
    } finally {
      req.destroy();
    }
  }
  return { ok: false, status: null, err: lastErr, ms: Date.now() - t0 };
}

/** 手表亮屏时叫醒手机：手机连上 /ws 后收到 watch_wake，会立刻踢一轮扫描 */
export async function wakePhone(): Promise<boolean> {
  const hosts: string[] = ['https://neta.example.com:10845', 'http://192.168.1.10:2999'];
    for (let i = 0; i < hosts.length; i++) {
      const req = http.createHttp();
      try {
        const r = await req.request(hosts[i] + '/car/status?watch=1', {
          method: http.RequestMethod.GET,
          expectDataType: http.HttpDataType.STRING,
          connectTimeout: 4000,
          readTimeout: 6000,
          addressFamily: http.AddressFamily.ONLY_V4
        });
        if (r.responseCode === 200) {
          return true;
        }
      } catch (e) {
        // 换下一个地址
      } finally {
        req.destroy();
      }
    }
    return false;
}

/** 问服务器：手机现在连着车吗？（手机每次连上/断开都会上报，90 秒没心跳算断开） */
export interface PhoneLink {
  on: boolean;
  rssi: number;
  ts: number;
}

export async function fetchPhoneLink(): Promise<PhoneLink> {
  const hosts: string[] = ['https://neta.example.com:10845', 'http://192.168.1.10:2999'];
  for (let i = 0; i < hosts.length; i++) {
    const req = http.createHttp();
    try {
      const r = await req.request(hosts[i] + '/phonelink', {
        method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 3000,
        readTimeout: 4000,
        header: { 'Cache-Control': 'no-cache' },
        addressFamily: http.AddressFamily.ONLY_V4
      });
      if (r.responseCode === 200) {
        const o = JSON.parse(String(r.result)) as Record<string, Object>;
        return {
          on: o['on'] === true,
          rssi: typeof o['rssi'] === 'number' ? (o['rssi'] as number) : 0,
          ts: typeof o['ts'] === 'number' ? (o['ts'] as number) : 0
        };
      }
    } catch (e) {
      // 换下一个地址
    } finally {
      req.destroy();
    }
  }
  return { on: false, rssi: 0, ts: 0 };
}
