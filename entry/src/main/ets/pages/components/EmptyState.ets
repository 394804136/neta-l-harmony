import { Theme } from '../../core/Theme';

/**
 * 统一空状态（2026-11-22）
 *
 * 参考 HoKit 的 EmptyState：图标 + 主文案 + 副文案 + 可选按钮。
 * 之前行程/充电历史里是一行灰字塞在卡片中间，看着像"页面坏了"。
 *
 * 用法：
 *   EmptyState({ icon: $r('sys.symbol.car_side'), title: '这段时间没有行程记录',
 *                desc: '开一段路回来就有了' })
 */
@Component
export struct EmptyState {
  icon: Resource = $r('sys.symbol.questionmark_circle');
  title: string = '暂无数据';
  desc: string = '';
  /** 可选按钮文案（空则不显示） */
  actionText: string = '';
  onAction: () => void = () => {};

  build() {
    Column({ space: Theme.sp2 }) {
      Column() {
        SymbolGlyph(this.icon)
          .fontSize(30)
          .fontColor([Theme.text3])
      }
      .width(64)
      .height(64)
      .justifyContent(FlexAlign.Center)
      .backgroundColor(Theme.card2)
      .borderRadius(Theme.rPage)

      Text(this.title)
        .fontSize(Theme.fsBody)
        .fontColor(Theme.text2)
        .textAlign(TextAlign.Center)

      if (this.desc.length > 0) {
        Text(this.desc)
          .fontSize(Theme.fsSub)
          .fontColor(Theme.text3)
          .textAlign(TextAlign.Center)
      }

      if (this.actionText.length > 0) {
        Text(this.actionText)
          .fontSize(Theme.fsSub)
          .fontColor(Theme.brand)
          .padding({ left: Theme.sp4, right: Theme.sp4, top: 7, bottom: 7 })
          .backgroundColor(Theme.brandLight)
          .borderRadius(Theme.rPill)
          .margin({ top: Theme.sp1 })
          .hoverEffect(HoverEffect.Auto)
          .onClick(() => {
            this.onAction();
          })
      }
    }
    .width('100%')
    .padding({ top: Theme.sp8, bottom: Theme.sp8 })
    .alignItems(HorizontalAlign.Center)
    .justifyContent(FlexAlign.Center)
  }
}
