/**
 * 会动的图标（AnimIcon）
 *
 * 【2026-10-31 14:0x 用户要求】"把车况所有图标都重做成动图，能够根据蓝牙或云端的
 * 真实情况实时反馈到图标上"。所以图标不再是一张静态图，而是绑定真实状态做动效：
 *
 *   spin   旋转  —— 车速 > 0（轮子在转）、充电中（能量在流）
 *   pulse  呼吸  —— 活跃/工作中（充电、空调开、解锁）
 *   blink  闪烁  —— 异常告警（低电量、胎压偏低）
 *   flow   上下浮动 —— 电量/续航这类"量"的变化
 *   none   不动  —— 静止状态（关闭、无数据）
 *
 * 状态来源：蓝牙车况（VeStatus.parseVehicleStatus）优先，云端车况兜底 —— 由调用方决定，
 * 这里只负责"状态值 → 动效"，不含任何业务判断。
 */
@Component
export struct AnimIcon {
  /** 图标资源 */
  icon: Resource = $r('app.media.ve_ic_battery');
  /** 动效类型：spin / pulse / blink / flow / none */
  mode: string = 'none';
  /** 是否正在活动（由真实状态驱动）。@Watch 必须挂在声明上，不能写成独立方法 */
  @Prop @Watch('onActiveChanged') active: boolean = false;
  /** 图标尺寸 */
  @Prop iconSize: number = 26;
  /** 附加颜色滤镜（可选，用来在告警时压成红色） */

  /** 动画进度：0 → 1 循环 */
  @State phase: number = 0;
  /** 只在需要时启动循环，避免静止图标也占渲染 */
  private running: boolean = false;

  aboutToAppear(): void {
    if (this.active) {
      this.run();
    }
  }

  /** active 变化时启停动画（例如车速从 0 变成 30，图标就该转起来） */
  onActiveChanged(): void {
    if (this.active && !this.running) {
      this.run();
    } else if (!this.active && this.running) {
      this.running = false;
      this.phase = 0;
    }
  }

  private duration(): number {
    if (this.mode === 'spin') {
      return 1500;
    }
    if (this.mode === 'blink') {
      return 700;
    }
    if (this.mode === 'flow') {
      return 1800;
    }
    return 1400;   // pulse
  }

  private run(): void {
    if (this.mode === 'none') {
      return;
    }
    this.running = true;
    animateTo({
      duration: this.duration(),
      curve: Curve.EaseInOut,
      iterations: -1,
      playMode: PlayMode.Alternate
    }, () => {
      this.phase = 1;
    });
  }

  private iconOpacity(): number {
    if (!this.active) {
      return 1;
    }
    if (this.mode === 'blink') {
      return this.phase > 0.5 ? 1 : 0.25;
    }
    if (this.mode === 'pulse') {
      return this.phase > 0.5 ? 1 : 0.55;
    }
    return 1;
  }

  private iconScale(): ScaleOptions {
    if (this.active && this.mode === 'pulse') {
      const k = 1 + 0.12 * this.phase;
      return { x: k, y: k } as ScaleOptions;
    }
    if (this.active && this.mode === 'blink') {
      const k = 1 + 0.08 * this.phase;
      return { x: k, y: k } as ScaleOptions;
    }
    return { x: 1, y: 1 } as ScaleOptions;
  }

  private iconRotate(): RotateOptions {
    if (this.active && this.mode === 'spin') {
      return { angle: 360 * this.phase } as RotateOptions;
    }
    return { angle: 0 } as RotateOptions;
  }

  private iconShift(): number {
    if (this.active && this.mode === 'flow') {
      return -2 * this.phase;
    }
    return 0;
  }

  build() {
    Image(this.icon)
      .width(this.iconSize)
      .height(this.iconSize)
      .objectFit(ImageFit.Contain)
      .opacity(this.iconOpacity())
      .scale(this.iconScale())
      .rotate(this.iconRotate())
      .translate({ y: this.iconShift() })
  }
}

/**
 * 告警闪烁点：胎压偏低这类"没有专属图标"的项，用一个小圆点闪。
 * show=true 才动，false 时完全不出现（不占位）。
 */
@Component
export struct BlinkDot {
  @Prop @Watch('onShowChanged') show: boolean = false;
  @Prop color: string = '#E5484D';
  @Prop dotSize: number = 7;
  @State ph: number = 0;
  private running: boolean = false;

  aboutToAppear(): void {
    if (this.show) {
      this.run();
    }
  }

  onShowChanged(): void {
    if (this.show && !this.running) {
      this.run();
    } else if (!this.show) {
      this.running = false;
      this.ph = 0;
    }
  }

  private run(): void {
    this.running = true;
    animateTo({ duration: 700, curve: Curve.EaseInOut, iterations: -1, playMode: PlayMode.Alternate }, () => {
      this.ph = 1;
    });
  }

  build() {
    if (this.show) {
      Row()
        .width(this.dotSize)
        .height(this.dotSize)
        .borderRadius(this.dotSize / 2)
        .backgroundColor(this.color)
        .opacity(this.ph > 0.5 ? 1 : 0.15)
    }
  }
}
