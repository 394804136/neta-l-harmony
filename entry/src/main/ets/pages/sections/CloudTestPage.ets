import { Theme } from '../../core/Theme';

/** 云端单步测试整页：一个 opr 一个按键 + 手输 opr/params + 自填备注 + 测试日志（不被调试页日志刷掉） */
@Component
export struct CloudTestPage {
  @Prop oprExecOpr: string = '';
  @Prop oprExecParams: string = '';
  @Prop noteText: string = '';
  @Prop pendingOpr: number = 0;
  @Prop lastOpr: number = 0;
  @Prop cstLogs: string[] = [];
  @Prop oprList: number[] = [];
  onBack: () => void = () => {};
  onClearTags: () => void = () => {};
  onClearRecords: () => void = () => {};
  onExecManual: () => void = () => {};
  onOneOpr: (o: number) => void = () => {};
  onSaveNote: () => void = () => {};
  onInputOpr: (v: string) => void = () => {};
  onInputParams: (v: string) => void = () => {};
  onInputNote: (v: string) => void = () => {};
  labelOf: (o: number) => string = () => '';

  build() {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        Button('返回')
          .height(34)
          .fontSize(Theme.fsSub)
          .fontColor(Theme.text1)
          .backgroundColor(Theme.card)
          .borderRadius(17)
          .hoverEffect(HoverEffect.Auto).onClick(() => { this.onBack(); })
        Text('云端单步测试')
          .fontSize(Theme.fsBody)
          .fontWeight(FontWeight.Medium)
          .fontColor(Theme.text1)
          .layoutWeight(1)
        Button('清标签')
          .height(34)
          .fontSize(Theme.fsSub)
          .fontColor(Theme.text2)
          .backgroundColor(Theme.card)
          .borderRadius(17)
          .hoverEffect(HoverEffect.Auto).onClick(() => { this.onClearTags(); })
        Button('清空记录')
          .height(34)
          .fontSize(Theme.fsSub)
          .fontColor(Theme.text2)
          .backgroundColor(Theme.card)
          .borderRadius(17)
          .hoverEffect(HoverEffect.Auto).onClick(() => { this.onClearRecords(); })
      }
      .width('100%')

      .width('100%')

      // 【2026-11-05 17:5x ②】手输 opr + params 执行器（借鉴「哪吒美式」的命令执行面板形态）。
      // 原来的单步测试只能点已登记的 opr，遇到没登记的（如冷暖箱 64/65/66）就没法测。
      Column({ space: 6 }) {
        Row({ space: 6 }) {
          TextInput({ placeholder: 'opr，例如 64', text: this.oprExecOpr })
            .type(InputType.Number)
            .height(34)
            .fontSize(Theme.fsSub)
            .layoutWeight(1)
            .backgroundColor(Theme.fill)
            .borderRadius(Theme.rChip)
            .onChange((v: string) => { this.onInputOpr(v); })
          TextInput({ placeholder: 'params（可空），例如 [{"temp":24.0}]', text: this.oprExecParams })
            .height(34)
            .fontSize(Theme.fsSub)
            .layoutWeight(2)
            .backgroundColor(Theme.fill)
            .borderRadius(Theme.rChip)
            .onChange((v: string) => { this.onInputParams(v); })
          Button('执行')
            .height(34)
            .fontSize(Theme.fsSub)
            .fontColor(Theme.textOnBrand)
            .backgroundColor(Theme.brand)
            .borderRadius(Theme.rChip)
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.onExecManual(); })
        }
        .width('100%')
        Text('手输执行：直接下发 rvcAll，结果进下面记录（含外层 code / 内层 code+description）')
          .fontSize(Theme.fsTag)
          .fontColor(Theme.text3)
          .width('100%')
      }
      .width('100%')

      Scroll() {
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start }) {
          ForEach(this.oprList, (o: number) => {
            Column({ space: 2 }) {
              Text(String(o))
                .fontSize(Theme.fsBody)
                .fontWeight(FontWeight.Medium)
                .fontColor(Theme.text1)
              Text(this.labelOf(o))
                .fontSize(Theme.fsTag)
                .fontColor(Theme.text3)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .width(64)
            .height(52)
            .justifyContent(FlexAlign.Center)
            .alignItems(HorizontalAlign.Center)
            .backgroundColor(this.lastOpr === o ? Theme.okBg : Theme.card)
            .borderRadius(10)
            .margin({ right: 8, bottom: 8 })
            .hoverEffect(HoverEffect.Auto).onClick(() => { this.onOneOpr(o); })
          }, (o: number) => String(o))
        }
        .width('100%')
      }
      .height(180)
      .scrollBar(BarState.Off)
      .width('100%')

      Row({ space: 8 }) {
        Text(this.pendingOpr > 0 ? ('opr=' + this.pendingOpr) : (this.lastOpr > 0 ? ('opr=' + this.lastOpr) : '备注'))
          .fontSize(Theme.fsSub)
          .fontColor(Theme.brand)
        TextInput({ placeholder: '车实际做了什么？(在这里打字)', text: this.noteText })
          .layoutWeight(1)
          .height(38)
          .fontSize(Theme.fsSub)
          .backgroundColor(Theme.card)
          .borderRadius(Theme.rChip)
          .onChange((v: string) => { this.onInputNote(v); })
        Button('保存')
          .height(38)
          .fontSize(Theme.fsSub)
          .fontColor(Theme.textOnBrand)
          .backgroundColor(Theme.brand)
          .borderRadius(Theme.rChip)
          .hoverEffect(HoverEffect.Auto).onClick(() => { this.onSaveNote(); })
      }
      .width('100%')

      Row({ space: 8 }) {
        Text('云控测试日志')
          .fontSize(Theme.fsSub)
          .fontColor(Theme.text1)
          .fontWeight(FontWeight.Medium)
        Text('共 ' + this.cstLogs.length + ' 条（不会被调试页日志刷掉）')
          .fontSize(Theme.fsTag)
          .fontColor(Theme.text3)
          .layoutWeight(1)
      }
      .width('100%')

      Scroll() {
        Column({ space: 6 }) {
          if (this.cstLogs.length === 0) {
            Text('还没有记录。点上面任一编号单独发一条指令，15 秒后会自动回读车况。')
              .fontSize(Theme.fsTag)
              .fontColor(Theme.text3)
              .width('100%')
          } else {
            ForEach(this.cstLogs, (line: string) => {
              Text(line)
                .fontSize(Theme.fsSub)
                .fontColor(Theme.text2)
                .width('100%')
                .textAlign(TextAlign.Start)
            }, (line: string, idx: number) => String(idx) + line)
          }
        }
        .width('100%')
      }
      .layoutWeight(1)
      .width('100%')
      .align(Alignment.TopStart)
    }
    .width('100%')
    .height('100%')
    .padding({ left: Theme.padPage, right: Theme.padPage, top: 14, bottom: 14 })
    .backgroundColor(Theme.bg)
    }
}
