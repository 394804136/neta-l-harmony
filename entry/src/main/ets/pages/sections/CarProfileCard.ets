import { Theme } from '../../core/Theme';

/**
 * 车辆档案 / 车机系统（官方 4 个接口）：OTA 版本 + 公告 · 车型 · 里程/用车天数/销售日期 · 车牌 · 授权用户。
 * 纯展示：数据由 Index 持有并传入，交互通过回调回抛。
 */
@Component
export struct CarProfileCard {
  @Prop profileAt: string = '';
  @Prop otaVer: string = '';
  @Prop otaNotes: string = '';
  @Prop otaOpen: boolean = false;
  @Prop carCfgName: string = '';
  @Prop plateNo: string = '';
  @Prop mileageKm: number = 0;
  @Prop useDays: number = 0;
  @Prop saleDate: string = '';
  @Prop bleLine: string = '';
  @Prop authSummaryText: string = '';
  @Prop authUsers: string = '';
  @Prop authOpen: boolean = false;
  onReload: () => void = () => {};
  onToggleOta: () => void = () => {};
  onToggleAuth: () => void = () => {};

  private authItems(): Record<string, string>[] {
    if (this.authUsers.length <= 2) {
      return [];
    }
    try {
      return JSON.parse(this.authUsers) as Record<string, string>[];
    } catch (e) {
      return [];
    }
  }

  build() {
    Column({ space: 8 }) {
      Row() {
        Text('车辆档案 · 车机系统')
          .fontSize(Theme.fsTitle)
          .fontWeight(FontWeight.Medium)
          .fontColor(Theme.text1)
        Blank()
        Text(this.profileAt.length > 0 ? ('更新 ' + this.profileAt) : '未加载')
          .fontSize(Theme.fsSub)
          .fontColor(Theme.text3)
          .hoverEffect(HoverEffect.Auto).onClick(() => { this.onReload(); })
      }
      .width('100%')

      // 车机固件版本
      Row() {
        Text('车机系统')
          .fontSize(Theme.fsBody)
          .fontColor(Theme.text2)
        Blank()
        Text(this.otaVer.length > 0 ? ('版本 ' + this.otaVer) : '—')
          .fontSize(Theme.fsBody)
          .fontColor(Theme.text1)
        if (this.otaNotes.length > 0) {
          Text(this.otaOpen ? ' 收起' : ' 公告 ›')
            .fontSize(Theme.fsSub)
            .fontColor(Theme.brand)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.onToggleOta(); })
        }
      }
      .width('100%')

      if (this.otaOpen && this.otaNotes.length > 0) {
        Text(this.otaNotes)
          .fontSize(Theme.fsSub)
          .fontColor(Theme.text2)
          .width('100%')
          .padding(10)
          .backgroundColor(Theme.fill)
          .borderRadius(10)
      }

      // 车型 / 车牌
      Row() {
        Text('车型')
          .fontSize(Theme.fsBody)
          .fontColor(Theme.text2)
        Blank()
        Text(this.carCfgName.length > 0 ? this.carCfgName : '—')
          .fontSize(Theme.fsBody)
          .fontColor(Theme.text1)
      }
      .width('100%')

      Row() {
        Text('车牌')
          .fontSize(Theme.fsBody)
          .fontColor(Theme.text2)
        Blank()
        Text(this.plateNo.length > 0 ? this.plateNo : '未登记')
          .fontSize(Theme.fsBody)
          .fontColor(Theme.text1)
      }
      .width('100%')

      // 里程 / 用车天数
      Row() {
        Text('总里程')
          .fontSize(Theme.fsBody)
          .fontColor(Theme.text2)
        Blank()
        Text(this.mileageKm > 0 ? (this.mileageKm + ' km') : '—')
          .fontSize(Theme.fsBody)
          .fontColor(Theme.text1)
      }
      .width('100%')

      Row() {
        Text('用车')
          .fontSize(Theme.fsBody)
          .fontColor(Theme.text2)
        Blank()
        Text(this.useDays > 0 ? (this.useDays + ' 天' + (this.saleDate.length > 0 ? '（' + this.saleDate + ' 起）' : '')) : '—')
          .fontSize(Theme.fsSub)
          .fontColor(Theme.text3)
      }
      .width('100%')

      // ── 车的蓝牙（App 记住的：连过哪台设备）──
      Row() {
        Text('车的蓝牙')
          .fontSize(Theme.fsBody)
          .fontColor(Theme.text2)
        Blank()
        Text(this.bleLine)
          .fontSize(Theme.fsSub)
          .fontColor(Theme.text3)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
          .textAlign(TextAlign.End)
      }
      .width('100%')

      // ── 被授权用户（车厂 listUserAuthPage 实测返回）──
      Divider().color(Theme.fill).margin({ top: 4, bottom: 2 })
      Row() {
        Text('被授权用户')
          .fontSize(Theme.fsBody)
          .fontColor(Theme.text2)
        Blank()
        Text(this.authSummaryText)
          .fontSize(Theme.fsBody)
          .fontColor(Theme.text1)
        Text(this.authSummaryText.indexOf('人') >= 0 ? (this.authOpen ? ' 收起' : ' 详情 ›') : '')
          .fontSize(Theme.fsSub)
          .fontColor(Theme.brand)
          .hoverEffect(HoverEffect.Auto).onClick(() => { this.onToggleAuth(); })
      }
      .width('100%')

      if (this.authOpen && this.authUsers.length > 2) {
        ForEach(this.authItems(), (u: Record<string, string>) => {
          Column({ space: 2 }) {
            Row() {
              Text((u['name'].length > 0 ? u['name'] : '未具名') + '  ' + u['phone'])
                .fontSize(Theme.fsSub)
                .fontColor(Theme.text1)
              Blank()
              Text(u['end'].length > 0 ? ('至 ' + u['end']) : '')
                .fontSize(Theme.fsTag)
                .fontColor(Theme.text3)
            }
            .width('100%')
            Text(u['start'].length > 0 ? ('授权于 ' + u['start']) : '')
              .fontSize(Theme.fsTag)
              .fontColor(Theme.text3)
              .width('100%')
          }
          .width('100%')
          .padding({ top: 4 })
        }, (u: Record<string, string>) => u['phone'] + u['start'])
      }

      Text('数据来源：车厂 appapi 的车辆配置 / 健康档案 / OTA / 授权用户接口')
        .fontSize(Theme.fsTag)
        .fontColor(Theme.text3)
        .width('100%')
    }
    .width('100%')
    .padding(14)
    .backgroundColor(Theme.card)
    .borderRadius(Theme.rPage)
    }
}
