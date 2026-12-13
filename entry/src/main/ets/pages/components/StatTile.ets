import { Theme } from '../../core/Theme';

/**
 * 车况页的小数据卡片块：上面一行小标题，下面数值 + 单位。
 *
 * 为什么单独做成 @Component：@Builder 按值传参不会随状态刷新（ArkUI 已知行为），
 * 这些数值每 2 秒就变一次，必须走组件的 @Prop 才会跟着更新。
 */
@Component
export struct StatTile {
  @Prop label: string = '';
  @Prop value: string = '';
  @Prop unit: string = '';
  /** 这个数偏低要提醒（油量等） */
  @Prop warn: boolean = false;

  build() {
    Column({ space: 3 }) {
      Text(this.label)
        .fontSize(Theme.fsTag)
        .fontColor(Theme.text3)
        .maxLines(1)
      Row({ space: 3 }) {
        Text(this.value)
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.warn ? Theme.warnText : Theme.text1)
          .maxLines(1)
        if (this.unit.length > 0) {
          Text(this.unit)
            .fontSize(10)
            .fontColor(Theme.text3)
            .margin({ bottom: 2 })
        }
      }
      .alignItems(VerticalAlign.Bottom)
    }
    .width('48%')
    .alignItems(HorizontalAlign.Start)
    .padding({ left: Theme.sp3, right: Theme.sp3, top: 9, bottom: 9 })
    .backgroundColor(Theme.card2)
    .borderRadius(Theme.rBox)
    .margin({ bottom: Theme.sp2 })
  }
}
