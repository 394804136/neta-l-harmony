/**
 * 本地钥匙分享（走我们自己的服务器，不经官方云端）。
 *
 * 需求（2026-10-28 23:4x）：
 *   ① 分享人：输入对方「备份名」+ 天数 → 把自己当前的身份（设备ID/私钥/钥匙原文/登录态）加密上传
 *   ② 接收人：在别的手机用那个备份名登录备份区 → 看到「分享给我的钥匙」→ 恢复即用
 *   ③ 分享人可改天数 / 撤销；撤销或到期后服务端取不到密文，对方也就用不了
 *
 * 加密直接复用 Backup 那套（PBKDF2-SHA256 20000 + AES-256-CBC + HMAC-SHA256），
 * 口令 = "netashare|来源备份名|目标备份名|创建时间"，服务端只存密文。
 */
import { Backup, Identity } from './Backup';
import { Store } from './Store';
import { http } from '@kit.NetworkKit';

export interface ShareItem {
  owner: string;
  target: string;
  days: number;
  createdAt: string;
  expireAt: number;
}

const HOSTS: string[] = [
  'https://neta.example.com:10845',
  'http://192.168.1.10:2027',
  'http://10.0.0.1:2027'
];
const TOKEN: string = 'CHANGE_ME_BACKUP_TOKEN';

function derive(owner: string, target: string, createdAt: string): string {
  return 'netashare|' + owner + '|' + target + '|' + createdAt;
}

function leftText(expireAt: number): string {
  if (expireAt <= 0) {
    return '永久';
  }
  const ms: number = expireAt - Date.now();
  if (ms <= 0) {
    return '已到期';
  }
  const d: number = Math.floor(ms / 86400000);
  const h: number = Math.floor((ms % 86400000) / 3600000);
  return d > 0 ? (d + ' 天 ' + h + ' 小时') : (h + ' 小时 ' + Math.floor((ms % 3600000) / 60000) + ' 分');
}

export class Share {

  static leftText(expireAt: number): string {
    return leftText(expireAt);
  }

  static async listMine(owner: string): Promise<ShareItem[]> {
    return await Share.list('owner', owner);
  }

  static async listToMe(target: string): Promise<ShareItem[]> {
    return await Share.list('target', target);
  }

  /** 新建或更新分享（days<=0 表示永久）；更新时间必须沿用原 createdAt，否则对方解不开 */
  static async share(owner: string, target: string, days: number, createdAt: string,
                     log: (m: string) => void): Promise<number> {
    // 分享的内容 = 当前这台设备的完整身份（设备ID/私钥/钥匙原文/账号/登录态）
    const id: Identity = {
      version: 1,
      serialNo: Store.str('serialNo', ''),
      devicePriDer: Store.str('devicePriDer', ''),
      devicePubDer: Store.str('devicePubDer', ''),
      keyData: Store.str('keyData', ''),
      userName: Store.str('userName', ''),
      phone: Store.str('phone', ''),
      vin: Store.str('vin', ''),
      createdAt: new Date().toISOString(),
      token: Store.str('token', ''),
      refreshToken: Store.str('refreshToken', '')
    };
    const plain: string = JSON.stringify(id);
    const blob: string = await Backup.encrypt(derive(owner, target, createdAt), plain);
    const expireAt: number = days <= 0 ? 0 : Date.now() + days * 86400000;
    const body: string = JSON.stringify({
      owner: owner, target: target, days: days, createdAt: createdAt,
      expireAt: expireAt, blob: blob
    });
    let lastErr: string = '';
    for (let i = 0; i < HOSTS.length; i++) {
      try {
        const r: string = await Share.postJson(HOSTS[i] + '/share', body);
        const o: Record<string, Object> = JSON.parse(r) as Record<string, Object>;
        if (o['ok'] === true) {
          return expireAt;
        }
        lastErr = r;
      } catch (e) {
        lastErr = (e as Error).message;
      }
    }
    throw new Error('分享失败: ' + lastErr);
  }

  static async revoke(owner: string, target: string): Promise<void> {
    const body: string = JSON.stringify({ owner: owner, target: target });
    let lastErr: string = '';
    for (let i = 0; i < HOSTS.length; i++) {
      try {
        const r: string = await Share.postJson(HOSTS[i] + '/share/revoke', body);
        const o: Record<string, Object> = JSON.parse(r) as Record<string, Object>;
        if (o['ok'] === true) {
          return;
        }
        lastErr = r;
      } catch (e) {
        lastErr = (e as Error).message;
      }
    }
    throw new Error('撤销失败: ' + lastErr);
  }

  /** 取一份分享并解出身份（过期 / 已撤销会抛异常） */
  static async fetch(owner: string, target: string, createdAt: string): Promise<Identity> {
    let lastErr: string = '';
    for (let i = 0; i < HOSTS.length; i++) {
      try {
        const url: string = HOSTS[i] + '/share/get?target=' + encodeURIComponent(target)
          + '&owner=' + encodeURIComponent(owner);
        const body: string = await Share.getJson(url);
        const o: Record<string, Object> = JSON.parse(body) as Record<string, Object>;
        const blob: string = o['blob'] === undefined ? '' : String(o['blob']);
        const ct: string = o['createdAt'] === undefined ? createdAt : String(o['createdAt']);
        if (blob.length === 0) {
          throw new Error('这份分享没有内容');
        }
        const plain: string = await Backup.decrypt(derive(owner, target, ct), blob);
        return JSON.parse(plain) as Identity;
      } catch (e) {
        lastErr = (e as Error).message;
      }
    }
    throw new Error('取分享失败: ' + lastErr);
  }

  private static async list(key: string, val: string): Promise<ShareItem[]> {
    const out: ShareItem[] = [];
    if (val.length === 0) {
      return out;
    }
    let lastErr: string = '';
    for (let i = 0; i < HOSTS.length; i++) {
      try {
        const body: string = await Share.getJson(
          HOSTS[i] + '/share/list?' + key + '=' + encodeURIComponent(val));
        const o: Record<string, Object> = JSON.parse(body) as Record<string, Object>;
        const arr: Object[] = o['list'] === undefined ? [] : o['list'] as Object[];
        for (let k = 0; k < arr.length; k++) {
          const it: Record<string, Object> = arr[k] as Record<string, Object>;
          out.push({
            owner: it['owner'] === undefined ? '' : String(it['owner']),
            target: it['target'] === undefined ? '' : String(it['target']),
            days: it['days'] === undefined ? 0 : Number(it['days']),
            createdAt: it['createdAt'] === undefined ? '' : String(it['createdAt']),
            expireAt: it['expireAt'] === undefined ? 0 : Number(it['expireAt'])
          });
        }
        return out;
      } catch (e) {
        lastErr = (e as Error).message;
      }
    }
    throw new Error('列表失败: ' + lastErr);
  }

  private static async postJson(url: string, body: string): Promise<string> {
    const req = http.createHttp();
    try {
      const r = await req.request(url, {
        method: http.RequestMethod.POST,
        header: { 'Content-Type': 'application/json; charset=utf-8', 'X-Backup-Token': TOKEN },
        extraData: body,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 8000,
        readTimeout: 20000,
        addressFamily: http.AddressFamily.ONLY_V4
      });
      return String(r.result);
    } finally {
      req.destroy();
    }
  }

  private static async getJson(url: string): Promise<string> {
    const req = http.createHttp();
    try {
      const r = await req.request(url, {
        method: http.RequestMethod.GET,
        header: { 'X-Backup-Token': TOKEN },
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 8000,
        readTimeout: 20000,
        addressFamily: http.AddressFamily.ONLY_V4
      });
      if (r.responseCode !== 200) {
        throw new Error('HTTP ' + r.responseCode);
      }
      return String(r.result);
    } finally {
      req.destroy();
    }
  }
}
