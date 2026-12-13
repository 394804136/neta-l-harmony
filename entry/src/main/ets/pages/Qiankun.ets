import { webview } from '@kit.ArkWeb';
import { router, window } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { Theme } from '../core/Theme';

const HOME: string = 'https://remote-watch.neta.rayae.icu/pages/profile/index';

/**
 * 乾坤守护（哪吒美式的配套网页）内嵌页。
 *
 * 为什么内嵌而不是外跳：这是个需要登录的 uni-app 站点，外跳会把登录态丢在浏览器里，
 * 来回切换很烦。内嵌并开启 DOM 存储后，登录一次就一直在。
 *
 * 它不给我们任何接口，所以这里只做容器：返回、刷新、必要时甩给系统浏览器。
 */
@Entry
@Component
struct QiankunPage {
  static readonly UA: string = 'Mozilla/5.0 (Linux; Android 14; HarmonyOS NEXT) AppleWebKit/537.36 '
    + '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36 NetaRemoteWatch';
  private controller: webview.WebviewController = new webview.WebviewController();
  @State loading: boolean = true;
  /** 状态栏/手势条高度（px→vp）。这个页面是全屏绘制的，不吃这两块就会被状态栏压住 */
  @State topPad: number = 0;
  @State botPad: number = 0;
  @State failed: boolean = false;

  aboutToAppear(): void {
    this.applyInsets();
  }

  private async applyInsets(): Promise<void> {
    try {
      const w = await window.getLastWindow(getContext(this));
      const sys = w.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      const nav = w.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
      // 顶部要同时避开状态栏和前置摄像头挖孔：两者取更靠下的那条边，
      // 只按状态栏算的话，居中标题还是会压在镜头模组上。
      let topPx: number = sys.topRect.height;
      try {
        const cut = w.getWindowAvoidArea(window.AvoidAreaType.TYPE_CUTOUT);
        const cutBottom: number = cut.topRect.top + cut.topRect.height;
        if (cutBottom > topPx) {
          topPx = cutBottom;
        }
      } catch (e) {
      }
      this.topPad = px2vp(topPx);
      this.botPad = px2vp(nav.bottomRect.height);
    } catch (e) {
    }
  }

  private openInBrowser(): void {
    const ctx = getContext(this) as common.UIAbilityContext;
    ctx.startAbility({
      action: 'ohos.want.action.viewData',
      entities: ['entity.system.browsable'],
      uri: HOME
    }).catch((e: BusinessError) => {
      console.error('[qiankun] 打开浏览器失败: ' + e.message);
    });
  }

  build() {
    Column() {
      // 顶部工具条：它自己的页面没有返回入口，这里补上
      Row({ space: 6 }) {
        Text('‹ 返回')
          .fontSize(Theme.fsBody)
          .fontColor(Theme.brand)
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .onClick(() => {
            if (this.controller.accessBackward()) {
              this.controller.backward();
            } else {
              router.back();
            }
          })
        Text('乾坤守护')
          .fontSize(Theme.fsBody)
          .fontColor(Theme.text1)
          .fontWeight(FontWeight.Medium)
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
        Text('刷新')
          .fontSize(Theme.fsBody)
          .fontColor(Theme.brand)
          .padding({ left: 12, right: 6, top: 8, bottom: 8 })
          .onClick(() => {
            this.controller.refresh();
          })
        Text('浏览器')
          .fontSize(Theme.fsTag)
          .fontColor(Theme.text3)
          .padding({ left: 6, right: 12, top: 8, bottom: 8 })
          .onClick(() => this.openInBrowser())
      }
      .width('100%')
      .backgroundColor(Theme.card)

      Stack() {
        Web({ src: HOME, controller: this.controller })
          .domStorageAccess(true)
          .javaScriptAccess(true)
          .fileAccess(false)
          .mixedMode(MixedMode.Compatible)
          // 这台机是 1316×2832 / 3.5 密度 = 376vp 宽，按移动端渲染才对得上；
          // 站点里还有一个 NetaRemoteWatch 的 UA 分支（自家 App 外壳），一起带上。
          .onControllerAttached(() => {
            try {
              this.controller.setCustomUserAgent(QiankunPage.UA);
            } catch (e) {
            }
          })
          .metaViewport(true)
          .initialScale(100)
          .zoomAccess(false)
          .onPageBegin(() => {
            this.loading = true;
            this.failed = false;
          })
          .onPageEnd(() => {
            this.loading = false;
          })
          .onErrorReceive((event: OnErrorReceiveEvent) => {
            // 子资源（favicon、某张图）失败不该整页判死，只有主文档打不开才给兜底
            if (event.request.isMainFrame()) {
              this.loading = false;
              this.failed = true;
            }
          })
          .width('100%')
          .height('100%')

        if (this.loading) {
          LoadingProgress().width(48).height(48).color(Theme.brand);
        }
        if (this.failed) {
          Column({ space: 10 }) {
            Text('页面加载失败')
              .fontSize(Theme.fsBody).fontColor(Theme.text1);
            Text('可能没联网，或这个站点暂时打不开')
              .fontSize(Theme.fsTag).fontColor(Theme.text3);
            Text('用浏览器打开')
              .fontSize(Theme.fsBody).fontColor(Theme.brand)
              .onClick(() => this.openInBrowser());
          }
          .width('100%').height('100%')
          .justifyContent(FlexAlign.Center);
        }
      }
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .padding({ top: this.topPad, bottom: this.botPad })
    .backgroundColor(Theme.bg);
  }

  onBackPress(): boolean {
    if (this.controller.accessBackward()) {
      this.controller.backward();
      return true;
    }
    return false;
  }
}
