import { CarLocApi } from './CarLoc';
import { Store } from './Store';

/**
 * 阈值云备份。
 *
 * 起因：thSend/thUnlock/thHold 这些只写在 App 私有 preferences 里，
 * 卸载重装就被系统清干净（用户实测发送门槛丢失，且没有任何地方能找回）。
 * 这里按账号在服务器存一份：首装先拉、之后每次改再写回。
 */
export class CfgSync {
  private static key(): string {
    const p: string = Store.str('phone', '');
    return p.length > 0 ? p : 'default';
  }

  private static body(): string {
    return JSON.stringify({
      thUnlock: Store.num('thUnlock', -95),
      thHold: Store.num('thHold', -95),
      thTicks: Store.num('thTicks', 4),
      thSamples: Store.num('thSamples', 3),
      thSend: Store.num('thSend', -77),
      strictGate: Store.str('strictGate', '1'),
      thOpen: Store.str('thOpen', '0'),
      at: Date.now()
    });
  }

  /** 拉服务器上的副本；全部地址都失败才返回空串 */
  static async pull(): Promise<string> {
    const q: string = '/cfg?k=' + encodeURIComponent(CfgSync.key());
    const order: number[] = CarLocApi.hostOrder();
    for (let i = 0; i < order.length; i++) {
      try {
        return await CarLocApi.getTextRaw(CarLocApi.HOSTS[order[i]] + q, 4000, 6000);
      } catch (e) {
      }
    }
    return '';
  }

  /** 把当前设置推上去（不等待结果，失败不影响本地） */
  static push(): void {
    if (Store.str('phone', '').length === 0) {
      return;   // 没绑号就没有归属账号，别往 default 里写垃圾
    }
    try {
      const b: string = CfgSync.body();
      CarLocApi.postJson('/cfg?k=' + encodeURIComponent(CfgSync.key()), b).then(() => {}).catch(() => {});
    } catch (e) {
    }
  }

  /** 首装/重装：把服务器那份读成对象；没有就返回 null */
  static parse(txt: string): Record<string, Object> | null {
    try {
      const o = JSON.parse(txt) as Record<string, Object>;
      const cfg = o['cfg'] as Record<string, Object>;
      if (cfg !== undefined && cfg !== null && Object.keys(cfg).length > 0) {
        return cfg;
      }
    } catch (e) {
    }
    return null;
  }
}
