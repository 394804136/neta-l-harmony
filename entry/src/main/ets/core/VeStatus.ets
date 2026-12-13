/**
 * 【2026-10-28 18:4x】蓝牙车况解析（protobuf）
 *
 * 依据官方未加固 6.4.4 的 SDK（都是字段号常量，不是猜的）：
 *   ebsp/Ebsp.java  VehicleStatus 的 12 个类别字段号（1 基础 / 2 扩展 / 3 电油 / 4 车锁 /
 *                  5 车窗 / 6 车门 / 7 胎压 / 8 空调 / 9 座椅 / 10 灯光 / 11 充电 / 12 能耗）
 *   ebsp/Ebsp.java  QueryVehicleStatusRequestResponse: 1 statusCode / 2 vehicleStatus /
 *                  3 timestamp / 4 responseData / 5 queryCategory      （category 是 12 位掩码）
 *   ebsp/Ebsp.java  NotifyVehicleStatusRequest: 1 reportCategory / 2 vehicleStatus / 3 timestamp
 *   com/tboedigitalkey/sdk/data/Cdo.java:942  m942do(…) 类别 → 字段的逐个赋值
 *
 * 实测一帧（128 字节，category=4095）解出来的值：
 *   SOC=90 · evMileage=2530→253km · gasMileage=1200→120km · battPct=9030→90.3%
 *   胎压 124/124/126/126 → (raw+0.5)*0.0177 = 2.20/2.24 bar · 胎温 67 → 17℃
 *   经纬度 30716820/104014486 → /1e6 = 30.716820, 104.014486
 * 与车端/云端显示的数值一致，换算规则沿用官方口径（里程 /10、胎压 (raw+0.5)*0.0177、温度 raw-50）。
 */
import { PbReader, PbField } from './Pb';

/** 蓝牙车端下发的车况（只在车端真的带了该项时才有意义；-1/空 表示这次没带） */
export interface BleVeStatus {
  ts: number;
  category: number;
  // ── 类别 1 基础状态 ──
  soc: number;            // 电量 %
  chargingState: number;
  speed: number;
  mileageKm: number;      // 总里程 km（raw/10）
  voltage: number;        // 总电压（raw/10）
  current: number;
  gear: number;
  dcState: number;
  // ── 类别 2 扩展（含车内定位）──
  lat: number;
  lon: number;
  // ── 类别 3 电/油 ──
  battPct: number;        // 电池可用百分比（raw/100）
  evRangeKm: number;      // 纯电续航（raw/10）
  gasPct: number;         // 油量 %
  gasRangeKm: number;     // 油续航（raw/10）
  // ── 类别 4 车锁 ──
  lockRaw: number;
  // ── 类别 7 胎压 ──
  tireBar: number[];      // 4 条，bar
  tireTempC: number[];    // 4 条，℃
  // ── 类别 8 空调 ──
  acSwitch: number;
  tempIn: number;
  tempOut: number;
}

function emptyStatus(): BleVeStatus {
  const t: number[] = [0, 0, 0, 0];
  const t2: number[] = [0, 0, 0, 0];
  return {
    ts: 0, category: 0,
    soc: -1, chargingState: -1, speed: -1, mileageKm: -1, voltage: -1, current: -1,
    gear: -1, dcState: -1,
    lat: 0, lon: 0,
    battPct: -1, evRangeKm: -1, gasPct: -1, gasRangeKm: -1,
    lockRaw: -1,
    tireBar: t, tireTempC: t2,
    acSwitch: -1, tempIn: -1, tempOut: -1
  };
}

/** 把一个 length-delimited 子消息读成 field → num 的映射（只取 varint） */
function numMap(b: Uint8Array): Map<number, number> {
  const m = new Map<number, number>();
  try {
    const r = new PbReader(b);
    r.each((f: PbField) => {
      if (f.wire === 0) {
        m.set(f.field, f.num);
      }
      return true;
    });
  } catch (e) {
    // 结构不认识就当空的
  }
  return m;
}

function num(map: Map<number, number>, field: number): number {
  const v = map.get(field);
  return v === undefined ? -1 : v;
}

/** 胎压换算（官方 initTire）：bar = (raw + 0.5) * 0.0177，raw >= 254 无效 */
function tireBar(raw: number): number {
  if (raw < 0 || raw >= 254) {
    return 0;
  }
  return Math.round((raw + 0.5) * 0.0177 * 100) / 100;
}

/** 温度：raw - 50 */
function tireTemp(raw: number): number {
  return raw < 0 ? 0 : raw - 50;
}

/** 续航/里程：raw >= 65534 无效，否则 /10 */
function tenth(raw: number): number {
  if (raw < 0 || raw >= 65534) {
    return -1;
  }
  return raw / 10;
}

/**
 * 解析 msgId 1 的应答（QueryVehicleStatusRequestResponse）或 msgId 0 的推送
 * （NotifyVehicleStatusRequest）。两者都把 VehicleStatus 放在字段 2。
 * 解析不出来返回 null（调用方只记日志，不影响连接）。
 */
export function parseVehicleStatus(full: Uint8Array): BleVeStatus | null {
  let vs: Uint8Array | null = null;
  let category = 0;
  let ts = 0;
  try {
    const r = new PbReader(full);
    r.each((f: PbField) => {
      if (f.wire === 0) {
        if (f.field === 3) {
          ts = f.num;
        } else if (f.field === 5 || f.field === 1) {
          // 5 = queryCategory（应答）；1 = reportCategory（推送，也可能是 statusCode=1）
          if (f.num > 3) {
            category = f.num;
          }
        }
      } else if (f.wire === 2 && f.field === 2) {
        vs = f.bytes;
      }
      return true;
    });
  } catch (e) {
    return null;
  }
  if (vs === null || (vs as Uint8Array).length === 0) {
    return null;
  }
  const out = emptyStatus();
  out.ts = ts;
  out.category = category;
  try {
    const r2 = new PbReader(vs as Uint8Array);
    r2.each((f: PbField) => {
      if (f.wire !== 2) {
        return true;
      }
      const m = numMap(f.bytes);
      if (f.field === 1) {
        out.chargingState = num(m, 3);
        out.speed = num(m, 5);
        out.mileageKm = tenth(num(m, 6));
        out.voltage = num(m, 7) >= 0 ? num(m, 7) / 10 : -1;
        out.current = num(m, 8);
        out.soc = num(m, 9);
        out.dcState = num(m, 10);
        out.gear = num(m, 11);
      } else if (f.field === 2) {
        const lon = num(m, 10);
        const lat = num(m, 11);
        if (lat > 0 && lon > 0) {
          out.lat = lat / 1000000;
          out.lon = lon / 1000000;
        }
      } else if (f.field === 3) {
        out.evRangeKm = tenth(num(m, 2));
        out.gasRangeKm = tenth(num(m, 3));
        const bp = num(m, 4);
        out.battPct = bp >= 0 ? Math.round(bp / 100 * 10) / 10 : -1;
        out.gasPct = num(m, 7);
      } else if (f.field === 4) {
        out.lockRaw = num(m, 2);
      } else if (f.field === 7) {
        out.tireBar = [tireBar(num(m, 2)), tireBar(num(m, 3)), tireBar(num(m, 4)), tireBar(num(m, 5))];
        out.tireTempC = [tireTemp(num(m, 6)), tireTemp(num(m, 7)), tireTemp(num(m, 8)), tireTemp(num(m, 9))];
      } else if (f.field === 8) {
        out.acSwitch = num(m, 2);
        out.tempIn = num(m, 11);
        out.tempOut = num(m, 12);
      }
      return true;
    });
  } catch (e) {
    return null;
  }
  return out;
}

/** 一行摘要，写日志用 */
export function bleStatusSummary(s: BleVeStatus): string {
  const parts: string[] = [];
  parts.push('电量 ' + (s.soc >= 0 ? s.soc + '%' : '—'));
  if (s.battPct >= 0 && s.soc >= 0 && Math.abs(s.battPct - s.soc) >= 1) {
    parts.push('电池' + s.battPct + '%');
  }
  parts.push('纯电 ' + (s.evRangeKm >= 0 ? s.evRangeKm.toFixed(0) + 'km' : '—'));
  parts.push('油 ' + (s.gasRangeKm >= 0 ? s.gasRangeKm.toFixed(0) + 'km' : '—')
    + (s.gasPct >= 0 ? '/' + s.gasPct + '%' : ''));
  const tp = s.tireBar;
  if (tp[0] > 0 || tp[1] > 0) {
    parts.push('胎压 ' + tp.map((v: number) => v.toFixed(1)).join('/') + ' bar');
  }
  if (s.mileageKm >= 0) {
    parts.push('总里程 ' + s.mileageKm.toFixed(0) + 'km');
  }
  if (s.lat > 0 && s.lon > 0) {
    parts.push('位置 ' + s.lat.toFixed(6) + ',' + s.lon.toFixed(6));
  }
  return parts.join(' · ');
}
