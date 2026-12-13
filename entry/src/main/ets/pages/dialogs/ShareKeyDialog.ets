import { Theme } from '../../core/Theme';

/**
 * 分享车钥匙弹窗
 *
 * 【2026-10-29 21:3x 重做版面】按鸿蒙规范重排：
 *   图标 + 标题 + 一句说明 → 车辆信息条 → 三个带标签的字段（期限改成胶囊快选）→ 底部主次按钮。
 *   功能与回调完全不变：onOk(phone, days, nick)。
 */
@CustomDialog
export struct ShareKeyDialog {
  /** 深色模式版本号：Theme.setDark 时更新，本弹窗随之重渲染 */
  @StorageProp('darkRev') darkRev: number = 0;
  controller: CustomDialogController;
  vin: string = '';
  onOk: (phone: string, days: number, nick: string) => void = () => {};
  @State phone: string = '';
  @State days: string = '365';
  @State nick: string = '';

  /** 期限快选：点一下就填进 days */
  @Builder
  dayChip(label: string, value: string) {
    Text(label)
      .fontSize(Theme.fsSub)
      .fontColor(this.days === value ? '#FFFFFF' : Theme.text2)
      .backgroundColor(this.days === value ? Theme.brand : Theme.fill)
      .borderRadius(Theme.rPill)
      .padding({ left: 14, right: 14, top: 7, bottom: 7 })
      .hoverEffect(HoverEffect.Auto).onClick(() => { this.days = value; })
  }

  /** 字段标签 */
  @Builder
  fieldLabel(t: string) {
    Text(t)
      .fontSize(Theme.fsSub)
      .fontColor(Theme.text3)
      .width('100%')
      .margin({ top: 16, bottom: 6 })
  }

  build() {
    Column() {
      // 深色模式实时切换锚点：切主题时本弹窗随之重渲染
      Text('').width(0).height(0).opacity(this.darkRev >= 0 ? 0 : 0)
      // ── 头部 ──
      Row({ space: 12 }) {
        Text('🔑')
          .fontSize(18)
          .width(40)
          .height(40)
          .textAlign(TextAlign.Center)
          .backgroundColor(Theme.brandLight)
          .borderRadius(Theme.rPill)
        Column({ space: 3 }) {
          Text('分享车钥匙')
          .fontSize(20)
          .fontWeight(FontWeight.Medium)
          .fontColor(Theme.text1)
          Text('对方用该手机号登录后，点「刷新钥匙」即可使用')
            .fontSize(Theme.fsSub)
            .fontColor(Theme.text3)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .width('100%')

      // ── 车辆信息 ──
      Row({ space: 8 }) {
        Text('车辆')
          .fontSize(Theme.fsSub)
          .fontColor(Theme.text3)
        Text(this.vin.length > 6 ? '…' + this.vin.substring(this.vin.length - 6) : this.vin)
          .fontSize(Theme.fsSub)
          .fontColor(Theme.text1)
          .fontWeight(FontWeight.Medium)
          .layoutWeight(1)
        Text('本机账号名下')
          .fontSize(Theme.fsTag)
          .fontColor(Theme.text3)
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 10, bottom: 10 })
      .backgroundColor(Theme.fill)
      .borderRadius(Theme.rBox)
      .margin({ top: 16 })

      // ── 对方手机号 ──
      this.fieldLabel('对方手机号')
      TextInput({ placeholder: '11 位手机号', text: this.phone })
        .height(48)
        .fontSize(Theme.fsSection)
        .type(InputType.PhoneNumber)
        .maxLength(11)
        .backgroundColor(Theme.fill)
        .borderRadius(Theme.rBox)
        .padding({ left: 14, right: 14 })
        .onChange((v: string) => { this.phone = v; })

      // ── 期限 ──
      this.fieldLabel('授权期限')
      Row({ space: 8 }) {
        this.dayChip('7 天', '7')
        this.dayChip('30 天', '30')
        this.dayChip('半年', '180')
        this.dayChip('一年', '365')
      }
      .width('100%')

      Row({ space: 8 }) {
        TextInput({ placeholder: '自定义天数', text: this.days })
          .layoutWeight(1)
          .height(42)
          .fontSize(Theme.fsSub)
          .type(InputType.Number)
          .backgroundColor(Theme.fill)
          .borderRadius(Theme.rBox)
          .padding({ left: 14, right: 14 })
          .onChange((v: string) => { this.days = v; })
        Text('天')
          .fontSize(Theme.fsSub)
          .fontColor(Theme.text3)
      }
      .width('100%')
      .margin({ top: 8 })

      // ── 备注名 ──
      this.fieldLabel('备注名（可选）')
      TextInput({ placeholder: '如「老婆」「备用机」', text: this.nick })
        .height(48)
        .fontSize(Theme.fsBody)
        .backgroundColor(Theme.fill)
        .borderRadius(Theme.rBox)
        .padding({ left: 14, right: 14 })
        .onChange((v: string) => { this.nick = v; })

      // ── 底部按钮 ──
      Row({ space: 12 }) {
        Button('取消')
          .layoutWeight(1)
          .height(48)
          .fontSize(Theme.fsSection)
          .fontColor(Theme.text1)
          .backgroundColor(Theme.fill)
          .borderRadius(Theme.rPill)
          .hoverEffect(HoverEffect.Auto).onClick(() => { this.controller.close(); })
        Button('分享')
          .layoutWeight(1)
          .height(48)
          .fontSize(Theme.fsSection)
          .fontColor(Theme.textOnBrand)
          .backgroundColor(this.phone.length === 11 ? Theme.brand : '#9BB6EE')
          .borderRadius(Theme.rPill)
          .enabled(this.phone.length === 11)
          .hoverEffect(HoverEffect.Auto).onClick(() => {
            const d = Number(this.days);
            const p = this.phone;
            const n = this.nick;
            this.controller.close();
            this.onOk(p, isFinite(d) && d > 0 ? d : 365, n);
          })
      }
      .width('100%')
      .margin({ top: 24 })
    }
    .width('100%')
    .padding(22)
    .backgroundColor(Theme.card)
    .borderRadius(Theme.rPage)
    .alignItems(HorizontalAlign.Start)
  }
}
