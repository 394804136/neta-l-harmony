import { Theme } from '../../core/Theme';

/**
 * ParkDialog —— 直进直出（遥控直行）控制页
 *
 * 【2026-10-31 11:0x 用户要求】做成和官方一样的独立页面：
 *   车控页「远程车控」下面加一个同款三档 chip「直进直出」→ 点击弹确认 →
 *   确认后进这个页面，自动连车，连上提示「可以开始控制」，然后长按前进/后退直接开。
 *
 * 素材全部取自官方 6.4.4：
 *   park_car.png     = 官方泊车页背景（白车俯视 + 车位 + P）
 *   park_forward.png = car_ic_parking_forward_straight.png（按下换 park_forward_on.png）
 *   park_rear.png    = car_ic_parking_rear_straight.png（按下换 park_rear_on.png）
 *
 * 指令语义（2026-10-31 实车验证）：
 *   进入会话 msgId 2 类别17 + msgId 12 动作1 子码4
 *   前进     msgId 12 动作2 子码1（长按每 500ms 一帧）
 *   后退     msgId 12 动作2 子码2
 *   松手     msgId 12 动作2 子码3（暂停）
 *   急停     msgId 12 动作2 子码0（停止）
 *
 * ★ 不用 @Link：@CustomDialog 里的双向绑定在现场会闪退（与 MqttDialog 同）；
 *   状态用回调 + 定时器刷新。
 */
@CustomDialog
export struct ParkDialog {
  /** 深色模式版本号：Theme.setDark 时更新，本弹窗随之重渲染 */
  @StorageProp('darkRev') darkRev: number = 0;
  controller: CustomDialogController;
  /** 取当前链路状态文案（连接中 / 可以开始控制 + RSSI） */
  statusText: () => string = () => '';
  /** 是否已连上（决定按钮是否可点） */
  readyText: () => boolean = () => false;
  /** 长按方向：1=前进 2=后退 */
  onMoveStart: (dir: number) => void = (dir: number) => {};
  onMoveStop: () => void = () => {};
  onHardStop: () => void = () => {};
  /** 页面关闭（清定时器等） */
  onClosed: () => void = () => {};

  @State localStatus: string = '正在连接车辆…';
  @State localReady: boolean = false;
  /** 官方使用须知（默认收起，按官方手册口径） */
  @State showTips: boolean = false;
  @State pressing: number = 0;          // 0=没按 1=前进 2=后退
  private tickTimer: number = -1;

  aboutToAppear(): void {
    this.refresh();
    // 链路状态每秒刷一次（dialog 的普通参数不会跟着页面状态变）
    this.tickTimer = setInterval(() => { this.refresh(); }, 1000);
  }

  aboutToDisappear(): void {
    if (this.tickTimer !== -1) {
      clearInterval(this.tickTimer);
      this.tickTimer = -1;
    }
    // 离开页面一律补发暂停，绝不留「按住」状态
    this.onMoveStop();
    this.onClosed();
  }

  private refresh(): void {
    this.localReady = this.readyText();
    this.localStatus = this.statusText();
  }

  build() {
    Column({ space: 10 }) {
      // 深色模式实时切换锚点：切主题时本弹窗随之重渲染
      Text('').width(0).height(0).opacity(this.darkRev >= 0 ? 0 : 0)
      // ── 标题条 ──
      Row() {
        Text('直进直出')
        .fontSize(20)
        .fontWeight(FontWeight.Medium)
        .fontColor(Theme.text1)
        Button('关闭')
          .height(30)
          .fontSize(Theme.fsSub)
          .fontColor(Theme.text2)
          .backgroundColor(Theme.fill)
          .borderRadius(15)
          .hoverEffect(HoverEffect.Auto).onClick(() => {
            this.onMoveStop();
            this.controller.close();
          })
      }
      .width('100%')

      // ── 官方泊车页背景（白车俯视 + 车位）──
      Stack({ alignContent: Alignment.BottomStart }) {
        Image($r('app.media.park_car'))
          .width('100%')
          .height(150)
          .objectFit(ImageFit.Cover)
          .borderRadius(14)
        Text(this.localReady ? '可以开始控制' : this.localStatus)
          .fontSize(Theme.fsSub)
          .fontColor(this.localReady ? '#FFFFFF' : '#FFFFFF')
          .backgroundColor(this.localReady ? '#0AA06E' : '#00000088')
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .borderRadius(Theme.rBox)
          .margin({ left: 10, bottom: 10 })
      }
      .width('100%')
      .height(150)

      Text(this.localReady ? ('蓝牙已连 · ' + this.localStatus + ' · 建议车外 10 米内') : this.localStatus)
        .fontSize(Theme.fsTag)
        .fontColor(this.localReady ? Theme.okText : Theme.warnText)
        .width('100%')

      // ── 前进 / 后退（官方图标，长按才走）──
      Row({ space: 12 }) {
        Column({ space: 6 }) {
          Image(this.pressing === 1 ? $r('app.media.park_forward_on') : $r('app.media.park_forward'))
            .width('100%')
            .height(120)
            .objectFit(ImageFit.Contain)
            .opacity(this.localReady ? 1 : 0.4)
          Text('前进')
            .fontSize(Theme.fsSub)
            .fontColor(Theme.text1)
        }
        .layoutWeight(1)
        .padding(6)
        .backgroundColor(Theme.fill)
        .borderRadius(Theme.rCard)
        .onTouch((e: TouchEvent) => {
          if (e.type === TouchType.Down) {
            if (!this.localReady) {
              return;
            }
            this.pressing = 1;
            this.onMoveStart(1);
          } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
            this.pressing = 0;
            this.onMoveStop();
          }
        })

        Column({ space: 6 }) {
          Image(this.pressing === 2 ? $r('app.media.park_rear_on') : $r('app.media.park_rear'))
            .width('100%')
            .height(120)
            .objectFit(ImageFit.Contain)
            .opacity(this.localReady ? 1 : 0.4)
          Text('后退')
            .fontSize(Theme.fsSub)
            .fontColor(Theme.text1)
        }
        .layoutWeight(1)
        .padding(6)
        .backgroundColor(Theme.fill)
        .borderRadius(Theme.rCard)
        .onTouch((e: TouchEvent) => {
          if (e.type === TouchType.Down) {
            if (!this.localReady) {
              return;
            }
            this.pressing = 2;
            this.onMoveStart(2);
          } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
            this.pressing = 0;
            this.onMoveStop();
          }
        })
      }
      .width('100%')

      // ── 急停 ──
      Button('急停')
        .width('100%')
        .height(46)
        .fontSize(Theme.fsBody)
        .fontColor(Theme.textOnBrand)
        .backgroundColor('#D93A3A')
        .borderRadius(23)
        .hoverEffect(HoverEffect.Auto).onClick(() => {
          this.pressing = 0;
          this.onHardStop();
        })

      // ── 本 App 的保护（我们自己加的，不是官方口径）──
      Text('本 App：长按才走；超过 12 秒自动停；离开本页自动补发暂停帧；RSSI < -90 拒绝下发。')
        .fontSize(Theme.fsTag)
        .fontColor(Theme.text3)
        .width('100%')

      // ── 车端官方口径（手册：辅助驾驶 > 遥控泊车 RPA）──
      Text('注意：蓝牙有响应延迟，松手后车辆可能不会立刻停止，请继续观察车辆直到完全停住。')
        .fontSize(Theme.fsTag)
        .fontColor(Theme.warnText)
        .width('100%')

      Row({ space: 4 }) {
        Text(this.showTips ? '收起使用须知' : '使用须知（官方口径）')
          .fontSize(Theme.fsTag)
          .fontColor(Theme.brand)
        Text(this.showTips ? '^' : 'v')
          .fontSize(Theme.fsTag)
          .fontColor(Theme.brand)
      }
      .width('100%')
      .hoverEffect(HoverEffect.Auto).onClick(() => {
        this.showTips = !this.showTips;
      })

      if (this.showTips) {
        Column({ space: 4 }) {
          Text('· 建议在车外 10 米以内使用，确保蓝牙连接不中断')
            .fontSize(Theme.fsTag).fontColor(Theme.text2).width('100%')
          Text('· 暂停条件：路径出现障碍物、车门打开、蓝牙连接中断、后备箱打开、踩刹车、松开按钮')
            .fontSize(Theme.fsTag).fontColor(Theme.text2).width('100%')
          Text('· 系统退出条件：泊车超时 4 分钟、超速 3 km/h、超步（水平/垂直各 6 步）、可恢复中断超过 8 次')
            .fontSize(Theme.fsTag).fontColor(Theme.text2).width('100%')
          Text('· 干预退出：方向盘转动超过 3 N·m 且持续 200 ms、油门开度超过 10%、档位被拨动、非预期 EPB/AEB/ESC 激活')
            .fontSize(Theme.fsTag).fontColor(Theme.text2).width('100%')
          Text('· 关联系统故障（ESP/EPS）时功能不可用')
            .fontSize(Theme.fsTag).fontColor(Theme.text2).width('100%')
        }
        .width('100%')
        .padding(10)
        .backgroundColor(Theme.fill)
        .borderRadius(10)
      }
    }
    .width('94%')
    .padding(Theme.sp4)
    .backgroundColor(Theme.card)
    .borderRadius(Theme.rCard)
  }
}
