import { http } from '@kit.NetworkKit';
import { EmptyState } from './components/EmptyState';
import { NavBar } from './components/NavBar';
import { Theme } from '../core/Theme';

/**
 * 行程页 —— 数据来自车机「哪吒美式」的 trip_energy_trip（NAS 定时同步，每 30 分钟）
 * 接口（同源，经 rc 反代到 NAS 的 neta-data:5314）：
 *   /neta/trips/summary?days=N   汇总（里程/花费/平均电耗/智驾占比）
 *   /neta/trips?days=N&limit=200 行程列表
 *   /neta/trip?id=…              单段详情
 */

const NETA_BASE: string = 'https://neta.example.com:10845/neta';

interface TripSum {
  days: number;
  trips: number;
  km: number;
  hours: number;
  avg_ev_kwh_100km: number;
  avg_oil_l_100km: number;
  cost_electric: number;
  cost_fuel: number;
  pilot_km: number;
  pilot_ratio: number;
  takeovers: number;
  longest_km: number;
}

interface TripRow {
  id: string;
  start_time: number;
  end_time: number;
  duration_ms: number;
  distance_km: number;
  avg_electric_consumption_per_100km: number;
  avg_fuel_consumption_per_100km: number;
  battery_percent_drop: number;
  fuel_percent_drop: number;
  electric_range_drop_km: number;
  fuel_range_drop_km: number;
  start_location_text: string;
  end_location_text: string;
  start_latitude: number;
  start_longitude: number;
  end_latitude: number;
  end_longitude: number;
  cost_electric_yuan: number;
  cost_fuel_yuan: number;
  pilot_assist_distance_ratio: number;
  pilot_assist_distance_km: number;
  driver_takeover_count: number;
  end_reason: string;
  avg_speed_kmh?: number;
  drive_mode?: string;
  outside_temp_c?: number;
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
  return n < 10 ? ('0' + n.toString()) : n.toString();
}

function fmtClock(ms: number): string {
  if (ms <= 0) {
    return '--';
  }
  const d = new Date(ms);
  return two(d.getHours()) + ':' + two(d.getMinutes());
}

function fmtDay(ms: number): string {
  if (ms <= 0) {
    return '--';
  }
  const d = new Date(ms);
  const now = new Date();
  const d0 = new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime();
  const n0 = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
  const days = Math.round((n0 - d0) / 86400000);
  const md = two(d.getMonth() + 1) + '-' + two(d.getDate());
  if (days <= 0) {
    return '今天 ' + md;
  }
  if (days === 1) {
    return '昨天 ' + md;
  }
  return md;
}

function fmtDur(ms: number): string {
  if (ms <= 0) {
    return '--';
  }
  const m = Math.round(ms / 60000);
  if (m < 60) {
    return m.toString() + ' 分钟';
  }
  return Math.floor(m / 60).toString() + ' 小时 ' + (m % 60).toString() + ' 分';
}

function one(v: number): string {
  if (v === null || v === undefined || isNaN(v)) {
    return '0.0';
  }
  return (Math.round(v * 10) / 10).toFixed(1);
}

function money(v: number): string {
  if (v === null || v === undefined || isNaN(v) || v <= 0) {
    return '—';
  }
  return '¥' + (Math.round(v * 100) / 100).toFixed(2);
}

/** 地点太长只留最后两段（"××省××市××区××街道××楼(××店)××酒店" → "××楼…××酒店"） */
function shortPlace(s: string): string {
  if (s === null || s === undefined || s.length === 0) {
    return '未记录';
  }
  if (s.length <= 18) {
    return s;
  }
  return s.substring(0, 16) + '…';
}

@Entry
@Component
struct Trips {
  @StorageProp('statusBarH') statusBarH: number = 0;
  @State loading: boolean = true;
  @State err: string = '';
  @State days: number = 7;
  @State sum: TripSum | null = null;
  @State rows: TripRow[] = [];
  @State openId: string = '';
  @State syncAt: number = 0;

  aboutToAppear(): void {
    this.reload();
  }

  async reload(): Promise<void> {
    this.loading = true;
    this.err = '';
    try {
      const hs = await getJson(`${NETA_BASE}/health`);
      const h = JSON.parse(hs) as Record<string, Object>;
      const ls = h['last_sync'] as Record<string, Object>;
      if (ls !== null && ls !== undefined) {
        this.syncAt = Number(ls['ts']) * 1000;
      }
      const s = await getJson(`${NETA_BASE}/trips/summary?days=${this.days}`);
      this.sum = JSON.parse(s) as TripSum;
      const l = await getJson(`${NETA_BASE}/trips?days=${this.days}&limit=200`);
      this.rows = JSON.parse(l) as TripRow[];
    } catch (e) {
      this.err = '读取失败：' + (e as Error).message;
    }
    this.loading = false;
  }

  @Builder
  statCell(value: string, label: string, color: string) {
    Column({ space: 2 }) {
      Text(value)
        .fontSize(17)
        .fontWeight(FontWeight.Medium)
        .fontColor(color)
        .maxLines(1)
      Text(label)
        .fontSize(Theme.fsTag)
        .fontColor(Theme.text3)
        .maxLines(1)
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  summaryCard() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Text(this.days.toString() + ' 天')
          .fontSize(Theme.fsSection)
          .fontWeight(FontWeight.Medium)
          .fontColor(Theme.text1)
          .layoutWeight(1)
        Text('7 天')
          .fontSize(Theme.fsSub)
          .fontColor(this.days === 7 ? '#FFFFFF' : Theme.text1)
          .padding({ left: 12, right: 12, top: 5, bottom: 5 })
          .backgroundColor(this.days === 7 ? Theme.brand : Theme.fill)
          .borderRadius(Theme.rBox)
          .hoverEffect(HoverEffect.Auto).onClick(() => {
            if (this.days !== 7) {
              this.days = 7;
              this.reload();
            }
          })
        Text('30 天')
          .fontSize(Theme.fsSub)
          .fontColor(this.days === 30 ? '#FFFFFF' : Theme.text1)
          .padding({ left: 12, right: 12, top: 5, bottom: 5 })
          .backgroundColor(this.days === 30 ? Theme.brand : Theme.fill)
          .borderRadius(Theme.rBox)
          .hoverEffect(HoverEffect.Auto).onClick(() => {
            if (this.days !== 30) {
              this.days = 30;
              this.reload();
            }
          })
      }
      .width('100%')

      if (this.sum !== null) {
        Row() {
          this.statCell(String(this.sum!.trips), '行程段数', Theme.text1)
          this.statCell(one(this.sum!.km) + ' km', '总里程', Theme.brand)
          this.statCell(one(this.sum!.hours) + ' h', '总时长', Theme.text1)
        }
        .width('100%')

        Row() {
          this.statCell(this.sum!.avg_ev_kwh_100km !== null
            ? (one(this.sum!.avg_ev_kwh_100km) + ' kWh') : '—', '百公里电耗', Theme.ok)
          this.statCell(money(this.sum!.cost_electric), '电费', Theme.text1)
          this.statCell(this.sum!.avg_oil_l_100km !== null
            ? (one(this.sum!.avg_oil_l_100km) + ' L') : '—', '百公里油耗', Theme.text1)
        }
        .width('100%')

        Row() {
          this.statCell(one(this.sum!.pilot_km) + ' km', '智驾里程', Theme.brand)
          this.statCell(one(this.sum!.pilot_ratio) + '%', '智驾占比', Theme.text1)
          this.statCell(String(this.sum!.takeovers), '接管次数', Theme.text1)
        }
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
  tripCard(r: TripRow) {
    Column({ space: 8 }) {
      Row({ space: 6 }) {
        Text(fmtDay(r.start_time) + ' ' + fmtClock(r.start_time))
          .fontSize(11)
          .fontColor(Theme.brand)
        Text(fmtDur(r.duration_ms))
          .fontSize(Theme.fsTag)
          .fontColor(Theme.text3)
          .layoutWeight(1)
        if (r.pilot_assist_distance_km > 0.1) {
          Text('智驾')
            .fontSize(Theme.fsTag)
            .fontColor(Theme.brand)
            .padding({ left: 7, right: 7, top: 2, bottom: 2 })
            .backgroundColor(Theme.brandLight)
            .borderRadius(Theme.rChip)
        }
      }
      .width('100%')

      Row({ space: 4 }) {
        Text('起')
          .fontSize(9)
          .fontColor(Theme.text3)
          .padding({ left: 4, right: 4, top: 1, bottom: 1 })
          .backgroundColor(Theme.fill)
          .borderRadius(6)
        Text(shortPlace(r.start_location_text))
          .fontSize(Theme.fsSub)
          .fontColor(Theme.text2)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')

      Row({ space: 4 }) {
        Text('终')
          .fontSize(9)
          .fontColor(Theme.text3)
          .padding({ left: 4, right: 4, top: 1, bottom: 1 })
          .backgroundColor(Theme.fill)
          .borderRadius(6)
        Text(shortPlace(r.end_location_text))
          .fontSize(Theme.fsSub)
          .fontColor(Theme.text2)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')

      Row({ space: 10 }) {
        Text(one(r.distance_km) + ' km')
          .fontSize(Theme.fsBody)
          .fontWeight(FontWeight.Medium)
          .fontColor(Theme.text1)
        Text(one(r.avg_electric_consumption_per_100km) + ' kWh/100km')
          .fontSize(11)
          .fontColor(Theme.text3)
        Text(money(r.cost_electric_yuan))
          .fontSize(11)
          .fontColor(Theme.text3)
          .layoutWeight(1)
        Text(this.openId === r.id ? '收起 ›' : '详情 ›')
          .fontSize(11)
          .fontColor(Theme.brand)
          .hoverEffect(HoverEffect.Auto).onClick(() => {
            this.openId = this.openId === r.id ? '' : r.id;
          })
      }
      .width('100%')

      if (this.openId === r.id) {
        Column({ space: 5 }) {
          Row() {
            Text('电量变化').fontSize(Theme.fsTag).fontColor(Theme.text3).layoutWeight(1)
            Text('-' + one(r.battery_percent_drop) + '%  · 续航 -'
              + one(r.electric_range_drop_km) + ' km')
              .fontSize(Theme.fsTag)
              .fontColor(Theme.text2)
          }
          .width('100%')
          if (r.avg_fuel_consumption_per_100km > 0) {
            Row() {
              Text('油耗').fontSize(Theme.fsTag).fontColor(Theme.text3).layoutWeight(1)
              Text(one(r.avg_fuel_consumption_per_100km) + ' L/100km · '
                + money(r.cost_fuel_yuan))
                .fontSize(Theme.fsTag)
                .fontColor(Theme.text2)
            }
            .width('100%')
          }
          if (r.avg_speed_kmh !== undefined && r.avg_speed_kmh > 0) {
            Row() {
              Text('平均车速').fontSize(Theme.fsTag).fontColor(Theme.text3).layoutWeight(1)
              Text(one(r.avg_speed_kmh) + ' km/h').fontSize(Theme.fsTag).fontColor(Theme.text2)
            }
            .width('100%')
          }
          if (r.pilot_assist_distance_km > 0.1) {
            Row() {
              Text('智驾').fontSize(Theme.fsTag).fontColor(Theme.text3).layoutWeight(1)
              Text(one(r.pilot_assist_distance_km) + ' km · 接管 '
                + r.driver_takeover_count.toString() + ' 次')
                .fontSize(Theme.fsTag)
                .fontColor(Theme.text2)
            }
            .width('100%')
          }
          Row() {
            Text('起止坐标').fontSize(Theme.fsTag).fontColor(Theme.text3).layoutWeight(1)
            Text(one(r.start_latitude) + ',' + one(r.start_longitude) + ' → '
              + one(r.end_latitude) + ',' + one(r.end_longitude))
              .fontSize(9)
              .fontColor(Theme.text3)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .width('100%')
        }
        .width('100%')
        .padding({ top: 6, bottom: 2 })
        .border({ width: { top: 1 }, color: Theme.line })
      }
    }
    .width('100%')
    .padding(Theme.sp3)
    .backgroundColor(Theme.card)
    .borderRadius(Theme.rCard)
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      NavBar({
        title: '行程',
        subtitle: this.syncAt > 0 ? ('数据更新于 ' + fmtDay(this.syncAt) + ' ' + fmtClock(this.syncAt)) : '来自车机哪吒美式',
        actionText: this.loading ? '' : '刷新',
        onAction: () => {
          this.reload();
        }
      })
      .padding({ left: 14, right: 14, top: 12, bottom: 12 })
      .backgroundColor(Theme.card)

      Scroll() {
        Column({ space: Theme.gapCard }) {
          if (this.err.length > 0) {
            Row() {
              Text(this.err).fontSize(Theme.fsSub).fontColor(Theme.dangerText).layoutWeight(1)
            }
            .width('100%')
            .padding(Theme.sp3)
            .backgroundColor(Theme.card)
            .borderRadius(Theme.rCard)
          }

          this.summaryCard()

          if (this.rows.length === 0 && !this.loading) {
            EmptyState({
              icon: $r('sys.symbol.car'),
              title: '这段时间没有行程记录',
              desc: '开一段路回来就会有记录'
            })
          } else {
            ForEach(this.rows, (r: TripRow) => {
              this.tripCard(r)
            }, (r: TripRow) => r.id)
          }
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 12, bottom: 24 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .padding({ top: this.statusBarH })
    .backgroundColor(Theme.bg)
  }
}
