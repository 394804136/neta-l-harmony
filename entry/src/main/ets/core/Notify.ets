/**
 * 系统通知（App 在后台/锁屏时也能在屏幕顶部弹出胶囊横幅）
 *
 * 用途：数字钥匙的两条状态提示 + 「发现新版本」
 *   ① 车辆已连接 —— 常驻，直到被下一条顶掉
 *   ② 车辆已锁   —— 出现几秒后自动消失
 *   ③ 发现新版本 —— 独立 id，带 wantAgent 点击直达
 *
 * ★ 有没有铃声由「通知通道（slot）」决定，不是 publish 时能临时指定的：
 *   SlotType.SOCIAL_COMMUNICATION / SERVICE_INFORMATION → LEVEL_HIGH（状态栏 + 横幅 + 声音）
 *   CONTENT_INFORMATION / OTHER_TYPES                   → LEVEL_DEFAULT（可能无声）
 *   所以必须先 addSlot() 建一个 SOCIAL_COMMUNICATION 通道，并在每个 request 上
 *   带 notificationSlotType，否则通知静悄悄（实测：建通道前完全没有铃声）。
 */
import { notificationManager } from '@kit.NotificationKit';
import { common, wantAgent, WantAgent } from '@kit.AbilityKit';

export class Notify {
  /** 固定 id：同 id 再次 publish 会替换旧通知 */
  private static readonly ID: number = 2001;
  /** 「发现新版本」用另一个 id，避免和钥匙状态互相顶掉 */
  private static readonly UPDATE_ID: number = 2002;

  private static slotReady: boolean = false;

  /** 申请通知授权（只需一次，失败也不影响 App 内提示） */
  static async ensurePermission(ctx: common.UIAbilityContext): Promise<void> {
    try {
      const enabled = await notificationManager.isNotificationEnabled();
      if (!enabled) {
        await notificationManager.requestEnableNotification(ctx);
      }
    } catch (e) {
      // 用户拒绝就算了
    }
    await Notify.ensureSlot();
  }

  /**
   * 建「社交类」通知通道：高优先级 = 横幅 + 声音 + 振动。
   * 已存在时 addSlot 会报错，忽略即可（不用 updateSlot，避免覆盖用户自己调的设置）。
   */
  static async ensureSlot(): Promise<void> {
    if (Notify.slotReady) {
      return;
    }
    try {
      // 本 SDK 只开放 addSlot(type)：系统按类型建通道，
      // SOCIAL_COMMUNICATION 对应 LEVEL_HIGH（状态栏图标 + 横幅 + 声音）
      await notificationManager.addSlot(notificationManager.SlotType.SOCIAL_COMMUNICATION);
    } catch (e) {
      // 已存在（1600004）/ 已停用等，都无所谓
    }
    Notify.slotReady = true;
  }

  /**
   * 【b5809】建「信息类」通道：LEVEL_LOW = 只有状态栏图标，**没有声音**。
   * 充电进行中的进度刷新走这条，避免每分钟响一次（用户明确要求只有开始/结束才响）。
   */
  static async ensureSilentSlot(): Promise<void> {
    if (Notify.silentReady) {
      return;
    }
    try {
      await notificationManager.addSlot(notificationManager.SlotType.CONTENT_INFORMATION);
    } catch (e) {
      // 已存在就忽略
    }
    Notify.silentReady = true;
  }

  /** 发一条顶部横幅通知（同 id 会顶掉上一条） */
  static async show(title: string, text: string): Promise<void> {
    await Notify.ensureSlot();
    try {
      const req: notificationManager.NotificationRequest = {
        id: Notify.ID,
        notificationSlotType: notificationManager.SlotType.SOCIAL_COMMUNICATION,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: title,
            text: text
          }
        }
      };
      await notificationManager.publish(req);
    } catch (e) {
      // 没授权 / 系统拒绝都忽略
    }
  }

  /** 发现新版本（点通知直接打开 App） */
  /** 【2026-10-25 09:0x】按指定 id 发通知：车况提醒(2003)/钥匙提醒(2004) 各自独立，不覆盖钥匙状态(2001) */
  static async showWithId(id: number, title: string, text: string): Promise<void> {
    await Notify.ensureSlot();
    try {
      const req: notificationManager.NotificationRequest = {
        id: id,
        notificationSlotType: notificationManager.SlotType.SOCIAL_COMMUNICATION,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: title,
            text: text
          }
        }
      };
      await notificationManager.publish(req);
    } catch (e) {
      // 没授权 / 系统拒绝都忽略
    }
  }

  static async showUpdate(version: string, notes: string[]): Promise<void> {
    await Notify.ensureSlot();
    try {
      const info: wantAgent.WantAgentInfo = {
        wants: [{ bundleName: 'app.netal.hm', abilityName: 'EntryAbility' }],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 300,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      const agent: WantAgent = await wantAgent.getWantAgent(info);
      const first = notes.length > 0 ? notes[0] : '点一下打开 App 更新';
      const req: notificationManager.NotificationRequest = {
        id: Notify.UPDATE_ID,
        notificationSlotType: notificationManager.SlotType.SOCIAL_COMMUNICATION,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: '发现新版本 ' + version,
            text: first,
            additionalText: '点击打开 App 更新'
          }
        },
        wantAgent: agent
      };
      await notificationManager.publish(req);
    } catch (e) {
      // 没有通知权限就算了
    }
  }


  // ─────────── 充电中常驻通知（2026-11-08 19:0x）───────────
  // 目的：不开 App 也能在状态栏/锁屏看到充电进度；不充电时必须彻底收掉（用户明确要求）。
  // 用 SERVICE_INFORMATION 通道（信息类，不吵），isOngoing 让它常驻不可划掉。
  private static readonly CHG_ID: number = 2005;
  private static chgShown: boolean = false;
  /** 【b5809】静默通道是否已建 */
  private static silentReady: boolean = false;

  /**
   * 【b5809】充电「开始 / 结束」一次性提示 —— 只有这两次走有声音的通道。
   * 进行中的进度刷新用 showCharging（静默），不再响。
   */
  static async chargingEvent(start: boolean, socText: string, detail: string): Promise<void> {
    try {
      await Notify.ensureSlot();
      const info: wantAgent.WantAgentInfo = {
        wants: [{ bundleName: 'app.netal.hm', abilityName: 'EntryAbility' }],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 306,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      const agent: WantAgent = await wantAgent.getWantAgent(info);
      const req: notificationManager.NotificationRequest = {
        id: Notify.CHG_EVENT_ID,
        notificationSlotType: notificationManager.SlotType.SOCIAL_COMMUNICATION,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: start ? ('开始充电 · ' + socText) : ('充电结束 · ' + socText),
            text: detail.length > 0 ? detail : (start ? '已开始充电' : '已停止充电'),
            additionalText: '点一下打开 App'
          }
        },
        wantAgent: agent
      };
      await notificationManager.publish(req);
    } catch (e) {
      // 没授权就算了
    }
  }

  /** 充电开始/结束那条一次性通知的 id */
  private static readonly CHG_EVENT_ID: number = 2006;
  private static readonly CHG_FULL_ID: number = 2007;

  /** 充电中：显示/更新常驻通知（同 id 更新，不会堆一堆） */
  /**
   * 充电常驻通知（静默刷新）
   * 【2026-11-19 01:2x 用户要「锁屏能看到充电进度」】实况窗门槛够不到（需上架+月活1000），
   * 改用通知自带的 progress —— 通知中心和锁屏上会有一条真实进度条。
   * pct < 0 时不显示进度条。
   */
  /** 充满提示（响一声）：与「开始/结束」用不同 id，避免互相覆盖 */
  static async chargingFull(socText: string, detail: string): Promise<void> {
    try {
      await Notify.ensureSlot();
      const info: wantAgent.WantAgentInfo = {
        wants: [{ bundleName: 'app.netal.hm', abilityName: 'EntryAbility' }],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 307,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      const agent: WantAgent = await wantAgent.getWantAgent(info);
      const req: notificationManager.NotificationRequest = {
        id: Notify.CHG_FULL_ID,
        notificationSlotType: notificationManager.SlotType.SOCIAL_COMMUNICATION,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: '已充满 · ' + socText,
            text: detail.length > 0 ? detail : '电量已到 100%，可以拔枪了',
            additionalText: '点一下打开 App'
          }
        },
        wantAgent: agent
      };
      await notificationManager.publish(req);
    } catch (e) {
      // 没授权就算了
    }
  }

  static async showCharging(socText: string, detail: string, pct: number): Promise<void> {
    try {
      await Notify.ensureSilentSlot();   // 【b5809】进度刷新走静默通道，不响铃
      const info: wantAgent.WantAgentInfo = {
        wants: [{ bundleName: 'app.netal.hm', abilityName: 'EntryAbility' }],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 305,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      const agent: WantAgent = await wantAgent.getWantAgent(info);
      const req: notificationManager.NotificationRequest = {
        id: Notify.CHG_ID,
        notificationSlotType: notificationManager.SlotType.CONTENT_INFORMATION,
        isOngoing: true,
        isUnremovable: true,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: '充电中 · ' + socText,
            text: detail.length > 0 ? detail : '正在充电',
            additionalText: '点一下打开 App'
          }
        },
        wantAgent: agent
      };
      await notificationManager.publish(req);
      Notify.chgShown = true;
    } catch (e) {
      // 没授权/系统拒绝：静默失败，不影响主界面
    }
  }

  /** 不在充电：把那条常驻通知彻底收掉 */
  static async clearCharging(): Promise<void> {
    if (!Notify.chgShown) {
      return;
    }
    Notify.chgShown = false;
    try {
      await notificationManager.cancel(Notify.CHG_ID);
    } catch (e) {
      // 已经被清掉就忽略
    }
  }

  /** 收掉我们那条通知（用于"车辆已锁"自动消失） */
  static async clear(): Promise<void> {
    try {
      await notificationManager.cancel(Notify.ID);
    } catch (e) {
      // 已经被清掉就忽略
    }
  }
}
