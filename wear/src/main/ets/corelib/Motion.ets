import { sensor } from '@kit.SensorServiceKit';
import { BusinessError } from '@kit.BasicServicesKit';

/**
 * Motion —— 走动检测（只判断「人是不是在走」，不做任何决策）
 *
 * 为什么用计步传感器而不是加速度计：
 *   PEDOMETER_DETECTION 是硬件计步器，每迈一步回调一次（scalar=1），功耗远低于
 *   持续读加速度计再自己算步频；PEDOMETER 偶尔兜底拉累计步数。
 *
 * ★ 重要边界：它不是「唤起源」。
 *   进程被系统冻结时，传感器回调根本不会来 —— 所以只用来给「已经活着的进程」
 *   做档位开关（静默 / 接近 / 全速），不能指望它把冻住的进程叫醒。
 */
export class Motion {
  /** 最近迈步的时间戳（毫秒），只保留最近 60 秒 */
  private stepTimes: number[] = [];
  /** 当前是否在走（最近 WALK_WINDOW 内步数 ≥ WALK_STEPS） */
  private walking: boolean = false;
  private started: boolean = false;
  private mode: string = '';
  /** 诊断日志出口 */
  onLog: ((m: string) => void) | null = null;
  /** 走动状态变化回调（只在变化时触发） */
  onWalkChange: ((walking: boolean) => void) | null = null;

  /** 判定窗口：最近 30 秒 */
  private static readonly WALK_WINDOW = 30000;
  /** 窗口内 ≥ 10 步（≈0.33 步/秒，正常人走路 1.5~2 步/秒，慢慢走也够） */
  private static readonly WALK_STEPS = 10;


  start(): void {
    if (this.started) {
      return;
    }
    // ① 优先：硬件计步（每步一次回调，最省电）
    try {
      sensor.on(sensor.SensorId.PEDOMETER_DETECTION, (data: sensor.PedometerDetectionResponse) => {
        if (data !== undefined && data !== null && data.scalar !== 0) {
          this.pushStep(Date.now());
        }
      });
      this.mode = 'PEDOMETER_DETECTION';
      this.started = true;   // 只有真订阅成功才算启动（201 时要允许后面重试）
      return;
    } catch (e) {
      const err = e as BusinessError;
      this.log('计步传感器不可用(' + err.code + ') → 退回加速度计');
    }
    // ② 兜底：加速度计 3 秒窗口自算步频
    try {
      sensor.on(sensor.SensorId.ACCELEROMETER, (data: sensor.AccelerometerResponse) => {
        if (data === undefined || data === null) {
          return;
        }
        // 竖向加速度过阈值算一步（简化版峰值检测）
        const g = Math.abs(data.z);
        if (g > 2.2) {
          const now = Date.now();
          if (now - this.lastAccStep > 250) {
            this.lastAccStep = now;
            this.pushStep(now);
          }
        }
      });
      this.mode = 'ACCELEROMETER';
      this.started = true;
    } catch (e2) {
      const err2 = e2 as BusinessError;
      this.mode = '';
      this.log('运动检测不可用(' + err2.code + ')，只按定位判档');
    }
  }

  private lastAccStep: number = 0;

  stop(): void {
    if (!this.started) {
      return;
    }
    this.started = false;
    try {
      sensor.off(sensor.SensorId.PEDOMETER_DETECTION);
    } catch (e) {
      // 没订阅成功时忽略
    }
    try {
      sensor.off(sensor.SensorId.ACCELEROMETER);
    } catch (e) {
      // 同上
    }
    this.stepTimes = [];
    this.walking = false;
  }

  private pushStep(ts: number): void {
    this.stepTimes.push(ts);
    // 丢掉窗口外的
    const keepFrom = ts - 60000;
    while (this.stepTimes.length > 0 && this.stepTimes[0] < keepFrom) {
      this.stepTimes.shift();
    }
    const walking = this.stepsIn(Motion.WALK_WINDOW) >= Motion.WALK_STEPS;
    if (walking !== this.walking) {
      this.walking = walking;
      if (this.onWalkChange !== null) {
        this.onWalkChange(walking);
      }
      this.log(walking ? '检测到在走动' : '走动停止');
    }
  }

  /** 最近 windowMs 内迈了几步 */
  stepsIn(windowMs: number): number {
    const from = Date.now() - windowMs;
    let n = 0;
    for (let i = this.stepTimes.length - 1; i >= 0; i--) {
      if (this.stepTimes[i] >= from) {
        n++;
      } else {
        break;
      }
    }
    return n;
  }

  /** 当前是否在走 */
  isWalking(): boolean {
    // 读数也要跟着时间衰减：10 秒没新步就不要再算「在走」
    if (this.walking && this.stepsIn(Motion.WALK_WINDOW) < Motion.WALK_STEPS) {
      this.walking = false;
    }
    return this.walking;
  }

  /** 当前用的传感器（诊断用） */
  activeMode(): string {
    return this.mode;
  }

  private log(m: string): void {
    if (this.onLog !== null) {
      this.onLog('[motion] ' + m);
    }
  }
}
