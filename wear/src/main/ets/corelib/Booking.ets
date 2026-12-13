/**
 * Booking.ets —— 云端预约（空调 / 充电 / 电池保温）
 *
 * 【2026-11-07 21:2x】接口与字段全部来自官方 App 反编译（`哪吒车控官方未加固.apk` → classes5.dex）：
 *   VehicleApi.java:
 *     @GET ("pivot/ota-plat-api/app/1.0/air-condition/reserve-support")  查是否支持预约（@Query vin/accessToken）
 *     @POST("pivot/rvc-api/booking/1.0/findByType")        @Query vin,@Query type → List<ControlCarOrderInfo>
 *     @POST("pivot/rvc-api/booking/1.0/saveOrUpdate")      @Body NewBookInfo
 *     @POST("pivot/rvc-api/booking/1.0/updateValid")       @Body SubEditDto     启用/停用
 *     @POST("pivot/rvc-api/booking/1.0/updateRecord")      @Body SubEditDto     删除
 *     @POST("pivot/rvc-api/booking/1.0/updateHeatPreservationStatus") @Body ChargeHeatSubOpen
 *   AcSubVM.java: ORDER_AC_TYPE = 1（空调）；ChargeManagerVM 用 2（充电）；ChargeHeatVM 用 3（电池保温）
 *   MagicAcReservationDialog.handleAddOrder(): NewBookInfo 逐个字段的取值为：
 *     hour/minute = 时间轮选中项；id = 编辑时带；pinCode = 操作 PIN；uuid = 用户 ID；vin；
 *     valid = 1 启用 / 0 停用；cycle = 周掩码（全不选 → 0，否则 parseInt("1"+七位掩码)）；
 *     type = 1；modes = 空调模式（勾选才带）；temp = 目标温度（JSON 名是 "temp"）
 *   SubEditDto(model, opr, param{id, valid}, uuid, vin, pinCode)
 */
import { ApiResp, postJsonOfficial, getSignedOfficial } from './Api';

// 【2026-11-07 22:0x 实测 code=2300003 Invalid URL format】本工程 BASE_URL 结尾没有斜杠，
// 而所有既有云端路径都以 '/' 开头（如 '/pivot/digitalkey/...'），签名原文也用带斜杠的形式。
// 这五个预约路径最初漏了前导斜杠，拼成 https://host:18443pivot/... → URL 非法。
const PATH_SUPPORT: string = '/pivot/ota-plat-api/app/1.0/air-condition/reserve-support';
const PATH_FIND: string = '/pivot/rvc-api/booking/1.0/findByType';
const PATH_SAVE: string = '/pivot/rvc-api/booking/1.0/saveOrUpdate';
const PATH_VALID: string = '/pivot/rvc-api/booking/1.0/updateValid';
const PATH_DEL: string = '/pivot/rvc-api/booking/1.0/updateRecord';
const PATH_PIN: string = '/pivot/account/1.0/selectPinCodeByUuid';
const PATH_HEAT: string = '/pivot/rvc-api/booking/1.0/updateHeatPreservationStatus';

/** 预约类型：官方 AcSubVM.ORDER_AC_TYPE / ChargeManagerVM / ChargeHeatVM 各自的常量 */
export class BookingType {
  static readonly AC: number = 1;
}

/** NewBookInfo（官方 @Body 类）：字段名与官方一致，JSON 名 temp 对应 acTemp */
export interface NewBookInfo {
  hour: number;
  minute: number;
  /** 周掩码：0 = 单次 */
  cycle: number;
  /** 1 空调 / 2 充电 / 3 电池保温 */
  type: number;
  /** 1 启用 / 0 停用 */
  valid: number;
  vin: string;
  /** 登录响应 customer.id */
  uuid: string;
  /** 操作 PIN */
  pinCode: string;
  /** 目标温度（JSON 名 temp） */
  temp: number;
  /** 空调模式：1 制冷 / 2 制热（官方 book.setModes(this.mode)） */
  modes?: number;
  /** 运行时长（官方只有预约充电用到，空调链路未确认，暂不带） */
  length?: number;
  /** 编辑已有预约时带 */
  id?: number;
}

/** SubEditDto.param */
export interface SubEditParam {
  id: number;
  valid?: number;
}

/** SubEditDto（官方启停/删除的 @Body 类） */
export interface SubEditDto {
  vin: string;
  uuid: string;
  pinCode: string;
  param: SubEditParam;
  model?: string;
  opr?: number;
}


/** 一条预约（字段名按官方 ControlCarOrderInfo 的 getter，取不到就留默认） */
export interface BookingItem {
  id: number;
  type: number;
  hour: number;
  minute: number;
  /** 周掩码：0 = 一次性；否则形如 1xxxxxxx（首位恒 1） */
  cycle: number;
  valid: number;
  temp: number;
  modes: number;
  length: number;
}

/**
 * 查这台车支不支持预约（GET，只读）
 *
 * 【2026-11-07 22:1x】照官方 VehicleApi 原样：只有 @Query("vin")，**没有 accessToken**。
 * token 走 Authorization 头。我们之前多塞了 accessToken，改成只传 vin。
 * 返回 {"bSupport":true/false}；但官方 App 判空调预约入口用的是本地车型判断
 * （MagicAcReservationActivity.isSupportAcSub = !isEP10Or11Cur()），并不看这个字段。
 */
export async function reserveSupport(vin: string, token: string, deviceId: string): Promise<ApiResp> {
  return getSignedOfficial(PATH_SUPPORT, [['vin', vin]], deviceId, token);
}

/** 预约列表（POST + query，无 body） */
export async function findBookings(vin: string, type: number, token: string,
  deviceId: string): Promise<ApiResp> {
  const q = 'vin=' + encodeURIComponent(vin) + '&type=' + type;
  return postJsonOfficial(PATH_FIND, '', deviceId, token, q);
}

/** 新建 / 修改预约（同一个接口，带 id 就是改） */
export async function saveBooking(body: string, token: string, deviceId: string): Promise<ApiResp> {
  return postJsonOfficial(PATH_SAVE, body, deviceId, token);
}

/** 启用 / 停用 */
export async function setBookingValid(body: string, token: string, deviceId: string): Promise<ApiResp> {
  return postJsonOfficial(PATH_VALID, body, deviceId, token);
}

/** 删除 */
export async function deleteBooking(body: string, token: string, deviceId: string): Promise<ApiResp> {
  return postJsonOfficial(PATH_DEL, body, deviceId, token);
}

/**
 * 取操作 PIN（官方 SecurityApi.getPinCode）
 *
 * 【2026-11-07 23:5x】来自官方反编译：
 *   @POST("pivot/account/1.0/selectPinCodeByUuid") @Query("uuid") → TspResponse<String>
 *   SecurityRepository.getPinCode(userId)
 *
 * 注意官方自己的 checkHavePin 用的是**本地** getAppProvider().getPin()，
 * 这条云端接口是跨设备取回那枚 PIN 的路子。返回可能是明文也可能是掩码，
 * 所以调用方必须按"形状"判断（4~6 位数字才认），不能盲信。
 */
export async function fetchPinCode(uuid: string, token: string, deviceId: string): Promise<ApiResp> {
  return postJsonOfficial(PATH_PIN, '', deviceId, token, 'uuid=' + encodeURIComponent(uuid));
}

/**
 * 周掩码编码（官方同款）：status 是 7 位字符串，全 '0' → cycle=0（一次性）
 * 否则 cycle = parseInt("1" + status)
 *
 * 位的顺序官方没写死（界面上那排是周日→周六还是周一→周日没有证据区分），
 * 这里按「周一在前、周日最后」排列，并在界面上照这个顺序标注，避免自己都看错。
 */
export function encodeCycle(week: boolean[]): number {
  let s = '';
  for (let i = 0; i < 7; i++) {
    s += week[i] ? '1' : '0';
  }
  if (s === '0000000') {
    return 0;
  }
  const n = Number('1' + s);
  return isNaN(n) ? 0 : n;
}

/** 把 cycle 还原成 7 个勾选位，用于回显 */
export function decodeCycle(cycle: number): boolean[] {
  const out: boolean[] = [false, false, false, false, false, false, false];
  if (!cycle) {
    return out;
  }
  const s = String(cycle);
  // 首位是前缀 '1'，后面 7 位才是掩码
  const mask = s.length >= 8 ? s.substring(s.length - 7) : s;
  for (let i = 0; i < 7 && i < mask.length; i++) {
    out[i] = mask.charAt(i) === '1';
  }
  return out;
}

/** 周掩码 → 人看的文字 */
export function cycleText(cycle: number): string {
  if (!cycle) {
    return '单次';
  }
  const names: string[] = ['一', '二', '三', '四', '五', '六', '日'];
  const w = decodeCycle(cycle);
  const on: string[] = [];
  for (let i = 0; i < 7; i++) {
    if (w[i]) {
      on.push(names[i]);
    }
  }
  if (on.length === 7) {
    return '每天';
  }
  return '周' + on.join('、');
}

/** 解析 findByType 的返回 */
export function parseBookings(data: string): BookingItem[] {
  const out: BookingItem[] = [];
  try {
    const arr = JSON.parse(data) as Object[];
    if (!Array.isArray(arr)) {
      return out;
    }
    for (let i = 0; i < arr.length; i++) {
      const o = arr[i] as Record<string, Object>;
      if (o === null || o === undefined) {
        continue;
      }
      out.push({
        id: numOf(o, 'id'),
        type: numOf(o, 'type'),
        hour: numOf(o, 'hour'),
        minute: numOf(o, 'minute'),
        cycle: numOf(o, 'cycle'),
        valid: numOf(o, 'valid'),
        temp: numOf(o, 'temp') > 0 ? numOf(o, 'temp') : numOf(o, 'acTemp'),
        modes: numOf(o, 'modes'),
        length: numOf(o, 'length')
      });
    }
  } catch (e) {
    // 结构不认识就当空列表
  }
  return out;
}

function numOf(o: Record<string, Object>, k: string): number {
  const v = o[k];
  if (v === undefined || v === null) {
    return 0;
  }
  const n = Number(String(v));
  return isNaN(n) ? 0 : n;
}
