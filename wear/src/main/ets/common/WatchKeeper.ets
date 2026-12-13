import { common, wantAgent, WantAgent } from '@kit.AbilityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { geoLocationManager } from '@kit.LocationKit';
import { BackgroundKeeper } from '../corelib/AutoUnlock';

/**
 * 手表端长时任务。
 * 手机用的 BLUETOOTH_INTERACTION 在穿戴设备上被判 9800005（bgMode is invalid），
 * 所以这里按顺序试系统可能允许的模式，谁先成功就用谁。
 */
export class WatchKeeper implements BackgroundKeeper {
  private ctx: common.UIAbilityContext;
  private mode: string = '';
  onLog: (m: string) => void = (m: string) => {};

  constructor(ctx: common.UIAbilityContext) {
    this.ctx = ctx;
  }

  private async agent(): Promise<WantAgent> {
    const info: wantAgent.WantAgentInfo = {
      wants: [{ bundleName: 'app.netal.hm', abilityName: 'WearAbility' }],
      actionType: wantAgent.OperationType.START_ABILITY,
      requestCode: 1,
      wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    };
    return await wantAgent.getWantAgent(info);
  }

  async begin(force?: boolean): Promise<boolean> {
    if (this.mode.length > 0) {
      return true;
    }
    const ag = await this.agent();
    // 实测：穿戴设备上六种模式全部返回 9800005「bgMode is invalid」，
    // 这个 API 在手表上不开放。只留一次探测，失败就安静放弃，靠前台运行保活。
    // 两种写法都实测过：连字符（文档里的配置名）→ 401「必须是 BackgroundMode 对象」；
    // 驼峰（API 枚举）→ 9800005「bgMode is invalid」。手表侧不放行，只留一次探测。
    const tries: string[] = ['bluetoothInteraction', 'location'];
    for (let i = 0; i < tries.length; i++) {
      try {
        await backgroundTaskManager.startBackgroundRunning(this.ctx, [tries[i]], ag);
        this.mode = tries[i];
        hilog.info(0x0000, 'netaWear', 'KEEP ok mode=%{public}s', tries[i]);
        this.onLog('[keep] 长时任务 ' + tries[i]);
        return true;
      } catch (e) {
        const err = e as Error;
        hilog.warn(0x0000, 'netaWear', 'KEEP fail %{public}s: %{public}s', tries[i], err.message);
        this.onLog('[keep] ' + tries[i] + ' 被拒');
      }
    }
    this.onLog('[keep] 手表不支持长时任务，靠前台运行保活');
    return false;
  }

  async end(): Promise<void> {
    if (this.mode.length === 0) {
      return;
    }
    try {
      await backgroundTaskManager.stopBackgroundRunning(this.ctx);
    } catch (e) {
      // 已经停了
    }
    this.mode = '';
  }

  /**
   * 定位探针：验证"定位回调能不能在熄屏后把进程唤醒"。
   * 手表熄屏约 1 分钟后定时器与 BLE 扫描一起停，如果系统仍持续投递定位回调，
   * 就能用回调当心跳重新拉起扫描。这里只做统计，不改任何判定逻辑。
   */
  private geoStarted: boolean = false;
  private geoCb: number = 0;
  private geoLastAt: number = 0;
  private geoGapMax: number = 0;

  startGeoProbe(): void {
    if (this.geoStarted) {
      return;
    }
    this.geoStarted = true;
    const req: geoLocationManager.LocationRequest = {
      priority: geoLocationManager.LocationRequestPriority.FIRST_FIX,
      scenario: geoLocationManager.LocationRequestScenario.UNSET,
      timeInterval: 10,
      distanceInterval: 0
    };
    try {
      geoLocationManager.on('locationChange', req, (loc: geoLocationManager.Location) => {
        this.geoCb++;
        const now = Date.now();
        const gap = this.geoLastAt === 0 ? 0 : Math.round((now - this.geoLastAt) / 1000);
        if (gap > this.geoGapMax) {
          this.geoGapMax = gap;
        }
        this.geoLastAt = now;
        hilog.info(0x0000, 'netaWear', 'GEO cb #%{public}d gap=%{public}ds', this.geoCb, gap);
        if (this.geoCb <= 3 || this.geoCb % 10 === 0 || gap > 30) {
          this.onLog('[geo] 回调 #' + this.geoCb + ' 间隔 ' + gap + 's 最长 ' + this.geoGapMax + 's');
        }
      });
      this.onLog('[geo] 已订阅定位回调（10 秒一次）');
    } catch (e) {
      const err = e as Error;
      this.onLog('[geo] 订阅失败：' + err.message);
      hilog.warn(0x0000, 'netaWear', 'GEO subscribe fail: %{public}s', err.message);
    }
  }
}
