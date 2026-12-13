/**
 * 保活巡检（WorkScheduler 延迟任务）—— 『保活做厚』的第 6 层
 *
 * isPersisted: true 的任务会被系统保存，**重启后依然存在**（SDK 原文：
 * "The task can be saved. That is, the task can be restored after the system restarts."）。
 *
 * 职责只有一个：主进程还活着时就静默；主进程被系统回收了 → 发一条可点击的通知，
 * 并把桌面卡片状态改成"钥匙休眠"，让用户第一时间知道走去车边不会自动解锁。
 *
 * 注意：扩展不能拉起 App 界面（后台启动 ability 是系统限制），只能通知 + 刷卡片。
 */
import { WorkSchedulerExtensionAbility, workScheduler } from '@kit.BackgroundTasksKit';

import { preferences } from '@kit.ArkData';
import { notificationManager } from '@kit.NotificationKit';
import { wantAgent, WantAgent } from '@kit.AbilityKit';
import { formProvider, formBindingData } from '@kit.FormKit';
import { Updater } from '../core/Updater';
import { Notify } from '../core/Notify';
// 【2026-10-29 21:0x】规范要求用 hilog 打日志；console.* 在 release 会被裁剪且不合规
import { hilog } from '@kit.PerformanceAnalysisKit';

const WLOG_DOMAIN: number = 0x0000;
const WLOG_TAG: string = 'netaWork';

const PREF_NAME = 'neta_l';
/** 心跳超过这个时长没更新 = 主进程大概已被回收 */
const STALE_MS: number = 10 * 60 * 1000;

interface CardData {
  title: string;
  status: string;
  ok: string;
  lockOn: string;
  trunkOn: string;
}

function prefs(ctx: Context): preferences.Preferences {
  return preferences.getPreferencesSync(ctx, { name: PREF_NAME });
}

export default class NetaWorkAbility extends WorkSchedulerExtensionAbility {
  /**
   * 【2026-10-24 21:2x SDK 实测】编译期就已证伪：WorkSchedulerExtensionContext
   * 根本没有 startAbility（报 "Property 'startAbility' does not exist on type
   * 'WorkSchedulerExtensionContext'"）→ 扩展**在 API 层面就无法拉起 App 界面**。
   * 能做的只有：发通知（用户点一下恢复）+ 刷桌面卡片状态。
   */
  private logOnly(msg: string): void {
    hilog.info(WLOG_DOMAIN, WLOG_TAG, '%{public}s', '[work] ' + msg);
  }

  onWorkStart(work: workScheduler.WorkInfo): void {
    let p: preferences.Preferences | null = null;
    let last = 0;
    try {
      p = prefs(this.context as Context);
      last = p.getSync('lastAlive', 0) as number;
    } catch (e) {
      return;
    }
    hilog.info(WLOG_DOMAIN, WLOG_TAG, '%{public}s',
      '[work] 扩展被系统唤起 距上次心跳 ' + Math.round((Date.now() - last) / 60000) + ' 分钟');
    // 不管主进程活没活，都先查一次更新（"后台也能提醒新版本"的关键路径）
    this.checkUpdateAndNotify(p);
    if (Date.now() - last >= STALE_MS) {
      this.logOnly('主进程已停 → 发通知 + 刷卡片');
    }
    if (Date.now() - last < STALE_MS) {
      // 主进程还在打心跳 → 什么都不做
      return;
    }
    this.notifyDormant().catch(() => {
      // 通知失败不影响卡片
    });
    this.patchCards(p);
  }

  /** 查更新并发通知栏提醒（同版本只提醒一次） */
  private checkUpdateAndNotify(p: preferences.Preferences): void {
    const cur = p.getSync('curVerCode', 0) as number;
    if (cur <= 0) {
      return;
    }
    Updater.check(cur, (m: string) => hilog.info(WLOG_DOMAIN, WLOG_TAG, '%{public}s', '[work] ' + m)).then((r) => {
      if (r.info === null) {
        return;
      }
      const v = r.info.versionName;
      const last = p.getSync('updateNotified', '') as string;
      if (last === v) {
        return;      // 这个版本已经提醒过
      }
      Notify.showUpdate(v, r.info.notes).then(() => {
        p.putSync('updateNotified', v);
        p.flush();
      }).catch(() => {
        // 通知失败就下次再提醒
      });
    }).catch(() => {
      // 网络不通就算了
    });
  }

  onWorkStop(work: workScheduler.WorkInfo): void {
    // 无需处理
  }

  /** 发一条可点击的通知：点它直接打开 App（一打开就自动进入工作状态） */
  private async notifyDormant(): Promise<void> {
    try {
      const info: wantAgent.WantAgentInfo = {
        wants: [{ bundleName: 'app.netal.hm', abilityName: 'EntryAbility' }],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 200,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      const agent: WantAgent = await wantAgent.getWantAgent(info);
      const req: notificationManager.NotificationRequest = {
        id: 1001,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: '哪吒 L · 钥匙已休眠',
            text: '系统回收了后台进程，走近不会自动解锁。点这里打开 App 恢复。',
            additionalText: '打开即自动恢复'
          }
        },
        wantAgent: agent
      };
      notificationManager.publish(req).catch(() => {
        // 没给通知权限就算了，卡片上仍会显示
      });
    } catch (e) {
      // 通知发不出去不影响卡片
    }
  }

  /** 桌面卡片标注"钥匙休眠"，避免用户以为一切正常 */
  private patchCards(p: preferences.Preferences): void {
    const ids = p.getSync('formIds', '') as string;
    if (ids.length === 0) {
      return;
    }
    const d: CardData = {
      title: '哪吒 L',
      status: '钥匙已休眠 · 点这里恢复',
      ok: '0',
      lockOn: p.getSync('cardLockOpen', '0') as string,
      trunkOn: p.getSync('cardTrunkOpen', '0') as string
    };
    const data = formBindingData.createFormBindingData(d);
    const arr = ids.split(',');
    for (let i = 0; i < arr.length; i++) {
      const fid = arr[i];
      if (fid.length === 0) {
        continue;
      }
      formProvider.updateForm(fid, data).catch(() => {
        // 卡片可能已被删除
      });
    }
  }
}
