import { Theme } from '../../core/Theme';

/**
 * 钥匙修复向导
 *
 * 【2026-11-15 09:3x 重写主号分支】用户指出：主号打开这个向导，看到的却是
 * 「把车分享给对方」的三步 —— 那是给**别人配钥匙**的流程，不是主号自己修钥匙。
 *
 * 实际机制（全部有现场证据）：
 *   ① 钥匙车里带着 mobilePubkey。它和本机公钥不一致 → 车端验签必然失败，
 *      这种只能「更换设备密钥」（换一对没登记过的密钥）或「还原设备密钥」。
 *   ② 主号名下已有旧车主钥匙（多半是官方 App 签的）时，服务端按「账号+VIN」判重，
 *      ownerKeyRequest 直接回 110202，签不出第二把 → 必须先「作废旧车主钥匙并重签」。
 *   ③ 以上都对、只是没激活 → 「刷新钥匙（重新签发/激活）」即可。
 *   ④ 最后一步永远是到车边实测，开自动解锁。
 *
 * 分享（给别人配钥匙）保留在底部，单独一栏，不再冒充“修复”。
 */
@CustomDialog
export struct KeyFixWizard {
  /** 深色模式版本号：Theme.setDark 时更新，本弹窗随之重渲染 */
  @StorageProp('darkRev') darkRev: number = 0;
  controller: CustomDialogController;
  role: string = 'sharee';       // 'sharee' | 'owner'
  phone: string = '';
  curFp: string = '';            // 本机公钥指纹
  keyFp: string = '';            // 钥匙里手机公钥指纹
  /** 已经撞过 110202 / 车端「钥匙 v-1」→ 提示先去作废旧车主钥匙 */
  needAbandon: boolean = false;
  onClear: () => void = () => {};
  onRotate: () => void = () => {};
  onAbandon: () => void = () => {};
  onShare: () => void = () => {};
  onShareList: () => void = () => {};
  onRefresh: () => void = () => {};
  onEnableAuto: () => void = () => {};

  private fpSame(): boolean {
    return this.curFp.length > 0 && this.keyFp.length > 0 && this.curFp === this.keyFp;
  }

  build() {
    Column({ space: 12 }) {
      // 深色模式实时切换锚点：切主题时本弹窗随之重渲染
      Text('').width(0).height(0).opacity(this.darkRev >= 0 ? 0 : 0)
      Row() {
        Text('钥匙修复向导')
        .fontSize(20)
        .fontWeight(FontWeight.Medium)
        .fontColor(Theme.text1)
        Text('关闭')
          .fontSize(Theme.fsSub).fontColor(Theme.text3)
          .hoverEffect(HoverEffect.Auto).onClick(() => { this.controller.close(); })
      }
      .width('100%')

      Text(this.role === 'owner' ? '当前身份：车主（主号）' : '当前身份：被分享号')
        .fontSize(Theme.fsTag).fontColor(Theme.text3).width('100%')

      // ── 指纹对照：钥匙公钥 vs 本机公钥 ──
      if (this.fpSame()) {
        Text('钥匙公钥 = 本机公钥（' + this.curFp + '）→ 不用换密钥，直接刷新')
          .fontSize(Theme.fsTag).fontColor(Theme.okText)
          .width('100%').padding(Theme.sp2)
          .backgroundColor(Theme.okBg).borderRadius(Theme.rChip)
      } else if (this.curFp.length > 0 && this.keyFp.length > 0) {
        Text('当前钥匙不是为这台手机签发的\n本机公钥 ' + this.curFp + '\n钥匙公钥 ' + this.keyFp
          + '\n→ 车端验签必然失败，走第 ① 步换密钥')
          .fontSize(Theme.fsTag).fontColor('#C0392B')
          .width('100%').padding(Theme.sp2)
          .backgroundColor(Theme.dangerBg).borderRadius(Theme.rChip)
      }

      if (this.role === 'owner') {
        // ══ 主号自己钥匙用不了 ══
        Text('按顺序做，能用的先不点重的：')
          .fontSize(Theme.fsSub).fontWeight(FontWeight.Medium).fontColor(Theme.text1).width('100%')

        Text('① 指纹一致就跳过；不一致点「更换设备密钥」\n'
          + '　（当前能用的钥匙会立刻失效，失败可在钥匙页点「还原设备密钥」退回）')
          .fontSize(Theme.fsTag).fontColor(Theme.text2).width('100%')

        Text('② 点「刷新钥匙（重新签发/激活）」')
          .fontSize(Theme.fsTag).fontColor(Theme.text2).width('100%')

        Text(this.needAbandon
          ? '③ 已经撞过 110202 / 车端「钥匙 v-1」→ 现在就该点「作废旧车主钥匙并重签」\n'
            + '　（会作废本账号在官方 App 里的那把旧钥匙，再用本机公钥重签一把）'
          : '③ 只有刷新时提示 110202（该账号名下已有旧车主钥匙）才点「作废旧车主钥匙并重签」')
          .fontSize(Theme.fsTag)
          .fontColor(this.needAbandon ? Theme.dangerText : Theme.text2)
          .width('100%')

        Text('④ 成功后打开自动解锁，到车边实测能否解锁（这一步必须实车验证）')
          .fontSize(Theme.fsTag).fontColor(Theme.text2).width('100%')

        Button('刷新钥匙（重新签发/激活）')
          .width('100%').height(44).fontSize(Theme.fsBody).fontWeight(FontWeight.Medium)
          .fontColor(Theme.textOnBrand).backgroundColor(Theme.brand).borderRadius(10)
          .hoverEffect(HoverEffect.Auto).onClick(() => { this.controller.close(); this.onRefresh(); })

        Row({ space: 8 }) {
          Button('更换设备密钥')
            .layoutWeight(1).height(42).fontSize(Theme.fsSub)
            .fontColor(Theme.brand).backgroundColor(Theme.brandLight).borderRadius(10)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.controller.close(); this.onRotate(); })
          Button('作废旧车主钥匙并重签')
            .layoutWeight(1).height(42).fontSize(Theme.fsSub)
            .fontColor(Theme.dangerText).backgroundColor(Theme.noticeBg).borderRadius(10)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.controller.close(); this.onAbandon(); })
        }
        .width('100%')

        Button('打开自动解锁')
          .width('100%').height(42).fontSize(Theme.fsSub)
          .fontColor(Theme.textOnBrand).backgroundColor(Theme.ok).borderRadius(10)
          .hoverEffect(HoverEffect.Auto).onClick(() => { this.controller.close(); this.onEnableAuto(); })

        Divider().strokeWidth(0.5).color(Theme.line).width('100%').margin({ top: 2 })

        Text('要给别的手机配钥匙（不是修自己的）→')
          .fontSize(Theme.fsTag).fontColor(Theme.text3).width('100%')
        Row({ space: 10 }) {
          Button('分享钥匙')
            .layoutWeight(1).height(40).fontSize(Theme.fsSub)
            .fontColor(Theme.brand).backgroundColor(Theme.fill).borderRadius(10)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.controller.close(); this.onShare(); })
          Button('已分享的人')
            .layoutWeight(1).height(40).fontSize(Theme.fsSub)
            .fontColor(Theme.brand).backgroundColor(Theme.fill).borderRadius(10)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.controller.close(); this.onShareList(); })
        }
        .width('100%')
      } else {
        // ══ 被分享号 ══
        Text('① 清除本机旧钥匙')
          .fontSize(Theme.fsSub).fontColor(Theme.text1).width('100%')
        Text('② 更换设备密钥（生成全新公钥，服务端才肯登记）')
          .fontSize(Theme.fsSub).fontColor(Theme.text1).width('100%')
        Text('③ 让车主在官方或我们 App 里把车分享给 ' + this.phone)
          .fontSize(Theme.fsSub).fontColor(Theme.text1).width('100%')
        Text('④ 刷新钥匙，然后打开自动解锁')
          .fontSize(Theme.fsSub).fontColor(Theme.text1).width('100%')
        Row({ space: 8 }) {
          Button('① 清除')
            .layoutWeight(1).height(42).fontSize(Theme.fsSub)
            .fontColor(Theme.brand).backgroundColor(Theme.brandLight).borderRadius(10)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.controller.close(); this.onClear(); })
          Button('② 换密钥')
            .layoutWeight(1).height(42).fontSize(Theme.fsSub)
            .fontColor(Theme.brand).backgroundColor(Theme.brandLight).borderRadius(10)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.controller.close(); this.onRotate(); })
          Button('④ 刷新')
            .layoutWeight(1).height(42).fontSize(Theme.fsSub)
            .fontColor(Theme.textOnBrand).backgroundColor(Theme.brand).borderRadius(10)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.controller.close(); this.onRefresh(); })
        }
        .width('100%')
        Button('④ 打开自动解锁')
          .width('100%').height(42).fontSize(Theme.fsSub)
          .fontColor(Theme.textOnBrand).backgroundColor(Theme.ok).borderRadius(10)
          .hoverEffect(HoverEffect.Auto).onClick(() => { this.controller.close(); this.onEnableAuto(); })
      }
    }
    .width('100%').padding(Theme.sp5)
    .backgroundColor(Theme.card).borderRadius(18)
  }
}
