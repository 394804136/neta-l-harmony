import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Store } from '../corelib/Store';

export default class WearAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(0x0000, 'netaWear', 'onCreate');
    // 手表端和手机共用同一套本地存储（钥匙、设备身份、记住的 MAC 都在这里）
    Store.init(this.context);
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/WatchHome', (err) => {
      if (err.code) {
        hilog.error(0x0000, 'netaWear', 'loadContent failed: %{public}s', JSON.stringify(err));
        return;
      }
      // 圆屏全屏、纯黑底：手表是 OLED，黑底最省电也最不容易看出黑边
      windowStage.getMainWindow().then((w: window.Window) => {
        w.setWindowBackgroundColor('#000000');
        w.setWindowLayoutFullScreen(true);
      }).catch(() => {
        // 拿不到窗口就按默认显示，不影响内容
      });
    });
  }
}
