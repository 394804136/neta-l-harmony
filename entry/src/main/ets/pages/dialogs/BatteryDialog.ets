import { Theme } from '../../core/Theme';
import { JsonSafe } from '../../core/JsonSafe';
import { CarLocApi } from '../../core/CarLoc';

/**
 * BatteryDialog —— 充电账本 + 电池健康 + 能耗画像
 *
 * 【2026-11-18 20:3x 用户要求「都做」】数据全部来自车机美式库的同步副本（NAS /battery）：
 *   charge_session   每次充电：SOC 起止、充入度数、花费、峰值/平均功率、用时、最高温度
 *   charge_sample    采样曲线（未在本页展示，留给后续曲线图）
 *   trip_energy_trip 行程电耗与电费（30 天按天汇总）
 *
 * 电池健康度的算法（有实测依据）：
 *   可用容量 = 充入 kWh ÷ (结束 SOC − 起始 SOC)
 *   11-13  25.8 ÷ 64.3% = 40.1 kWh
 *   11-10  24.1 ÷ 58.8% = 41.0 kWh
 *   10-24  22.5 ÷ 55.6% = 40.5 kWh
 * 三次一致（±1%），所以拿「历史最大反算容量」当基线，最新一次除基线就是健康度。
 */

@CustomDialog
export struct BatteryDialog {
  /** 深色模式版本号：Theme.setDark 时更新，本弹窗随之重渲染 */
  @StorageProp('darkRev') darkRev: number = 0;
  controller: CustomDialogController;

  @State loading: boolean = true;
  @State err: string = '';
  @State statLine: string = '';
  @State metricSessions: string = '—';
  @State metricKwh: string = '—';
  @State metricCost: string = '—';
  @State healthText: string = '';
  @State capText: string = '';
  @State monthText: string = '';
  @State sessionLines: string[] = [];
  @State tips: string[] = [];

  aboutToAppear(): void {
    this.load().catch((e: Error) => {
      this.loading = false;
      this.err = e.message;
    });
  }

  private async load(): Promise<void> {
    this.loading = true;
    this.err = '';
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
      this.loading = false;
      this.err = '读不到充电数据（车机与 NAS 都要在线）';
      return;
    }
    const root = JsonSafe.obj(txt);
    if (root['ok'] !== true) {
      this.loading = false;
      this.err = String(root['err'] ?? '数据不可用');
      return;
    }
    // ── 汇总 ──
    const sum = root['summary'] as Record<string, Object>;
    const n = Number(String(sum['sessions'] ?? '0'));
    this.statLine = n + ' 次 · ' + String(sum['kwh'] ?? '0') + ' kWh · ¥'
      + String(sum['cost'] ?? '0') + ' · 均价 ¥' + String(sum['avgPrice'] ?? '0') + '/kWh';
    this.metricSessions = n + ' 次';
    this.metricKwh = String(sum['kwh'] ?? '0') + ' kWh';
    this.metricCost = '¥' + Number(String(sum['cost'] ?? '0')).toFixed(2);

    // ── 电池健康 ──
    const cap = root['capacity'] as Record<string, Object>;
    const hp = cap['healthPct'];
    const latest = cap['latest'];
    const base = cap['baseline'];
    if (hp !== undefined && hp !== null) {
      this.healthText = String(hp) + '%';
    } else {
      this.healthText = '—';
    }
    const nominal = cap['nominal'];
    if (latest !== undefined && latest !== null) {
      this.capText = '反算可用容量 ' + String(latest) + ' kWh（标称 ' + String(nominal ?? '—') + ' kWh）';
    } else {
      this.capText = '还没有足够的一次完整充电来反算容量';
    }

    // ── 30 天能耗 ──
    const m30 = root['month30'] as Record<string, Object>;
    if (m30 !== undefined && m30 !== null) {
      const km = Number(String(m30['km'] ?? '0'));
      const kwh = Number(String(m30['kwh'] ?? '0'));
      const cons = km > 0 ? (kwh / km * 100).toFixed(1) : '0';
      this.monthText = '近 30 天 ' + km.toFixed(0) + ' km · ' + cons + ' kWh/100km · 电费 ¥'
        + String(m30['cost'] ?? '0');
    }

    // ── 充电明细（转成一行行文字，避免嵌套对象渲染） ──
    const arr = root['sessions'] as Object[];
    const lines: string[] = [];
    if (Array.isArray(arr)) {
      for (let i = 0; i < arr.length && i < 10; i++) {
        const it = arr[i] as Record<string, Object>;
        const t = Number(String(it['t'] ?? '0'));
        const dt = new Date(t);
        const mm = dt.getMonth() + 1;
        const dd = dt.getDate();
        const hh = dt.getHours() < 10 ? ('0' + dt.getHours()) : String(dt.getHours());
        const mi = dt.getMinutes() < 10 ? ('0' + dt.getMinutes()) : String(dt.getMinutes());
        // 每条固定两行，避免长串在窄弹窗里被随机折断（截图里"容量 40.1kWh"就掉到了第二行）
        const money = Number(String(it['cost'] ?? '0')).toFixed(2);
        const l1 = mm + '-' + dd + ' ' + hh + ':' + mi
          + '   ' + String(it['from'] ?? '0') + '% → ' + String(it['to'] ?? '0') + '%';
        const l2 = String(it['kwh'] ?? '0') + ' kWh · ¥' + money
          + ' · 峰 ' + String(it['peakKw'] ?? '0') + ' kW · ' + String(it['minutes'] ?? '0') + ' 分钟';
        lines.push(l1 + '\n' + l2);
      }
    }
    this.sessionLines = lines;

    // ── 提示 ──
    const tp = root['tips'] as Object[];
    const ts: string[] = [];
    if (Array.isArray(tp)) {
      for (let i = 0; i < tp.length; i++) {
        ts.push(String(tp[i]));
      }
    }
    this.tips = ts;
    this.loading = false;
  }

  /** 指标小卡：数值 + 标签（鸿蒙规范：数值 20 Medium、标签 12 三级文字） */
  @Builder
  metric(value: string, label: string) {
    Column({ space: 4 }) {
      Text(value)
        .fontSize(20)
        .fontWeight(FontWeight.Medium)
        .fontColor(Theme.text1)
        .maxLines(1)
      Text(label)
        .fontSize(Theme.fsSub)
        .fontColor(Theme.text3)
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  sectionTitle(t: string, hint: string) {
    Row({ space: 8 }) {
      Text(t)
        .fontSize(Theme.fsSection)
        .fontWeight(FontWeight.Medium)
        .fontColor(Theme.text1)
      if (hint.length > 0) {
        Text(hint)
          .fontSize(Theme.fsSub)
          .fontColor(Theme.text3)
      }
      Blank()
    }
    .width('100%')
  }

  build() {
    Column({ space: 0 }) {
      // 深色模式实时切换锚点：切主题时本弹窗随之重渲染
      Text('').width(0).height(0).opacity(this.darkRev >= 0 ? 0 : 0)
      // ── 标题栏：左标题 + 右文字按钮（鸿蒙弹窗习惯）──
      Row({ space: 12 }) {
        Text('充电与电池')
        .fontSize(20)
        .fontWeight(FontWeight.Medium)
        .fontColor(Theme.text1)
        Text('刷新')
          .fontSize(Theme.fsBody)
          .fontColor(Theme.brand)
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .backgroundColor(Theme.brandLight)
          .borderRadius(Theme.rPill)
          .hoverEffect(HoverEffect.Auto).onClick(() => {
            this.load().catch((e: Error) => { this.err = e.message; });
          })
        Text('关闭')
          .fontSize(Theme.fsBody)
          .fontColor(Theme.text2)
          .padding({ left: 8, right: 4, top: 6, bottom: 6 })
          .hoverEffect(HoverEffect.Auto).onClick(() => { this.controller.close(); })
      }
      .width('100%')
      .padding({ left: Theme.padCard, right: Theme.padCard, top: 18, bottom: 12 })

      if (this.loading) {
        Row({ space: 8 }) {
          LoadingProgress().width(22).height(22).color(Theme.brand)
          Text('读取中…').fontSize(Theme.fsBody).fontColor(Theme.text3)
        }
        .width('100%')
        .height(120)
        .justifyContent(FlexAlign.Center)
      } else if (this.err.length > 0) {
        Text(this.err)
          .fontSize(Theme.fsBody)
          .fontColor(Theme.text3)
          .width('100%')
          .padding({ left: Theme.padCard, right: Theme.padCard, bottom: 24 })
      } else {
        Scroll() {
          Column({ space: 12 }) {
            // ── 电池健康（主视觉）──
            Column({ space: 8 }) {
              Row({ space: 8 }) {
                Text('电池健康')
                  .fontSize(Theme.fsSection)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Theme.text1)
                  .layoutWeight(1)
                Text(this.healthText)
                  .fontSize(34)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Number(this.healthText.replace('%', '')) >= 95 ? Theme.ok : Theme.brand)
                  .maxLines(1)
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
              Text(this.capText)
                .fontSize(13)
                .fontColor(Theme.text2)
                .width('100%')
              Text('算法：充入度数 ÷ SOC 变化 × 100 得可用容量；再除以官方标称容量（118 Ah ≈ 40.2 kWh）')
                .fontSize(11)
                .fontColor(Theme.text3)
                .width('100%')
            }
            .width('100%')
            .padding(Theme.padCard)
            .backgroundColor(Theme.fill)
            .borderRadius(Theme.rCard)
            .alignItems(HorizontalAlign.Start)

            // ── 三项指标 + 30 天 ──
            Column({ space: 12 }) {
              Row({ space: 12 }) {
                this.metric(this.metricSessions, '充电次数')
                this.metric(this.metricKwh, '累计度数')
                this.metric(this.metricCost, '累计花费')
              }
              .width('100%')
              Divider().color(Theme.line).strokeWidth(0.5)
              Row({ space: 6 }) {
                Text('近 30 天')
                  .fontSize(13)
                  .fontColor(Theme.text2)
                Text(this.monthText)
                  .fontSize(13)
                  .fontColor(Theme.text1)
                  .layoutWeight(1)
              }
              .width('100%')
            }
            .width('100%')
            .padding(Theme.padCard)
            .backgroundColor(Theme.card)
            .borderRadius(Theme.rCard)
            .alignItems(HorizontalAlign.Start)

            // ── 最近充电列表 ──
            Column({ space: 0 }) {
              this.sectionTitle('最近充电', this.sessionLines.length > 0 ? ('共 ' + this.sessionLines.length + ' 次') : '')
              ForEach(this.sessionLines, (line: string, idx: number) => {
                Column({ space: 4 }) {
                  ForEach(line.split('\n'), (seg: string) => {
                    Text(seg)
                      .fontSize(idx > 0 && seg.indexOf('kWh') >= 0 ? 12 : 13)
                      .fontColor(seg.indexOf('kWh') >= 0 ? Theme.text3 : Theme.text1)
                      .width('100%')
                  }, (seg: string, j: number) => 'seg' + idx + '_' + j)
                }
                .width('100%')
                .padding({ top: 10, bottom: 10 })
                if (idx < this.sessionLines.length - 1) {
                  Divider().color(Theme.line).strokeWidth(0.5)
                }
              }, (line: string, idx: number) => 's' + idx)
            }
            .width('100%')
            .padding(Theme.padCard)
            .backgroundColor(Theme.card)
            .borderRadius(Theme.rCard)
            .alignItems(HorizontalAlign.Start)

            // ── 提示 ──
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
                }, (t: string, idx: number) => 't' + idx)
              }
              .width('100%')
              .padding(Theme.padCard)
              .backgroundColor(Theme.noticeBg)
              .borderRadius(Theme.rCard)
              .alignItems(HorizontalAlign.Start)
            }

            Text('数据来源：车机「哪吒美式」库（charge_session / trip_energy_trip），每 30 分钟同步一份到 NAS')
              .fontSize(11)
              .fontColor(Theme.text3)
              .width('100%')
              .padding({ top: 2, bottom: 20 })
          }
          .width('100%')
          .padding({ left: Theme.padCard, right: Theme.padCard })
          .alignItems(HorizontalAlign.Start)
          .justifyContent(FlexAlign.Start)
        }
        .width('100%')
        .constraintSize({ maxHeight: 520 })
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
      }
    }
    .width('92%')
    .constraintSize({ maxHeight: '86%' })
    .backgroundColor(Theme.card)
    .borderRadius(Theme.rPage)
  }
}
