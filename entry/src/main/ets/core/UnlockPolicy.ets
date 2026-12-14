/**
 * UnlockPolicy —— 接近自动解锁的纯决策层
 *
 * 这里只做计算,不碰任何 @kit.* 接口:因此 verify/tscheck 下的 node 测试可以直接 import 它,
 * 不需要 shim / loader。引擎(AutoUnlock.ets)负责把系统能力接进来。
 */

import { Rssi } from './RssiCfg';

export type UnlockState =
  'idle' | 'scanning' | 'connecting' | 'armed' | 'backoff' | 'paused' | 'error';

/** 只依赖这三个字段,不引入 Ble 的 @kit 依赖 */
export interface DeviceLike {
  deviceId: string;
  name: string;
  rssi: number;
  /** 广播里的服务 UUID（可为空）；用于按 TBOE 服务族兜底识别目标车 */
  uuids?: string[];
}

export interface AutoUnlockConfig {
  /** 单轮扫描时长 */
  scanTimeoutMs: number;
  /** 没找到目标车时的扫描间隔 */
  scanGapMs: number;
  /** 判定"在车边"的 RSSI 阈值(dBm) */
  nearRssi: number;
  /** 已连接后的 RSSI 保持阈值,低于它连续 holdTicks 次就主动重扫 */
  holdRssi: number;
  /** 扫描到车辆但信号低于此值时**不连接**，继续低功耗扫描（默认 -80） */
  minConnectRssi: number;
  /** 完全没看到车时的扫描间隔（默认 300ms。LOW_POWER 模式由系统自己占空比，
   *  等于"一直在低功耗听"：走到车边 1~3 秒就能发现，不再"人到车门才醒"） */
  idleScanGapMs: number;
  /** 看到车但还没到连接阈值时的扫描间隔（猎捕模式，默认 3s，高占空） */
  nearScanGapMs: number;
  holdTicks: number;
  /** RSSI 平滑样本数（抖动）：判定用最近 N 个样本的平均值，默认 3 */
  rssiSamples: number;
  /** armed 状态下采样 RSSI 的周期 */
  armedPollMs: number;
  /** 退避上限 */
  maxBackoffMs: number;
  /** 目标设备名关键字(小写匹配);命中一个即视为目标车 */
  keywords: string[];
  /** 已知车辆 deviceId 白名单;非空时优先精确匹配,忽略关键字 */
  targetDeviceIds: string[];
}

export function defaultConfig(): AutoUnlockConfig {
  return {
    // 【2026-11-02 08:3x】未连上时的稳态扫描：5000 → 2500ms。
    // 日志实测：打开到连上花了 73 秒，其中大部分时间在等"下一轮扫描"（5 秒窗口 + 1.2 秒间隔）。
    // 缩短后等效占空从 ~80% 提到 ~80% 但"每轮更短→更快进入下一轮"，发现延迟明显下降；
    // 代价是每分钟扫描包数略增，实测仍在可接受范围。
    scanTimeoutMs: 2500,
    scanGapMs: 8000,
    nearRssi: Rssi.AT_CAR,
    // 【2026-10-23 07:27】-85 太保守：车边实测会抖到 -81~-85，容易误判成"走远了"而断开，
    // 而一断开就会被车端判成离开、重新上锁。放宽到 -92，并多等几拍。
    // 【2026-10-23 21:3x 历史日志实证】站在车边 2~3 米时读数常年 -81~-88，
    // 而原门槛是 -80（要求≥-80 才连）→ 车根本看不到新的连接事件 → "走到车旁没反应"。
    // 日志样本：20:57:13 -88dBm / 20:57:18 -81dBm 全部"先不连"，
    // 直到 20:57:26 偶然跳到 -76 才连上。放宽到 -88。
    // 【2026-10-25 12:0x 用户确认"接近就弹"】
    // 车端靠"信号由弱变强"判断接近，所以连接要更早建立、并保持到走近。
    // 原来的 -88 只能在 8 米内才建连，接近过程太短；放宽到 -95（约 15~20 米）。
    minConnectRssi: Rssi.TH_UNLOCK_DEFAULT,
    // 【2026-10-23 16:0x】原来是 15000：空闲 15s 才扫一次，加上 5s 扫描窗口最坏要等 20s
    // 才发现车 → 走到车门边车还没醒。改成 300ms 连续低功耗扫，省电交给
    // SCAN_MODE_LOW_POWER（系统内部约 500ms/5s 占空），顺带让"蓝牙一直在用"，
    // 减少长时任务被判 BLUETOOTH_NOT_USED 而挂起。
    idleScanGapMs: 300,
    nearScanGapMs: 600,   // 2026-11-02：轮间隔 1200→600ms，发现更快
    // 【2026-10-23 20:5x 实测】车端自己在 -90dBm 上下就上锁了，而我们拖到 -98 才断
    // （holdRssi -92 + 4 拍，实测 20:51:25→20:51:42 用了 17 秒），
    // 导致"车辆已锁"提示比车门实际关闭晚约 20 秒。收紧到 -88 / 3 拍。
    // 【2026-10-25 10:5x 现场：握手成功但门没开】
    // 现在这台车的开门依赖"连续在场"，而 -88/3 拍太紧：
    // 人在车边走动/手机被遮挡就跌到 -89，立刻被我们主动断开 → 车端看到钥匙离开 → 不开门。
    // 回到历史跑通时的口径并再放宽一档（2026-10-23 成功时是 -92/4）：
    holdRssi: Rssi.TH_HOLD_DEFAULT,
    holdTicks: Rssi.TH_TICKS_DEFAULT,
    rssiSamples: Rssi.TH_SAMPLES_DEFAULT,
    armedPollMs: 4000,
    maxBackoffMs: 60000,
    keywords: ['hozon', 'hozon_key', 'neta', 'heta', '哪吒'],
    targetDeviceIds: []
  };
}

/** 指数退避:2s → 4s → 8s … 封顶 maxMs */
export function backoffMs(attempt: number, maxMs: number): number {
  let v = 2000;
  const n = attempt < 0 ? 0 : attempt;
  for (let i = 0; i < n; i++) {
    v = v * 2;
    if (v >= maxMs) {
      return maxMs;
    }
  }
  return v;
}

/** 设备显示名:Ble 层在部分机型上不给 deviceName,统一兜底到 deviceId */
export function displayName(d: DeviceLike): string {
  if (d.name === undefined || d.name === null || d.name.length === 0) {
    return d.deviceId;
  }
  return d.name;
}

/** deviceId 归一化：鸿蒙给的是 MAC 形态，但大小写/分隔符不固定；存储里也可能是别的写法 */
export function normalizeId(id: string): string {
  if (id === undefined || id === null) {
    return '';
  }
  return id.replace(/[:\-\s]/g, '').toUpperCase();
}

/** 给扫描结果打分:0 = 不是目标车;>=100 = 目标车(靠近再加权 10) */
export function scoreDevice(d: DeviceLike, cfg: AutoUnlockConfig): number {
  if (cfg.targetDeviceIds.length > 0) {
    const target = normalizeId(d.deviceId);
    for (let i = 0; i < cfg.targetDeviceIds.length; i++) {
      if (normalizeId(cfg.targetDeviceIds[i]) === target) {
        return 100 + (d.rssi >= cfg.nearRssi ? 10 : 0);
      }
    }
    // 【2026-10-22】白名单没命中不能直接判死：存的 lastCarId 可能是旧车/旧格式，
    // 继续走关键字匹配，否则永远发现不了目标车（实测症状：扫到 13~33 个设备却"未发现目标车辆"）。
  }
  const name = d.name === undefined || d.name === null ? '' : d.name.toLowerCase();
  for (let i = 0; i < cfg.keywords.length; i++) {
    if (cfg.keywords[i].length > 0 && name.indexOf(cfg.keywords[i].toLowerCase()) >= 0) {
      return 100 + (d.rssi >= cfg.nearRssi ? 10 : 0);
    }
  }
  // 【2026-10-22】兜底：鸿蒙常常拿不到 deviceName，此时按 TBOE 的服务族(fff0/fff1/fff2)识别，
  // 分数压到 90（低于名字/MAC 命中的 100），避免盖过更可靠的证据。
  const uuids = d.uuids;
  if (uuids !== undefined && uuids !== null) {
    for (let i = 0; i < uuids.length; i++) {
      const u = uuids[i].toLowerCase();
      if (u.indexOf('fff0') >= 0 || u.indexOf('fff1') >= 0 || u.indexOf('fff2') >= 0) {
        return 90 + (d.rssi >= cfg.nearRssi ? 10 : 0);
      }
    }
  }
  return 0;
}

/** 从扫描结果里挑目标:分数最高,同分取 RSSI 最强的 */
export function pickTarget(list: DeviceLike[], cfg: AutoUnlockConfig): DeviceLike | null {
  let best: DeviceLike | null = null;
  let bestScore = 0;
  for (let i = 0; i < list.length; i++) {
    const s = scoreDevice(list[i], cfg);
    if (s <= 0) {
      continue;
    }
    if (best === null || s > bestScore || (s === bestScore && list[i].rssi > best.rssi)) {
      best = list[i];
      bestScore = s;
    }
  }
  return best;
}

export function isNear(rssi: number, cfg: AutoUnlockConfig): boolean {
  return rssi >= cfg.nearRssi;
}
