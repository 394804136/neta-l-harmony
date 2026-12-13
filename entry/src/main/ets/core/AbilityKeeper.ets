import { common } from '@kit.AbilityKit';
import { wantAgent } from '@kit.AbilityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { BackgroundKeeper } from './AutoUnlock';

/** 把系统长时任务包一层,引擎只认 BackgroundKeeper 接口,方便测试替换 */
export class AbilityKeeper implements BackgroundKeeper {
  private ctx: common.UIAbilityContext;
  /** 系统挂起/取消长时任务时通知页面（据此提示用户改电池策略） */
  onSuspend: ((reason: string) => void) | null = null;
  /** 挂起/取消监听只注册一次，重挂时不重复叠加 */
  private listening: boolean = false;
  /** 是否连定位长时任务一起申请（人在远处时的真实业务来源） */
  withLocation: boolean = false;
  /** 上一次 startBackgroundRunning 的错误（诊断用） */
  lastStartErr: string = '';
  /** 【2026-10-24 23:5x】系统判定滥用（9800005 Malicious）后的冷却截止时间 */
  maliciousUntil: number = 0;
  /** 上次真正发起申请的时间（90 秒硬闸） */
  lastApplyAt: number = 0;
  /** 把保活相关日志抛给页面（长时任务子类型结果用） */
  onLog: ((m: string) => void) | null = null;

  constructor(ctx: common.UIAbilityContext) {
    this.ctx = ctx;
  }

  /** 【2026-10-25 15:0x】并发去重：两处同时调 begin() 时，二者都在 await 前通过
   *  了"已有任务"检查 → 现场同时申请出 continuousTaskId=995 和 996 两条任务。
   *  这里用同步标志位挡住第二个调用。 */
  private beginning: boolean = false;
  /** 【b6074】定位腿上次申请时间（2 分钟闸，防连发申请被系统判 9800005 滥用） */
  private lastLocApplyAt: number = 0;

  /**
   * 【b5803】查「正在运行」的蓝牙长时任务（不含被挂起的）。
   * 意义：挂起状态的任务不提供保活能力，但旧逻辑把它算成"已存在" →
   * 一直复用一个挂着的任务，白天就出现成段断档。运行中的才算数。
   */
  async hasRunningBluetoothTask(): Promise<boolean> {
    try {
      const list = await backgroundTaskManager.getAllContinuousTasks(this.ctx, false);
      for (let i = 0; i < list.length; i++) {
        const modes: string[] = list[i].backgroundModes === undefined ? [] : list[i].backgroundModes as string[];
        for (let k = 0; k < modes.length; k++) {
          if (String(modes[k]).indexOf('bluetooth') >= 0) {
            return true;
          }
        }
      }
    } catch (e) {
      // 查不到按没有处理
    }
    return false;
  }

  async begin(force: boolean = false): Promise<boolean> {
    if (this.beginning) {
      return true;
    }
    this.beginning = true;
    try {
      return await this.beginInner(force);
    } finally {
      this.beginning = false;
    }
  }

  private async beginInner(force: boolean = false): Promise<boolean> {
    // 【2026-10-25 09:4x】硬闸：90 秒内不重复申请。系统把"短时间内反复申请"视为滥用
    // （9800005 Malicious），这条闸门比任何退避都直接。
    // 【2026-10-25 10:0x】force=true 时放行：连接车时是真实蓝牙业务，
    // 09:57:50 现场就是被这道闸挡住导致"直连前临时持有长时任务: 失败"。
    if (!force && Date.now() - this.lastApplyAt < 90000) {
      this.lastStartErr = '90 秒内已申请过，跳过';
      return false;
    }
    this.lastApplyAt = Date.now();
    if (Date.now() < this.maliciousUntil) {
      this.lastStartErr = '系统已限制长时任务（9800005 恶意判定），冷却至 '
        + new Date(this.maliciousUntil).toTimeString().substring(0, 5);
      return false;
    }
    try {
      const info: wantAgent.WantAgentInfo = {
        wants: [{ bundleName: 'app.netal.hm', abilityName: 'EntryAbility' }],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 100,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      const agent = await wantAgent.getWantAgent(info);
      // 【2026-10-24 21:2x】改用 API 21+ 的 ContinuousTaskRequest，申请**车钥匙子类型**
      // （BackgroundTaskSubmode.SUBMODE_CAR_KEY_NORMAL_NOTIFICATION）。
      // 官方文档：车钥匙子类型只在 bluetoothInteraction 主类型下生效，
      // 这是鸿蒙给数字车钥匙开的专用长时任务身份 —— 也是"被清理后能活"的唯一正规路子。
      let submodeOk = false;
      // 【2026-10-24 21:3x】去重：日志里出现过 continuousTaskId=736/737/746 三条，
      // 因为 begin() 被 aboutToAppear 和 onPageShow 各调一次，每次都新建一个任务（通知也会多条）
      // 【2026-10-27 23:2x】★ 关键修正：去重必须看「含挂起」的全量列表。
      // 官方文档：API 21+ 一个 UIAbility 同一时刻最多 10 条长时任务，第 11 条报 9800005
      // 「has exceeded the maximum limit」。而任务被系统挂起后不在 (ctx,false) 列表里，
      // 用 false 去重会漏判 → 每挂起一次就新建一条 → 几小时后堆满 10 条，
      // 之后所有申请全部 9800005（保活实际已失效），通知栏也会叠出多条。
      let existedBt = 0;
      let suspendedBt = 0;
      try {
        // 【b5803】区分「运行中」和「被挂起」：挂起的不提供保活，不能当已存在复用
        const runningList = await backgroundTaskManager.getAllContinuousTasks(this.ctx, false);
        for (let i = 0; i < runningList.length; i++) {
          const modes: string[] = runningList[i].backgroundModes === undefined ? [] : runningList[i].backgroundModes as string[];
          for (let k = 0; k < modes.length; k++) {
            if (String(modes[k]).indexOf('bluetooth') >= 0) {
              existedBt++;
            }
          }
        }
        const allList = await backgroundTaskManager.getAllContinuousTasks(this.ctx, true);
        let allBt = 0;
        for (let i = 0; i < allList.length; i++) {
          const modes: string[] = allList[i].backgroundModes === undefined ? [] : allList[i].backgroundModes as string[];
          for (let k = 0; k < modes.length; k++) {
            if (String(modes[k]).indexOf('bluetooth') >= 0) {
              allBt++;
            }
          }
        }
        suspendedBt = allBt > existedBt ? allBt - existedBt : 0;
      } catch (e0) {
        // 查不到就照常申请
      }
      if (existedBt > 0) {
        this.lastStartErr = '';
        if (this.onLog !== null) {
          this.onLog('[keep] 已有运行中的蓝牙长时任务 ' + existedBt + ' 条，不重复申请');
        }
        return true;
      }
      if (suspendedBt > 0 && this.onLog !== null) {
        this.onLog('[keep] 只有 ' + suspendedBt + ' 条被挂起的蓝牙任务（不提供保活）→ 清理后重新申请');
      }
      // 【2026-10-27 23:2x】申请前先把历史残留停掉，保证并发永远只有 1 条。
      // stopBackgroundRunning 是整能力维度，一次调用即清空该 UIAbility 的全部长时任务。
      try {
        await backgroundTaskManager.stopBackgroundRunning(this.ctx);
        if (this.onLog !== null) {
          this.onLog('[keep] 已清理历史长时任务，准备重新申请');
        }
      } catch (eStop) {
        // 没有任务时可能抛错，忽略
      }
      try {
        const req = new backgroundTaskManager.ContinuousTaskRequest();
        // 【2026-10-27 23:4x】定位守护开启时把 MODE_LOCATION 一起申请：
        // 实测"仅扫描"不算真实蓝牙业务（扫描一直在跑，任务照样 90 秒被挂起），
        // 而"正在定位"是真实业务 → 人在远处靠它撑住，靠近再踢扫描。
        const modes: backgroundTaskManager.BackgroundTaskMode[] = [backgroundTaskManager.BackgroundTaskMode.MODE_BLUETOOTH_INTERACTION];
        const subs: backgroundTaskManager.BackgroundTaskSubmode[] = [backgroundTaskManager.BackgroundTaskSubmode.SUBMODE_CAR_KEY_NORMAL_NOTIFICATION];
        if (this.withLocation) {
          modes.push(backgroundTaskManager.BackgroundTaskMode.MODE_LOCATION);
          // ★ modes 与 submodes 长度必须一致，否则报
          //   9800005 "The length of the backgroundTaskModes does not match the length of the backgroundTaskSubmodes"
          subs.push(backgroundTaskManager.BackgroundTaskSubmode.SUBMODE_NORMAL_NOTIFICATION);
        }
        // 【2026-10-28 实测结论·已放弃】实况窗子类型挂不到定位主类型：
        // 上一版 报 9800005 sequence 不匹配，随后退回纯蓝牙任务（比定位版更差）；
        // 官方要求子类型与主类型场景匹配，而能长时间后台的特殊场景类型需 ACL 受限权限。
        req.backgroundTaskModes = modes;
        req.backgroundTaskSubmodes = subs;
        req.wantAgent = agent;
        const r = await backgroundTaskManager.startBackgroundRunning(this.ctx, req);
        submodeOk = true;
        if (this.onLog !== null) {
          this.onLog('[keep] ✅ 车钥匙子类型长时任务已申请' + (r === undefined ? '' : ' continuousTaskId=' + r.continuousTaskId)
            + '（模式: ' + (this.withLocation ? '蓝牙+定位' : '仅蓝牙') + '）');
        }
      } catch (e1) {
        const e1err = e1 as BusinessError;
        if (this.onLog !== null) {
          this.onLog('[keep] 车钥匙子类型失败(' + e1err.code + ' ' + e1err.message + ') → 退回普通蓝牙长时任务');
        }
      }
      if (!submodeOk) {
        await backgroundTaskManager.startBackgroundRunning(this.ctx,
          backgroundTaskManager.BackgroundMode.BLUETOOTH_INTERACTION, agent);
      }
      // 【2026-10-23 08:50】监听"长时任务被挂起/取消"== 保活没生效的直接信号
      if (!this.listening) {
      try {
        backgroundTaskManager.on('continuousTaskSuspend',
          (info: backgroundTaskManager.ContinuousTaskSuspendInfo) => {
            if (this.onSuspend !== null) {
              this.onSuspend('长时任务被系统挂起：' + AbilityKeeper.reasonText(info.suspendReason));
            }
          });
        backgroundTaskManager.on('continuousTaskCancel',
          (info: backgroundTaskManager.ContinuousTaskCancelInfo) => {
            if (this.onSuspend !== null) {
              this.onSuspend('长时任务被系统取消（reason=' + info.reason + '）');
            }
          });
      } catch (e) {
        // 平台不支持这两个事件时忽略
      }
      this.listening = true;
      }
      return true;
    } catch (e) {
      // 【2026-10-24 20:4x】原来直接 return false，日志里只有"重挂失败"看不出原因
      const err = e as BusinessError;
      this.lastStartErr = (err.code === undefined ? '?' : err.code) + ' ' + (err.message === undefined ? String(e) : err.message);
      // 【2026-10-24 23:5x】9800005 且 message 含 Malicious = 被判定滥用，必须停手
      const msg = String(err.message === undefined ? e : err.message);
      if (err.code === 9800005 && msg.toLowerCase().indexOf('malicious') >= 0) {
        this.maliciousUntil = Date.now() + 20 * 60 * 1000;
        if (this.onLog !== null) {
          this.onLog('[keep] ⛔ 系统判定长时任务滥用（9800005），20 分钟内不再申请');
        }
        return false;
      }
      // 9800005 = Continuous Task verification failed：多数情况是"已经有一个在跑"，
      // 这时查一下实际任务列表，真有就当成功（避免误判成保活失效）
      try {
        const list = await backgroundTaskManager.getAllContinuousTasks(this.ctx, false);
        for (let i = 0; i < list.length; i++) {
          const modes = list[i].backgroundModes;
          for (let k = 0; k < modes.length; k++) {
            const m: string = String(modes[k]);
            if (m === 'bluetoothInteraction' || m.indexOf('bluetooth') >= 0) {
              this.lastStartErr = '';
              return true;
            }
          }
        }
      } catch (e2) {
        // 查不到就按失败处理
      }
      return false;
    }
  }



  async end(): Promise<void> {
    try {
      await backgroundTaskManager.stopBackgroundRunning(this.ctx);
    } catch (e) {
      // 已经停了,忽略
    }
  }

  /**
   * 【b6072】第二条腿：独立的定位长时任务。
   * 实测车钥匙任务在「车远、周边无蓝牙广播」时会被系统判无业务并挂起，
   * 挂起后进程进 freezer:/Frozen —— PID 还活着，但定时器、扫描、上传全停。
   * 定位任务只要真的在取位置，系统就认它是真实业务，进程不会被冻。
   * 用独立的 'location' 任务而不是把 MODE_LOCATION 拼进车钥匙那条：
   * 后者要求申请时 withLocation 已为真，而任务通常在启动阶段就申请完了，容易不带。
   */
  async beginLocation(): Promise<boolean> {
    // 【b6074】两条闸：2 分钟内申请过就跳过；列表里（含被挂起的）已经有 location 任务也跳过。
    // 起因：挂起事件一秒连发 4 条，每条都调一次这里 → 系统判 9800005 滥用，20 分钟全禁。
    if (Date.now() - this.lastLocApplyAt < 120000) {
      return true;
    }
    try {
      const all = await backgroundTaskManager.getAllContinuousTasks(this.ctx, true);
      for (let i = 0; i < all.length; i++) {
        const modes: string[] = all[i].backgroundModes === undefined
          ? [] : all[i].backgroundModes as string[];
        for (let k = 0; k < modes.length; k++) {
          if (String(modes[k]).indexOf('location') >= 0) {
            return true;
          }
        }
      }
    } catch (e0) {
      // 查不到就照常申请
    }
    this.lastLocApplyAt = Date.now();
    try {
      const info: wantAgent.WantAgentInfo = {
        wants: [{ bundleName: 'app.netal.hm', abilityName: 'EntryAbility' }],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 101,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      const agent = await wantAgent.getWantAgent(info);
      await backgroundTaskManager.startBackgroundRunning(this.ctx, ['location'], agent);
      if (this.onLog !== null) {
        this.onLog('[keep] ✅ 定位长时任务已申请（防冻结的第二条腿）');
      }
      return true;
    } catch (e) {
      const err = e as BusinessError;
      this.lastStartErr = (err.code === undefined ? '?' : err.code) + ' '
        + (err.message === undefined ? String(e) : err.message);
      // 【b6074】定位腿撞上「滥用判定」也要登记冷静期，否则下一条腿接着撞墙
      const msg0 = String(err.message === undefined ? e : err.message);
      if (err.code === 9800005 && msg0.toLowerCase().indexOf('malicious') >= 0) {
        this.maliciousUntil = Date.now() + 20 * 60 * 1000;
      }
      if (this.onLog !== null) {
        this.onLog('[keep] 定位长时任务失败(' + err.code + ' ' + err.message + ')');
      }
      return false;
    }
  }

  /** 被系统挂起后自动重挂：先停再起（这是唯一可靠的自愈手段） */
  async restart(): Promise<boolean> {
    // 【2026-11-02】90 秒闸内绝不能先 end()：end() 会把这个 UIAbility 的长时任务全停掉，
    // 紧接着 begin() 又被下面的闸门挡住 → 自愈反而把正在跑的任务弄没了。
    // 现场（20261101-163900）：16:36:57 申请成功 → 16:37:09 亮屏触发重挂 →
    // 日志「重挂在 90 秒闸内，本次跳过」→ 16:37:29 起每 30 秒报
    // 「接近/连接中却没有长时任务（异常）」。全量日志统计：705 次闸内重挂，
    // 其中 654 次前 120 秒内刚申请过任务，226 次在 90 秒内转成"没有任务"。
    if (Date.now() - this.lastApplyAt < 90000) {
      this.lastStartErr = '90 秒内已申请过，跳过';
      // 闸内不动任务：真有蓝牙长时任务就当正常，没有才让上层按退避重试
      try {
        const list = await backgroundTaskManager.getAllContinuousTasks(this.ctx, false);
        for (let i = 0; i < list.length; i++) {
          const modes = list[i].backgroundModes;
          for (let k = 0; k < modes.length; k++) {
            if (String(modes[k]).indexOf('bluetooth') >= 0) {
              this.lastStartErr = '';
              return true;
            }
          }
        }
      } catch (e) {
        // 查不到就按失败处理，交给上层退避
      }
      return false;
    }
    await this.end();
    await new Promise<void>((resolve) => setTimeout(() => resolve(), 600));
    return await this.begin();
  }

  /** 挂起原因码 → 人话（ContinuousTaskSuspendReason） */
  static reasonText(code: number): string {
    if (code === 4) {
      return '传输速率过低';
    } else if (code === 9) {
      return '系统认为蓝牙未被使用';
    } else if (code === 11) {
      return '长时任务类型使用不合法';
    } else if (code === 12) {
      return '系统负载过高';
    } else if (code === 14) {
      return '蓝牙没有数据往来';
    } else if (code === 19) {
      return '用户未授权';
    } else if (code < 0) {
      return '系统未给出原因';
    }
    return '原因码 ' + code;
  }
}
