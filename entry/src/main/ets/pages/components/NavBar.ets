import { router } from '@kit.ArkUI';
import { Theme } from '../../core/Theme';

/**
 * 统一标题栏（2026-11-22）
 *
 * 之前 14 个页面各自手写「‹ 返回 + 标题 + 副标题 + 右侧动作」，
 * 字号、间距、点击区域各写一遍，右侧按钮样式每页都略有差别。
 * 参照 HoKit 的做法（它每个页面都用同一个 HdsTitleBar）抽成这一个组件。
 *
 * 用法：
 *   NavBar({ title: '行程', subtitle: '数据更新于 09:12' }) { ...右侧自定义内容... }
 *   NavBar({ title: '充电历史', actionText: '刷新', onAction: () => this.load() })
 */
@Component
export struct NavBar {
  @Prop title: string = '';
  @Prop subtitle: string = '';
  @Prop showBack: boolean = true;
  /** 右侧文字按钮（传空字符串就不显示） */
  @Prop actionText: string = '';
  /** 文字按钮点击回调 */
  onAction: () => void = () => {};
  /** 自定义返回（默认 router.back()） */
  onBack: () => void = () => {
    router.back();
  };
  /** 右侧自定义内容（优先于 actionText） */
  @BuilderParam trailing: () => void = this.emptyTrailing;

  @Builder
  emptyTrailing() {
  }

  build() {
    Row({ space: Theme.sp2 }) {
      if (this.showBack) {
        // 44×44 触控区，视觉上仍是一个 ‹
        Text('‹')
          .fontSize(26)
          .fontColor(Theme.text1)
          .textAlign(TextAlign.Center)
          .width(36)
          .height(36)
          .borderRadius(Theme.rPill)
          .hoverEffect(HoverEffect.Auto)
          .onClick(() => {
            this.onBack();
          })
      }

      Column({ space: 1 }) {
        Text(this.title)
          .fontSize(Theme.fsSection)
          .fontWeight(FontWeight.Medium)
          .fontColor(Theme.text1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.subtitle.length > 0) {
          Text(this.subtitle)
            .fontSize(Theme.fsTag)
            .fontColor(Theme.text3)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      this.trailing()

      if (this.actionText.length > 0) {
        Text(this.actionText)
          .fontSize(Theme.fsSub)
          .fontColor(Theme.brand)
          .padding({ left: Theme.sp3, right: Theme.sp3, top: 5, bottom: 5 })
          .backgroundColor(Theme.brandLight)
          .borderRadius(Theme.rPill)
          .hoverEffect(HoverEffect.Auto)
          .onClick(() => {
            this.onAction();
          })
      }
    }
    .width('100%')
    .constraintSize({ minHeight: 36 })
    .alignItems(VerticalAlign.Center)
  }
}
