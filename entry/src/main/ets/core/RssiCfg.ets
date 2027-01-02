/**
 * RSSI 阈值集中定义（dBm）。
 *
 * 只做"命名 + 单一来源"：数值与改之前逐字节相同，行为不变。
 * 要调整某个门槛（例如让建连更早/更晚），改这里一处即可；面板可调的项仍以 Store 值为准，
 * 这里的 *_DEFAULT 只是"没存过时的出厂默认"。
 */
export class Rssi {
  // ── 面板可调项（Store 优先）的出厂默认 ──
  /** 发解锁帧门槛（走到多近才主动开锁），默认 -77 */
  static readonly TH_SEND_DEFAULT: number = -77;
  /** 建连门槛（多远开始连），默认 -95 */
  static readonly TH_UNLOCK_DEFAULT: number = -95;
  /** 保持门槛（低于就断链），默认 -95 */
  static readonly TH_HOLD_DEFAULT: number = -95;
  /** 抖动拍数，默认 4 */
  static readonly TH_TICKS_DEFAULT: number = 4;
  /** 平滑样本数，默认 3 */
  static readonly TH_SAMPLES_DEFAULT: number = 3;

  // ── 固定语义阈值 ──
  /** 路过判定：弱于此值且读数没在变强 → 先不连（可能只是路过） */
  static readonly PASSING: number = -85;
  /** 走远判定：最近读数弱于此值（扫描路径/云控上锁用） */
  static readonly FADING: number = -85;
  /** 走远判定（新鲜读数）：60 秒内的读数仍弱于此值 → 认为已走远 */
  static readonly FADING_FRESH: number = -92;
  /** 在车边 / 信号很强 */
  static readonly AT_CAR: number = -70;
  /** 【开门即检】前台打开 App 时，信号到 65 以内（RSSI ≥ -65）就检车辆状态，已连蓝牙且车锁未开就发一次解锁 */
  static readonly DOOR_CHECK: number = -65;
  /** 近场判定（界面「人在车边」提示、车况查询节奏） */
  static readonly NEAR: number = -80;
  /** 车旁冷启动重连：≥ 此值视为站在车门边 */
  static readonly COLD_UNLOCK: number = -72;
  /** 车旁冷启动重连：≤ 此值视为离开 */
  static readonly COLD_LOCK: number = -82;
  /** 下发指令的最低信号：弱于此值拒绝发帧 */
  static readonly SEND_MIN: number = -90;
}
