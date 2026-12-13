/**
 * 桌面服务卡片（毛玻璃，遵循 HarmonyOS Design）
 *
 * 两套布局，按卡片自己的尺寸切换（dim 由 App/扩展从系统查到的 FormDimension 传进来）：
 *   窄卡（2*2）：标题 + 状态 + 电量/油量 + 底部两个按钮
 *   宽卡（2*4/4*4/6*4）：左边信息、右边按钮，并补上「总续航」「上次刷新时间」，
 *     不再让大卡片左半边有字、右半边一大片空
 *
 * 两块可点区域：
 *   ① 信息区 → router 拉起 App
 *   ② 图标按钮 → postCardAction 'message'，直接交给
 *      NetaFormAbility.onFormEvent 执行云端下发，**不用打开 App**
 */
@Entry
@Component
struct Card1 {
  @LocalStorageProp('title') title: string = '哪吒 L';
  @LocalStorageProp('status') status: string = '走近自动解锁';
  @LocalStorageProp('ok') ok: string = '0';
  @LocalStorageProp('lockOn') lockOn: string = '0';
  @LocalStorageProp('trunkOn') trunkOn: string = '0';
  @LocalStorageProp('soc') soc: string = '';
  @LocalStorageProp('range') range: string = '';
  @LocalStorageProp('fuel') fuel: string = '';
  @LocalStorageProp('evRange') evRange: string = '';
  @LocalStorageProp('oilRange') oilRange: string = '';
  @LocalStorageProp('link') link: string = 'off';
  /** 充电中才有值（形如「78% · 2.7kW」）；空串 = 不显示充电条 */
  @LocalStorageProp('chg') chg: string = '';
  /** 卡片尺寸：'2*2' / '2*4' / '4*4' / '6*4' …（空串=还没拿到，按窄卡画） */
  @LocalStorageProp('dim') dim: string = '';
  /** 上次刷新时间 HH:MM */
  @LocalStorageProp('upd') upd: string = '';

  /**
   * 窄卡只有一行宽：状态里省掉「已连接」（绿点已经表达了连接），
   * 否则和标题挤在同一行会被截成「已连接 ...」。宽卡显示完整文案。
   */
  private statusText(big: boolean): string {
    if (big) {
      return this.status;
    }
    if (this.status.indexOf('已连接') === 0) {
      const rest = this.status.substring(3).trim();
      return rest.length > 0 ? rest : '已连接';
    }
    if (this.status.indexOf('点卡片打开') === 0) {
      return '点卡片登录';
    }
    if (this.status.indexOf('钥匙就绪') === 0) {
      return '钥匙就绪';
    }
    // 窄卡只留锁态本身（「已闭锁 · 蓝牙 -91」→「已闭锁」），圆点已经表达链路
    const cut = this.status.indexOf(' · ');
    if (cut > 0) {
      return this.status.substring(0, cut);
    }
    return this.status;
  }

  /** 宽卡（2 行 4 列及以上）：横着排 */
  private isWide(): boolean {
    return this.dim === '2*4' || this.dim === '4*4' || this.dim === '6*4';
  }

  /**
   * 按钮方块边长：按卡片尺寸给，而不是固定 58/54。
   * 2*2 卡片去掉内边距后可用宽度只有 ~130vp，两个 54 的方块 + 18 间距 = 126，再算上
   * 系统字体放大/圆角就会贴边甚至溢出。窄卡收到 46，留出余量。
   */
  private btnSize(): number {
    return this.isWide() ? 54 : 46;
  }

  /**
   * 按钮（锁 / 尾门）。
   *
   * ★【2026-10-28 19:5x】以前把 `on` 当**参数**传进来（actButton(imgOn, imgOff, this.lockOn==='1', ...)），
   * ArkUI 的 @Builder 参数是**按值传递**，值变了不会重建 UI —— 所以车已解锁、状态也推到卡片了，
   * 图标却一直停在初始态（日志里 [lock] 车端已确认 → 已解锁 都打出来了，卡片还是关锁）。
   * 现在只传常量（kind/box），状态在 builder 内部读 this.lockOn / this.trunkOn，
   * 状态变量变化会触发组件重渲染 → 图标跟着翻转。
   */
  @Builder
  actButton(kind: string, box: number) {
    Column() {
      // 图标本身固定 30：小卡/大卡同一尺寸，只有外圈方块随卡片大小变 → 两张卡看起来是一套
      // 图标用官方 App 那套（ve_ic_*，与车控页同源）：关=深色描边，开=橙色描边
      // 【2026-10-29 01:0x】夜间模式图标消失：原来用 ve_ic_* PNG，颜色烧死在图里（深色描边），
      // 深色卡片上等于看不见。改鸿蒙官方 Symbol（SymbolGlyph 自 API12 起支持卡片），
      // 颜色用官方系统色 sys.color.ohos_id_color_text_primary / _warning，系统按深浅模式自动切。
      SymbolGlyph(kind === 'lock'
        ? (this.lockOn === '1' ? $r('sys.symbol.lock_open') : $r('sys.symbol.lock'))
        : (this.trunkOn === '1' ? $r('sys.symbol.car_side_rear_open_1') : $r('sys.symbol.car_side_rear')))
        .fontSize(box * 0.44)
        .fontColor([((kind === 'lock' ? this.lockOn : this.trunkOn) === '1')
          ? $r('sys.color.ohos_id_color_warning') : $r('sys.color.ohos_id_color_text_primary')])
    }
    .width(box)
    .height(box)
    .justifyContent(FlexAlign.Center)
    .borderRadius(box * 0.29)
    // 未点亮给浅灰底（原来 15% 白压在白卡上等于没有）；点亮用橙色浅底，跟官方橙色图标同色系
    .backgroundColor(((kind === 'lock' ? this.lockOn : this.trunkOn) === '1')
      ? $r('app.color.card_btn_on_bg')
      : $r('sys.color.ohos_id_color_component_normal'))
    .onClick(() => {
      // message 动作不拉起 UI，交给 onFormEvent 处理
      postCardAction(this, {
        action: 'message',
        params: { op: kind }
      });
    })
  }

  /** 信息区（窄/宽只差字号与是否多一行总续航） */
  @Builder
  infoBlock(big: boolean) {
    Column({ space: big ? 6 : 3 }) {
      // 【2026-10-28 19:0x】状态文字（已连接 -XXdBm）挪到标题同一行，跟「哪吒L」平行：
      // 标题在左、状态紧随其后（吃掉中间空位）、圆点仍在最右。少一行，2*2 卡片宽松不少。
      Row({ space: 8 }) {
        Text(this.title)
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('sys.color.ohos_id_color_text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: '52%' })
        Text(this.statusText(big))
          .fontSize(11)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Circle()
          .width(6)
          .height(6)
          .fill(this.ok === '1' ? $r('app.color.card_dot_ble')
            : (this.ok === '2' ? $r('app.color.card_dot_cloud') : $r('app.color.card_dot_off')))
      }
      .width('100%')

      // 【2026-10-28 10:5x】电量一排、油量一排（各带自己的续航），蓝牙状态并在标题下的一行文字里
      Row({ space: 6 }) {
        // 没有数据时也占位显示「—」，用户才不会以为这块功能被删了
        if (this.soc.length === 0) {
          Text('电量 —')
            .fontSize(11).fontColor($r('sys.color.ohos_id_color_text_secondary'))
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .backgroundColor($r('sys.color.ohos_id_color_sub_background')).borderRadius(9)
        }
        if (this.soc.length > 0) {
          Text('电量 ' + this.soc + '%')
            .fontSize(11).fontColor($r('sys.color.ohos_id_color_emphasize'))
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .backgroundColor($r('app.color.card_chip_blue_bg')).borderRadius(9)
          Text(this.evRange.length > 0 ? ('纯电 ' + this.evRange + ' km') : '')
            .fontSize(10).fontColor($r('sys.color.ohos_id_color_text_secondary'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            .margin({ left: 6 })
        }
      }
      .width('100%')
      .margin({ top: big ? 2 : 4 })

      // 【2026-11-08 19:1x】充电进度条：不充电时 chg 为空串，整块不渲染（用户要求"没充电就隐藏"）
      if (this.chg.length > 0) {
        Row({ space: 6 }) {
          Text('充电中')
            .fontSize(10).fontColor($r('app.color.card_chip_blue_fg'))
            .padding({ left: 8, right: 8, top: 2, bottom: 2 })
            .backgroundColor($r('app.color.card_chip_blue_bg')).borderRadius(9)
          Text(this.chg)
            .fontSize(10).fontColor($r('sys.color.ohos_id_color_text_secondary'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            .margin({ left: 6 })
        }
        .width('100%')
        .margin({ top: 4 })
      }

      Row({ space: 6 }) {
        if (this.fuel.length === 0) {
          Text('油量 —')
            .fontSize(11).fontColor($r('sys.color.ohos_id_color_text_secondary'))
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .backgroundColor($r('sys.color.ohos_id_color_sub_background')).borderRadius(9)
        }
        if (this.fuel.length > 0) {
          Text('油量 ' + this.fuel + '%')
            .fontSize(11).fontColor($r('sys.color.ohos_id_color_warning'))
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .backgroundColor($r('app.color.card_chip_orange_bg')).borderRadius(9)
          Text(this.oilRange.length > 0 ? ('油 ' + this.oilRange + ' km') : '')
            .fontSize(10).fontColor($r('sys.color.ohos_id_color_text_secondary'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            .margin({ left: 6 })
        }
      }
      .width('100%')
      .margin({ top: 2 })

      // 宽卡多出来的横向空间用上：总续航单独一行
      if (big) {
        Row({ space: 6 }) {
          if (this.range.length > 0) {
            Text('总续航 ' + this.range + ' km')
              .fontSize(10).fontColor($r('sys.color.ohos_id_color_emphasize'))
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .backgroundColor($r('app.color.card_chip_blue_bg')).borderRadius(9)
          }
          if (this.range.length === 0) {
            Text('总续航 —')
              .fontSize(10).fontColor($r('sys.color.ohos_id_color_text_secondary'))
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .backgroundColor($r('sys.color.ohos_id_color_sub_background')).borderRadius(9)
          }
        }
        .width('100%')
        .margin({ top: 2 })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .onClick(() => {
      postCardAction(this, {
        action: 'router',
        abilityName: 'EntryAbility',
        params: { from: 'card' }
      });
    })
  }

  build() {
    Column() {
      if (this.isWide()) {
        // 宽卡（2*4）：左信息 / 竖分隔线 / 右按钮组 —— 之前按钮直接浮在右边、中间一大片空，
        // 看着像没排完版。现在用一条竖线把两块分开，按钮组和刷新时间上下居中对齐。
        Row() {
          Column() {
            this.infoBlock(true)
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)

          Divider()
            .vertical(true)
            .height('70%')
            .strokeWidth(1)
            .color($r('sys.color.ohos_id_color_component_normal'))
            .margin({ left: 12, right: 14 })

          Column({ space: 10 }) {
            Row({ space: 16 }) {
              this.actButton('lock', this.btnSize())
              this.actButton('trunk', this.btnSize())
            }
            Text(this.upd.length > 0 ? ('刷新 ' + this.upd) : ' ')
              .fontSize(9)
              .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          }
          .alignItems(HorizontalAlign.Center)
          .justifyContent(FlexAlign.Center)
        }
        .width('100%')
        .height('100%')
        .alignItems(VerticalAlign.Center)
      } else {
        // 窄卡（2*2）：方块从 62 收到 54、间距 12→18，之前贴着卡片边和彼此太挤
        Column() {
          this.infoBlock(false)

          Blank()

          Row({ space: 18 }) {
            this.actButton('lock', this.btnSize())
            this.actButton('trunk', this.btnSize())
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)

          // 2*2 卡片高度不够（padding+信息块+按钮已占满），刷新时间只在宽卡显示
        }
        .width('100%')
        .height('100%')
      }
    }
    .width('100%')
    .height('100%')
    // 窄卡收一点内边距，给按钮留呼吸空间
    .padding(12)
    // 毛玻璃：只靠系统级背景模糊（form_config 的 transparencyEnabled + enableBlurBackground）
    // + 半透明白底 + 亮边。
    // 【2026-10-28 19:2x】去掉了根容器上的 backdropBlur / backgroundBlurStyle：
    // 卡片渲染器里这两个属性会生成一层"材质"，实测疑似吞掉子组件的点击（按钮按了没反应，
    // 而信息区的 router 也一起受影响）。宁可少一层模糊，也要先保证按钮能点。
    // 官方卡片底色：sys.color 自带深浅两套，夜间自动变深，不用我们再猜颜色
    .backgroundColor($r('sys.color.ohos_id_color_sub_background'))
    // 最后一道保险：万一某个 chip 还是被系统字体放大顶出去，直接裁掉，不允许画到卡片外面
    .clip(true)
  }
}
