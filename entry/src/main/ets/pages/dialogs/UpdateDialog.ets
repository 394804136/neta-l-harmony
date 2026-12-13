import { Theme } from '../../core/Theme';

/**
 * 新版本提示弹窗（居中）：版本号 + 更新内容 + 「立即更新」
 * 打开 App 到主页时自动检查，发现新版本就弹这个。
 */
@CustomDialog
export struct UpdateDialog {
  /** 深色模式版本号：Theme.setDark 时更新，本弹窗随之重渲染 */
  @StorageProp('darkRev') darkRev: number = 0;
  controller: CustomDialogController;
  version: string = '';
  meta: string = '';
  notes: string[] = [];
  /** true = 已是最新版本，只看更新内容，没有「立即更新」 */
  isLatest: boolean = false;
  onInstall: () => void = () => {};

  build() {
    Column({ space: 16 }) {
      // 深色模式实时切换锚点：切主题时本弹窗随之重渲染
      Text('').width(0).height(0).opacity(this.darkRev >= 0 ? 0 : 0)
      Column({ space: 4 }) {
        Text(this.isLatest ? '已是最新版本' : '发现新版本')
          .fontSize(Theme.fsSub)
          .fontColor(Theme.text3)
        Text(this.version)
          .fontSize(26)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.text1)
        Text(this.meta)
          .fontSize(Theme.fsTag)
          .fontColor(Theme.text3)
      }
      .alignItems(HorizontalAlign.Center)
      .width('100%')

      if (this.notes.length > 0) {
        Column({ space: 7 }) {
          Text(this.isLatest ? '本版本更新了什么' : '本次更新')
            .fontSize(Theme.fsSub)
            .fontWeight(FontWeight.Medium)
            .fontColor(Theme.text1)
            .width('100%')
          ForEach(this.notes, (n: string) => {
            Row({ space: 6 }) {
              Text('·')
                .fontSize(Theme.fsSub)
                .fontColor(Theme.brand)
              Text(n)
                .fontSize(Theme.fsSub)
                .fontColor(Theme.text2)
                .layoutWeight(1)
            }
            .width('100%')
            .alignItems(VerticalAlign.Top)
          }, (n: string, i: number) => i + '_' + n)
        }
        .width('100%')
        .padding(14)
        .backgroundColor(Theme.fill)
        .borderRadius(14)
        .alignItems(HorizontalAlign.Start)
      }

      Row({ space: 10 }) {
        if (this.isLatest) {
          Button('知道了')
            .layoutWeight(1)
            .height(46)
            .fontSize(Theme.fsBody)
            .fontColor(Color.White)
            .backgroundColor(Theme.brand)
            .borderRadius(Theme.rPill)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.controller.close(); })
        } else {
        Button('稍后')
          .layoutWeight(1)
          .height(46)
          .fontSize(Theme.fsBody)
          .fontColor(Theme.text2)
          .backgroundColor(Theme.fill)
          .borderRadius(Theme.rPill)
          .hoverEffect(HoverEffect.Auto).onClick(() => { this.controller.close(); })

        Button('立即更新')
          .layoutWeight(1)
          .height(46)
          .fontSize(Theme.fsBody)
          .fontColor(Color.White)
          .backgroundColor(Theme.brand)
          .borderRadius(Theme.rPill)
          .hoverEffect(HoverEffect.Auto).onClick(() => {
            this.controller.close();
            this.onInstall();
          })
        }
      }
      .width('100%')
    }
    .width('88%')
    .padding(22)
    .backgroundColor(Theme.card)
    .borderRadius(Theme.rPage)
  }
}
