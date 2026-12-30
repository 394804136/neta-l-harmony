import { Theme } from '../../core/Theme';

/** 首页「座舱」状态块：上面小标题、下面状态值。 */
@Component
export struct CabinTile {
  @Prop label: string = '';
  @Prop value: string = '';
  @Prop active: boolean = false;
  /** 正在等车端确认：状态值换成转圈「等待中…」，点击不响应 */
  @Prop pending: boolean = false;
  onTap: () => void = () => {};

  build() {
    Column({ space: 3 }) {
      Text(this.label)
        .fontSize(Theme.fsSub)
        .fontColor(Theme.text3)
        .maxLines(1)
      if (this.pending) {
        Row({ space: 5 }) {
          LoadingProgress()
            .width(14)
            .height(14)
            .color(Theme.brand)
          Text('等待中…')
            .fontSize(15)
            .fontColor(Theme.text3)
            .maxLines(1)
        }
      } else {
        Text(this.value)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.active ? Theme.ok : Theme.text1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .backgroundColor(Theme.card2)
    .borderRadius(14)
    .hoverEffect(HoverEffect.Auto)
    .onClick(() => {
      if (!this.pending) {
        this.onTap();
      }
    })
  }
}
