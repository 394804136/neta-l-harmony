import { router } from '@kit.ArkUI';
import { KeyShare } from '../core/KeyShare';
import { Theme } from '../core/Theme';

@Entry
@Component
struct KeySharePage {
  @State running: boolean = false;
  @State lines: string[] = [];

  private share: KeyShare = new KeyShare();

  aboutToAppear(): void {
    this.share.onLog = (m: string) => {
      const t = new Date().toTimeString().substring(0, 8);
      this.lines = this.lines.concat([t + ' ' + m]).slice(-8);
    };
  }

  aboutToDisappear(): void {
    this.share.stop();
    this.running = false;
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Text('‹')
          .fontSize(24)
          .fontColor(Theme.text1)
          .onClick(() => {
            router.back();
          })
        Text('手表钥匙')
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(Theme.text1)
        Blank()
      }
      .width('100%')

      Text('用手表取一次钥匙，之后手表就能自己蓝牙解锁。全程走蓝牙点对点，不经过服务器；传完 120 秒自动关门。')
        .fontSize(12)
        .fontColor(Theme.text3)
        .width('100%')

      Column({ space: 8 }) {
        Row({ space: 10 }) {
          Text('1').fontSize(12).fontColor(Theme.text3)
          Text('手机保持这个页面，别锁屏')
            .fontSize(13).fontColor(Theme.text1)
        }
        Row({ space: 10 }) {
          Text('2').fontSize(12).fontColor(Theme.text3)
          Text('手表打开「哪吒钥匙」→ 蓝牙钥匙 → 从手机导入')
            .fontSize(13).fontColor(Theme.text1)
        }
      }
      .width('100%')
      .padding(12)
      .backgroundColor(Theme.card)
      .borderRadius(12)

      Button(this.running ? '停止' : '开始递给手表')
        .width('100%')
        .height(46)
        .backgroundColor(this.running ? '#374151' : '#1D4ED8')
        .onClick(() => {
          if (this.running) {
            this.share.stop();
            this.running = false;
            return;
          }
          this.lines = [];
          this.share.start().then((err: string) => {
            if (err.length > 0) {
              this.lines = this.lines.concat(['✗ ' + err]);
              this.running = false;
            } else {
              this.running = true;
            }
          });
        })

      Column({ space: 3 }) {
        ForEach(this.lines, (l: string) => {
          Text(l)
            .fontSize(11)
            .fontColor(Theme.text3)
            .width('100%')
        }, (l: string) => l + this.lines.length)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .padding(16)
    .backgroundColor(Theme.bg)
    .alignItems(HorizontalAlign.Start)
  }
}
