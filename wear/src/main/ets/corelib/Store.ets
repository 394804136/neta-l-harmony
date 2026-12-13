import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';

/** 应用沙箱内的键值存储（对应 Android 的 SharedPreferences） */
export class Store {
  private static pref: preferences.Preferences | null = null;
  /** 应用上下文（其它模块要用沙箱目录时取这里） */
  static ctx: common.UIAbilityContext | null = null;
  private static dir: string = '';

  /** 沙箱 files 目录（空串 = 还没初始化） */
  static filesDir(): string {
    return Store.dir;
  }

  /** 【2026-10-25 00:1x】扩展（workScheduler）里没有 UIAbilityContext，
   *  但同样有 filesDir，直接灌目录即可，避免 unknown 强转（ArkTS 不允许） */
  static init(ctx: common.UIAbilityContext): void {
    Store.ctx = ctx;
    // 【2026-10-24 18:2x】之前只声明了 dir 字段没赋值 → filesDir() 永远空串，
    // ApiCheck 的 fileIo 项一直报 "Permission denied. Open failed, path is: /apiProbe.txt"
    try {
      Store.dir = ctx.filesDir;
    } catch (e) {
      Store.dir = '';
    }
    if (Store.pref === null) {
      Store.pref = preferences.getPreferencesSync(ctx, { name: 'neta_l' });
    }
  }

  /** 本进程最后一次写入的时刻（putSync 之后 flush 是异步的） */
  private static lastWriteAt: number = 0;

  /**
   * 【2026-10-28 19:0x】丢掉进程内缓存、重新从磁盘读一次。
   *
   * preferences 的实例是**每进程一份缓存**：卡片扩展（FormExtensionAbility 是独立进程）
   * 在卡片上点了按钮会写 cardLockOpen/cardTrunkOpen，App 进程手里的 Store 仍是旧值，
   * 下一次 pushToForms 就把旧锁态推回卡片 —— 表现就是「大卡显示已解锁、小卡还是锁定」。
   * 推卡片前刷新一次即可。
   *
   * 【2026-12-03】刚写完的 1 秒内不要回读：putSync 后的 flush() 是异步的，
   * removePreferencesFromCacheSync 会把尚未落盘的值一起丢掉，紧接着的 pushToForms
   * 读到的是旧值。日志实证 12:05:29 车端快照确认「已解锁」，同一秒推给卡片的仍是
   * 「已闭锁」，直到 11 秒后云端纠偏；14:12:20 同样滞后 7 秒。
   */
  static refresh(): void {
    if (Store.ctx === null) {
      return;
    }
    if (Date.now() - Store.lastWriteAt < 1000) {
      return;
    }
    try {
      const prev = Store.pref;
      const prevTok = prev === null ? '' : (prev.getSync('token', '') as string);
      preferences.removePreferencesFromCacheSync(Store.ctx, { name: 'neta_l' });
      const next = preferences.getPreferencesSync(Store.ctx, { name: 'neta_l' });
      // 【2026-10-28 20:3x 修】清缓存后立刻 getSync 有加载竞态（扩展进程实测过：
      // token 读成空串，别的键却读到了）。这里做一次防回退：旧实例明明有 token，
      // 新实例读出来是空 → 说明还没加载完，继续用旧实例，别把空 token 写进卡片快照。
      const nextTok = next.getSync('token', '') as string;
      if (prevTok.length > 0 && nextTok.length === 0) {
        Store.pref = prev;
        return;
      }
      Store.pref = next;
    } catch (e) {
      // 刷新失败就继续用缓存
    }
  }

  private static p(): preferences.Preferences {
    if (Store.pref === null) {
      throw new Error('Store 未初始化');
    }
    return Store.pref;
  }

  static str(key: string, def: string): string {
    return Store.p().getSync(key, def) as string;
  }

  static setStr(key: string, value: string): void {
    Store.lastWriteAt = Date.now();
    Store.p().putSync(key, value);
    Store.p().flush();
  }

  static num(key: string, def: number): number {
    return Store.p().getSync(key, def) as number;
  }

  static setNum(key: string, value: number): void {
    Store.lastWriteAt = Date.now();
    Store.p().putSync(key, value);
    Store.p().flush();
  }

  static del(key: string): void {
    Store.lastWriteAt = Date.now();
    Store.p().deleteSync(key);
    Store.p().flush();
  }
}
