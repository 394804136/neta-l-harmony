/**
 * 两态车身部件图标（StateIcon）
 *
 * 【2026-10-31 14:1x 用户要求"都做"③】车锁 / 车门 / 后备箱 / 车窗 / 天窗 / 空调
 * 都做成"开=张开高亮、关=合上变暗"的两态，并且状态切换时有过场动画。
 *
 * 状态值约定（调用方负责提供真实状态，这里不做业务判断）：
 *   state = 0  → 关（图标用 iconOff，压暗）
 *   state = 1  → 开（图标用 iconOn，品牌色 + 呼吸光圈）
 *   state = 2  → 未知（这项车端这次没报；半透明 + 灰色，不假装知道）
 *
 * 动效：
 *   开    → 背后一圈光晕持续呼吸（scale 0.92~1.10）+ 图标轻微放大
 *   关    → 静止
 *   切换  → scale 从 0.86 弹回 1（animateTo spring），让人看得出"刚刚变了"
 */
import { Theme } from '../../core/Theme';

@Component
export struct StateIcon {
  /** 0 关 / 1 开 / 2 未知 */
  @Prop @Watch('onStateChanged') state: number = 2;
  /** 关态图标 */
  iconOff: Resource = $r('app.media.ve_ic_full_lock_closed');
  /** 开态图标 */
  iconOn: Resource = $r('app.media.ve_ic_full_lock_opened');
  /** 名称 */
  label: string = '';
  /** 右侧小字（开/关/未上报） */
  sub: string = '';
  /** 图标尺寸 */
  @Prop iconSize: number = 34;
  /** 单个格子的宽度（车况页 5 个图标并排时收窄到 60） */
  @Prop cellW: number = 72;
  /** 品牌色（开态高亮用） */
  accent: string = '#0A3FD0';   // 【2026-11-01】激活色加深（原来 #3D6BF5 太淡）

  @State haloScale: number = 1;
  @State haloOpacity: number = 0;
  @State iconScale: number = 1;
  private running: boolean = false;

  aboutToAppear(): void {
    if (this.state === 1) {
      this.startHalo();
    }
  }

  onStateChanged(): void {
    // 切换时的"弹一下"，让人看见变化
    animateTo({ duration: 220, curve: Curve.Friction }, () => {
      this.iconScale = 0.86;
    });
    animateTo({ duration: 320, delay: 220, curve: Curve.Friction }, () => {
      this.iconScale = 1;
    });
    if (this.state === 1 && !this.running) {
      this.startHalo();
    } else if (this.state !== 1) {
      this.running = false;
      this.haloOpacity = 0;
      this.haloScale = 1;
    }
  }

  private startHalo(): void {
    if (this.running) {
      return;
    }
    this.running = true;
    this.haloOpacity = 0.75;
    animateTo({ duration: 1500, curve: Curve.EaseInOut, iterations: -1, playMode: PlayMode.Alternate }, () => {
      this.haloScale = 1.1;
      this.haloOpacity = 0.28;
    });
  }

  private subText(): string {
    if (this.sub.length > 0) {
      return this.sub;
    }
    if (this.state === 1) {
      return '开';
    }
    if (this.state === 0) {
      return '关';
    }
    return '未上报';
  }

  private iconRes(): Resource {
    return this.state === 1 ? this.iconOn : this.iconOff;
  }

  build() {
    Column({ space: 5 }) {
      Stack({ alignContent: Alignment.Center }) {
        // 呼吸光晕（只在"开"时出现）
        if (this.state === 1) {
          Row()
            .width(this.iconSize + 16)
            .height(this.iconSize + 16)
            .borderRadius((this.iconSize + 16) / 2)
            .backgroundColor(this.accent)
            .opacity(this.haloOpacity)
            .scale({ x: this.haloScale, y: this.haloScale })
        }
        Image(this.iconRes())
          .width(this.iconSize)
          .height(this.iconSize)
          .objectFit(ImageFit.Contain)
          .scale({ x: this.iconScale, y: this.iconScale })
          .opacity(this.state === 2 ? 0.35 : 1)
      }
      .width(this.iconSize + 18)
      .height(this.iconSize + 18)

      Text(this.label)
        .fontSize(11)
        .fontColor(Theme.text3)
        .maxLines(1)
      Text(this.subText())
        .fontSize(11)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.state === 1 ? this.accent : (this.state === 0 ? Theme.text2 : Theme.text3))
        .maxLines(1)
    }
    .width(this.cellW)
    .alignItems(HorizontalAlign.Center)
  }
}
