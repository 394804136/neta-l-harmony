/**
 * 备份名登记 / 管理员（服务端 accounts.json）。
 *
 * 规则（用户 2026-10-29 00:1x 定）：
 *   ① 只有服务器登记过的备份名才能登录备份区，名字不对 → 「备份名错误，请联系管理员」
 *   ② 管理员可：添加备份名 / 删除备份名 / 把已有账号升级成管理员；管理员之间权限相同
 *   ③ 新加的备份名由本人第一次「新建 / 覆盖备份」时自己设口令
 */
import { http } from '@kit.NetworkKit';

export interface Acct {
  name: string;
  role: string;
  at: string;
}

const HOSTS: string[] = [
  'https://neta.example.com:10845',
  'http://192.168.1.10:2027',
  'http://10.0.0.1:2027'
];
const TOKEN: string = 'CHANGE_ME_BACKUP_TOKEN';

export class Accounts {

  /** 查角色：'admin' / 'user' / ''（未登记） */
  static async roleOf(name: string): Promise<string> {
    let lastErr: string = '';
    for (let i = 0; i < HOSTS.length; i++) {
      try {
        const body: string = await Accounts.getJson(
          HOSTS[i] + '/acct/exists?name=' + encodeURIComponent(name));
        const o: Record<string, Object> = JSON.parse(body) as Record<string, Object>;
        return o['role'] === undefined ? '' : String(o['role']);
      } catch (e) {
        lastErr = (e as Error).message;
      }
    }
    throw new Error('无法校验备份名: ' + lastErr);
  }

  static async list(): Promise<Acct[]> {
    const out: Acct[] = [];
    let lastErr: string = '';
    for (let i = 0; i < HOSTS.length; i++) {
      try {
        const body: string = await Accounts.getJson(HOSTS[i] + '/acct/list');
        const o: Record<string, Object> = JSON.parse(body) as Record<string, Object>;
        const arr: Object[] = o['accounts'] === undefined ? [] : o['accounts'] as Object[];
        for (let k = 0; k < arr.length; k++) {
          const a: Record<string, Object> = arr[k] as Record<string, Object>;
          out.push({
            name: a['name'] === undefined ? '' : String(a['name']),
            role: a['role'] === undefined ? 'user' : String(a['role']),
            at: a['at'] === undefined ? '' : String(a['at'])
          });
        }
        return out;
      } catch (e) {
        lastErr = (e as Error).message;
      }
    }
    throw new Error('读取备份名失败: ' + lastErr);
  }

  static async add(name: string, by: string): Promise<void> {
    await Accounts.post('/acct/add', name, by);
  }

  /** 删除账号：必须把名字作为 confirm 一起传（服务端会校验，防误删） */
  static async del(name: string, by: string): Promise<void> {
    await Accounts.post('/acct/del', name, by, name);
  }

  /** 这个备份名名下有几份备份（删除前弹窗里显示后果） */
  static async backupCount(name: string): Promise<number> {
    let lastErr: string = '';
    for (let i = 0; i < HOSTS.length; i++) {
      try {
        const body: string = await Accounts.getJson(
          HOSTS[i] + '/acct/backups?name=' + encodeURIComponent(name));
        const o: Record<string, Object> = JSON.parse(body) as Record<string, Object>;
        return o['count'] === undefined ? 0 : Number(o['count']);
      } catch (e) {
        lastErr = (e as Error).message;
      }
    }
    throw new Error('查询备份份数失败: ' + lastErr);
  }

  static async promote(name: string, by: string): Promise<void> {
    await Accounts.post('/acct/promote', name, by);
  }

  private static async post(path: string, name: string, by: string, confirm: string = ''): Promise<void> {
    const body: string = JSON.stringify({ name: name, by: by, confirm: confirm });
    let lastErr: string = '';
    for (let i = 0; i < HOSTS.length; i++) {
      try {
        const r: string = await Accounts.postJson(HOSTS[i] + path, body);
        const o: Record<string, Object> = JSON.parse(r) as Record<string, Object>;
        if (o['ok'] === true) {
          return;
        }
        lastErr = o['message'] === undefined ? r : String(o['message']);
      } catch (e) {
        lastErr = (e as Error).message;
      }
    }
    throw new Error(lastErr.length > 0 ? lastErr : '操作失败');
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
        readTimeout: 15000,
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
        readTimeout: 15000,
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
