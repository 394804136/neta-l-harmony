/**
 * ChgTruth.ets —— 充电剩余时间「车机真值」
 *
 * 【2026-11-08 08:5x】为什么绕一圈：
 *   车机 VHAL 里有准确的剩余充电时间（BMS 上报），但那是车机侧属性，手机读不到。
 *   所以走「手机 → NAS(/chg) → 车机通道读 VHAL」这条路。
 *   服务端实现：chg_status()
 *
 * 车机属性（美式 1433 项属性字典里查到的）：
 *   0x2140061a HZ_PWRSYS_BMS_AC_CHARGE_REMAIN_TIME  交流/慢充剩余时间
 *   0x2140061b HZ_PWRSYS_BMS_DC_CHARGE_REMAIN_TIME  直流/快充剩余时间
 *   0x21400618 HZ_CHARGE_STATE                      充电状态
 *   0x1120030b EV_CHARGE_PORT_CONNECTED             枪是否插着
 *   0x1160030c EV_BATTERY_INSTANTANEOUS_CHARGE_RATE 实时功率 kW
 *
 * 单位还没定标（第一次真正充电时才能确认是分钟还是别的），所以这里只做保守解释：
 *   值 ≤ 1440 当分钟；> 1440 当秒。原始值同时返回，界面/日志都能看到。
 */
import { CarLocApi } from './CarLoc';

/** NAS /chg 的返回 */
export interface ChgTruth {
  ok: boolean;
  reason: string;
  /** 失败分类（NAS 侧判定）：'' 成功 / offline 车机离线 / nocarprop dex 缺失 / timeout / bad */
  cause: string;
  /** 分类的原始依据（adb 输出片段），只用于日志 */
  detail: string;
  portConnected: number;   // 0/1，-1 = 未知
  chargeState: number;
  acRemain: number;        // 慢充剩余（原始值）
  dcRemain: number;        // 快充剩余（原始值）
  powerKw: number;
  ts: number;
}

function numOf(o: Record<string, Object>, k: string): number {
  const v = o[k];
  if (v === undefined || v === null) {
    return -1;
  }
  const n = Number(String(v));
  return isNaN(n) ? -1 : n;
}

/** 拉一次车机真值（NAS 侧有 20 秒缓存，不会把车机问爆） */
export async function fetchChgTruth(): Promise<ChgTruth> {
  const empty: ChgTruth = {
    ok: false, reason: '', cause: '', detail: '', portConnected: -1, chargeState: -1,
    acRemain: -1, dcRemain: -1, powerKw: -1, ts: 0
  };
  const order = CarLocApi.hostOrder();
  let lastErr = '';
  for (let oi = 0; oi < order.length; oi++) {
    const hi = order[oi];
    try {
      // 走 /car?chg=1：公网入口（Lucky）只转发了 /car，/chg 在公网是 404，
      // 挂在 /car 上局域网和公网都能通（实测两条都返回 chg 块）。
      const txt = await CarLocApi.getTextRaw(CarLocApi.HOSTS[hi] + '/car?chg=1', 4000, 25000);
      const root = JSON.parse(txt) as Record<string, Object>;
      if (root === null || root === undefined) {
        continue;
      }
      const nested = root['chg'];
      if (nested === undefined || nested === null) {
        lastErr = '返回里没有 chg 块';
        continue;
      }
      const o = nested as Record<string, Object>;
      CarLocApi.lastOkHost = hi;
      const r: ChgTruth = {
        ok: o['ok'] === true,
        reason: o['reason'] !== undefined && o['reason'] !== null ? String(o['reason']) : '',
        cause: o['cause'] !== undefined && o['cause'] !== null ? String(o['cause']) : '',
        detail: o['detail'] !== undefined && o['detail'] !== null ? String(o['detail']) : '',
        portConnected: numOf(o, 'portConnected'),
        chargeState: numOf(o, 'chargeState'),
        acRemain: numOf(o, 'acRemain'),
        dcRemain: numOf(o, 'dcRemain'),
        powerKw: numOf(o, 'powerKw'),
        ts: numOf(o, 'ts')
      };
      return r;
    } catch (e) {
      lastErr = (e as Error).message;
    }
  }
  empty.reason = lastErr.length > 0 ? lastErr : '所有地址都不可达';
  return empty;
}

/** 原始值 → 分钟数（-1 = 拿不到） */
export function toMinutes(v: number): number {
  if (v <= 0) {
    return -1;
  }
  if (v <= 1440) {
    return Math.round(v);          // 当分钟
  }
  return Math.round(v / 60);       // 太大 → 当秒
}

/** 分钟数 → "X 小时 Y 分" */
export function minutesText(min: number): string {
  if (min <= 0) {
    return '';
  }
  const h = Math.floor(min / 60);
  const m = min % 60;
  if (h <= 0) {
    return m + ' 分钟';
  }
  return h + ' 小时 ' + m + ' 分';
}

/**
 * 从真值里挑出该显示的那一条：
 *   快充优先（dcRemain>0），否则慢充（acRemain>0）。
 * 返回 { text, kind, raw } —— text 为空表示拿不到。
 */
export interface ChgRemain {
  text: string;
  kind: string;
  raw: number;
  /** 归一化后的分钟数（-1 = 没有），用于算"几点充满" */
  minutes: number;
}

export function remainFromTruth(t: ChgTruth): ChgRemain {
  if (!t.ok) {
    return { text: '', kind: '', raw: -1, minutes: -1 };
  }
  const dc = toMinutes(t.dcRemain);
  if (dc > 0) {
    return { text: minutesText(dc), kind: '快充', raw: t.dcRemain, minutes: dc };
  }
  const ac = toMinutes(t.acRemain);
  if (ac > 0) {
    return { text: minutesText(ac), kind: '慢充', raw: t.acRemain, minutes: ac };
  }
  return { text: '', kind: '', raw: -1, minutes: -1 };
}
