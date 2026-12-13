/**
 * 车控指令 → 图标映射
 *
 * 图标来源：`entry/src/main/resources/base/media/ve_ic_*.png`
 * （官方 SDK 那套线性图标：深色 #1F2A37 表示"关/待命"，橙色 #F5822B 表示"开/已激活"）
 * 后视镜两个是我按同一视觉语言补画的 SVG。
 *
 * 用法：直接按 cmd.android（官方符号名）取图标，遇到不认识的就回落到"找车"图标。
 */
export function cmdIcon(android: string): Resource {
  // ── 车门锁 ──
  if (android === 'DOOR_UNLOCK') {
    return $r('app.media.ve_ic_full_lock_opened');
  }
  if (android === 'DOOR_LOCK') {
    return $r('app.media.ve_ic_full_lock_closed');
  }
  // ── 后备箱 ──
  if (android === 'TRUNK_UNLOCK') {
    return $r('app.media.ve_ic_trunk_opened');
  }
  if (android === 'TRUNK_LOCK') {
    return $r('app.media.ve_ic_trunk_closed');
  }
  if (android === 'TRUNK_STOP') {
    return $r('app.media.ve_ic_trunk_opened');
  }
  // ── 天窗 ──
  if (android === 'SUNROOF_OPEN') {
    return $r('app.media.ve_ic_skylight_opened');
  }
  if (android === 'SUNROOF_CLOSE') {
    return $r('app.media.ve_ic_skylight_closed');
  }
  if (android === 'SUNROOF_VENTILATE') {
    return $r('app.media.ve_ic_skylight_upwarp_opened');
  }
  // ── 车窗（单个 / 一键 / 通风）──
  // 【2026-10-31 12:0x】云端指令表里车窗的 android 名是 WIN_OPEN/WIN_CLOSE/WIN_STOP，
  // 原来只匹配 WINDOW_* 与 WINDOR_*，导致三个车窗按钮都回落到"找车"图标、长得一模一样，
  // 用户直接说"没有全开的按键"。这里把 WIN_* 一并认上。
  // ── 空调（官方 ve_ic_ac_*：开/关两态）──
  if (android === 'MAGIC_COCKPIT') {
    return $r('app.media.ve_ic_light_show');
  }
  if (android === 'AC_OPEN') {
    return $r('app.media.ve_ic_ac_opened');
  }
  if (android === 'AC_CLOSE') {
    return $r('app.media.ve_ic_ac_closed');
  }
  if (android === 'AC_TEMP' || android === 'AC_WIND' || android === 'AC_MODE') {
    return $r('app.media.ve_ic_ac_mode');
  }
  // ── 除霜 / 充电 / 寻车 / 电源 ──
  if (android === 'DEFROST_OPEN') {
    return $r('app.media.ve_ic_defrost_opened');
  }
  if (android === 'DEFROST_CLOSE') {
    return $r('app.media.ve_ic_defrost_closed');
  }
  if (android === 'CHARGE_ON') {
    return $r('app.media.ve_ic_charge_opened');
  }
  if (android === 'CHARGE_OFF') {
    return $r('app.media.ve_ic_charge_closed');
  }
  if (android.indexOf('FIND_') >= 0 || android === 'CAR_SEARCH') {
    return $r('app.media.ve_ic_find_car_closed');
  }
  if (android === 'START') {
    return $r('app.media.ve_ic_power');
  }
  if (android === 'WIN_OPEN') {
    return $r('app.media.ve_ic_window_opened');
  }
  if (android === 'WIN_CLOSE') {
    return $r('app.media.ve_ic_window_closed');
  }
  if (android === 'WIN_STOP') {
    return $r('app.media.ve_ic_window_closed');
  }
  if (android.indexOf('WINDOW_OPEN') >= 0 || android === 'WINDOR_OPEN') {
    return $r('app.media.ve_ic_window_opened');
  }
  if (android.indexOf('WINDOW_CLOSE') >= 0 || android === 'WINDOR_CLOSE') {
    return $r('app.media.ve_ic_window_closed');
  }
  if (android === 'VENTILATE_TEN_PERCENT') {
    return $r('app.media.ve_ic_window_vent_open_success');
  }
  if (android === 'VENTILATE_CLOSE') {
    return $r('app.media.ve_ic_window_vent_closed');
  }
  // ── 空调 ──
  if (android === 'AIR_CONDITIONER_OPEN') {
    return $r('app.media.ve_ic_ac_opened');
  }
  if (android === 'AIR_CONDITIONER_CLOSE') {
    return $r('app.media.ve_ic_ac_closed');
  }
  if (android === 'AIR_CONDITIONER_REFRIGERATION' || android === 'ACC_CONTROL_ON') {
    return $r('app.media.ve_ic_ac_mode');
  }
  if (android === 'AIR_CONDITIONER_HEATING' || android === 'ACC_CONTROL_OFF') {
    return $r('app.media.ve_ic_defrost_opened');
  }
  if (android.indexOf('REMOTE_WINDSPEED') >= 0) {
    return $r('app.media.ve_ic_ac_add_sub');
  }
  if (android === 'REMOTE_HEATING_ON') {
    return $r('app.media.ve_ic_main_seat_heat_opened');
  }
  if (android === 'REMOTE_HEATING_OFF') {
    return $r('app.media.ve_ic_main_seat_heat_closed');
  }
  // ── 寻车 / 灯光 ──
  if (android === 'CAR_SEARCH') {
    return $r('app.media.ve_ic_find_car_closed');
  }
  // ── 充电 ──
  if (android === 'START_CHARGE') {
    return $r('app.media.ve_ic_charge_opened');
  }
  if (android === 'STOP_CHARGE') {
    return $r('app.media.ve_ic_charge_closed');
  }
  // ── 上下电 ──
  if (android === 'POWER_ON' || android === 'POWER_OFF') {
    return $r('app.media.ve_ic_power');
  }
  // ── 后视镜 ──
  if (android === 'REARVIEW_MIRROR_OPEN') {
    return $r('app.media.ve_ic_mirror_opened');
  }
  if (android === 'REARVIEW_MIRROR_CLOSE') {
    return $r('app.media.ve_ic_mirror_closed');
  }
  // ── 泊车 ──
  if (android === 'PARKING_STARTING' || android === 'PARKING_STOP') {
    return $r('app.media.ve_ic_parking');
  }
  // 兜底
  return $r('app.media.ve_ic_light_show');
}
