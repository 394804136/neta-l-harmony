import { AbilityConstant, UIAbility, Want, abilityAccessCtrl, Permissions, appRecovery } from '@kit.AbilityKit';
import { window, display } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Store } from '../core/Store';
import { errorManager } from '@kit.AbilityKit';
import { LogFile } from '../core/LogFile';

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    Store.init(this.context);
    // 【2026-10-24 16:0x】开启崩溃恢复：钥匙进程在后台被系统杀掉/异常退出时，
    // 系统会按需重启 Ability（并回调 onSaveState 恢复状态），比"整个 App 没了"好。
    try {
      appRecovery.enableAppRecovery();
      Store.setStr('appRecFlag', '1');
      hilog.info(0x0000, 'netaL', 'appRecovery enabled');
    } catch (e) {
      Store.setStr('appRecFlag', '0');
      hilog.warn(0x0000, 'netaL', 'appRecovery not available');
    }
    // ★【2026-10-29 23:5x】全局崩溃捕获：白屏/闪退时把异常写进 app.log，
    // 这样 hdc 拉 app.log 就能看到堆栈（hilog 在这台机器上读不到）。
    try {
      // API 26 用的是 globalErrorOccurred（旧的 'error' 重载在这版 SDK 里不匹配）
      errorManager.on('globalErrorOccurred', (reason: errorManager.GlobalError) => {
        const msg = '[crash] ' + reason.message + ' (' + reason.name + ')'
          + '\n[crash] stack: ' + (reason.stack ? reason.stack.substring(0, 1200) : '—');
        hilog.error(0x0000, 'netaL', msg);
        try {
          LogFile.append(new Date().toTimeString().substring(0, 8) + ' ' + msg);
          LogFile.flush();
        } catch (e2) {
          // 落盘失败就算了
        }
      });
      hilog.info(0x0000, 'netaL', 'global error observer registered');
    } catch (e) {
      hilog.warn(0x0000, 'netaL', 'errorManager.on 注册失败: ' + JSON.stringify(e));
    }
    hilog.info(0x0000, 'netaL', 'EntryAbility onCreate');
  }

  async onWindowStageCreate(windowStage: window.WindowStage): Promise<void> {
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(0x0000, 'netaL', 'loadContent failed: %{public}s', JSON.stringify(err));
      }
    });
    // 【2026-11-19 00:3x 用户反馈「顶部有黑边、没沉浸式」】开启全屏布局，
    // 并把状态栏/底部手势条的实际高度记到 AppStorage，页面自己留出安全区距。
    try {
      const win = await windowStage.getMainWindow();
      await win.setWindowLayoutFullScreen(true);
      const sys = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      const nav = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
      const d = win.getUIContext().vp2px(1);
      const sbH = Math.round(sys.topRect.height / d * 10) / 10;
      AppStorage.setOrCreate<number>('statusBarH', sbH > 4 ? sbH : 28);   // 兜底 28vp
      AppStorage.setOrCreate<number>('navBarH', Math.round(nav.bottomRect.height / d * 10) / 10);
      hilog.info(0x0000, 'netaL', 'immersive on, statusBarH=%{public}d', Math.round(sys.topRect.height / d));
      // 【2026-11-21 23:5x 深度适配】把这台设备的真实参数落一份到 app.log：
      // 屏幕逻辑尺寸、密度、状态栏/手势条高度、系统字体缩放。
      // 以后所有"留白/字号是否合适"的判断都以这行实测值为准，不再靠猜。
      try {
        const disp = display.getDefaultDisplaySync();
        const vpW = Math.round(disp.width / d);
        const vpH = Math.round(disp.height / d);
        const fs = this.context.config.fontSizeScale;
        const info = 'display=' + disp.width + 'x' + disp.height + 'px density=' + (Math.round(d * 100) / 100)
          + ' vp=' + vpW + 'x' + vpH + ' statusBarH=' + AppStorage.get<number>('statusBarH')
          + ' navBarH=' + AppStorage.get<number>('navBarH')
          + ' fontScale=' + (fs === undefined ? '?' : fs);
        AppStorage.setOrCreate<string>('deviceInfo', info);
        hilog.info(0x0000, 'netaL', 'device: %{public}s', info);
        LogFile.append(new Date().toTimeString().substring(0, 8) + ' [dev] ' + info);
        LogFile.flush();
      } catch (e2) {
        hilog.warn(0x0000, 'netaL', 'device probe failed: ' + JSON.stringify(e2));
      }
    } catch (e) {
      hilog.warn(0x0000, 'netaL', 'immersive setup failed: ' + JSON.stringify(e));
    }
    // 【2026-10-25 20:2x 精简】定位权限一并移除：人车距离/围栏已删，代码里不再调定位 API。
    // 现在只需要蓝牙这一个动态授权权限（不申请会导致扫描 201 Permission denied）。
    const perms: Permissions[] = [
      'ohos.permission.ACCESS_BLUETOOTH'
    ];
    try {
      const at = abilityAccessCtrl.createAtManager();
      const res = await at.requestPermissionsFromUser(this.context, perms);
      hilog.info(0x0000, 'netaL', 'permissions result: %{public}s', JSON.stringify(res.authResults));
      for (let i = 0; i < res.permissions.length && i < res.authResults.length; i++) {
        hilog.info(0x0000, 'netaL', 'perm %{public}s → %{public}d', res.permissions[i], res.authResults[i]);
      }
    } catch (e) {
      hilog.error(0x0000, 'netaL', 'requestPermissions failed: %{public}s', JSON.stringify(e));
    }
  }
}
