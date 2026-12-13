/**
 * LocalAc.ets —— 空调/座椅的「本地直写」通道（合二为一的另一半）
 *
 * 分工：
 *   云端（opr=19/23/24）负责「把车叫醒 + 开空调」—— 这是它的独有能力；
 *   本地写（NAS /car/set → 车机 carpd 根权限通道）负责「把温度和档位调到用户真正想要的」，
 *   0.2 秒生效，且支持云端做不到的精确值（24.5℃、座椅加热 2 档）。
 *
 * 护栏在两端：
 *   carpd 内部校验 P 挡 + 车速 0，并回读确认；NAS 侧白名单 + /car/set/off 熔断。
 *   这里只做「调用 + 判断 ok」，不自己拼 propId。
 */
import { CarLocApi } from './CarLoc';

export interface AcSetResult {
  ok: boolean;
  name: string;
  readback: string;
  reason: string;
}

/** 写一个允许的名字（hvacPower / hvacTempL / hvacTempR / hvacBlower / seatHeatFL …） */
export async function localSet(op: string, value: string): Promise<AcSetResult> {
  const empty: AcSetResult = { ok: false, name: op, readback: '', reason: '' };
  const order = CarLocApi.hostOrder();
  let lastErr = '';
  for (let oi = 0; oi < order.length; oi++) {
    const hi = order[oi];
    try {
      const url = CarLocApi.HOSTS[hi] + '/car/set?op=' + encodeURIComponent(op)
        + '&value=' + encodeURIComponent(value);
      const txt = await CarLocApi.getTextRaw(url, 2000, 8000);
      const o = JSON.parse(txt) as Record<string, Object>;
      if (o === null || o === undefined) {
        continue;
      }
      const ok = o['ok'] === true;
      const rb = o['readback'] === undefined || o['readback'] === null ? '' : String(o['readback']);
      const err = o['err'] === undefined || o['err'] === null ? '' : String(o['err']);
      if (ok) {
        CarLocApi.lastOkHost = hi;
      }
      const r: AcSetResult = { ok: ok, name: op, readback: rb, reason: err };
      return r;
    } catch (e) {
      lastErr = (e as Error).message;
    }
  }
  empty.reason = lastErr.length > 0 ? lastErr : '不可达（车机可能已下电）';
  return empty;
}

/** 开/关空调；返回是否本地生效（true = 不用再走云端） */
export async function localAcPower(on: boolean): Promise<boolean> {
  const r = await localSet('hvacPower', on ? '1' : '0');
  if (!r.ok) {
    return false;
  }
  // 回读校验：car=1/0 与期望一致才算成功
  const want = on ? '1' : '0';
  return r.readback === want || r.readback === (on ? '1.0' : '0.0');
}

/** 设定主/副驾温度（℃）；失败返回 false，交给调用方决定是否回退云端 */
export async function localSetTemp(tempC: number, dual: boolean, tempRight: number): Promise<boolean> {
  const l = await localSet('hvacTempL', tempC.toFixed(1));
  if (!l.ok) {
    return false;
  }
  if (dual) {
    const r = await localSet('hvacTempR', tempRight.toFixed(1));
    return r.ok;
  }
  return true;
}

