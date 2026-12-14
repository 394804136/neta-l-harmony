import { Theme } from '../../core/Theme';

/** 定位 · 高德 Key 卡片：填了可解析到小区/楼栋，不填仍可到门牌级（服务端 keyless 兜底） */
@Component
export struct AmapKeyCard {
  @Prop keyIn: string = '';
  @Prop configured: boolean = false;
  @Prop busy: boolean = false;
  @Prop msg: string = '';
  onInput: (v: string) => void = () => {};
  onSave: () => void = () => {};
  onClear: () => void = () => {};

  build() {
    Column({ space: 8 }) {
      Row() {
        Text('定位 · 高德 Key')
          .fontSize(Theme.fsTitle)
          .fontWeight(FontWeight.Medium)
          .fontColor(Theme.text1)
        Blank()
        Text(this.configured ? '已配置 ✓' : '未配置')
          .fontSize(Theme.fsSub)
          .fontColor(this.configured ? Theme.ok : Theme.text3)
      }
      .width('100%')

      Text('填了就能把定位解析到「小区/楼栋」；不填只能到门牌号。申请：console.amap.com → Key → 服务平台选「Web服务」')
        .fontSize(Theme.fsSub)
        .fontColor(Theme.text3)
        .width('100%')

      TextInput({ placeholder: '粘贴高德 Web 服务 Key（32 位）', text: this.keyIn })
        .height(40)
        .fontSize(Theme.fsSub)
        .backgroundColor(Theme.bg)
        .borderRadius(10)
        .onChange((v: string) => { this.onInput(v); })

      Row({ space: 8 }) {
        Button(this.busy ? '验证中…' : '保存并测试')
          .height(34)
          .fontSize(Theme.fsSub)
          .fontColor(Theme.textOnBrand)
          .backgroundColor(Theme.brand)
          .borderRadius(17)
          .enabled(!this.busy)
          .hoverEffect(HoverEffect.Auto).onClick(() => { this.onSave(); })
        Button('清除')
          .height(34)
          .fontSize(Theme.fsSub)
          .fontColor(Theme.text2)
          .backgroundColor(Theme.bg)
          .borderRadius(17)
          .hoverEffect(HoverEffect.Auto).onClick(() => {
            this.onClear();
          })
      }
      .width('100%')

      if (this.msg.length > 0) {
        Text(this.msg)
          .fontSize(Theme.fsSub)
          .fontColor(Theme.text2)
          .width('100%')
      }
    }
    .width('100%')
    .padding(Theme.padCard)
    .backgroundColor(Theme.card)
    .borderRadius(Theme.rCard)
    .alignItems(HorizontalAlign.Start)
    }
}
