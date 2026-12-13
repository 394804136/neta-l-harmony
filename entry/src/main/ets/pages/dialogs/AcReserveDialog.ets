import { Theme } from '../../core/Theme';
import { ApiResp } from '../../core/Api';
import { promptAction } from '@kit.ArkUI';
import {
  BookingItem, BookingType, NewBookInfo, SubEditDto, SubEditParam,
  cycleText, decodeCycle, encodeCycle, parseBookings,
  reserveSupport, findBookings, saveBooking, setBookingValid, deleteBooking, fetchPinCode
} from '../../core/Booking';

/**
 * AcReserveDialog —— 云端预约（空调 / 充电 / 电池保温）
 *
 * 【2026-11-07 21:3x】按官方 App（未加固 6.4.4）的实现做：
 *   接口与字段全部来自反编译，见 core/Booking.ets 顶部的证据说明。
 *   官方界面上「预约空调」是这个弹窗的原型（MagicAcReservationDialog）。
 *
 * 三个类型共用同一套接口，只是 type 不同：1 空调 / 2 充电 / 3 电池保温。
 */
@Component
export struct AcReservePanel {
  /** 深色模式版本号：Theme.setDark 时更新，本弹窗随之重渲染 */
  @StorageProp('darkRev') darkRev: number = 0;
  /** true = 内嵌在魔毯座舱里（由外层 Scroll 负责滚动，这里不再套 Scroll，避免手势被抢走）*/
  @Prop embed: boolean = false;
  /** 车辆 VIN */
  vinGet: () => string = () => '';
  /** 登录 token */
  tokenGet: () => string = () => '';
  /** 用户 ID（登录响应里的 customer.id，官方在 NewBookInfo.uuid 用它） */
  uuidGet: () => string = () => '';
  /** 设备序列号（请求头 x-device-id 用） */
  deviceGet: () => string = () => '';
  /** 操作 PIN（官方下单前会校验；存在本地，可清空） */
  pinGet: () => string = () => '';
  pinSet: (p: string) => void = (p: string) => {};
  log: (s: string) => void = (s: string) => {};

  /** TimePicker 的选中时刻（与 hour/minute 双向同步） */
  @State pickTime: Date = new Date();
  /** 「现在 HH:MM」的刷新计数（每 10 秒 +1，保证跨分钟时自己更新） */
  @State nowTick: number = 0;
  private nowTimer: number = -1;
  @State hour: number = 8;
  @State minute: number = 0;
  @State week: boolean[] = [false, false, false, false, false, false, false];
  @State temp: number = 24;
  @State valid: number = 1;
  /** 空调模式：1 制冷 / 2 制热（官方 AcSettingPref 同款；booking 的 modes 字段） */
  @State mode: number = 1;
  /** 「重复」开关（官方是一个 Switch；关 = 只执行一次 cycle=0） */
  @State repeat: boolean = false;
  @State editId: number = -1;
  @State pin: string = '';
  /** PIN 来源：'' 未知 / 'cloud' 云端自动取到 / 'local' 本地已存 / 'mask' 云端只给掩码 / 'none' 云端没有 */
  @State pinState: string = '';
  @State items: BookingItem[] = [];
  @State msg: string = '';
  @State busy: boolean = false;
  /** busy 起始时刻（看门狗用） */
  private busyAt: number = 0;
  private watchdogTimer: number = -1;
  @State support: number = 0;   // 0 未知 / 1 支持 / 2 不支持

  aboutToAppear(): void {
    this.nowTimer = setInterval(() => { this.nowTick = this.nowTick + 1; }, 10000) as number;
    this.pin = this.pinGet();
    // 【2026-11-07 21:5x 用户反馈「不能读取当前时间」】原来写死 8:00，改成读系统时间：
    // 默认取「下一个整点」作为预约时间（比取当前时刻更符合直觉，不会一保存就已经过期）
    const d = new Date();
    this.hour = (d.getHours() + 1) % 24;
    this.minute = 0;
    this.pickTime = new Date(d.getFullYear(), d.getMonth(), d.getDate(), this.hour, this.minute, 0);
    // PIN：本地没存过就去云端取一次（官方 selectPinCodeByUuid）
    if (this.pin.length === 0) {
      this.pinState = 'unknown';
      this.autoFetchPin();
    } else {
      this.pinState = 'local';
    }
    this.checkSupport();
    this.refresh();
    // 【2026-11-07 22:1x 用户反馈「一直在处理中」】网络请求若挂住不返回，busy 永远不复位。
    // 每秒查一次，超过 20 秒强制解锁并留日志（截图里卡住的根因就是这个）。
    this.watchdogTimer = setInterval(() => {
      if (this.busy && this.busyAt > 0 && Date.now() - this.busyAt > 20000) {
        this.busy = false;
        this.busyAt = 0;
        this.msg = '请求超时（20 秒未返回），已解锁，可重试';
        this.log('[reserve] 看门狗：busy 超 20 秒，强制复位');
      }
    }, 1000);
  }

  aboutToDisappear(): void {
    if (this.nowTimer !== -1) {
      clearInterval(this.nowTimer);
      this.nowTimer = -1;
    }
    if (this.watchdogTimer !== -1) {
      clearInterval(this.watchdogTimer);
      this.watchdogTimer = -1;
    }
  }

  /** 小时滚轮取值 */
  private get hourRange(): string[] {
    const r: string[] = [];
    for (let i = 0; i < 24; i++) {
      r.push(this.two(i));
    }
    return r;
  }

  /** 分钟滚轮取值 */
  private get minuteRange(): string[] {
    const r: string[] = [];
    for (let i = 0; i < 60; i++) {
      r.push(this.two(i));
    }
    return r;
  }

  /**
   * 自动取操作 PIN。
   * 【2026-11-07 23:5x】官方是 @POST pivot/account/1.0/selectPinCodeByUuid?uuid= → String。
   * 返回可能是明文 4~6 位数字，也可能是掩码（如 ******），所以只认"纯数字且 4~6 位"，
   * 其余一律不采用、让用户手输。PIN 属凭据：日志只打长度与掩码形状，绝不打明文。
   */
  private async autoFetchPin(): Promise<void> {
    const t = this.tokenGet();
    const u = this.uuidGet();
    if (t.length === 0 || u.length === 0) {
      this.pinState = 'none';
      return;
    }
    let r: ApiResp;
    try {
      r = await fetchPinCode(u, t, this.deviceGet());
    } catch (e) {
      this.log('[pin] 自动取 PIN 异常: ' + this.errText(e));
      this.pinState = 'none';
      return;
    }
    const d = r.data.trim();
    const shape = d.length === 0 ? '空'
      : (/^\d{4,6}$/.test(d) ? ('纯数字 ' + d.length + ' 位') : ('非纯数字 ' + d.length + ' 位'));
    this.log('[pin] 云端 selectPinCodeByUuid → code=' + r.code + ' 形状=' + shape);
    if (r.ok && /^\d{4,6}$/.test(d)) {
      this.pin = d;
      this.pinSet(d);
      this.pinState = 'cloud';
      this.toast('已自动获取操作 PIN');
      return;
    }
    this.pinState = (r.ok && d.length > 0) ? 'mask' : 'none';
  }

  /** PIN 状态给用户看的一句话 */
  private pinHint(): string {
    if (this.pinState === 'cloud') {
      return '已自动获取';
    }
    if (this.pinState === 'local') {
      return '已保存';
    }
    if (this.pinState === 'mask') {
      return '云端只返回掩码，请手输';
    }
    if (this.pinState === 'none') {
      return '未获取到，可手输';
    }
    return '获取中…';
  }

  /** 现在几点（界面显示 + 一键填入用）。
   *  【2026-11-08 12:3x】原来「现在 HH:MM」只在面板重绘时算一次，
   *  开着面板不动就会一直停在同一分钟 → 加 nowTick 让它每 10 秒跟上。 */
  private nowHm(): string {
    if (this.nowTick < 0) {
      return '';
    }
    const d = new Date();
    return this.two(d.getHours()) + ':' + this.two(d.getMinutes());
  }

  /** 把预约时间设为「现在」（立刻执行一次用） */
  private useNow(): void {
    const d = new Date();
    this.hour = d.getHours();
    this.minute = d.getMinutes();
    this.pickTime = d;
  }

  /** 把异常说清楚（原来 String(e) 只得到 [object Object]，线上根本看不出原因） */
  private errText(e: Object): string {
    let out = '';
    try {
      out = JSON.stringify(e);
    } catch (x) {
      out = '';
    }
    let code = '';
    let msg = '';
    try {
      const o = e as Record<string, Object>;
      if (o['code'] !== undefined) {
        code = String(o['code']);
      }
      if (o['message'] !== undefined) {
        msg = String(o['message']);
      }
    } catch (x) {
      // 忽略
    }
    return 'code=' + code + ' msg=' + msg + ' raw=' + out;
  }

  private toast(t: string): void {
    try {
      promptAction.showToast({ message: t, duration: 2500 });
    } catch (e) {
      // 弹不出就只写日志
    }
  }

  private two(n: number): string {
    return n < 10 ? ('0' + n) : String(n);
  }

  private async checkSupport(): Promise<void> {
    const t = this.tokenGet();
    const v = this.vinGet();
    if (t.length === 0 || v.length === 0) {
      this.msg = '未登录或没有 VIN';
      return;
    }
    let r: ApiResp;
    try {
      r = await reserveSupport(v, t, this.deviceGet());
    } catch (e) {
      this.log('[reserve] reserve-support 异常: ' + this.errText(e));
      this.toast('预约支持性查询失败，看日志');
      this.msg = '支持性查询异常（网络？）';
      return;
    }
    this.log('[reserve] reserve-support 请求: vin=' + v.substring(0, 6) + '… token长度=' + t.length);
    this.log('[reserve] reserve-support → code=' + r.code + ' ' + r.message + ' data=' + r.data.substring(0, 120));
    if (!r.ok) {
      this.msg = '支持性查询失败：' + r.message;
      return;
    }
    const d = r.data.trim();
    const yes = d === 'true' || d === '1' || d.indexOf('true') >= 0;
    this.support = yes ? 1 : 2;
    this.msg = yes ? '这台车支持预约' : '这台车不支持预约';
  }

  private async refresh(): Promise<void> {
    const t = this.tokenGet();
    const v = this.vinGet();
    if (t.length === 0 || v.length === 0) {
      return;
    }
    this.busy = true;
    this.busyAt = Date.now();
    let r: ApiResp;
    try {
      r = await findBookings(v, BookingType.AC, t, this.deviceGet());
    } catch (e) {
      this.log('[reserve] findByType 异常: ' + this.errText(e));
      this.toast('读取预约列表失败，看日志');
      this.msg = '读取预约列表异常（网络？）';
      this.busy = false;
    this.busyAt = 0;
      return;
    }
    this.busy = false;
    this.busyAt = 0;
    this.log('[reserve] findByType(type=1) → code=' + r.code + ' ' + r.message + ' data=' + r.data.substring(0, 200));
    if (!r.ok) {
      this.msg = '读取预约列表失败：' + r.message;
      return;
    }
    this.items = parseBookings(r.data);
    this.msg = '已有 ' + this.items.length + ' 条预约';
    // 把第一条的完整 JSON 记下来（字段名要拿来定标：hour/minute/cycle/temp/modes/valid）
    this.log('[reserve] 列表解析 ' + this.items.length + ' 条；首条原文=' + r.data.substring(0, 600));
  }

  private async save(): Promise<void> {
    const t = this.tokenGet();
    const v = this.vinGet();
    if (t.length === 0 || v.length === 0) {
      this.msg = '未登录或没有 VIN';
      return;
    }
    if (this.pin.length === 0) {
      // 保存前再试一次云端取 PIN（第一次可能网络不好）；取不到就照空 PIN 发，让云端如实报错
      await this.autoFetchPin();
    }
    const nb: NewBookInfo = {
      hour: this.hour,
      minute: this.minute,
      // 官方：重复开关关掉时 getStatus 仍是 "0000000" → cycle = 0（只执行一次）
      cycle: this.repeat ? encodeCycle(this.week) : 0,
      type: BookingType.AC,
      valid: this.valid,
      vin: v,
      uuid: this.uuidGet(),
      pinCode: this.pin,
      temp: this.temp,
      // 官方 MagicAcReservationDialog.handleAddOrder: book.setModes(this.mode)
      modes: this.mode
    };
    if (this.editId !== -1) {
      nb.id = this.editId;
    }
    const body = JSON.stringify(nb);
    this.log('[reserve] saveOrUpdate body=' + body);
    this.busy = true;
    this.busyAt = Date.now();
    let r: ApiResp;
    try {
      r = await saveBooking(body, t, this.deviceGet());
    } catch (e) {
      this.log('[reserve] saveOrUpdate 异常: ' + this.errText(e));
      this.toast('保存失败：' + this.errText(e));
      this.msg = '保存异常（网络？）';
      this.busy = false;
    this.busyAt = 0;
      return;
    }
    this.busy = false;
    this.busyAt = 0;
    this.log('[reserve] saveOrUpdate → code=' + r.code + ' ' + r.message + ' data=' + r.data.substring(0, 200));
    this.msg = r.ok ? ('已保存：' + this.two(this.hour) + ':' + this.two(this.minute) + ' ' + cycleText(encodeCycle(this.week)))
      : ('保存失败：' + r.message);
    this.toast(this.msg);
    if (r.ok) {
      this.editId = -1;
      this.refresh();
    }
  }

  /** 启停：SubEditDto(model, opr, param{id,valid}, uuid, vin, pinCode) */
  private async toggle(it: BookingItem): Promise<void> {
    const t = this.tokenGet();
    const pv: SubEditParam = { id: it.id, valid: it.valid === 1 ? 0 : 1 };
    const dto: SubEditDto = {
      vin: this.vinGet(),
      uuid: this.uuidGet(),
      pinCode: this.pin,
      param: pv
    };
    const body = JSON.stringify(dto);
    this.log('[reserve] updateValid body=' + body);
    this.busy = true;
    this.busyAt = Date.now();
    let r: ApiResp;
    try {
      r = await setBookingValid(body, t, this.deviceGet());
    } catch (e) {
      this.log('[reserve] updateValid 异常: ' + this.errText(e));
      this.toast('操作失败：' + this.errText(e));
      this.msg = '操作异常（网络？）';
      this.busy = false;
    this.busyAt = 0;
      return;
    }
    this.busy = false;
    this.busyAt = 0;
    this.log('[reserve] updateValid → code=' + r.code + ' ' + r.message);
    this.msg = r.ok ? (it.valid === 1 ? '已停用' : '已启用') : ('操作失败：' + r.message);
    this.toast(this.msg);
    if (r.ok) {
      this.refresh();
    }
  }

  /** 删除：SubEditDto(model, opr, param{id}, uuid, vin, pinCode) */
  private async remove(it: BookingItem): Promise<void> {
    const t = this.tokenGet();
    const pd: SubEditParam = { id: it.id };
    const dto2: SubEditDto = {
      vin: this.vinGet(),
      uuid: this.uuidGet(),
      pinCode: this.pin,
      param: pd
    };
    const body = JSON.stringify(dto2);
    this.log('[reserve] updateRecord body=' + body);
    this.busy = true;
    this.busyAt = Date.now();
    let r: ApiResp;
    try {
      r = await deleteBooking(body, t, this.deviceGet());
    } catch (e) {
      this.log('[reserve] updateRecord 异常: ' + this.errText(e));
      this.toast('删除失败：' + this.errText(e));
      this.msg = '删除异常（网络？）';
      this.busy = false;
    this.busyAt = 0;
      return;
    }
    this.busy = false;
    this.busyAt = 0;
    this.log('[reserve] updateRecord → code=' + r.code + ' ' + r.message);
    this.msg = r.ok ? '已删除' : ('删除失败：' + r.message);
    this.toast(this.msg);
    if (r.ok) {
      this.refresh();
    }
  }

  private loadForEdit(it: BookingItem): void {
    this.editId = it.id;
    this.hour = it.hour;
    this.minute = it.minute;
    this.week = decodeCycle(it.cycle);
    if (it.temp > 0) {
      this.temp = it.temp;
    }
    if (it.modes === 1 || it.modes === 2) {
      this.mode = it.modes;
    }
    this.repeat = it.cycle !== 0;
    this.valid = 1;
    this.msg = '正在编辑 ' + this.two(it.hour) + ':' + this.two(it.minute) + '（保存即覆盖）';
  }

  @Builder
  panelBody() {
    Column({ space: 8 }) {
      // 深色模式实时切换锚点：切主题时本弹窗随之重渲染
      Text('').width(0).height(0).opacity(this.darkRev >= 0 ? 0 : 0)
      // 官方提示行：「开启预约后，空调将以24°自动运行」
      Text('开启预约后，空调将以 ' + this.temp.toFixed(1) + '° 自动运行')
        .fontSize(Theme.fsSub)
        .fontColor(Theme.text2)
        .width('100%')
        .textAlign(TextAlign.Center)

      if (this.msg.length > 0) {
        Text(this.msg)
          .fontSize(Theme.fsTag)
          .fontColor(this.msg.indexOf('失败') >= 0 ? Theme.warn : Theme.text3)
          .width('100%')
          .textAlign(TextAlign.Center)
      }

          // ── 温度加减器（官方 AddReduceView：− / 温度 / ＋）──
          Row({ space: 10 }) {
            Text('－')
              .fontSize(20).fontColor(Theme.text1)
              .width(40).height(36).textAlign(TextAlign.Center)
              .backgroundColor(Theme.fill).borderRadius(10)
              .hoverEffect(HoverEffect.Auto).onClick(() => { this.temp = this.temp <= 16 ? 16 : this.temp - 0.5; })
            Text(this.temp.toFixed(1) + '℃')
              .fontSize(26).fontWeight(FontWeight.Bold).fontColor(Theme.text1)
              .layoutWeight(1).textAlign(TextAlign.Center)
            Text('＋')
              .fontSize(20).fontColor(Theme.text1)
              .width(40).height(36).textAlign(TextAlign.Center)
              .backgroundColor(Theme.fill).borderRadius(10)
              .hoverEffect(HoverEffect.Auto).onClick(() => { this.temp = this.temp >= 32 ? 32 : this.temp + 0.5; })
          }
          .width('100%')

          // ── 制热 / 制冷（官方左制热、右制冷，各带图标）──
          Row({ space: 10 }) {
            Row({ space: 6 }) {
              SymbolGlyph(this.mode === 2 ? $r('sys.symbol.sun_max') : $r('sys.symbol.sun_max'))
                .fontSize(18)
                .fontColor([this.mode === 2 ? Theme.warn : Theme.text3])
              Text('制热')
                .fontSize(Theme.fsSub)
                .fontColor(this.mode === 2 ? Theme.warn : Theme.text2)
            }
            .layoutWeight(1)
            .height(40)
            .justifyContent(FlexAlign.Center)
            .backgroundColor(this.mode === 2 ? Theme.brandLight : Theme.fill)
            .borderRadius(10)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.mode = 2; })

            Row({ space: 6 }) {
              SymbolGlyph($r('sys.symbol.snowflake'))
                .fontSize(18)
                .fontColor([this.mode === 1 ? Theme.brand : Theme.text3])
              Text('制冷')
                .fontSize(Theme.fsSub)
                .fontColor(this.mode === 1 ? Theme.brand : Theme.text2)
            }
            .layoutWeight(1)
            .height(40)
            .justifyContent(FlexAlign.Center)
            .backgroundColor(this.mode === 1 ? Theme.brandLight : Theme.fill)
            .borderRadius(10)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.mode = 1; })
          }
          .width('100%')

          // ── 时间滚轮（官方 WheelView 小时 + 分钟）──
          // 【2026-11-07 22:0x 用户截图反馈「滚轮空白」】TextPicker 自定义 textStyle 在这版
          // 系统上不渲染选项文字，改用原生 TimePicker（同样是时/分两列滚轮，样式交给系统）
          TimePicker({ selected: this.pickTime })
            .useMilitaryTime(true)
            .width('100%')
            .height(150)
            .onChange((v: TimePickerResult) => {
              this.hour = v.hour;
              this.minute = v.minute;
            })

          Row() {
            Text('预约 ' + this.two(this.hour) + ':' + this.two(this.minute)
              + '　·　现在 ' + this.nowHm())
              .fontSize(Theme.fsTag).fontColor(Theme.text3).layoutWeight(1)
            Text('现在')
              .fontSize(Theme.fsTag).fontColor(Theme.brand)
              .padding({ left: 8, right: 8, top: 4, bottom: 4 })
              .backgroundColor(Theme.brandLight).borderRadius(Theme.rChip)
              .hoverEffect(HoverEffect.Auto).onClick(() => { this.useNow(); })
          }
          .width('100%')

          // ── 重复（官方是一个 Switch，打开后才出现周几圆圈）──
          Row() {
            Text('重复')
              .fontSize(Theme.fsSub).fontColor(Theme.text1).layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.repeat })
              .selectedColor(Theme.brand)
              .onChange((on: boolean) => { this.repeat = on; })
          }
          .width('100%')
          .height(40)

          if (this.repeat) {
            Row({ space: 6 }) {
              ForEach([0, 1, 2, 3, 4, 5, 6], (i: number) => {
                Text(['一', '二', '三', '四', '五', '六', '日'][i])
                  .fontSize(Theme.fsSub)
                  .fontColor(this.week[i] ? Theme.warn : Theme.text3)
                  .backgroundColor(this.week[i] ? Theme.brandLight : Theme.fill)
                  .layoutWeight(1)
                  .height(34)
                  .textAlign(TextAlign.Center)
                  .borderRadius(9)
                  .hoverEffect(HoverEffect.Auto).onClick(() => {
                    const w: boolean[] = [];
                    for (let k = 0; k < 7; k++) {
                      w.push(k === i ? !this.week[k] : this.week[k]);
                    }
                    this.week = w;
                  })
              }, (i: number) => 'd' + i)
            }
            .width('100%')
          }

          // ── 确定（官方主按钮；编辑时显示「保存修改」）──
          Button(this.busy ? '处理中…' : (this.editId === -1 ? '确定' : '保存修改'))
            .width('100%')
            .height(42)
            .fontSize(Theme.fsSub)
            .backgroundColor(Theme.brand)
            .fontColor(Theme.textOnBrand)
            .borderRadius(21)
            .enabled(!this.busy)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.save(); })

          // ── 现有预约（官方在 Activity 列表里，这里放在下面）──
          Row() {
            Text('现有预约')
              .fontSize(Theme.fsSub).fontColor(Theme.text3).layoutWeight(1)
            Text('刷新')
              .fontSize(Theme.fsTag).fontColor(Theme.brand)
              .hoverEffect(HoverEffect.Auto).onClick(() => { this.refresh(); })
          }
          .width('100%')
          .margin({ top: 4 })

          if (this.items.length === 0) {
            Text('（暂无）').fontSize(Theme.fsTag).fontColor(Theme.text3).width('100%')
          } else {
            ForEach(this.items, (it: BookingItem) => {
              Row({ space: 6 }) {
                Column({ space: 2 }) {
                  Text(this.two(it.hour) + ':' + this.two(it.minute) + ' · ' + cycleText(it.cycle))
                    .fontSize(Theme.fsSub).fontColor(Theme.text1)
                  Text((it.valid === 1 ? '已启用' : '已停用')
                    + (it.modes > 0 ? (it.modes === 1 ? ' · 制冷' : ' · 制热') : '')
                    + (it.temp > 0 ? (' · ' + it.temp.toFixed(1) + '℃') : ''))
                    .fontSize(Theme.fsTag)
                    .fontColor(it.valid === 1 ? Theme.brand : Theme.text3)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Text(it.valid === 1 ? '停用' : '启用')
                  .fontSize(Theme.fsTag).fontColor(Theme.text2)
                  .padding({ left: 8, right: 8, top: 5, bottom: 5 })
                  .backgroundColor(Theme.fill).borderRadius(9)
                  .hoverEffect(HoverEffect.Auto).onClick(() => { this.toggle(it); })
                Text('编辑')
                  .fontSize(Theme.fsTag).fontColor(Theme.text2)
                  .padding({ left: 8, right: 8, top: 5, bottom: 5 })
                  .backgroundColor(Theme.fill).borderRadius(9)
                  .hoverEffect(HoverEffect.Auto).onClick(() => { this.loadForEdit(it); })
                Text('删')
                  .fontSize(Theme.fsTag).fontColor(Theme.warn)
                  .padding({ left: 8, right: 8, top: 5, bottom: 5 })
                  .backgroundColor(Theme.fill).borderRadius(9)
                  .hoverEffect(HoverEffect.Auto).onClick(() => { this.remove(it); })
              }
              .width('100%')
              .padding({ top: 4, bottom: 4 })
            }, (it: BookingItem) => String(it.id) + '-' + String(it.valid))
          }

          // ── PIN（官方弹窗前校验，放最下面不挡主要操作）──
          Row({ space: 8 }) {
            Text('操作PIN')
              .fontSize(Theme.fsTag).fontColor(Theme.text3).width(60)
            Text(this.pinHint())
              .fontSize(Theme.fsTag)
              .fontColor(this.pinState === 'cloud' ? Theme.brand : Theme.text3)
              .layoutWeight(0)
            TextInput({ text: this.pin, placeholder: '选填，官方下单前会校验' })
              .type(InputType.Number)
              .maxLength(6)
              .height(34)
              .fontSize(Theme.fsTag)
              .backgroundColor(Theme.fill)
              .borderRadius(Theme.rChip)
              .layoutWeight(1)
              .onChange((v: string) => {
                this.pin = v;
                this.pinSet(v);
              })
          }
          .width('100%')
          .margin({ top: 4 })

          Text('界面按官方 ve_dialog_magic_ac_reservation 复原：温度加减器 / 制热制冷 / 时滚轮 / 重复开关 / 确定。')
            .fontSize(Theme.fsTag).fontColor(Theme.text3).width('100%').margin({ bottom: 8 })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    if (this.embed) {
      // 内嵌：不套 Scroll，跟着外层座舱一起滚（否则两层 Scroll 抢手势，内容看着被切掉）
      this.panelBody()
    } else {
      Scroll() {
        this.panelBody()
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)
    }
  }
}

/**
 * AcReserveDialog —— 预约空调独立弹窗（常用里的「预约空调」入口用它）
 * 真正的界面是 AcReservePanel，同一份面板也内嵌在魔毯座舱里。
 */
@CustomDialog
export struct AcReserveDialog {
  /** 深色模式版本号 */
  @StorageProp('darkRev') darkRev: number = 0;
  controller: CustomDialogController;
  vinGet: () => string = () => '';
  tokenGet: () => string = () => '';
  uuidGet: () => string = () => '';
  deviceGet: () => string = () => '';
  pinGet: () => string = () => '';
  pinSet: (p: string) => void = (p: string) => {};
  log: (s: string) => void = (s: string) => {};

  build() {
    Column({ space: 8 }) {
      // 深色模式实时切换锚点：切主题时本弹窗随之重渲染
      Text('').width(0).height(0).opacity(this.darkRev >= 0 ? 0 : 0)
      Row() {
        Text('预约空调')
        .fontSize(20)
        .fontWeight(FontWeight.Medium)
        .fontColor(Theme.text1)
        Button('关闭')
          .height(30)
          .fontSize(Theme.fsSub)
          .fontColor(Theme.text2)
          .backgroundColor(Theme.fill)
          .borderRadius(15)
          .hoverEffect(HoverEffect.Auto).onClick(() => { this.controller.close(); })
      }
      .width('100%')

      AcReservePanel({
        vinGet: this.vinGet,
        tokenGet: this.tokenGet,
        uuidGet: this.uuidGet,
        deviceGet: this.deviceGet,
        pinGet: this.pinGet,
        pinSet: this.pinSet,
        log: this.log
      })
        .layoutWeight(1)
    }
    .width('94%')
    .height('82%')
    .padding(Theme.sp4)
    .backgroundColor(Theme.card)
    .borderRadius(Theme.rCard)
  }
}
