import { http } from '@kit.NetworkKit';
import { bundleManager } from '@kit.AbilityKit';
import { AutoUnlockConfig } from '../corelib/UnlockPolicy';

const HOSTS: string[] = [
  'https://neta.example.com:10845',
  'http://192.168.1.10:2999'
];

/**
 * 手表端远程参数。
 * 手表装一次包不容易（只能 hdc），所以把可调的门槛放到 NAS 上：
 * 改 /wear/cfg.json 即可，下一轮扫描就按新值走，不用重新装包。
 */
export class WearCfg {
  private static async get(path: string, timeoutMs: number): Promise<string> {
    for (let i = 0; i < HOSTS.length; i++) {
      const req = http.createHttp();
      try {
        const r = await req.request(HOSTS[i] + path, {
          method: http.RequestMethod.GET,
          expectDataType: http.HttpDataType.STRING,
          connectTimeout: timeoutMs,
          readTimeout: timeoutMs,
          header: { 'Cache-Control': 'no-cache' },
          addressFamily: http.AddressFamily.ONLY_V4
        });
        if (r.responseCode === 200) {
          return String(r.result);
        }
      } catch (e) {
        // 换下一个地址
      } finally {
        req.destroy();
      }
    }
    return '';
  }

  /** 把服务器上的数值覆盖到本地配置，返回生效的条数 */
  static async apply(ac: AutoUnlockConfig): Promise<number> {
    const text = await WearCfg.get('/wear/cfg.json', 4000);
    if (text.length === 0) {
      return 0;
    }
    let obj: Record<string, number>;
    try {
      obj = JSON.parse(text) as Record<string, number>;
    } catch (e) {
      return 0;
    }
    let n = 0;
    const num = (k: string): number => {
      const v = obj[k];
      return (v !== undefined && v !== null && typeof v === 'number') ? v : -999999;
    };
    const set = (v: number, cur: number): number => (v > -999999 ? v : cur);

    const v1 = num('scanTimeoutMs'); if (v1 > -999999) { ac.scanTimeoutMs = set(v1, ac.scanTimeoutMs); n++; }
    const v2 = num('scanGapMs'); if (v2 > -999999) { ac.scanGapMs = set(v2, ac.scanGapMs); n++; }
    const v3 = num('nearRssi'); if (v3 > -999999) { ac.nearRssi = set(v3, ac.nearRssi); n++; }
    const v4 = num('holdRssi'); if (v4 > -999999) { ac.holdRssi = set(v4, ac.holdRssi); n++; }
    const v5 = num('minConnectRssi'); if (v5 > -999999) { ac.minConnectRssi = set(v5, ac.minConnectRssi); n++; }
    const v6 = num('idleScanGapMs'); if (v6 > -999999) { ac.idleScanGapMs = set(v6, ac.idleScanGapMs); n++; }
    const v7 = num('nearScanGapMs'); if (v7 > -999999) { ac.nearScanGapMs = set(v7, ac.nearScanGapMs); n++; }
    const v8 = num('holdTicks'); if (v8 > -999999) { ac.holdTicks = set(v8, ac.holdTicks); n++; }
    const v9 = num('rssiSamples'); if (v9 > -999999) { ac.rssiSamples = set(v9, ac.rssiSamples); n++; }
    const v10 = num('armedPollMs'); if (v10 > -999999) { ac.armedPollMs = set(v10, ac.armedPollMs); n++; }
    const v11 = num('maxBackoffMs'); if (v11 > -999999) { ac.maxBackoffMs = set(v11, ac.maxBackoffMs); n++; }
    return n;
  }

  /** 返回服务器上手表最新版本号（比本机新才返回，否则空串） */
  static async newerVersion(): Promise<string> {
    const text = await WearCfg.get('/wear/latest.json', 4000);
    if (text.length === 0) {
      return '';
    }
    let remote = 0;
    let name = '';
    try {
      const o = JSON.parse(text) as Record<string, Object>;
      const vc = o['versionCode'] as number;
      const vn = o['versionName'] as string;
      if (vc !== undefined && vc !== null) {
        remote = vc;
      }
      if (vn !== undefined && vn !== null) {
        name = vn;
      }
    } catch (e) {
      return '';
    }
    if (remote <= 0) {
      return '';
    }
    try {
      const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      if (remote > info.versionCode) {
        return name.length > 0 ? name : ('b' + remote);
      }
    } catch (e) {
      return '';
    }
    return '';
  }
}
