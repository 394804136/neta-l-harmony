import { Theme } from '../../core/Theme';

/**
 * 恢复账号备份（口令确认弹窗）
 *
 * 【2026-10-29 21:3x 重做版面】图标头 + 账号/备份信息卡 + 带「显示」切换的口令框 + 主次按钮。
 * 用户要求保持：换号后不静默恢复，必须输一次口令。回调不变：onOk(pass)。
 */
@CustomDialog
export struct BkPassDialog {
  /** 深色模式版本号：Theme.setDark 时更新，本弹窗随之重渲染 */
  @StorageProp('darkRev') darkRev: number = 0;
  controller: CustomDialogController;
  account: string = '';
  bkName: string = '';
  hasCache: boolean = false;
  onOk: (pass: string) => void = () => {};
  @State pass: string = '';
  @State showPass: boolean = false;

  @Builder
  infoRow(k: string, v: string, mono: boolean) {
    Row({ space: 10 }) {
      Text(k)
        .fontSize(Theme.fsSub)
        .fontColor(Theme.text3)
        .width(52)
      Text(v)
        .fontSize(Theme.fsBody)
        .fontColor(Theme.text1)
        .fontWeight(mono ? FontWeight.Medium : FontWeight.Normal)
        .layoutWeight(1)
        .textAlign(TextAlign.End)
    }
    .width('100%')
    .padding({ top: 7, bottom: 7 })
  }

  build() {
    Column() {
      // 深色模式实时切换锚点：切主题时本弹窗随之重渲染
      Text('').width(0).height(0).opacity(this.darkRev >= 0 ? 0 : 0)
      // ── 头部 ──
      Row({ space: 12 }) {
        Text('🔐')
          .fontSize(18)
          .width(40)
          .height(40)
          .textAlign(TextAlign.Center)
          .backgroundColor(Theme.brandLight)
          .borderRadius(Theme.rPill)
        Column({ space: 3 }) {
          Text('恢复账号备份')
          .fontSize(20)
          .fontWeight(FontWeight.Medium)
          .fontColor(Theme.text1)
          Text(this.hasCache ? '本机已缓存口令，输入同一个以确认' : '输入备份时设置的口令')
            .fontSize(Theme.fsSub)
            .fontColor(Theme.text3)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .width('100%')

      // ── 账号 / 备份 ──
      Column() {
        this.infoRow('账号', this.account, true)
        Divider().color(Theme.line).strokeWidth(1)
        this.infoRow('备份', this.bkName, false)
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 4, bottom: 4 })
      .backgroundColor(Theme.fill)
      .borderRadius(14)
      .margin({ top: 16 })

      // ── 口令 ──
      Text('备份口令')
        .fontSize(Theme.fsSub)
        .fontColor(Theme.text3)
        .width('100%')
        .margin({ top: 16, bottom: 6 })

      Row({ space: 8 }) {
        TextInput({ placeholder: '至少 6 位', text: this.pass })
          .layoutWeight(1)
          .height(48)
          .fontSize(Theme.fsBody)
          .type(this.showPass ? InputType.Normal : InputType.Password)
          .backgroundColor(Theme.fill)
          .borderRadius(Theme.rBox)
          .padding({ left: 14, right: 14 })
          .onChange((v: string) => { this.pass = v; })
        Text(this.showPass ? '隐藏' : '显示')
          .fontSize(Theme.fsSub)
          .fontColor(Theme.brand)
          .padding({ left: 10, right: 10, top: 8, bottom: 8 })
          .hoverEffect(HoverEffect.Auto).onClick(() => { this.showPass = !this.showPass; })
      }
      .width('100%')

      Text(this.hasCache
        ? '口令只在本机参与解密，服务端存的是密文；输错则不会恢复'
        : '口令丢了谁也解不开，确认后再继续')
        .fontSize(Theme.fsTag)
        .fontColor(Theme.text3)
        .width('100%')
        .margin({ top: 8 })

      // ── 按钮 ──
      Row({ space: 12 }) {
        Button('取消')
          .layoutWeight(1)
          .height(48)
          .fontSize(Theme.fsSection)
          .fontColor(Theme.text1)
          .backgroundColor(Theme.fill)
          .borderRadius(Theme.rPill)
          .hoverEffect(HoverEffect.Auto).onClick(() => { this.controller.close(); })
        Button('恢复')
          .layoutWeight(1)
          .height(48)
          .fontSize(Theme.fsSection)
          .fontColor(Theme.textOnBrand)
          .backgroundColor(this.pass.length >= 6 ? Theme.brand : '#9BB6EE')
          .borderRadius(Theme.rPill)
          .enabled(this.pass.length >= 6)
          .hoverEffect(HoverEffect.Auto).onClick(() => {
            const v = this.pass;
            this.controller.close();
            this.onOk(v);
          })
      }
      .width('100%')
      .margin({ top: 22 })
    }
    .width('100%')
    .padding(22)
    .backgroundColor(Theme.card)
    .borderRadius(Theme.rPage)
    .alignItems(HorizontalAlign.Start)
  }
}
