import { Theme } from '../../core/Theme';
import { AcReservePanel } from './AcReserveDialog';

/** 座位号 → 中文名（1 主驾 / 2 副驾 / 3 左后 / 4 右后，官方 Seat 枚举） */
function nameOf(seat: number): string {
  if (seat === 1) { return '主驾'; }
  if (seat === 2) { return '副驾'; }
  if (seat === 3) { return '左后'; }
  return '右后';
}

/**
 * MagicCockpitDialog —— 魔毯座舱
 *
 * 【2026-10-31 13:1x】按用户要求把官方 App 的「魔毯座舱」搬过来。
 * 官方实现在 com/hezhong/vehicle/control/view/MagicCockpitActivity.java（1984 行），
 * 拆开后它其实是三组已有云控指令的组合，没有独立接口：
 *   空调   AcOperate  OPEN 23 / CLOSE 24 / TEMP 27 / WIND 31 / MODE 30
 *   座椅   SeatOperate OPEN_HEAT 28 / CLOSE_HEAT 29 / OPEN_VENT 34 / CLOSE_VENT 35
 *          座位 Seat 枚举：MAIN 1 / SECOND 2 / LR 3 / RR 4
 *
 * 【2026-11-08 11:5x 按鸿蒙设计规范重做视觉】
 *   · 版式：白色大卡（24 圆角）+ 分区之间用 1px 分隔线 + 12vp 间距，不再堆一堆灰底小块
 *   · 开关：空调开关改用系统 Toggle(Switch)，符合鸿蒙「设置项」习惯
 *   · 温度：大字读数 + 左右圆形步进按钮（0.5℃），下面保留细轨 Slider 便于快速拖
 *   · 分档：时长/风量/座椅档位统一用鸿蒙分段控件样式（灰轨道 + 选中白底 + 品牌色文字）
 *   · 图标：用系统符号 sys.symbol.*（雪花/太阳/叉号/箭头），不塞自定义矢量
 *   · 排版：标题 16 / 正文 14 / 辅助 12 / 标签 10，行距与字号全部取自 core/Theme
 *   · 状态订阅：所有随状态变化的量都在内联代码或 builder 内部读 this.xxx
 *     （@Builder 传参不参与状态订阅，之前踩过好几次）
 */
@CustomDialog
export struct MagicCockpitDialog {
  /** 深色模式版本号：Theme.setDark 时更新，本弹窗随之重渲染 */
  @StorageProp('darkRev') darkRev: number = 0;
  controller: CustomDialogController;
  /** 预约空调面板是否展开（云端预约，内容见 AcReserveDialog.ets 的 AcReservePanel） */
  @State reserveOpen: boolean = false;
  /** 温度「调整」区是否展开（官方是点 tv_temp_edit 进温度选择） */
  @State tempEdit: boolean = false;
  /** 模式卡展开（官方 civ_ac_mode → 制冷/制热弹窗） */
  @State showMode: boolean = false;
  /** 风量卡展开（官方 civ_ac_wind → 选档） */
  @State showWind: boolean = false;
  /** VIN */
  vinGet: () => string = () => '';
  /** 登录 token */
  tokenGet: () => string = () => '';
  /** 用户 ID（NewBookInfo.uuid） */
  uuidGet: () => string = () => '';
  /** 设备序列号 */
  deviceGet: () => string = () => '';
  /** 操作 PIN */
  pinGet: () => string = () => '';
  pinSet: (p: string) => void = (p: string) => {};
  log: (s: string) => void = (s: string) => {};

  /** 发一条云控：opr + params（空串 = 不带参数） */
  onCmd: (opr: number, params: string, label: string) => void =
    (opr: number, params: string, label: string) => {};
  /**
   * 空调已经开着时改风量：opr=31（风量单独指令）实测两次都回内层 65535「执行异常」，
   * 所以只能「先关（opr24）→ 再开（opr23，带新风量）」。
   * 参数：目标风量 / 温度 / 时长（分钟）。
   */
  onReopenAc: (wind: number, temp: number, len: number, mode: number) => void =
    (wind: number, temp: number, len: number, mode: number) => {};

  /**
   * 【2026-11-15 16:5x 用户要求：魔毯座舱拆两个面板】
   *   'official' = 纯官方云控面板（原来的界面，一行代码没动）
   *   'ours'     = 我们的面板：云端 opr=23 先开空调，再用车端属性把温度/档位改成想要的
   *   ''         = 还没选过 → 先显示选择页
   * 默认记住上一次的选择，顶部有开关可随时切换全局默认。
   */
  prefGet: () => string = () => '';
  prefSet: (v: string) => void = (v: string) => {};
  /** 我们的面板里「用属性精调」：App 侧用本地直写实现（温度 / 风量） */
  onLocalRefine: (temp: number, wind: number) => void = (temp: number, wind: number) => {};
  /** 预选档位后按顺序应用：温度 → 风量 → 座椅加热（seats = [主,副,左后,右后]） */
  onApplyAll: (temp: number, wind: number, seats: number[]) => void =
    (temp: number, wind: number, seats: number[]) => {};
  /** 单独应用座椅加热 / 通风（kind = heat | vent） */
  onApplySeats: (kind: string, levels: number[]) => void = (kind: string, levels: number[]) => {};
  /** 座椅通风真值（主/副；-1 = 没有） */
  seatVentInit: () => number[] = () => [-1, -1];
  /** 发座舱指令前确认整车已上电（BDCS 下电时会回 3002）；返回 promise */
  onEnsurePower: () => Promise<boolean> = async () => true;
  /**
   * 【2026-11-15 18:4x 用户要求：用车上那个 App 读到的真值判断】
   *   快照：[空调电源, 主驾/副驾/左后/右后 加热档, 主驾/副驾 通风档, AUTO 是否在开]
   *   空数组 = 车机连不上（下电或离线，或数据超过 15 秒没刷新）—— 这时一律不拿旧值当真。
   */
  truthSnap: () => number[] = () => [];
  /** 开/关之后按车机真值核对，不一致就用本地写改成面板设置的档位（父级实现） */
  onReconcile: (wantOn: boolean, temp: number, wind: number, heat: number[], vent: number[],
    msAc: boolean, msHeat: boolean, msVent: boolean, mode: number, auto: boolean) => void =
    (wantOn: boolean, temp: number, wind: number, heat: number[], vent: number[],
      msAc: boolean, msHeat: boolean, msVent: boolean, mode: number, auto: boolean) => {};

  @State panel: string = '';
  @State defaultOurs: boolean = false;

  @State temp: number = 24;
  @State wind: number = 0;
  /**
   * 空调运行时长（分钟）——对应云控 OPEN 指令里的 length，也就是车端的「自动关闭时间」。
   * 官方抓包实证固定 15；这里做成可选，能否被接受要实车验。
   */
  @State acLen: number = 15;
  /**
   * 【2026-11-08 11:5x 用户要求】开空调时是否把「预选风量」一起下发。
   * 官方 OPEN 指令的 blowVol 是 240（不是 1~7 档位），风量是另一条 opr=31 {"blowVol":n}，
   * 所以实现方式是：OPEN 成功后再补发一条风量（不是塞进同一个报文）。
   */
  @State windWithOpen: boolean = true;
  /**
   * 空调模式（官方 AcOperate 报文里的 mode）：
   *   0 = 不指定（官方"模式控件不可见"时发的值，实车表现=进自动空调 AUTO_ON=1）
   *   1 = 制冷   2 = 制热   （官方 UI 的制热/制冷两个按钮，见 ve_dialog_magic_ac_reservation.xml）
   * 【2026-11-08 12:1x 实车取证】
   *   云端 blowVol=3 且 modes=0 → 车机 BLOWER_SET=2 且 AUTO_ON=1（风量被自动逻辑压掉）
   *   车机手动设 3 档         → 车机 BLOWER_SET=3 且 AUTO_ON=0（档位 1:1，没有偏移）
   *   → 要保住风量，必须显式给模式，让车端不落进自动空调。
   */
  @State acMode: number = 2;
  /**
   * 自动空调（AUTO）开关。
   * 【2026-11-08 12:1x 取证】
   *   · 官方协议 AcOperate 只有 OPEN23/CLOSE24/MODE30/TEMP27/WIND31，**没有 AUTO 操作码**；
   *     官方「模式设置」弹窗（ve_ac_mode_set.xml）也只有 制冷 / 制热 两项。
   *   · 实车实测：OPEN 里 modes=0（未指定）→ 车机 HZ_HVAC_AUTO_ON=1（进自动空调，风量被自动压到 2）
   *     车机手动调风量 → HZ_HVAC_AUTO_ON=0（档位 1:1，给 3 就是 3）
   *   → 所以 AUTO 开 = 发 modes:0；AUTO 关 = 发明确模式（1 制冷 / 2 制热）。
   *     车端没有"AUTO 单独开关"的指令，切换 AUTO 只能靠重发 OPEN（会先关再开）。
   */
  @State autoAc: boolean = false;
  /** 上次已知的空调状态（页面从 Store 读，成功执行后更新） */
  acOnInit: () => boolean = () => false;
  /** 车况实测温度（显示在面板顶部） */
  tempSet: () => string = () => '';
  cabinTemp: () => string = () => '';
  outTemp: () => string = () => '';
  /** 云端风量（airWindLevel，跟车机 HZ_HVAC_BLOWER_SET 对齐过） */
  acWind: () => string = () => '';
  /** 四座加热档位真值（主/副/左后/右后；-1 表示本次车况没带）0=关 1~3=档位 */
  seatHeatInit: () => number[] = () => [-1, -1, -1, -1];
  @State acOn: boolean = false;
  @State heatMain: number = 0;
  /** 空调指令去重：按钮和开关会同时触发，2 秒内只发一次（重复发云端会回「云服务异常」） */
  private lastAcCmdAt: number = 0;
  @State ventMain: number = 0;
  @State ventSecond: number = 0;
  @State heatSecond: number = 0;
  @State heatLR: number = 0;
  @State heatRR: number = 0;
  /**
   * 【2026-11-15 22:2x 用户要求：三组总开关】
   *   总开关只决定「点底部『开启』、云端 opr=23 发出之后，要不要按设置把这一组打开」，
   *   拨动本身不发任何指令；关着的那一组一律「不用管」（不写属性、不发座椅指令）。
   *   【2026-11-15 18:2x 用户要求】默认全部关着 —— 打开面板先自己按需拨开。
   */
  @State msAc: boolean = false;
  @State msHeat: boolean = false;
  @State msVent: boolean = false;
  /**
   * 【2026-11-15 18:2x 用户反馈「开启后蓝色没变红」】
   *   按钮颜色跟这个「本地会话态」走：点「开启」立刻变红「关闭」，点红「关闭」立刻变蓝；
   *   不再等云端真值（它要 5~45 秒，而且车已闭锁时可能一直回「已关闭」，红按钮就被打回蓝）。
   */
  @State started: boolean = false;
  /** 状态行右侧那 4 个字：车机:开/关 或 云端:开/关（车机连不上才退云端） */
  @State truthTag: string = '云端:关';
  /**
   * 【2026-11-15 19:5x 用户反馈「按键不实时变，退出去再进才变」】
   *   真因：点「关闭」后云端/车机要 5~45 秒才真关，期间每秒一次的真值同步又把按钮打回红。
   *   现在记一个「用户意图」：点开启=on / 点关闭=off，90 秒内以意图为准；
   *   车端真值一旦与意图一致就交还真值（intent 清空）。
   */
  @State intent: string = '';
  /**
   * 【2026-11-15 19:1x 用户要求】风量区的 AUTO 开关：
   *   开 = 风量交给车端 AUTO（不显示档位、开空调时不写风量）；关 = 手动档位，先让车端退出 AUTO 再写。
   *   车机连通时这个开关跟着真值走（写不成 AUTO=0 时它会自己弹回去，不骗人）。
   */
  @State autoFlag: boolean = true;

  /** 真实状态同步定时器 */
  private tickTimer: number = -1;
  /**
   * 上次用户在本面板点指令的时刻：云端车况有 10~30 秒延迟，刚点完立刻同步会把高亮弹回去，
   * 所以留 15 秒宽限期，宽限期内以本地点击结果为准。
   */
  private lastCmdAt: number = 0;

  aboutToAppear(): void {
    const pref = this.prefGet();
    this.defaultOurs = pref === 'ours';
    this.panel = (pref === 'ours' || pref === 'official') ? pref : '';
    this.acOn = this.acOnInit();
    this.started = this.acOn;
    const snap0 = this.truthSnap();
    if (snap0.length >= 8) {
      this.autoFlag = snap0[7] === 1;
    }
    const w0 = Number(this.acWind());
    if (!isNaN(w0) && w0 >= 1 && w0 <= 7) {
      this.wind = w0;
    }
    const sh0 = this.seatHeatInit();
    if (sh0.length >= 4) {
      this.heatMain = sh0[0] >= 0 ? sh0[0] : 0;
      this.heatSecond = sh0[1] >= 0 ? sh0[1] : 0;
      this.heatLR = sh0[2] >= 0 ? sh0[2] : 0;
      this.heatRR = sh0[3] >= 0 ? sh0[3] : 0;
    }
    const sv = this.seatVentInit();
    if (sv.length >= 2) {
      this.ventMain = sv[0] >= 0 ? sv[0] : 0;
      this.ventSecond = sv[1] >= 0 ? sv[1] : 0;
    }
    this.tickTimer = setInterval(() => { this.syncFromTruth(); }, 1000);
    const set = this.tempSet();
    if (set.length > 0) {
      const n = Number(set.replace('℃', ''));
      if (!isNaN(n) && n >= 16 && n <= 32) {
        this.temp = n;
      }
    }
  }

  aboutToDisappear(): void {
    if (this.tickTimer !== -1) {
      clearInterval(this.tickTimer);
      this.tickTimer = -1;
    }
  }

  /**
   * 每秒同步一次界面 —— 【2026-11-15 18:5x 用户要求：真值要真的用到界面上】
   *   车机连得上（truthSnap 有 7 个值）：
   *     · 空调电源 = 真值；按钮红/蓝 = 真值里有任何一组在开（空调 / 加热 / 通风）
   *     · 某组在开而总开关是关的 → 把总开关拨到开（界面跟真值一致，不再「车在加热、开关却是关」）
   *     · 预设档位归用户，只有在用户没动过、且这一座真值有值时才跟着真值走
   *   车机连不上：只保留「本地会话态」——刚点开启 2 分钟内仍显示红，之后回落蓝；
   *   空调开关就按云端已知状态。
   */
  private syncFromTruth(): void {
    const snap = this.truthSnap();
    if (snap.length >= 7) {
      const power = snap[0];
      const heat = [snap[1], snap[2], snap[3], snap[4]];
      const vent = [snap[5], snap[6]];
      const heatAny = heat.some((v: number) => v > 0);
      const ventAny = vent.some((v: number) => v > 0);
      const anyOn = power === 1 || heatAny || ventAny;
      // ① 空调电源
      if (this.acOn !== (power === 1)) {
        this.acOn = power === 1;
      }
      // ② 按钮：默认跟真值；但刚点过开启/关闭的 90 秒内以「用户意图」为准
      const since = Date.now() - this.lastCmdAt;
      const hold = since <= 90000;
      let wantRed = anyOn;
      if (this.intent === 'on') {
        if (anyOn) {
          this.intent = '';          // 车端确认开了 → 交还真值
        } else if (hold) {
          wantRed = true;            // 还在等车端，保持红
        }
      } else if (this.intent === 'off') {
        if (!anyOn) {
          this.intent = '';          // 车端确认关了 → 交还真值
        } else if (hold) {
          wantRed = false;           // 还在等车端，保持蓝
        }
      }
      if (this.started !== wantRed) {
        this.started = wantRed;
        this.log('[cockpit] 按钮 → ' + (wantRed ? '红「关闭」' : '蓝「开启」')
          + '（' + (this.intent.length > 0 ? '跟随用户意图 ' + this.intent + '，等车端' : '跟随车机真值') + '）');
      }
      // ③ 总开关跟着真值走（只自动拨开，不自动拨关 —— 用户手动关掉是他的选择）
      //    刚下发过指令的 20 秒内不自动拨开：否则点「关闭」后真值还没归零，开关会被立刻拨回去
      const quiet = Date.now() - this.lastCmdAt > 20000 && this.intent.length === 0;
      if (quiet && power === 1 && !this.msAc) {
        this.msAc = true;
        this.log('[cockpit] 车机真值：空调在开 → 空调总开关拨到开');
      }
      if (quiet && heatAny && !this.msHeat) {
        this.msHeat = true;
        this.log('[cockpit] 车机真值：座椅加热在开（' + heat.join('/') + '）→ 加热总开关拨到开');
      }
      if (quiet && ventAny && !this.msVent) {
        this.msVent = true;
        this.log('[cockpit] 车机真值：座椅通风在开（' + vent.join('/') + '）→ 通风总开关拨到开');
      }
      // ④ AUTO 开关跟真值走（静默期内保留用户刚拨的选择，等他下发）
      if (snap.length >= 8 && quiet && this.autoFlag !== (snap[7] === 1)) {
        this.autoFlag = snap[7] === 1;
        this.log('[cockpit] 车机真值：AUTO ' + (this.autoFlag ? '在开' : '已关')
          + (this.autoFlag ? '（风量交给车端）' : '（可手动设档位）'));
      }
      this.truthTag = power === 1 ? '车机:开' : '车机:关';
      return;
    }
    this.truthTag = this.acOn ? '云端:开' : '云端:关';
    const grace = this.panel === 'ours' ? 45000 : 15000;
    if (Date.now() - this.lastCmdAt < grace) {
      return;
    }
    const wantOn = this.acOnInit();
    if (wantOn !== this.acOn) {
      this.acOn = wantOn;
    }
    if (this.started && !wantOn && Date.now() - this.lastCmdAt > 120000) {
      this.started = false;
      this.log('[cockpit] 车机连不上、云端也没确认 → 按钮回到「开启」');
    }
  }

  /** 取某座当前档位（0=关 1~3） */
  private heatOf(seat: number): number {
    if (seat === 1) { return this.heatMain; }
    if (seat === 2) { return this.heatSecond; }
    if (seat === 3) { return this.heatLR; }
    return this.heatRR;
  }

  private setHeat(seat: number, g: number): void {
    if (seat === 1) { this.heatMain = g; }
    else if (seat === 2) { this.heatSecond = g; }
    else if (seat === 3) { this.heatLR = g; }
    else { this.heatRR = g; }
  }

  /** 步进温度（0.5℃，范围 16~32），立即下发 */
  private stepTemp(d: number): void {
    let t = this.temp + d;
    if (t < 16) { t = 16; }
    if (t > 32) { t = 32; }
    if (t === this.temp) {
      return;
    }
    this.temp = t;
    this.lastCmdAt = Date.now();
    const s = t.toFixed(1);
    this.onCmd(27, '[{"temp":' + s + '}]', '空调 ' + s + '℃');
  }

  /** 开空调（带时长与温度） */
  private acOpen(): void {
    this.lastCmdAt = Date.now();
    this.acOn = true;
    // 【2026-11-08 12:0x 官方代码取证】blowVol 的真实取值域就是 1~7 档：
    //   AcSettingPref 默认定义 wind = ValueSelect(1.0, 7.0, 4.0, 1.0)
    //   MagicCockpitPanelFragment 里：r4 = 240; if (isWindSetVisible) r4 = (int) wind.getDef();
    //   → 240 只是「风量控件不可见时的占位值」，不是风量刻度。
    //   所以预选风量可以直接放进 OPEN 的 blowVol，一条指令到位（不再补发 opr=31）。
    const useWind = this.windWithOpen && this.wind >= 1 && this.wind <= 7;
    const blow = useWind ? this.wind : 240;
    const mode = this.autoAc ? 0 : this.acMode;
    const mName = this.autoAc ? ' AUTO' : (this.acMode === 1 ? ' 制冷' : ' 制热');
    const label = '空调开 ' + this.acLen + '分钟' + mName + (useWind ? (' · 风量' + this.wind) : '');
    this.onCmd(23, '[{"blowVol":' + blow + ',"length":' + this.acLen + ',"modes":' + mode
      + ',"temp":' + this.temp.toFixed(1) + '}]', label);
  }

  private acClose(): void {
    this.lastCmdAt = Date.now();
    this.acOn = false;
    this.onCmd(24, '', '空调关');
  }

  // ────────────────────────── 视觉组件（都读 this.state，避免 @Builder 传参不刷新） ──────────────────────────

  /** 卡片标题行：系统符号 + 标题 + 右侧说明 */
  /** 分段轨道里的一个分段（selected 在调用处内联判断，这里只负责画与点击） */
  @Builder
  seatChip(label: string, seat: number, gear: number) {
    // label / seat / gear 都是常量；随状态变的是 heatOf(seat)，在 builder 内读 → 会跟着刷新
    Text(label)
      .fontSize(Theme.fsBody)
      .fontWeight(this.heatOf(seat) === gear ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.heatOf(seat) === gear ? Theme.brand : Theme.text2)
      .textAlign(TextAlign.Center)
      .layoutWeight(1)
      .height(32)
      .borderRadius(Theme.rChip)
      .backgroundColor(this.heatOf(seat) === gear ? Theme.card : Color.Transparent)
      .shadow(this.heatOf(seat) === gear
        ? { radius: 4, color: '#14000000', offsetX: 0, offsetY: 1 } : { radius: 0, color: '#00000000', offsetX: 0, offsetY: 0 })
      .hoverEffect(HoverEffect.Auto).onClick(() => {
        this.lastCmdAt = Date.now();
        this.setHeat(seat, gear);
        if (gear === 0) {
          this.onCmd(29, '[{"position":' + seat + '}]', nameOf(seat) + ' 加热关');
        } else {
          this.onCmd(28, '[{"position":' + seat + ',"heatVol":' + gear + '}]',
            nameOf(seat) + ' 加热' + gear + '档');
        }
      })
  }

  /** 一座一行：座位名 + 关/1/2/3 分段控件 */
  @Builder
  seatRow(name: string, seat: number) {
    Row({ space: 10 }) {
      Text(name)
        .fontSize(Theme.fsBody)
        .fontColor(Theme.text1)
        .width(52)
      Row() {
        this.seatChip('关', seat, 0)
        this.seatChip('1档', seat, 1)
        this.seatChip('2档', seat, 2)
        this.seatChip('3档', seat, 3)
      }
      .layoutWeight(1)
      .height(36)
      .padding(2)
      .backgroundColor(Theme.fill)
      .borderRadius(10)
    }
    .width('100%')
    .height(44)
  }

  /** 模式卡的文案（官方模式只有 制冷 / 制热 两项；AUTO 是我们额外加的写入口） */
  private modeText(): string {
    if (this.autoAc) {
      return 'AUTO';
    }
    return this.acMode === 1 ? '制冷' : '制热';
  }

  /** 一键清凉 / 一键温暖（复刻官方 cl_cold / cl_warmth 的组合设定） */
  private oneKey(warm: boolean): void {
    const t: number = warm ? 27.0 : 21.0;
    const w: number = warm ? 3 : 6;
    const seats: number[] = warm ? [2, 2, 0, 0] : [0, 0, 0, 0];
    this.temp = t;
    this.wind = w;
    this.acMode = warm ? 2 : 1;
    this.lastCmdAt = Date.now();
    this.log('[ac] 一键' + (warm ? '温暖' : '清凉') + ' → ' + t.toFixed(1) + '℃ · 风量 '
      + w + ' · 座椅 ' + seats.join('/') + ' · 模式 ' + (warm ? '制热' : '制冷'));
    this.onApplyAll(t, w, seats);
  }

  @Builder
  bodyPanel() {
    Column() {
      // ── 顶部：官方是左侧「魔毯座舱」标题，右侧关闭图标 ──
      Row({ space: 8 }) {
        SymbolGlyph($r('sys.symbol.snowflake'))
          .fontSize(20)
          .fontColor([Theme.brand])
        Text('魔毯座舱')
          .fontSize(Theme.fsTitle - 4)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.text1)
        Blank()
        SymbolGlyph($r('sys.symbol.xmark'))
          .fontSize(Theme.fsSection)
          .fontColor([Theme.text2])
          .padding(Theme.sp2)
          .backgroundColor(Theme.fill)
          .borderRadius(Theme.rCard)
          .hoverEffect(HoverEffect.Auto).onClick(() => { this.controller.close(); })
      }
      .width('100%')
      .padding({ left: Theme.padCard, right: Theme.padCard, top: 14, bottom: 10 })

      Scroll() {
        Column({ space: 0 }) {

          // ══════════════ 温度大卡 ══════════════
          // 复刻官方 ve_include_ac_panel：tv_ac_temp(大字) + tv_temp_unit(℃)
          //   + tv_inner_temp(车内温度) + tv_temp_edit(「调整」入口)
          Column({ space: 10 }) {
            Row({ space: 10 }) {
              Column({ space: 4 }) {
                Row({ space: 3 }) {
                  Text(this.temp.toFixed(1))
                    .fontSize(46)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(Theme.text1)
                  Text('℃')
                    .fontSize(Theme.fsSection)
                    .fontColor(Theme.text3)
                    .margin({ bottom: 8 })
                }
                .alignItems(VerticalAlign.Bottom)
                Text('车内 ' + (this.cabinTemp().length > 0 ? this.cabinTemp() : '—')
                  + ' · 车外 ' + (this.outTemp().length > 0 ? this.outTemp() : '—'))
                  .fontSize(Theme.fsSub)
                  .fontColor(Theme.text3)
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
              Text(this.tempEdit ? '收起' : '调整')
                .fontSize(Theme.fsSub)
                .fontColor(Theme.brand)
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .backgroundColor(Theme.brandLight)
                .borderRadius(14)
                .hoverEffect(HoverEffect.Auto).onClick(() => { this.tempEdit = !this.tempEdit; })
            }
            .width('100%')

            if (this.tempEdit) {
              Row() {
                Text('−')
                  .fontSize(Theme.fsTitle)
                  .fontColor(this.temp <= 16 ? Theme.text3 : Theme.text1)
                  .textAlign(TextAlign.Center)
                  .width(44).height(44)
                  .borderRadius(22)
                  .backgroundColor(Theme.fill)
                  .hoverEffect(HoverEffect.Auto).onClick(() => { this.stepTemp(-0.5); })
                Text(this.temp.toFixed(1) + '℃')
                  .fontSize(Theme.fsTitle)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(Theme.text1)
                  .layoutWeight(1)
                  .textAlign(TextAlign.Center)
                Text('＋')
                  .fontSize(22)
                  .fontColor(this.temp >= 32 ? Theme.text3 : Theme.text1)
                  .textAlign(TextAlign.Center)
                  .width(44).height(44)
                  .borderRadius(22)
                  .backgroundColor(Theme.fill)
                  .hoverEffect(HoverEffect.Auto).onClick(() => { this.stepTemp(0.5); })
              }
              .width('100%')

              Slider({ value: this.temp, min: 16, max: 32, step: 0.5, style: SliderStyle.InSet })
                .width('100%')
                .selectedColor(Theme.brand)
                .blockColor(Theme.card)
                .trackColor(Theme.track)
                .showSteps(false)
                .onChange((v: number, mode: SliderChangeMode) => {
                  this.temp = v;
                  if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                    this.lastCmdAt = Date.now();
                    const t = v.toFixed(1);
                    this.onCmd(27, '[{"temp":' + t + '}]', '空调 ' + t + '℃');
                  }
                })
            }
          }
          .width('100%')
          .padding(Theme.padCard)
          .alignItems(HorizontalAlign.Start)

          Divider().color(Theme.line).margin({ left: Theme.padCard, right: Theme.padCard })

          // ══════════════ 空调开关 ══════════════
          // 复刻官方 iv_ac_start：一个开关，右侧显示运行状态
          Row({ space: 10 }) {
            SymbolGlyph(this.acOn ? $r('sys.symbol.snowflake') : $r('sys.symbol.sun_max'))
              .fontSize(22)
              .fontColor([this.acOn ? Theme.brand : Theme.text3])
            Column({ space: 2 }) {
              Text(this.acOn ? '空调运行中' : '空调已关闭')
                .fontSize(Theme.fsSection)
                .fontColor(Theme.text1)
              Text(this.acOn ? ('运行 ' + this.acLen + ' 分钟后自动关') : '打开后按温度 / 模式 / 风量执行')
                .fontSize(Theme.fsSub)
                .fontColor(Theme.text3)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.acOn })
              .selectedColor(Theme.brand)
              .switchPointColor(Theme.card)
              .onChange((on: boolean) => {
                if (on) {
                  this.acOpen();
                } else {
                  this.acClose();
                }
              })
          }
          .width('100%')
          .padding(Theme.padCard)

          Divider().color(Theme.line).margin({ left: Theme.padCard, right: Theme.padCard })

          // ══════════════ 三张入口卡 ══════════════
          // 复刻官方 civ_ac_mode / civ_ac_wind / civ_reservation
          Row({ space: 8 }) {
            Column({ space: 4 }) {
              Text('模式')
                .fontSize(Theme.fsTag)
                .fontColor(Theme.text3)
              Text(this.modeText())
                .fontSize(Theme.fsSection)
                .fontWeight(FontWeight.Medium)
                .fontColor(Theme.text1)
            }
            .layoutWeight(1)
            .padding(10)
            .backgroundColor(Theme.fill)
            .borderRadius(Theme.rBox)
            .alignItems(HorizontalAlign.Start)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.showMode = !this.showMode; this.showWind = false; })

            Column({ space: 4 }) {
              Text('风量')
                .fontSize(Theme.fsTag)
                .fontColor(Theme.text3)
              Text(this.wind >= 1 ? (this.wind + ' 档') : '未定')
                .fontSize(Theme.fsSection)
                .fontWeight(FontWeight.Medium)
                .fontColor(Theme.text1)
            }
            .layoutWeight(1)
            .padding(10)
            .backgroundColor(Theme.fill)
            .borderRadius(Theme.rBox)
            .alignItems(HorizontalAlign.Start)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.showWind = !this.showWind; this.showMode = false; })

            Column({ space: 4 }) {
              Text('预约')
                .fontSize(Theme.fsTag)
                .fontColor(Theme.text3)
              Text(this.reserveOpen ? '收起' : '定时')
                .fontSize(Theme.fsSection)
                .fontWeight(FontWeight.Medium)
                .fontColor(Theme.text1)
            }
            .layoutWeight(1)
            .padding(10)
            .backgroundColor(Theme.fill)
            .borderRadius(Theme.rBox)
            .alignItems(HorizontalAlign.Start)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.reserveOpen = !this.reserveOpen; })
          }
          .width('100%')
          .padding({ left: Theme.padCard, right: Theme.padCard, top: 10, bottom: 10 })

          // 模式展开：制冷 / 制热（官方 ve_ac_mode_set 就这两个）
          if (this.showMode) {
            Row({ space: 8 }) {
              ForEach([1, 2], (m: number) => {
                Text(m === 1 ? '制冷' : '制热')
                  .fontSize(Theme.fsBody)
                  .fontWeight(this.acMode === m ? FontWeight.Medium : FontWeight.Normal)
                  .fontColor(this.acMode === m ? Theme.textOnBrand : Theme.text2)
                  .textAlign(TextAlign.Center)
                  .layoutWeight(1)
                  .height(40)
                  .borderRadius(10)
                  .backgroundColor(this.acMode === m ? Theme.brand : Theme.fill)
                  .hoverEffect(HoverEffect.Auto).onClick(() => {
                    this.autoAc = false;
                    this.acMode = m;
                    this.showMode = false;
                    this.lastCmdAt = Date.now();
                    this.log('[ac] 模式选为 ' + (m === 1 ? '制冷(modes=1)' : '制热(modes=2)'));
                    if (this.acOn) {
                      this.onReopenAc(this.wind >= 1 ? this.wind : 240, this.temp, this.acLen, m);
                    } else {
                      this.onApplyAll(this.temp, this.wind >= 1 ? this.wind : 3, [0, 0, 0, 0]);
                    }
                  })
              }, (m: number) => 'md' + m)
            }
            .width('100%')
            .padding({ left: Theme.padCard, right: Theme.padCard, bottom: 10 })
          }

          // 风量展开：1~7 档
          if (this.showWind) {
            Row({ space: 6 }) {
              ForEach([1, 2, 3, 4, 5, 6, 7], (w: number) => {
                Text(String(w))
                  .fontSize(Theme.fsBody)
                  .fontWeight(this.wind === w ? FontWeight.Medium : FontWeight.Normal)
                  .fontColor(this.wind === w ? Theme.textOnBrand : Theme.text2)
                  .textAlign(TextAlign.Center)
                  .layoutWeight(1)
                  .height(38)
                  .borderRadius(10)
                  .backgroundColor(this.wind === w ? Theme.brand : Theme.fill)
                  .hoverEffect(HoverEffect.Auto).onClick(() => {
                    this.lastCmdAt = Date.now();
                    this.wind = w;
                    this.showWind = false;
                    if (this.acOn) {
                      this.log('[ac] 运行中改风量 ' + w + ' → 关掉再开（opr31 实测 65535）');
                      this.onReopenAc(w, this.temp, this.acLen, this.autoAc ? 0 : this.acMode);
                    } else {
                      this.log('[ac] 未开空调，风量记下 ' + w + ' 档，开空调时下发');
                    }
                  })
              }, (w: number) => 'w' + w)
            }
            .width('100%')
            .padding({ left: Theme.padCard, right: Theme.padCard, bottom: 10 })
          }

          // 预约展开（含单次运行时长；官方预约页没有风量字段，这里如实说明）
          if (this.reserveOpen) {
            Column({ space: 10 }) {
              Row({ space: 8 }) {
                Text('单次运行时长')
                  .fontSize(Theme.fsSub)
                  .fontColor(Theme.text2)
                  .width(96)
                Row() {
                  ForEach([10, 15, 20, 30], (m: number) => {
                    Text(m + ' 分')
                      .fontSize(Theme.fsTag)
                      .fontColor(this.acLen === m ? Theme.brand : Theme.text2)
                      .textAlign(TextAlign.Center)
                      .layoutWeight(1)
                      .height(30)
                      .borderRadius(Theme.rChip)
                      .backgroundColor(this.acLen === m ? Theme.card : Color.Transparent)
                      .hoverEffect(HoverEffect.Auto).onClick(() => { this.acLen = m; })
                  }, (m: number) => 'len' + m)
                }
                .layoutWeight(1)
                .height(34)
                .padding(2)
                .backgroundColor(Theme.fill)
                .borderRadius(10)
              }
              .width('100%')
              Text('云端的预约协议里没有风量字段，定时启动时风量由车端自己决定（实测会设为 1 档）。')
                .fontSize(Theme.fsTag)
                .fontColor(Theme.text3)
                .width('100%')
              Column() {
                AcReservePanel({
                  embed: true,
                  vinGet: this.vinGet,
                  tokenGet: this.tokenGet,
                  uuidGet: this.uuidGet,
                  deviceGet: this.deviceGet,
                  pinGet: this.pinGet,
                  pinSet: this.pinSet,
                  log: this.log
                })
              }
              .width('100%')
            }
            .width('100%')
            .padding(Theme.padCard)
            .backgroundColor(Theme.fill)
            .alignItems(HorizontalAlign.Start)
          }

          Divider().color(Theme.line).margin({ left: Theme.padCard, right: Theme.padCard })

          // ══════════════ 舒适出行 ══════════════
          // 复刻官方 ll_comfort_travel：左「清凉」一键、中四座状态、右「温暖」一键
          Column({ space: 10 }) {
            Row({ space: 8 }) {
              Text('舒适出行')
                .fontSize(Theme.fsSection)
                .fontWeight(FontWeight.Medium)
                .fontColor(Theme.text1)
              Blank()
              Text('一键组合温度 / 风量 / 座椅加热')
                .fontSize(Theme.fsTag)
                .fontColor(Theme.text3)
            }
            .width('100%')

            Row({ space: 10 }) {
              Column({ space: 2 }) {
                Text('清凉')
                  .fontSize(Theme.fsBody)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Theme.text1)
                Text('21℃ · 6 档')
                  .fontSize(Theme.fsTag)
                  .fontColor(Theme.text3)
              }
              .layoutWeight(1)
              .height(58)
              .justifyContent(FlexAlign.Center)
              .backgroundColor(Theme.fill)
              .borderRadius(Theme.rBox)
              .hoverEffect(HoverEffect.Auto).onClick(() => { this.oneKey(false); })

              Column({ space: 2 }) {
                Text('温暖')
                  .fontSize(Theme.fsBody)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Theme.text1)
                Text('27℃ · 3 档 · 加热')
                  .fontSize(Theme.fsTag)
                  .fontColor(Theme.text3)
              }
              .layoutWeight(1)
              .height(58)
              .justifyContent(FlexAlign.Center)
              .backgroundColor(Theme.fill)
              .borderRadius(Theme.rBox)
              .hoverEffect(HoverEffect.Auto).onClick(() => { this.oneKey(true); })
            }
            .width('100%')

            Text('四座加热（点档位直接下发）')
              .fontSize(Theme.fsTag)
              .fontColor(Theme.text3)
              .width('100%')
              .margin({ top: 2 })
            this.seatRow('主驾', 1)
            this.seatRow('副驾', 2)
            this.seatRow('左后', 3)
            this.seatRow('右后', 4)
          }
          .width('100%')
          .padding(Theme.padCard)
          .alignItems(HorizontalAlign.Start)

          Text('本面板与官方魔毯座舱同一条云端指令链路：温度 opr27 · 模式 opr30 · 风量 opr31 · 开关 opr23/24。')
            .fontSize(Theme.fsTag)
            .fontColor(Theme.text3)
            .width('100%')
            .padding({ left: Theme.padCard, right: Theme.padCard, top: 4, bottom: 18 })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .align(Alignment.Top)
    }
    .width('94%')
    .constraintSize({ maxHeight: '86%' })
    .backgroundColor(Theme.card)
    .borderRadius(Theme.rPage)
  }

  // ══════════════════ 两个面板的公共顶栏：默认面板开关 ══════════════════

  @Builder
  panelSwitch(label: string) {
    Row({ space: 8 }) {
      Text(label)
        .fontSize(Theme.fsSub)
        .fontColor(Theme.text3)
        .layoutWeight(1)
      Text('切换')
        .fontSize(Theme.fsSub)
        .fontColor(Theme.brand)
        .padding({ left: 8, right: 8, top: 2, bottom: 2 })
        .hoverEffect(HoverEffect.Auto).onClick(() => { this.panel = ''; })
      Text('默认用我们的')
        .fontSize(Theme.fsSub)
        .fontColor(Theme.text2)
      Toggle({ type: ToggleType.Switch, isOn: this.defaultOurs })
        .selectedColor(Theme.brand)
        .onChange((on: boolean) => {
          this.defaultOurs = on;
          this.prefSet(on ? 'ours' : 'official');
          this.panel = on ? 'ours' : 'official';
        })
    }
    .width('100%')
    .padding({ left: Theme.padCard, right: Theme.padCard, top: 4, bottom: 4 })
  }

  // ══════════════════ 选择页 ══════════════════

  @Builder
  chooserPanel() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        SymbolGlyph($r('sys.symbol.snowflake'))
          .fontSize(20)
          .fontColor([Theme.brand])
        Text('魔毯座舱')
          .fontSize(Theme.fsTitle - 4)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.text1)
        Blank()
        SymbolGlyph($r('sys.symbol.xmark'))
          .fontSize(Theme.fsSection)
          .fontColor([Theme.text2])
          .padding(Theme.sp2)
          .backgroundColor(Theme.fill)
          .borderRadius(Theme.rCard)
          .hoverEffect(HoverEffect.Auto).onClick(() => { this.controller.close(); })
      }
      .width('100%')

      Text('选一个面板进入。想固定用某一个，打开下面「默认用我们的」再选一次即可。')
        .fontSize(Theme.fsSub)
        .fontColor(Theme.text3)
        .width('100%')

      Column({ space: 4 }) {
        Text('官方版')
          .fontSize(Theme.fsSection)
          .fontWeight(FontWeight.Medium)
          .fontColor(Theme.text1)
        Text('完全走云端指令，和官方 App 的行为一致：开/关空调、温度、风量、模式、四座加热。')
          .fontSize(Theme.fsTag)
          .fontColor(Theme.text3)
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
      .padding(14)
      .backgroundColor(Theme.fill)
      .borderRadius(Theme.rCard)
      .hoverEffect(HoverEffect.Auto).onClick(() => { this.panel = 'official'; })

      Column({ space: 4 }) {
        Text('我们的座舱')
          .fontSize(Theme.fsSection)
          .fontWeight(FontWeight.Medium)
          .fontColor(Theme.text1)
        Text('先用云端 opr=23 把空调开起来，再用车端属性把温度/风量/座椅档位改成你要的精确值，'
          + '点完 0.2 秒回读确认。')
          .fontSize(Theme.fsTag)
          .fontColor(Theme.text3)
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
      .padding(14)
      .backgroundColor(Theme.brandLight)
      .borderRadius(Theme.rCard)
      .hoverEffect(HoverEffect.Auto).onClick(() => { this.panel = 'ours'; })

      Row({ space: 8 }) {
        Text('默认用我们的')
          .fontSize(Theme.fsSub)
          .fontColor(Theme.text2)
          .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.defaultOurs })
          .selectedColor(Theme.brand)
          .onChange((on: boolean) => {
            this.defaultOurs = on;
            this.prefSet(on ? 'ours' : 'official');
          })
      }
      .width('100%')
      .padding({ top: 4 })
    }
    .width('100%')
    .padding({ left: Theme.padCard, right: Theme.padCard, top: 14, bottom: 16 })
    .backgroundColor(Theme.card)
    .borderRadius(Theme.rPage)
    .constraintSize({ maxHeight: '86%' })
  }

  // ══════════════════ 我们的座舱 ══════════════════

  @Builder
  ourPanel() {
    Column() {
      Row({ space: 8 }) {
        SymbolGlyph($r('sys.symbol.snowflake'))
          .fontSize(20)
          .fontColor([Theme.brand])
        Text('我们的座舱')
          .fontSize(Theme.fsTitle - 4)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.text1)
        Blank()
        SymbolGlyph($r('sys.symbol.xmark'))
          .fontSize(Theme.fsSection)
          .fontColor([Theme.text2])
          .padding(Theme.sp2)
          .backgroundColor(Theme.fill)
          .borderRadius(Theme.rCard)
          .hoverEffect(HoverEffect.Auto).onClick(() => { this.controller.close(); })
      }
      .width('100%')
      .padding({ left: Theme.padCard, right: Theme.padCard, top: 14, bottom: 8 })

      this.panelSwitch('云端开 + 属性精调')

      // 状态行（车端真值）
      Row({ space: 6 }) {
        Text('目标 ' + this.temp.toFixed(1) + '℃')
          .fontSize(Theme.fsSub).fontColor(Theme.text2)
        Text('·').fontSize(Theme.fsSub).fontColor(Theme.text3)
        Text('车内 ' + (this.cabinTemp().length > 0 ? this.cabinTemp() : '—'))
          .fontSize(Theme.fsSub).fontColor(Theme.text2)
        Blank()
        Text(this.truthTag)
          .fontSize(Theme.fsSub)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.acOn ? Theme.okText : Theme.text3)
      }
      .width('100%')
      .padding({ left: Theme.padCard, right: Theme.padCard, bottom: 8 })

      // 空调总开关（只当设置用：拨动不发指令，真正的开/关走底部那颗按钮）
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text('空调')
            .fontSize(Theme.fsSection)
            .fontWeight(FontWeight.Medium)
            .fontColor(Theme.text1)
          Text(this.msAc ? '开启时按设置打开温度/风量' : '总开关关：开启时不管空调')
            .fontSize(Theme.fsTag)
            .fontColor(Theme.text3)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.msAc })
          .selectedColor(Theme.brand)
          .onChange((on: boolean) => {
            this.msAc = on;
            this.log('[cockpit] 空调总开关 ' + (on ? '开' : '关') + ' → 直接下发');
            this.acCmd(on);
          })
      }
      .width('100%')
      .padding({ left: Theme.padCard, right: Theme.padCard, top: 6, bottom: 6 })

      // 温度
      Row({ space: 12 }) {
        Text('温度')
          .fontSize(Theme.fsSection)
          .fontColor(Theme.text1)
          .layoutWeight(1)
        Text('−')
          .fontSize(18)
          .fontColor(Theme.brand)
          .width(34).height(34)
          .textAlign(TextAlign.Center)
          .backgroundColor(Theme.fill)
          .borderRadius(17)
          .hoverEffect(HoverEffect.Auto).onClick(() => {
            this.temp = Math.max(16, Math.round((this.temp - 0.5) * 10) / 10);
            this.lastCmdAt = Date.now();
          })
        Text(this.temp.toFixed(1) + '℃')
          .fontSize(Theme.fsTitle)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.text1)
          .width(84)
          .textAlign(TextAlign.Center)
        Text('+')
          .fontSize(18)
          .fontColor(Theme.brand)
          .width(34).height(34)
          .textAlign(TextAlign.Center)
          .backgroundColor(Theme.fill)
          .borderRadius(17)
          .hoverEffect(HoverEffect.Auto).onClick(() => {
            this.temp = Math.min(32, Math.round((this.temp + 0.5) * 10) / 10);
            this.lastCmdAt = Date.now();
          })
      }
      .width('100%')
      .padding({ left: Theme.padCard, right: Theme.padCard, top: 6, bottom: 6 })

      // 风量 / AUTO —— 【2026-11-15 19:1x 用户要求】
      //   先给 AUTO 开关：AUTO 开着 → 风量交给车端，不显示档位；把 AUTO 关掉才显示「关/1~7」档位。
      //   开空调时：AUTO 开就用 AUTO（不写风量）；AUTO 关则先让车端退出 AUTO 再写档位。
      Column({ space: 6 }) {
        Row({ space: 8 }) {
          Text('风量')
            .fontSize(Theme.fsSection)
            .fontColor(Theme.text1)
            .layoutWeight(1)
          Text(this.autoFlag ? 'AUTO（车端自动）' : '手动档位')
            .fontSize(Theme.fsTag)
            .fontColor(Theme.text3)
          Toggle({ type: ToggleType.Switch, isOn: this.autoFlag })
            .selectedColor(Theme.brand)
            .onChange((on: boolean) => {
              this.autoFlag = on;
              this.lastCmdAt = Date.now();
              this.log('[cockpit] AUTO ' + (on ? '开（风量交给车端）' : '关（改用手动档位）'));
            })
        }
        .width('100%')
        if (!this.autoFlag) {
          Row({ space: 6 }) {
            ForEach([1, 2, 3, 4, 5, 6, 7], (n: number) => {
              Text(String(n))
                .fontSize(Theme.fsSub)
                .fontColor(this.wind === n ? Theme.brand : Theme.text2)
                .padding({ left: 9, right: 9, top: 5, bottom: 5 })
                .backgroundColor(this.wind === n ? Theme.brandLight : Theme.fill)
                .borderRadius(Theme.rPill)
                .hoverEffect(HoverEffect.Auto).onClick(() => {
                  this.wind = n;
                  this.lastCmdAt = Date.now();   // 45 秒内不让真值同步覆盖用户选择
                  this.log('[cockpit] 风量预设 ' + n + ' 档（未下发）');
                })
            }, (n: number) => String(n))
          }
          .width('100%')
        }
      }
      .width('100%')
      .padding({ left: Theme.padCard, right: Theme.padCard, top: 6, bottom: 6 })

      // 座椅加热（四区）
      Column({ space: 6 }) {
        Row({ space: 8 }) {
          Text('座椅加热')
            .fontSize(Theme.fsSection)
            .fontColor(Theme.text1)
            .layoutWeight(1)
          Text(this.msHeat ? '开启时按档位加热' : '总开关关：开启时不管加热')
            .fontSize(Theme.fsTag)
            .fontColor(Theme.text3)
          Toggle({ type: ToggleType.Switch, isOn: this.msHeat })
            .selectedColor(Theme.brand)
            .onChange((on: boolean) => {
              this.msHeat = on;
              this.log('[cockpit] 座椅加热总开关 ' + (on ? '开' : '关') + ' → 云端 28/29');
              this.lastCmdAt = Date.now();
              if (on) {
                this.onApplySeats('heat', [this.heatMain, this.heatSecond, this.heatLR, this.heatRR]);
              } else {
                this.onApplySeats('heat', [0, 0, 0, 0]);
              }
            })
        }
        .width('100%')
        Row({ space: 6 }) {
          ForEach([1, 2, 3, 4], (seat: number) => {
            Column({ space: 4 }) {
              Text(nameOf(seat))
                .fontSize(Theme.fsTag)
                .fontColor(Theme.text3)
              Text(this.seatLevel(seat) === 0 ? '关' : (this.seatLevel(seat) + ' 档'))
                .fontSize(Theme.fsSub)
                .fontColor(this.seatLevel(seat) > 0 ? Theme.brand : Theme.text2)
            }
            .layoutWeight(1)
            .padding({ top: 8, bottom: 8 })
            .backgroundColor(this.seatLevel(seat) > 0 ? Theme.brandLight : Theme.fill)
            .borderRadius(Theme.rCard)
            .hoverEffect(HoverEffect.Auto).onClick(() => {
              // 【2026-11-15 17:0x】我们的面板只负责「选档位」，不发指令；
              // 由底部「开启」按总开关统一按预设下发（数组包裹，官方口径）。
              // 【2026-11-15 18:2x】点一下 +1 档（0→1→2→3→0），日志里记前后值，方便核对「点 1 档变 2 档」
              const prev = this.seatLevel(seat);
              const next = (prev + 1) % 4;
              this.setSeat(seat, next);
              this.lastCmdAt = Date.now();
              this.log('[cockpit] 座椅加热 ' + nameOf(seat) + ' ' + prev + ' → ' + next + ' 档（未下发）');
            })
          }, (seat: number) => String(seat))
        }
        .width('100%')
      }
      .width('100%')
      .padding({ left: Theme.padCard, right: Theme.padCard, top: 6, bottom: 6 })

      // 座椅通风（主/副）
      Column({ space: 6 }) {
        Row({ space: 8 }) {
          Text('座椅通风')
            .fontSize(Theme.fsSection)
            .fontColor(Theme.text1)
            .layoutWeight(1)
          Text(this.msVent ? '开启时按档位通风' : '总开关关：开启时不管通风')
            .fontSize(Theme.fsTag)
            .fontColor(Theme.text3)
          Toggle({ type: ToggleType.Switch, isOn: this.msVent })
            .selectedColor(Theme.brand)
            .onChange((on: boolean) => {
              this.msVent = on;
              this.log('[cockpit] 座椅通风总开关 ' + (on ? '开' : '关') + ' → 云端 34/35');
              this.lastCmdAt = Date.now();
              if (on) {
                this.onApplySeats('vent', [this.ventMain, this.ventSecond]);
              } else {
                this.onApplySeats('vent', [0, 0]);
              }
            })
        }
        .width('100%')
        Row({ space: 6 }) {
          ForEach([1, 2], (seat: number) => {
            Column({ space: 4 }) {
              Text(nameOf(seat))
                .fontSize(Theme.fsTag)
                .fontColor(Theme.text3)
              Text(this.ventLevel(seat) === 0 ? '关' : (this.ventLevel(seat) + ' 档'))
                .fontSize(Theme.fsSub)
                .fontColor(this.ventLevel(seat) > 0 ? Theme.brand : Theme.text2)
            }
            .layoutWeight(1)
            .padding({ top: 8, bottom: 8 })
            .backgroundColor(this.ventLevel(seat) > 0 ? Theme.brandLight : Theme.fill)
            .borderRadius(Theme.rCard)
            .hoverEffect(HoverEffect.Auto).onClick(() => {
              const prevV = this.ventLevel(seat);
              const next = (prevV + 1) % 4;
              if (seat === 1) {
                this.ventMain = next;
              } else {
                this.ventSecond = next;
              }
              this.lastCmdAt = Date.now();
              this.log('[cockpit] 座椅通风 ' + nameOf(seat) + ' ' + prevV + ' → ' + next + ' 档（未下发）');
            })
          }, (seat: number) => 'v' + String(seat))
        }
        .width('100%')
      }
      .width('100%')
      .padding({ left: Theme.padCard, right: Theme.padCard, top: 6, bottom: 6 })

      // 【2026-11-15 20:1x 用户要求】空调 / 座椅加热 / 座椅通风 三组彻底分开，各用各的总开关

      Text('三组各自独立：空调总开关走云端开/关（车机在线时用本地「关→写→开」拿精确温度与风量）；'
        + '座椅加热、座椅通风按各自档位走云端 28/29、34/35，互不影响。先点座位格子选档位，再拨总开关。')
        .fontSize(Theme.fsTag)
        .fontColor(Theme.text3)
        .width('100%')
        .padding({ left: Theme.padCard, right: Theme.padCard, top: 6, bottom: 14 })
    }
    .width('100%')
    .constraintSize({ maxHeight: '86%' })
    .backgroundColor(Theme.card)
    .borderRadius(Theme.rPage)
  }

  /** 座椅档位读取（面板里的临时状态，云端确认后由父级真值刷新） */
  private seatLevel(seat: number): number {
    if (seat === 1) { return this.heatMain; }
    if (seat === 2) { return this.heatSecond; }
    if (seat === 3) { return this.heatLR; }
    return this.heatRR;
  }

  /**
   * 【2026-11-15 22:2x】蓝色「开启」：先发云端 opr=23（叫醒车 + 开空调），
   * 然后按三组总开关决定要不要「按设置精调」：
   *   · 空调总开关开  → 温度 / 风量（父级 applyAcPreferences 等到车端 hvacPower=1 再写）
   *   · 座椅加热总开关开 → 四区按预设档位（跟着空调一起走 applyAcPreferences 的 ④ 步）
   *   · 座椅通风总开关开 → 主/副按预设档位（单独的云端 34/35）
   * 关着的那组一律不用管：不写属性、不发座椅指令。
   * 2 秒内的重复点击只发一次（云端会回「云服务异常」）。
   */
  /**
   * 【2026-11-15 20:1x 用户要求：三组分开】空调总开关专用：只开/关空调 + 精调温度风量，
   * 座椅加热/通风交给它们自己的总开关（云端 28/29 · 34/35），互不牵连。
   */
  private async acCmd(on: boolean): Promise<void> {
    const now = Date.now();
    if (now - this.lastAcCmdAt < 2000) {
      return;
    }
    this.lastAcCmdAt = now;
    this.lastCmdAt = now;
    this.acOn = on;
    if (on) {
      // 【2026-11-15 21:1x】不再在这里等整车上电：那条路要等 6 分钟且常常等不到，
      // 表现就是「拨了开关没反应」。NAS /car/ac 会自己点亮屏幕，直接往下走。
      this.log('[cockpit] 空调开 → 交给 NAS 精确设定（含点屏）');
      const bv = this.autoFlag ? 240 : (this.wind > 0 ? this.wind : 1);
      this.onCmd(23, '[{"blowVol":' + bv + ',"length":' + this.acLen + ',"modes":' + this.acMode
        + ',"temp":' + this.temp.toFixed(1) + '}]', '空调开（云端 23）');
      // 空数组 = 不碰座椅
      this.onApplyAll(this.temp, this.wind, []);
    } else {
      this.onCmd(24, '', '空调关（云端 24）');
    }
  }

  /**
   * 【2026-11-15 22:2x】红色「关闭」：关掉所有功能，然后让车下电。
   *   ① 云端 opr=24 关空调
   *   ② 座椅加热四区关（opr=29）/ 通风主副关（opr=35）—— applySeatPresets 只发改过的座
   *   ③ 下电：云端 opr 表没有独立「下电」指令，功能全关后车机自己下电（详见 onPowerDown）
   */
  /**
   * 「下电」这一步。
   * 【判断依据】官方 rvcAll 枚举里没有「下电」code（只有 19 唤醒 / 47 一键启动），
   * 车机是在「功能全关 + 闭锁」之后自己下电的（见 Index.ets 里「上锁瞬间车机就下电」的实测）。
   * 所以这里只如实记日志；真要强制「锁车 → 下电」，把下面一行换成
   *   this.onCmd(2, '', '锁车（下电）');
   * 即可（opr=2 = LockOperate.LOCK）。
   */
  private onPowerDown(): void {
    this.log('[cockpit] 全部关闭 → 不再保持上电，车机会自动下电（未发锁车指令）');
  }

  private ventLevel(seat: number): number {
    return seat === 1 ? this.ventMain : this.ventSecond;
  }

  private setSeat(seat: number, level: number): void {
    if (seat === 1) { this.heatMain = level; } else if (seat === 2) {
      this.heatSecond = level;
    } else if (seat === 3) {
      this.heatLR = level;
    } else {
      this.heatRR = level;
    }
  }

  build() {
    Column() {
      // 深色模式实时切换锚点：切主题时本弹窗随之重渲染
      Text('').width(0).height(0).opacity(this.darkRev >= 0 ? 0 : 0)
      if (this.panel === '') {
        this.chooserPanel()
      } else if (this.panel === 'ours') {
        this.ourPanel()
      } else {
        Column() {
          this.panelSwitch('官方版（纯云控）')
          this.bodyPanel()
        }
        .width('100%')
      }
    }
    .width('100%')
  }
}
