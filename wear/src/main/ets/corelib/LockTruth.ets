/**
 * LockTruth.ets —— 车端锁态/电源「0.2 秒级真值」
 *
 * 【2026-11-15 13:1x 打通】为什么有这条路：
 *   车机侧装了只读桥接包 com.netal.vdsbridge，它 bind 美式的 VehicleDataSharingService，
 *   每 200ms 调一次 transact(2) 拿 56 字节快照：
 *       idx9  锁车状态  1=已闭锁  2=已解锁
 *       idx10 电源状态  1=下电    2=上电
 *       idx8  过渡标志  0=正常    65535=切换中
 *   车机再开一个本地 HTTP :26001/state；NAS 的 neta-parking-server.py 加 /lock 转发（0.8 秒缓存）。
 *
 *   这条比原来的两条都准都快：
 *     carprop      2.3 秒一次（还要起 app_process）
 *     云端车况      10~60 秒，且锁车瞬间常报旧值（12:21 那次等了 35 秒）
 *
 * 只读：不写任何车端属性。
 */
import { CarLocApi } from './CarLoc';

/** NAS /lock 的返回 */
export interface LockTruth {
  ok: boolean;
  /** 1 已闭锁 / 2 已解锁 / 0 未知 */
  locked: number;
  /** 1 下电 / 2 上电 / 0 未知 */
  power: number;
  lockText: string;
  powerText: string;
  /** 车端最后一次状态变化的时间（毫秒），不是当前时间 */
  stateTs: number;
  /** 距车端上次成功读取的毫秒数，-1 = 未知 */
  ageMs: number;
  /** true = 车机此刻读不到，返回的是最后一次有效值（车一锁就下电，车机网络随之断） */
  stale: boolean;
  /** 距最后一次有效读取的毫秒数（stale=true 时才有意义） */
  staleMs: number;
  reason: string;
}

function numOf(o: Record<string, Object>, k: string): number {
  const v = o[k];
  if (v === undefined || v === null) {
    return 0;
  }
  const n = Number(String(v));
  return isNaN(n) ? 0 : n;
}

function strOf(o: Record<string, Object>, k: string): string {
  const v = o[k];
  return v === undefined || v === null ? '' : String(v);
}

/** 拉一次车端快照（NAS 侧 0.8 秒缓存，App 1 秒轮询基本每次都新鲜） */
export async function fetchLockTruth(): Promise<LockTruth> {
  const empty: LockTruth = {
    ok: false, locked: 0, power: 0, lockText: '', powerText: '', stateTs: 0, ageMs: -1,
    stale: false, staleMs: 0, reason: ''
  };
  const order = CarLocApi.hostOrder();
  let lastErr = '';
  for (let oi = 0; oi < order.length; oi++) {
    const hi = order[oi];
    try {
      const txt = await CarLocApi.getTextRaw(CarLocApi.HOSTS[hi] + '/lock', 2500, 12000);
      const o = JSON.parse(txt) as Record<string, Object>;
      if (o === null || o === undefined) {
        continue;
      }
      CarLocApi.lastOkHost = hi;
      // 【b6085】NAS 的 power 有时是布尔（网关 powerMode 直接透传）：
      //   numOf('false') → NaN → 0，于是「上电」永远判不出来、座舱指令每次都先唤醒。
      //   以服务端算好的 powerText 为准，数字兜底。
      const pwText = strOf(o, 'powerText');
      let pwNum = numOf(o, 'power');
      if (pwNum !== 1 && pwNum !== 2) {
        pwNum = pwText === '上电' ? 2 : (pwText === '下电' ? 1 : 0);
      }
      const r: LockTruth = {
        ok: o['ok'] === true,
        locked: numOf(o, 'locked'),
        power: pwNum,
        lockText: strOf(o, 'lockText'),
        powerText: pwText,
        stateTs: numOf(o, 'stateTs'),
        ageMs: numOf(o, 'ageMs'),
        stale: o['stale'] === true,
        staleMs: numOf(o, 'staleMs'),
        reason: strOf(o, 'err')
      };
      if (!r.ok && r.reason.length === 0) {
        r.reason = '车端桥接没应答';
      }
      return r;
    } catch (e) {
      lastErr = (e as Error).message;
    }
  }
  empty.reason = lastErr.length > 0 ? lastErr : '所有地址都不可达';
  return empty;
}
