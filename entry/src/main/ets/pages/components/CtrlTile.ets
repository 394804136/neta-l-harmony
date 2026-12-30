import { Theme } from '../../core/Theme';

/**
 * 首页「远程车控」快捷磁贴：图标 + 动作名 + 状态小字。
 *
 * 图标名走字符串、组件内映射成系统 Symbol，避免 @Prop 直接传 Resource。
 * 用 @Prop 而不是 @Builder 参数：锁态/充电态/尾门态会变，@Builder 按值传参不会刷新。
 */
@Component
export struct CtrlTile {
  @Prop icon: string = 'car';
  @Prop title: string = '';
  @Prop sub: string = '';
  @Prop active: boolean = false;
  /** 正在等车端确认：图标换转圈，点击不响应 */
  @Prop pending: boolean = false;
  onTap: () => void = () => {};

  private iconRes(): Resource {
    if (this.icon === 'lock') {
      return $r('sys.symbol.lock');
    }
    if (this.icon === 'lock_open') {
      return $r('sys.symbol.lock_open');
    }
    if (this.icon === 'power') {
      return $r('sys.symbol.power_key');
    }
    if (this.icon === 'bolt') {
      return $r('sys.symbol.bolt');
    }
    if (this.icon === 'trunk_open') {
      return $r('sys.symbol.car_side_rear_open_1');
    }
    if (this.icon === 'trunk') {
      return $r('sys.symbol.car_side_rear');
    }
    return $r('sys.symbol.car');
  }

  build() {
    Column({ space: 4 }) {
      if (this.pending) {
        LoadingProgress()
          .width(22)
          .height(22)
          .color(Theme.brand)
      } else {
        SymbolGlyph(this.iconRes())
          .fontSize(22)
          .fontColor([this.active ? Theme.brand : Theme.text1])
      }
      Text(this.title)
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor(Theme.text1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .textAlign(TextAlign.Center)
      Text(this.sub)
        .fontSize(10)
        .fontColor(this.active ? Theme.ok : Theme.text3)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .textAlign(TextAlign.Center)
    }
    .layoutWeight(1)
    .padding({ left: 3, right: 3, top: 12, bottom: 10 })
    .backgroundColor(Theme.card2)
    .borderRadius(14)
    .opacity(this.pending ? 0.85 : 1)
    .hoverEffect(HoverEffect.Auto)
    .onClick(() => {
      if (!this.pending) {
        this.onTap();
      }
    })
  }
}
