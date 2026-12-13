@Entry
@Component
struct WatchCard {
  @LocalStorageProp('title') title: string = '哪吒钥匙';
  @LocalStorageProp('hint') hint: string = '点一下进车控';

  build() {
    Column({ space: 2 }) {
      Text(this.title)
        .fontSize(14)
        .fontWeight(FontWeight.Bold)
        .fontColor('#FFD166')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(this.hint)
        .fontSize(11)
        .fontColor('#E5E7EB')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor('#0B0B0F')
    .onClick(() => {
      // router：点卡片把 App 拉起来，进去蓝牙已经在扫
      postCardAction(this, {
        action: 'router',
        abilityName: 'WearAbility',
        params: { 'from': 'card' }
      });
    })
  }
}
