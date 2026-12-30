import { http } from '@kit.NetworkKit';
import { EmptyState } from './components/EmptyState';
import { NavBar } from './components/NavBar';
import { Theme } from '../core/Theme';
import { JsonSafe } from '../core/JsonSafe';
import { CarLocApi } from '../core/CarLoc';

/**
 * 充电历史 —— 充电记录/曲线 + 电池健康 + 30 天能耗（原「充电与电池」弹窗并入本页）
 * 数据来自车机「哪吒美式」的 SQLite（NAS 定时同步）：
 *   /neta/health                  取「数据更新于」
 *   /neta/summary                 汇总 + 最近一次
 *   /neta/charge/sessions?limit=N 会话列表
 *   /neta/charge/session?id=…     单次会话 + 采样曲线
 *   /neta/charge/live             本次充电实时
 *   /car?bat=1                    电池健康 / 近 30 天能耗 / 提示
 */

const NETA_BASE: string = 'https://neta.example.com:10845/neta';

interface ChargeTotal {
  sessions: number;
  kwh: number;
  cost: number;
  avg_kw: number;
  peak_kw: number;
}

interface Trip7d {
  trips: number;
  km: number;
  avg_cons: number;
}

interface LastCharge {
  id: string;
  plug_in_time: number;
  start_soc: number;
  end_soc: number;
  charged_kwh: number;
  estimated_cost_yuan: number;
}

interface SummaryResp {
  charge_total: ChargeTotal;
  trip_7d: Trip7d;
  last_charge: LastCharge | null;
}

interface SyncInfo {
  ts: number;
  rows: number;
}

interface HealthResp {
  ok: boolean;
  last_sync: SyncInfo | null;
}

interface ChgRow {
  id: string;
  status: string;
  plug_in_time: number;
  plug_out_time: number;
  start_soc: number;
  end_soc: number;
  charged_kwh: number;
  peak_power_kw: number;
  max_temp_c: number;
  estimated_cost_yuan: number;
  charge_active_ms: number;
  end_reason: string;
}

interface Sample {
  timestamp: number;
  soc: number;
  power_kw: number;
}

/** /neta/charge/live 返回 */
interface LiveSample {
  timestamp: number;
  soc: number;
  power_kw: number;
  voltage_v: number;
  current_a: number;
  is_charging: number;
}

interface LiveLatest {
  timestamp: number;
  is_charging: number;
  soc: number;
  energy_kwh: number;
  voltage_v: number;
  current_a: number;
  power_kw: number;
  range_km: number;
  ac_remain_min: number;
  dc_remain_min: number;
}

interface LiveResp {
  charging: boolean;
  session_id: string;
  latest: LiveLatest | null;
  fresh_sec: number;
  samples: LiveSample[];
}

interface SessionDetail {
  session: ChgRow;
  samples: Sample[];
  sample_total: number;
}

function getJson(url: string): Promise<string> {
  return new Promise<string>((resolve, reject) => {
    const request = http.createHttp();
    const opts: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 8000,
      readTimeout: 15000
    };
    request.request(url, opts).then((resp: http.HttpResponse) => {
      request.destroy();
      if (resp.responseCode === 200) {
        resolve(resp.result as string);
      } else {
        reject(new Error('HTTP ' + resp.responseCode));
      }
    }).catch((e: Error) => {
      request.destroy();
      reject(e);
    });
  });
}

function two(n: number): string {
  return n < 10 ? '0' + n.toString() : n.toString();
}

function fmtDate(ms: number): string {
  if (ms <= 0) {
    return '--';
  }
  const d = new Date(ms);
  return `${two(d.getMonth() + 1)}-${two(d.getDate())} ${two(d.getHours())}:${two(d.getMinutes())}`;
}

function fmtClock(ms: number): string {
  if (ms <= 0) {
    return '--';
  }
  const d = new Date(ms);
  return `${two(d.getHours())}:${two(d.getMinutes())}`;
}

/** 今天 / 昨天 / N 天前 */
function relDay(ms: number): string {
  if (ms <= 0) {
    return '';
  }
  const d = new Date(ms);
  const now = new Date();
  const d0 = new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime();
  const n0 = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
  const days = Math.round((n0 - d0) / 86400000);
  if (days <= 0) {
    return '今天';
  }
  if (days === 1) {
    return '昨天';
  }
  return `${days} 天前`;
}

function fmtDur(ms: number): string {
  if (ms <= 0) {
    return '--';
  }
  const m = Math.round(ms / 60000);
  if (m < 60) {
    return `${m} 分钟`;
  }
  return `${Math.floor(m / 60)} 小时 ${m % 60} 分`;
}

function one(v: number): string {
  if (v === null || v === undefined || isNaN(v)) {
    return '0.0';
  }
  return (Math.round(v * 10) / 10).toFixed(1);
}

@Entry
@Component
struct ChgHistory {
  /** 手机状态栏高度（Index 里写入 AppStorage）；本页不用再自己算 —— 顶部被状态栏压住就是漏了这行 */
  @StorageProp('statusBarH') statusBarH: number = 0;
  @State loading: boolean = true;
  @State err: string = '';
  @State sum: SummaryResp | null = null;
  @State rows: ChgRow[] = [];
  @State cur: SessionDetail | null = null;
  @State curId: string = '';
  @State curLoading: boolean = false;
  @State syncAt: number = 0;
  // ── 本次充电实时（数据来自 NAS /neta/charge/live，充电中每 15 秒拉一次）──
  @State liveOn: boolean = false;
  @State liveSoc: number = 0;
  @State liveKw: number = 0;
  @State liveVolt: number = 0;
  @State liveAmp: number = 0;
  @State liveRemainMin: number = 0;
  @State liveFresh: number = 0;
  @State liveEnergy: number = 0;
  @State liveSeries: number[] = [];
  @State liveErr: string = '';
  @State liveSampleTs: number = 0;   // 最新样本的时间戳（本地每秒据此算"多久以前"）
  @State liveTick: number = 0;       // 每秒 +1，用来驱动延迟秒数实时跳
  private liveTimer: number = -1;
  private tickTimer: number = -1;
  private liveLastTs: number = 0;
  // ── 电池健康 / 30 天能耗 / 提示（/car?bat=1）──
  @State healthText: string = '';
  @State capText: string = '';
  @State monthText: string = '';
  @State tips: string[] = [];
  @State batErr: string = '';

  aboutToAppear(): void {
    this.reload();
    this.pollLive();
    this.loadBattery();
    // 本地 5 秒拉一次（响应只有 1~2KB，很轻）；车机侧每 20 秒上报一版，所以看上去约 20 秒变一次
    this.liveTimer = setInterval(() => {
      this.pollLive();
    }, 5000) as number;
    // 延迟秒数必须每秒自己跳，不能只在 poll 回来时更新 —— 否则就是个"假实时"的死数字
    this.tickTimer = setInterval(() => {
      this.liveTick = this.liveTick + 1;
    }, 1000) as number;
  }

  aboutToDisappear(): void {
    if (this.liveTimer !== -1) {
      clearInterval(this.liveTimer);
      this.liveTimer = -1;
    }
    if (this.tickTimer !== -1) {
      clearInterval(this.tickTimer);
      this.tickTimer = -1;
    }
  }

  /** 数据延迟（秒）—— 依赖 liveTick，每秒重算一次 */
  liveDelaySec(): number {
    if (this.liveTick < 0) {   // 不可达：只是让渲染依赖 liveTick，保证每秒重算
      return -1;
    }
    if (this.liveSampleTs <= 0) {
      return -1;
    }
    const d = Math.round((Date.now() - this.liveSampleTs) / 1000);
    return d > 0 ? d : 0;
  }

  liveDelayText(): string {
    const d = this.liveDelaySec();
    if (d < 0) {
      return '等待数据';
    }
    if (d < 60) {
      return '数据延迟 ' + d.toString() + ' 秒';
    }
    const m = Math.floor(d / 60);
    return '数据延迟 ' + m.toString() + ' 分 ' + (d % 60).toString() + ' 秒';
  }

  liveDelayColor(): string {
    const d = this.liveDelaySec();
    if (d < 0) {
      return Theme.text3;
    }
    if (d <= 45) {
      return Theme.ok;
    }
    if (d <= 120) {
      return Theme.warn;
    }
    return Theme.dangerText;
  }

  fmtSampleClock(ms: number): string {
    if (ms <= 0) {
      return '--';
    }
    const d = new Date(ms);
    return two(d.getHours()) + ':' + two(d.getMinutes()) + ':' + two(d.getSeconds());
  }

  /** 拉电池健康 / 30 天能耗 / 提示（/car?bat=1；与充电记录两个同步源，互不影响） */
  private async loadBattery(): Promise<void> {
    this.batErr = '';
    let txt = '';
    for (let i = 0; i < CarLocApi.HOSTS.length; i++) {
      try {
        // 公网入口只转发 /car，所以数据挂在 /car?bat=1 上（手机在移动网络时只有公网可达）
        txt = await CarLocApi.getTextRaw(CarLocApi.HOSTS[i] + '/car?bat=1', 3000, 12000);
        if (txt.length > 0) {
          CarLocApi.lastOkHost = i;
          break;
        }
      } catch (e) {
        txt = '';
      }
    }
    if (txt.length === 0) {
      this.batErr = '读不到电池数据（车机与 NAS 都要在线）';
      return;
    }
    const root = JsonSafe.obj(txt);
    if (root['ok'] !== true) {
      this.batErr = String(root['err'] ?? '数据不可用');
      return;
    }
    // 可用容量 = 充入 kWh ÷ (结束 SOC − 起始 SOC)；最新一次 ÷ 历史最大 = 健康度
    const cap = root['capacity'] as Record<string, Object>;
    if (cap !== undefined && cap !== null) {
      const hp = cap['healthPct'];
      this.healthText = (hp !== undefined && hp !== null) ? (String(hp) + '%') : '—';
      const latest = cap['latest'];
      const nominal = cap['nominal'];
      if (latest !== undefined && latest !== null) {
        this.capText = '反算可用容量 ' + String(latest) + ' kWh（标称 ' + String(nominal ?? '—') + ' kWh）';
      } else {
        this.capText = '还没有足够的一次完整充电来反算容量';
      }
    }
    const m30 = root['month30'] as Record<string, Object>;
    if (m30 !== undefined && m30 !== null) {
      const km = Number(String(m30['km'] ?? '0'));
      const kwh = Number(String(m30['kwh'] ?? '0'));
      const cons = km > 0 ? (kwh / km * 100).toFixed(1) : '0';
      this.monthText = '近 30 天 ' + km.toFixed(0) + ' km · ' + cons + ' kWh/100km · 电费 ¥'
        + String(m30['cost'] ?? '0');
    }
    const tp = root['tips'] as Object[];
    const ts: string[] = [];
    if (Array.isArray(tp)) {
      for (let i = 0; i < tp.length; i++) {
        ts.push(String(tp[i]));
      }
    }
    this.tips = ts;
  }

  /** 拉一次实时充电数据（充电中 15 秒一次；没在充也只更新状态，不做别的） */
  async pollLive(): Promise<void> {
    const sinceTs: number = this.liveLastTs;
    try {
      const raw = await getJson(`${NETA_BASE}/charge/live?since=${sinceTs}&limit=600`);
      const d = JSON.parse(raw) as LiveResp;
      this.liveErr = '';
      this.liveOn = d.charging;
      this.liveFresh = (d.fresh_sec === null || d.fresh_sec === undefined) ? -1 : d.fresh_sec;
      const l = d.latest;
      if (l !== null && l !== undefined) {
        this.liveSampleTs = l.timestamp;
        this.liveSoc = l.soc;
        this.liveKw = l.power_kw;
        this.liveVolt = l.voltage_v;
        this.liveAmp = l.current_a;
        this.liveEnergy = l.energy_kwh;
        const rm = (l.dc_remain_min !== null && l.dc_remain_min > 0) ? l.dc_remain_min : l.ac_remain_min;
        this.liveRemainMin = (rm === null || rm === undefined) ? 0 : rm;
      }
      // 增量样本并进曲线：只收 sinceTs 之后的，去重后最多留 120 点
      let maxTs: number = sinceTs;
      if (d.samples !== null && d.samples !== undefined && d.samples.length > 0) {
        const merged: number[] = (sinceTs === 0) ? [] : this.liveSeries.slice();
        for (let i = 0; i < d.samples.length; i++) {
          const s = d.samples[i];
          if (s.timestamp > maxTs) {
            maxTs = s.timestamp;
            merged.push(Math.round(s.soc * 10) / 10);
          }
        }
        while (merged.length > 120) {
          merged.shift();
        }
        this.liveSeries = merged;
      }
      if (maxTs > this.liveLastTs) {
        this.liveLastTs = maxTs;
      }
    } catch (e) {
      this.liveErr = (e as Error).message;
    }
  }

  /** 实时曲线：把 SOC 序列压成 ≤56 根柱子的相对高度 */
  liveBars(): number[] {
    const out: number[] = [];
    if (this.liveSeries.length === 0) {
      return out;
    }
    let lo = 999;
    let hi = -999;
    for (let i = 0; i < this.liveSeries.length; i++) {
      const v = this.liveSeries[i];
      if (v < lo) {
        lo = v;
      }
      if (v > hi) {
        hi = v;
      }
    }
    const span = Math.max(0.5, hi - lo);
    const step = Math.max(1, Math.floor(this.liveSeries.length / 56));
    for (let i = 0; i < this.liveSeries.length; i += step) {
      out.push(Math.max(0.05, Math.min(1, (this.liveSeries[i] - lo) / span)));
    }
    return out;
  }

  /** 剩余分钟 → 完成时刻（今天 02:00 / 明天 02:00 / 11/15 02:00） */
  etaClock(min: number): string {
    if (min <= 0) {
      return '';
    }
    const d = new Date(Date.now() + min * 60000);
    const now = new Date();
    const hh = two(d.getHours());
    const mm = two(d.getMinutes());
    const sameDay = d.getFullYear() === now.getFullYear() && d.getMonth() === now.getMonth()
      && d.getDate() === now.getDate();
    const tmr = new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1);
    const isTmr = d.getFullYear() === tmr.getFullYear() && d.getMonth() === tmr.getMonth()
      && d.getDate() === tmr.getDate();
    const day = sameDay ? '' : (isTmr ? '明天 ' : (two(d.getMonth() + 1) + '/' + two(d.getDate()) + ' '));
    return day + hh + ':' + mm;
  }

  fmtRemain(min: number): string {
    if (min <= 0) {
      return '--';
    }
    if (min < 60) {
      return min.toString() + ' 分';
    }
    return Math.floor(min / 60).toString() + ' 小时 ' + (min % 60).toString() + ' 分';
  }

  async reload(): Promise<void> {
    this.loading = true;
    this.err = '';
    try {
      const hs = await getJson(`${NETA_BASE}/health`);
      const h = JSON.parse(hs) as HealthResp;
      if (h.last_sync !== null && h.last_sync !== undefined) {
        this.syncAt = h.last_sync.ts * 1000;
      }
      const s = await getJson(`${NETA_BASE}/summary`);
      this.sum = JSON.parse(s) as SummaryResp;
      const l = await getJson(`${NETA_BASE}/charge/sessions?limit=20`);
      this.rows = JSON.parse(l) as ChgRow[];
    } catch (e) {
      this.err = '读取失败：' + (e as Error).message;
    }
    this.loading = false;
  }

  async openSession(id: string): Promise<void> {
    if (this.curId === id) {
      this.curId = '';
      this.cur = null;
      return;
    }
    this.curId = id;
    this.cur = null;
    this.curLoading = true;
    try {
      const d = await getJson(`${NETA_BASE}/charge/session?id=${encodeURIComponent(id)}`);
      this.cur = JSON.parse(d) as SessionDetail;
    } catch (e) {
      this.err = '曲线读取失败：' + (e as Error).message;
    }
    this.curLoading = false;
  }

  /** 采样压成 ≤56 根柱子的高度（0~1），空功率按 0 处理 */
  bars(): number[] {
    const out: number[] = [];
    if (this.cur === null || this.cur.samples.length === 0) {
      return out;
    }
    const src = this.cur.samples;
    const step = Math.max(1, Math.floor(src.length / 56));
    let peak = 0.001;
    for (let i = 0; i < src.length; i++) {
      const p = src[i].power_kw;
      if (p !== null && p !== undefined && p > peak) {
        peak = p;
      }
    }
    for (let i = 0; i < src.length; i += step) {
      const p = src[i].power_kw;
      out.push(p === null || p === undefined ? 0 : p / peak);
    }
    return out;
  }

  peakKw(): number {
    if (this.cur === null) {
      return 0;
    }
    let peak = 0;
    for (let i = 0; i < this.cur.samples.length; i++) {
      const p = this.cur.samples[i].power_kw;
      if (p !== null && p !== undefined && p > peak) {
        peak = p;
      }
    }
    return peak;
  }

  @Builder
  liveCard() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text('本次充电 · 实时')
          .fontSize(Theme.fsSection)
          .fontWeight(FontWeight.Medium)
          .fontColor(Theme.text1)
          .layoutWeight(1)
        if (this.liveOn) {
          Row()
            .width(7).height(7).borderRadius(4)
            .backgroundColor(Theme.ok)
          Text(this.liveDelayText())
            .fontSize(Theme.fsTag)
            .fontColor(this.liveDelayColor())
        } else {
          Text(this.liveErr.length > 0 ? ('未连上服务器') : '未在充电')
            .fontSize(Theme.fsTag)
            .fontColor(Theme.text3)
        }
      }
      .width('100%')

      if (this.liveOn) {
        Row() {
          Column({ space: 2 }) {
            Text(one(this.liveSoc) + '%')
              .fontSize(26)
              .fontWeight(FontWeight.Bold)
              .fontColor(Theme.ok)
            Text('当前电量')
              .fontSize(Theme.fsTag)
              .fontColor(Theme.text3)
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
          Column({ space: 2 }) {
            Text(one(this.liveKw) + ' kW')
              .fontSize(18)
              .fontWeight(FontWeight.Medium)
              .fontColor(Theme.text1)
            Text('充电功率')
              .fontSize(Theme.fsTag)
              .fontColor(Theme.text3)
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Center)
          Column({ space: 2 }) {
            Text(this.etaClock(this.liveRemainMin).length > 0
              ? this.etaClock(this.liveRemainMin) : '--')
              .fontSize(18)
              .fontWeight(FontWeight.Medium)
              .fontColor(Theme.text1)
            Text(this.liveRemainMin > 0 ? ('约 · 还需 ' + this.fmtRemain(this.liveRemainMin)) : '预计充满')
              .fontSize(Theme.fsTag)
              .fontColor(Theme.text3)
              .maxLines(1)
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.End)
        }
        .width('100%')

        // 实时 SOC 曲线（最近 120 个采样点，约 20 分钟）
        if (this.liveBars().length > 1) {
          Row({ space: 2 }) {
            ForEach(this.liveBars(), (h: number, i: number) => {
              Column()
                .width(4)
                .height(6 + h * 40)
                .backgroundColor(Theme.ok)
                .borderRadius(2)
            }, (h: number, i: number) => 'lv' + i.toString())
          }
          .width('100%')
          .height(46)
          .alignItems(VerticalAlign.Bottom)
        }

        Row() {
          Text(one(this.liveVolt) + ' V · ' + one(this.liveAmp) + ' A · 已充入 ' + one(this.liveEnergy) + ' kWh'
            + ' · ' + this.fmtSampleClock(this.liveSampleTs))
            .fontSize(Theme.fsTag)
            .fontColor(Theme.text3)
            .layoutWeight(1)
          Text('本地 5 秒刷新 · 车机数据 20 秒同步一次（美式采样 10 秒）')
            .fontSize(Theme.fsTag)
            .fontColor(Theme.text3)
        }
        .width('100%')
      } else {
        Text(this.liveErr.length > 0
          ? ('实时数据读取失败：' + this.liveErr)
          : '插枪充电后这里会显示实时电量、功率、电压电流和预计剩余时间（数据来自车机，约 30 秒延迟）。')
          .fontSize(11)
          .fontColor(Theme.text3)
          .width('100%')
      }
    }
    .width('100%')
    .padding(14)
    .backgroundColor(Theme.card)
    .borderRadius(Theme.rCard)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  statCell(label: string, value: string) {
    Column({ space: 3 }) {
      Text(value)
        .fontSize(17)
        .fontWeight(FontWeight.Medium)
        .fontColor(Theme.text1)
        .maxLines(1)
      Text(label)
        .fontSize(11)
        .fontColor(Theme.text3)
        .maxLines(1)
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  chartBlock() {
    if (this.curLoading) {
      Row({ space: 6 }) {
        LoadingProgress().width(14).height(14).color(Theme.brand)
        Text('曲线读取中…').fontSize(11).fontColor(Theme.text3)
      }
      .padding({ top: 10 })
    } else if (this.cur !== null) {
      Column({ space: 8 }) {
        Row({ space: 2 }) {
          ForEach(this.bars(), (h: number, i: number) => {
            Column()
              .width(4)
              .height(6 + h * 58)
              .backgroundColor(h > 0.75 ? Theme.warn : Theme.brand)
              .borderRadius(2)
          }, (h: number, i: number) => i.toString())
        }
        .width('100%')
        .height(66)
        .alignItems(VerticalAlign.Bottom)

        Column({ space: 4 }) {
          Row() {
            Text(`${one(this.cur!.session.start_soc)}%`)
              .fontSize(Theme.fsTag)
              .fontColor(Theme.text3)
            Blank()
            Text(`${one(this.cur!.session.end_soc)}%`)
              .fontSize(Theme.fsTag)
              .fontColor(Theme.text3)
          }
          .width('100%')
          Stack({ alignContent: Alignment.Start }) {
            Column()
              .width('100%')
              .height(4)
              .backgroundColor(Theme.track)
              .borderRadius(2)
            Column()
              .width(`${Math.max(2, Math.min(100, this.cur!.session.end_soc))}%`)
              .height(4)
              .backgroundColor(Theme.ok)
              .borderRadius(2)
          }
          .width('100%')
        }
        .width('100%')

        Row() {
          Text(`峰值 ${one(this.peakKw())} kW · 采样 ${this.cur!.sample_total} 条`)
            .fontSize(Theme.fsTag)
            .fontColor(Theme.text3)
            .layoutWeight(1)
          Text(`${fmtClock(this.cur!.session.plug_in_time)} — ${fmtClock(this.cur!.session.plug_out_time)}`)
            .fontSize(Theme.fsTag)
            .fontColor(Theme.text3)
        }
        .width('100%')
      }
      .width('100%')
      .padding({ top: 10 })
    }
  }

  @Builder
  sessionRow(r: ChgRow) {
    Column({ space: 7 }) {
      Row({ space: 6 }) {
        Text(relDay(r.plug_in_time))
          .fontSize(11)
          .fontColor(Theme.brand)
          .padding({ left: 6, right: 6, top: 1, bottom: 1 })
          .backgroundColor(Theme.brandLight)
          .borderRadius(Theme.rSmall)
        Text(fmtDate(r.plug_in_time))
          .fontSize(Theme.fsSub)
          .fontColor(Theme.text2)
          .layoutWeight(1)
        if (r.status !== 'CLOSED') {
          Text('● 充电中')
            .fontSize(11)
            .fontColor(Theme.ok)
        } else {
          Text(`${one(r.start_soc)}% → ${one(r.end_soc)}%`)
            .fontSize(Theme.fsSub)
            .fontWeight(FontWeight.Medium)
            .fontColor(Theme.text1)
        }
      }
      .width('100%')

      Row({ space: 14 }) {
        Text(`+${one(r.charged_kwh)} kWh`)
          .fontSize(Theme.fsSub)
          .fontColor(Theme.ok)
        Text(`峰值 ${one(r.peak_power_kw)} kW`)
          .fontSize(Theme.fsSub)
          .fontColor(Theme.text2)
        Text(`¥${one(r.estimated_cost_yuan)}`)
          .fontSize(Theme.fsSub)
          .fontColor(Theme.text2)
        Blank()
        Text(r.max_temp_c !== null && r.max_temp_c !== undefined ? `${Math.round(r.max_temp_c)}℃` : '--')
          .fontSize(Theme.fsSub)
          .fontColor(Theme.text3)
      }
      .width('100%')

      Row() {
        Text(`充电 ${fmtDur(r.charge_active_ms)}`)
          .fontSize(11)
          .fontColor(Theme.text3)
          .layoutWeight(1)
        Text(this.curId === r.id ? '收起 ›' : '看曲线 ›')
          .fontSize(11)
          .fontColor(Theme.brand)
      }
      .width('100%')

      if (this.curId === r.id) {
        this.chartBlock()
      }
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .backgroundColor(Theme.card)
    .borderRadius(Theme.rCard)
    .hoverEffect(HoverEffect.Auto).onClick(() => {
      this.openSession(r.id);
    })
  }

  build() {
    Column() {
      NavBar({
        title: '充电历史',
        subtitle: this.syncAt > 0 ? ('数据更新于 ' + fmtDate(this.syncAt)) : '来自车机哪吒美式',
        actionText: this.loading ? '' : '刷新',
        onAction: () => {
          this.reload();
          this.loadBattery();
        }
      })
      .padding({ left: 14, right: 14, top: 12, bottom: 12 })
      .backgroundColor(Theme.card)

      Scroll() {
        Column({ space: Theme.gapCard }) {
          this.liveCard()

          if (this.err.length > 0) {
            Row({ space: 10 }) {
              Text(this.err)
                .fontSize(Theme.fsSub)
                .fontColor(Theme.dangerText)
                .layoutWeight(1)
              Text('重试')
                .fontSize(Theme.fsSub)
                .fontColor(Theme.dangerText)
                .hoverEffect(HoverEffect.Auto).onClick(() => {
                  this.reload();
                })
            }
            .width('100%')
            .padding(Theme.sp3)
            .backgroundColor(Theme.dangerBg)
            .borderRadius(Theme.rCard)
          }

          if (this.sum !== null) {
            Column({ space: 12 }) {
              Row() {
                this.statCell('累计充电', `${this.sum!.charge_total.sessions} 次`)
                this.statCell('累计电量', `${one(this.sum!.charge_total.kwh)} kWh`)
                this.statCell('累计花费', `¥${one(this.sum!.charge_total.cost)}`)
              }
              .width('100%')
              Divider().color(Theme.line).strokeWidth(1)
              Row() {
                this.statCell('平均功率', `${one(this.sum!.charge_total.avg_kw)} kW`)
                this.statCell('峰值功率', `${one(this.sum!.charge_total.peak_kw)} kW`)
                this.statCell('近7天电耗', `${one(this.sum!.trip_7d.avg_cons)}`)
              }
              .width('100%')
              if (this.sum!.last_charge !== null) {
                Row() {
                  Text('最近一次')
                    .fontSize(11)
                    .fontColor(Theme.text3)
                  Blank()
                  Text(`${fmtDate(this.sum!.last_charge!.plug_in_time)} · ${one(this.sum!.last_charge!.charged_kwh)} kWh · ¥${one(this.sum!.last_charge!.estimated_cost_yuan)}`)
                    .fontSize(11)
                    .fontColor(Theme.text2)
                }
                .width('100%')
              }
            }
            .width('100%')
            .padding(14)
            .backgroundColor(Theme.card)
            .borderRadius(Theme.rCard)
          }

          // ── 电池健康 / 近 30 天能耗（原「充电与电池」弹窗并入）──
          if (this.healthText.length > 0 || this.batErr.length > 0) {
            Column({ space: 8 }) {
              Row({ space: 8 }) {
                Text('电池健康')
                  .fontSize(Theme.fsSection)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Theme.text1)
                  .layoutWeight(1)
                if (this.healthText.length > 0) {
                  Text(this.healthText)
                    .fontSize(34)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(Number(this.healthText.replace('%', '')) >= 95 ? Theme.ok : Theme.brand)
                    .maxLines(1)
                }
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              if (this.capText.length > 0) {
                Text(this.capText)
                  .fontSize(13)
                  .fontColor(Theme.text2)
                  .width('100%')
              }
              if (this.monthText.length > 0) {
                Divider().color(Theme.line).strokeWidth(0.5)
                Text(this.monthText)
                  .fontSize(13)
                  .fontColor(Theme.text1)
                  .width('100%')
              }
              if (this.batErr.length > 0) {
                Text(this.batErr)
                  .fontSize(Theme.fsSub)
                  .fontColor(Theme.text3)
                  .width('100%')
              }
              Text('算法：充入度数 ÷ SOC 变化 × 100 得可用容量；再除以官方标称容量（118 Ah ≈ 40.2 kWh）')
                .fontSize(11)
                .fontColor(Theme.text3)
                .width('100%')
            }
            .width('100%')
            .padding(14)
            .backgroundColor(Theme.card)
            .borderRadius(Theme.rCard)
            .alignItems(HorizontalAlign.Start)
          }

          if (this.tips.length > 0) {
            Column({ space: 6 }) {
              Text('提示')
                .fontSize(Theme.fsSection)
                .fontWeight(FontWeight.Medium)
                .fontColor(Theme.noticeText)
                .width('100%')
              ForEach(this.tips, (t: string) => {
                Text('· ' + t)
                  .fontSize(Theme.fsSub)
                  .fontColor(Theme.noticeText)
                  .width('100%')
              }, (t: string, idx: number) => 'tip' + idx)
            }
            .width('100%')
            .padding(14)
            .backgroundColor(Theme.noticeBg)
            .borderRadius(Theme.rCard)
            .alignItems(HorizontalAlign.Start)
          }

          if (this.rows.length === 0 && !this.loading) {
            EmptyState({
              icon: $r('sys.symbol.bolt'),
              title: '还没有充电记录',
              desc: '插枪开始充电后，这里会自动出现'
            })
          }

          ForEach(this.rows, (r: ChgRow) => {
            this.sessionRow(r)
          }, (r: ChgRow) => r.id)

          if (this.rows.length > 0) {
            Text(`共 ${this.rows.length} 次记录 · 数据来自车机端电车记录`)
              .fontSize(Theme.fsTag)
              .fontColor(Theme.text3)
              .width('100%')
              .textAlign(TextAlign.Center)
              .padding({ top: 4, bottom: 8 })
          }
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 12, bottom: 24 })
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .padding({ top: this.statusBarH })
    .backgroundColor(Theme.bg)
  }
}
