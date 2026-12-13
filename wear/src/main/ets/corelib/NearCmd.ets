/**
 * NearCmd.ets —— 蓝牙版面（近场）的指令定义
 *
 * 【2026-10-31 09:4x】原来定义在 pages/Index.ets 顶部，拆车控页时两边都要用，
 * 移到 core 下共享。内容一行没改。
 */

export interface NearCmdDef {
  opr: number;
  label: string;
  icon: string;
}

/** 蓝牙版面主控：解锁/闭锁，各占半行，最醒目 */
export const NEAR_MAIN: NearCmdDef[] = [
  { opr: 1, label: '解锁车门', icon: 'DOOR_UNLOCK' },
  { opr: 2, label: '闭锁车门', icon: 'DOOR_LOCK' }
];

/** 蓝牙版面尾门：图标与模块都比主控小一号 */
export const NEAR_TRUNK: NearCmdDef[] = [
  { opr: 10, label: '打开后备箱', icon: 'TRUNK_UNLOCK' },
  { opr: 11, label: '关闭后备箱', icon: 'TRUNK_LOCK' }
];
