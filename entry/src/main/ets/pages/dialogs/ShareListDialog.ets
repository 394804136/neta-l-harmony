import { Theme } from '../../core/Theme';

/** 一条分享记录（本地保存，用于「已分享的人」列表） */
export interface ShareRec {
  phone: string;
  nick: string;
  keyID: string;
  startTime: number;
  endTime: number;
  ts: number;
}

/**
 * 已分享的人（列表弹窗）
 *
 * 【2026-10-29 21:3x 重做版面】每人一张卡：头像 + 昵称/手机 + 有效期胶囊 + 「改期限」；
 * 展开后是胶囊样式的「天数 + 保存 / 永久 / 撤回」。空列表给专门的空状态。
 * 回调不变：onChange(phone, days, forever) / onWithdraw(phone)。
 */
@CustomDialog
export struct ShareListDialog {
  /** 深色模式版本号：Theme.setDark 时更新，本弹窗随之重渲染 */
  @StorageProp('darkRev') darkRev: number = 0;
  controller: CustomDialogController;
  recs: ShareRec[] = [];
  onChange: (phone: string, days: number, forever: boolean) => void = () => {};
  onWithdraw: (phone: string) => void = () => {};
  @State editPhone: string = '';
  @State days: string = '365';

  /** 剩余天数：永久返回 -1，已过期返回 0 */
  private leftDays(end: number): number {
    if (end >= 3000000000) {
      return -1;
    }
    const sec = end - Math.floor(Date.now() / 1000);
    if (sec <= 0) {
      return 0;
    }
    return Math.ceil(sec / 86400);
  }

  /** 到期日文案 */
  private untilText(end: number): string {
    if (end >= 3000000000) {
      return '永久有效';
    }
    const d = new Date(end * 1000);
    return d.getFullYear() + '-' + ('0' + (d.getMonth() + 1)).slice(-2) + '-'
      + ('0' + d.getDate()).slice(-2) + ' 到期';
  }

  /** 状态胶囊：永久 / 剩 N 天 / 已过期 */
  @Builder
  statusPill(end: number) {
    Text(this.leftDays(end) < 0 ? '永久' : (this.leftDays(end) === 0 ? '已过期' : '剩 ' + this.leftDays(end) + ' 天'))
      .fontSize(Theme.fsTag)
      .fontColor(this.leftDays(end) < 0 ? Theme.ok : (this.leftDays(end) === 0 ? Theme.danger : Theme.brand))
      .backgroundColor(this.leftDays(end) < 0 ? '#E8F7F0'
        : (this.leftDays(end) === 0 ? Theme.dangerBg : Theme.brandLight))
      .borderRadius(Theme.rPill)
      .padding({ left: 8, right: 8, top: 2, bottom: 2 })
  }

  /** 头像：昵称首字，没昵称就用手机号后两位 */
  @Builder
  avatar(r: ShareRec) {
    Text(r.nick.length > 0 ? r.nick.substring(0, 1) : r.phone.substring(r.phone.length - 2))
      .fontSize(Theme.fsBody)
      .fontWeight(FontWeight.Medium)
      .fontColor(Theme.brand)
      .width(36)
      .height(36)
      .textAlign(TextAlign.Center)
      .backgroundColor(Theme.brandLight)
      .borderRadius(18)
  }

  build() {
    Column() {
      // 深色模式实时切换锚点：切主题时本弹窗随之重渲染
      Text('').width(0).height(0).opacity(this.darkRev >= 0 ? 0 : 0)
      // ── 头部 ──
      Row({ space: 8 }) {
        Text('已分享的人')
        .fontSize(20)
        .fontWeight(FontWeight.Medium)
        .fontColor(Theme.text1)
        Text(String(this.recs.length))
          .fontSize(Theme.fsTag)
          .fontColor(Theme.text3)
          .backgroundColor(Theme.fill)
          .borderRadius(Theme.rPill)
          .padding({ left: 8, right: 8, top: 2, bottom: 2 })
        Blank()
        Text('关闭')
          .fontSize(Theme.fsSub)
          .fontColor(Theme.text3)
          .padding(6)
          .hoverEffect(HoverEffect.Auto).onClick(() => { this.controller.close(); })
      }
      .width('100%')

      if (this.recs.length === 0) {
        // ── 空状态 ──
        Column({ space: 8 }) {
          Text('👥')
            .fontSize(26)
            .width(56)
            .height(56)
            .textAlign(TextAlign.Center)
            .backgroundColor(Theme.fill)
            .borderRadius(28)
          Text('还没有分享给任何人')
            .fontSize(Theme.fsBody)
            .fontColor(Theme.text2)
          Text('分享后对方的登录号会自动出现在这里')
            .fontSize(Theme.fsSub)
            .fontColor(Theme.text3)
        }
        .width('100%')
        .padding({ top: 28, bottom: 28 })
        .alignItems(HorizontalAlign.Center)
      } else {
        Column({ space: 10 }) {
          ForEach(this.recs, (r: ShareRec) => {
            Column({ space: 10 }) {
              Row({ space: 10 }) {
                this.avatar(r)
                Column({ space: 4 }) {
                  Row({ space: 6 }) {
                    Text(r.nick.length > 0 ? r.nick : '未命名')
                      .fontSize(Theme.fsBody)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(Theme.text1)
                    this.statusPill(r.endTime)
                  }
                  .width('100%')
                  Text(r.phone + (r.keyID.length > 8 ? ' · 钥匙 ' + r.keyID.substring(0, 8) : ''))
                    .fontSize(Theme.fsTag)
                    .fontColor(Theme.text3)
                    .width('100%')
                  Text(this.untilText(r.endTime))
                    .fontSize(Theme.fsTag)
                    .fontColor(Theme.text3)
                    .width('100%')
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Text(this.editPhone === r.phone ? '收起' : '改期限')
                  .fontSize(Theme.fsSub)
                  .fontColor(Theme.brand)
                  .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                  .backgroundColor(Theme.brandLight)
                  .borderRadius(Theme.rPill)
                  .hoverEffect(HoverEffect.Auto).onClick(() => {
                    this.editPhone = this.editPhone === r.phone ? '' : r.phone;
                    const left = this.leftDays(r.endTime);
                    this.days = left > 0 ? String(left) : '365';
                  })
              }
              .width('100%')

              if (this.editPhone === r.phone) {
                Row({ space: 8 }) {
                  TextInput({ placeholder: '天数', text: this.days })
                    .layoutWeight(1)
                    .height(38)
                    .fontSize(Theme.fsSub)
                    .type(InputType.Number)
                    .backgroundColor(Theme.card)
                    .borderRadius(Theme.rPill)
                    .padding({ left: 14, right: 14 })
                    .onChange((v: string) => { this.days = v; })
                  Text('保存')
                    .fontSize(Theme.fsSub)
                    .fontColor(Theme.textOnBrand)
                    .backgroundColor(Theme.brand)
                    .borderRadius(Theme.rPill)
                    .padding({ left: 14, right: 14, top: 8, bottom: 8 })
                    .hoverEffect(HoverEffect.Auto).onClick(() => {
                      const d = Number(this.days);
                      const ph = this.editPhone;
                      this.editPhone = '';
                      this.controller.close();
                      this.onChange(ph, isFinite(d) && d > 0 ? d : 365, false);
                    })
                  Text('永久')
                    .fontSize(Theme.fsSub)
                    .fontColor(Theme.textOnBrand)
                    .backgroundColor(Theme.ok)
                    .borderRadius(Theme.rPill)
                    .padding({ left: 14, right: 14, top: 8, bottom: 8 })
                    .hoverEffect(HoverEffect.Auto).onClick(() => {
                      const ph = this.editPhone;
                      this.editPhone = '';
                      this.controller.close();
                      this.onChange(ph, 0, true);
                    })
                  Text('撤回')
                    .fontSize(Theme.fsSub)
                    .fontColor(Theme.danger)
                    .backgroundColor(Theme.dangerBg)
                    .borderRadius(Theme.rPill)
                    .padding({ left: 14, right: 14, top: 8, bottom: 8 })
                    .hoverEffect(HoverEffect.Auto).onClick(() => {
                      const ph = this.editPhone;
                      this.editPhone = '';
                      this.controller.close();
                      this.onWithdraw(ph);
                    })
                }
                .width('100%')
              }
            }
            .width('100%')
            .padding(Theme.sp3)
            .backgroundColor(Theme.fill)
            .borderRadius(Theme.rCard)
            .alignItems(HorizontalAlign.Start)
          }, (r: ShareRec, i: number) => r.phone + '_' + i)
        }
        .width('100%')
        .margin({ top: 12 })
      }

      Text('改期限会立刻生效；撤回后对方将无法再用这把钥匙开锁')
        .fontSize(Theme.fsTag)
        .fontColor(Theme.text3)
        .width('100%')
        .margin({ top: 14 })
    }
    .width('100%')
    .padding(22)
    .backgroundColor(Theme.card)
    .borderRadius(Theme.rPage)
    .alignItems(HorizontalAlign.Start)
  }
}
