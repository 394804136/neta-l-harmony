/**
 * CarTruth.ets —— 车端真值总表（车机 root 守护 carpd → NAS /car/status）
 *
 * 【2026-11-15 16:0x】为什么加这一层：
 *   App 原来只有「云端车况」+「蓝牙车况」两条路，门/窗/胎压/充电枪/防盗这些
 *   要么看不到，要么只能等云端 10~60 秒的快照。
 *   NAS 的 /car/status 由车机 root 守护 carpd 汇总（快组 200ms、慢组 2s），
 *   这里 2 秒拉一次，只用于展示，不参与车控决策。
 *
 * 口径已实测校准（06-数据/probe/vhal_sweep.csv）：
 *   centerLock 0/2=解锁 1=闭锁 · tailgate 0..3 · alarm 0..3 · chgState 0..3
 *   里程 HZ_ICU_ODOMETER（18792.7km 对得上）· 档位 GEAR_SELECTION（4=P）
 *   电压 358V 是高压电池，不是 12V；SOC 本地读不到百分比，继续用云端
 */
import { CarLocApi } from './CarLoc';

export interface CarTruth {
  ok: boolean;
  reason: string;
  doorsOpen: number;
  trunk: number;
  /** 天窗：1 关 / 0 开 / -1 未上报（车机 WS body.sunroof 是布尔） */
  sunroofClosed: number;
  hood: number;
  windows: number[];
  lockText: string;
  alarmText: string;
  hazard: number;
  chgText: string;
  chgGun: boolean;
  chgKw: number;
  /** 车端明确说在充电（/car/status charge.charging） */
  chgOn: boolean;
  /** 电量百分比（/car/status soc，车机 WS 实时值；-1 = 没读到） */
  soc: number;
  /** 【b6065】车端充电状态码（charge.state）：1 慢充 / 2 快充 / 4 边充边加热；-1=没读到 */
  chgState: number;
  /** 【b6065】枪位是否是「明确的布尔值」——gun=-1 表示未知，不能当「没插枪」 */
  gunKnown: boolean;
  /** 慢充/快充剩余分钟（-1 未上报） */
  chgAcRemain: number;
  chgDcRemain: number;
  tires: number[];
  insideTemp: number;
  outsideTemp: number;
  rain: number;
  odo: number;
  gear: number;
  /** 停车事件时间戳（NAS 用车机真值判定「行驶→停车」，秒）；0=没有 */
  parkTs: number;
  /** 【b6103】最近一次停车位置的时间戳（0=没有），详情另拉 /phoneloc */
  parkLocTs: number;
  hvVolt: number;
  seatText: string;
  // ── 空调（2026-11-15 追回）
  hvacPower: number;
  hvacAc: number;
  hvacAuto: number;
  hvacCycleText: string;
  hvacBlower: number;
  hvacTempL: number;
  chgVoltV: number;
  chgAmpA: number;
  tempLeft: number;
  tempRight: number;
  hvacDefrost: number;
  wheelHeat: number;
  seatHeat: number[];
  seatVent: number[];
  at: number;
  /** 【b6061】车机扩展信号（电池安全告警 / BMS 温度 / 母线电压 / DTC / 行程电耗），下电时为 {} */
  bms: Record<string, Object>;
}

function n(o: Record<string, Object>, k: string): number {
  const v = o[k];
  if (v === undefined || v === null) {
    return -1;
  }
  const x = Number(String(v));
  return isNaN(x) ? -1 : x;
}

function s(o: Record<string, Object>, k: string): string {
  const v = o[k];
  return v === undefined || v === null ? '' : String(v);
}

function obj(o: Record<string, Object>, k: string): Record<string, Object> {
  const v = o[k];
  if (v === undefined || v === null) {
    return {} as Record<string, Object>;
  }
  return v as Record<string, Object>;
}

function arrOf(o: Record<string, Object>, k: string): number[] {
  const out: number[] = [];
  const v = o[k];
  if (v === undefined || v === null || !Array.isArray(v)) {
    return out;
  }
  const a = v as Object[];
  for (let i = 0; i < a.length; i++) {
    const x = Number(String(a[i]));
    out.push(isNaN(x) ? -1 : x);
  }
  return out;
}

/**
 * @param waitSec 长轮询秒数（0 = 立即返回）。空闲时用 15 秒：请求挂住等车机状态变化，
 *                避免后台每 2 秒空转拉一次（公网入口只放行了 /car/status，用不了 WS）。
 */
export async function fetchCarTruth(waitSec: number = 0): Promise<CarTruth> {
  const empty: CarTruth = {
    ok: false, reason: '', doorsOpen: -1, trunk: -1, hood: -1, windows: [], lockText: '',
    alarmText: '', hazard: -1, chgText: '', chgGun: false, chgKw: -1,
    chgOn: false, chgState: -1, soc: -1, gunKnown: false, chgAcRemain: -1, chgDcRemain: -1, tires: [],
    insideTemp: -1, outsideTemp: -1, rain: -1, odo: -1, gear: -1, parkTs: 0, parkLocTs: 0, hvVolt: -1, seatText: '',
    sunroofClosed: -1,
    hvacPower: -1, hvacAc: -1, hvacAuto: -1, hvacCycleText: '', hvacBlower: -1, hvacTempL: -1, chgVoltV: -1, chgAmpA: -1,
    tempLeft: -1, tempRight: -1, hvacDefrost: -1, wheelHeat: -1, seatHeat: [], seatVent: [], at: 0, bms: {} as Record<string, Object>
  };
  const order = CarLocApi.hostOrder();
  let lastErr = '';
  for (let oi = 0; oi < order.length; oi++) {
    const hi = order[oi];
    try {
      const q = waitSec > 0 ? ('?wait=' + String(waitSec)) : '';
      const txt = await CarLocApi.getTextRaw(CarLocApi.HOSTS[hi] + '/car/status' + q,
        2500, waitSec > 0 ? (waitSec * 1000 + 8000) : 12000);
      const root = JSON.parse(txt) as Record<string, Object>;
      if (root === null || root === undefined) {
        continue;
      }
      if (root['ok'] !== true) {
        lastErr = s(root, 'err');
        continue;
      }
      CarLocApi.lastOkHost = hi;
      const doors = obj(root, 'doors');
      const win = obj(root, 'windows');
      const lk = obj(root, 'lock');
      const chg = obj(root, 'charge');
      const env = obj(root, 'env');
      const drv = obj(root, 'drive');
      const tir = obj(root, 'tires');
      const cli = obj(root, 'climate');
      const occ = obj(root, 'occupants');
      // 天窗：车机 WS 给的是 body.sunroofClosed（布尔）。Number(true) 是 NaN，
      // 走 n() 会变成 -1「未上报」，所以这里单独判。
      const srf = obj(root, 'sunroof');
      const srfV = srf['closed'];
      const srfClosed = srfV === true ? 1 : (srfV === false ? 0 : -1);
      const seatL = n(occ, 'seatFrontLeft');
      const seatR = n(occ, 'seatFrontRight');
      const buckleL = n(occ, 'buckleFrontLeft');
      const seatText = (seatL < 0 && seatR < 0) ? ''
        : ('主驾' + (seatL > 0 ? '有人' : '无人') + ' · 副驾' + (seatR > 0 ? '有人' : '无人')
          + (buckleL === 0 ? ' · 主驾未系带' : ''));
      // 【b6162】at 取「真值自己的读数时间」：NAS 的 ageMs 就是车端真值多久没刷新过。
      // 车机下电后 /car/status 照样回 ok:true（payload 是几小时前的旧值），
      // at 用 Date.now() 会让卡片一直标「· 车机」、车况页写「车机 0 秒前」。
      // ageMs 缺失（n() 给 -1）才退回本地时钟。
      const ageMs = n(root, 'ageMs');
      const truthAtMs = ageMs >= 0 ? Math.max(0, Date.now() - ageMs) : Date.now();
      return {
        ok: true,
        reason: '',
        sunroofClosed: srfClosed,
        doorsOpen: n(root, 'doorsOpen'),
        trunk: n(doors, 'trunk'),
        hood: n(root, 'hood'),
        windows: [n(win, 'frontLeft'), n(win, 'frontRight'), n(win, 'rearLeft'), n(win, 'rearRight')],
        lockText: s(lk, 'text'),
        alarmText: s(root, 'alarmText'),
        hazard: n(root, 'hazard'),
        chgText: s(chg, 'stateText'),
        chgGun: chg['gun'] === true,
        chgKw: n(chg, 'powerKw'),
        chgOn: chg['charging'] === true,
        soc: n(root, 'soc'),
        chgState: n(chg, 'state'),
        gunKnown: (chg['gun'] === true) || (chg['gun'] === false),
        chgAcRemain: n(chg, 'acRemain'),
        chgDcRemain: n(chg, 'dcRemain'),
        tires: [n(tir, 'frontLeft'), n(tir, 'frontRight'), n(tir, 'rearLeft'), n(tir, 'rearRight')],
        insideTemp: n(env, 'insideTemp'),
        outsideTemp: n(env, 'outsideTemp'),
        rain: n(env, 'rain'),
        odo: n(drv, 'odo'),
        gear: n(drv, 'gear'),
        parkTs: n(root, 'parkTs') > 0 ? n(root, 'parkTs') : 0,
        parkLocTs: n(obj(root, 'parkLoc'), 'ts'),
        hvVolt: n(root, 'hvVolt'),
        seatText: seatText,
        hvacPower: n(cli, 'power'),
        hvacAc: n(cli, 'ac'),
        hvacAuto: n(cli, 'auto'),
        hvacCycleText: s(cli, 'cycleText'),
        hvacBlower: n(cli, 'blower'),
        hvacTempL: n(cli, 'tempLeft'),
        chgVoltV: n(chg, 'voltV'),
        chgAmpA: n(chg, 'ampA'),
        tempLeft: n(cli, 'tempLeft'),
        tempRight: n(cli, 'tempRight'),
        hvacDefrost: n(cli, 'defrost'),
        wheelHeat: n(cli, 'wheelHeat'),
        seatHeat: arrOf(cli, 'seatHeat'),
        seatVent: arrOf(cli, 'seatVent'),
        bms: obj(root, 'bms'),
        at: truthAtMs
      };
    } catch (e) {
      lastErr = (e as Error).message;
    }
  }
  empty.reason = lastErr.length > 0 ? lastErr : '所有地址都不可达';
  return empty;
}

/** 胎压四值 → 「2.4 / 2.4 / 2.3 / 2.3 bar」；全空返回空串 */
export function tiresText(t: number[]): string {
  let parts: string[] = [];
  for (let i = 0; i < t.length; i++) {
    if (t[i] > 0) {
      parts.push(t[i].toFixed(1));
    }
  }
  if (parts.length === 0) {
    return '';
  }
  return parts.join(' / ');
}
