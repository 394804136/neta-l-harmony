import { postJson, postForm, getSigned, ApiResp, ApiConfig } from './Api';
import { JsonSafe } from './JsonSafe';
import { b64encode, b64decode, fromUtf8 } from './Hex';
import { DeviceKey } from './Key';
import { parseKeyData, KeyData } from './KeyData';

/** 这个响应是否"参数形态不对"，值得换一种发法再试 */
function needAnotherTry(r: ApiResp): boolean {
  if (r.ok) {
    return false;
  }
  if (r.code === 30255) {          // 签名不一致：说明服务端计算的原文与我们的 body 不同
    return true;
  }
  if (r.message.indexOf('not present') >= 0) {   // @RequestParam 取不到，说明位置不对
    return true;
  }
  return false;
}

/** 云端接口封装 —— 与 Android 端 D1/g.java + p073y1/A0.java 一致 */
/** 绑定车辆的精简信息 */
export interface VehicleLite {
  vin: string;
  modelCode: string;
  seriesName: string;
  plateNumber: string;
  bleProtocol: string;
  blePattern: boolean;
  isCurrent: boolean;
  /** 服务端给这台车的权限配置串（分享钥匙时要放进签名原文） */
  permissionConfig: string;
}

export class Provision {
  /**
   * ① 手机号 → 短信验证码
   *
   * 2026-10-21 定案（PC 侧 jadx：D1/o.java 自己拼 HttpURLConnection，不走 Retrofit）：
   *   phone 必须放在 **URL-encoded form body** 里，且签名走“参数分支”——
   *   原文不含 `json:` 段，而是把参数按 `键小写:值` 拼在 timestamp 之后（再拼 appSecret）。
   *   之前 40 余种组合全失败，是因为签名一直按 json 分支算，base 串和 body 对不上。
   *   实测：form body + 参数分支 → 40505/40502（已越过验签），坏签名 → 30255。
   */
  static async sendCode(phone: string, deviceId: string, log: (m: string) => void): Promise<ApiResp> {
    const P = '/pivot/account/2.0/sendCodeAndSignCheck';
    log('发码请求中…');
    try {
      const r = await postForm(P, [['phone', phone]], deviceId, '');
      log('发码 → code=' + r.code + ' ' + r.message.substring(0, 60));
      if (r.ok) {
        return r;
      }
      if (r.code === 40502) {
        return { ok: false, code: r.code, message: '手机号格式不对（服务端已收到并验签通过）', data: '' };
      }
      return r;
    } catch (e) {
      const msg = (e as Error).message;
      log('发码 异常: ' + msg);
      return { ok: false, code: -9, message: '异常: ' + msg, data: '' };
    }
  }

  /**
   * 服务端要的 userName 是登录响应里的 `customer.id`（PC 侧 jadx D1/k.java 的取值顺序：
   * access_token ← token.access_token，userId ← customer.id，phone ← customer.phone）。
   * JWT 里的 user_name 是 `id,类型,手机号` 这种三段串，直接当 userName 发会 110415。
   * 这里按可能性给出候选：customer.id → JWT user_name 的逗号前段 → JWT 原值 → 手机号。
   */
  static userNameCandidates(dataJson: string, jwtUserName: string, phone: string): string[] {
    const out: string[] = [];
    if (dataJson.length > 0) {
      try {
        const obj = JSON.parse(dataJson) as Record<string, Object>;
        const c = obj['customer'];
        if (c !== undefined && c !== null) {
          const cu = c as Record<string, Object>;
          if (cu['id'] !== undefined && cu['id'] !== null) {
            const id = String(cu['id']).trim();
            if (id.length > 0 && out.indexOf(id) < 0) {
              out.push(id);
            }
          }
        }
      } catch (e) {
        // 响应不是预期结构就跳过，候选里还有别的
      }
    }
    if (jwtUserName.length > 0) {
      const head = jwtUserName.split(',')[0].trim();
      if (head.length > 0 && out.indexOf(head) < 0) {
        out.push(head);
      }
      if (out.indexOf(jwtUserName) < 0) {
        out.push(jwtUserName);
      }
    }
    if (phone.length > 0 && out.indexOf(phone) < 0) {
      out.push(phone);
    }
    return out;
  }

  /** 从 JWT access_token 里取用户标识（服务端用它做身份匹配，不是手机号） */
  static jwtUserName(token: string): string {
    try {
      const parts = token.split('.');
      if (parts.length < 2) {
        return '';
      }
      let p = parts[1].replaceAll('-', '+').replaceAll('_', '/');
      while (p.length % 4 !== 0) {
        p += '=';
      }
      const json = fromUtf8(b64decode(p));
      const obj = JSON.parse(json) as Record<string, Object>;
      const keys: string[] = ['user_name', 'username', 'userName', 'sub', 'loginName'];
      for (let i = 0; i < keys.length; i++) {
        const v = obj[keys[i]];
        if (v !== undefined && v !== null && String(v).length > 0) {
          return String(v);
        }
      }
      return '';
    } catch (e) {
      return '';
    }
  }

  /** 包一层 try/catch：单个形态抛异常不能中断后续尝试 */
  private static async tryCall(path: string, body: string, deviceId: string, query: string,
    ctype: string, log: (m: string) => void, tag: string): Promise<ApiResp> {
    try {
      const r = await postJson(path, body, deviceId, '', query, ctype);
      log(tag + ' → code=' + r.code + ' ' + r.message.substring(0, 60));
      return r;
    } catch (e) {
      const msg = (e as Error).message;
      log(tag + ' 异常: ' + msg);
      return { ok: false, code: -9, message: '异常: ' + msg, data: '' };
    }
  }

  /** ② 验证码登录；seriesNo 用本机持久化的随机串代替 Android ID */
  static async login(phone: string, code: string, seriesNo: string, deviceId: string): Promise<ApiResp> {
    const body = JSON.stringify({
      phone: phone,
      code: code,
      appVersion: '6.4.2',
      seriesNo: seriesNo,
      deviceType: '2',
      pushToken: 'app.netal'
    });
    return postJson('/pivot/account/2.0/accountSafe/registerOrLoginUncheck', body, deviceId, '');
  }

  /**
   * token 过期静默刷新 —— 官方 6.4.4 的实现：
   *   RefreshTokenApi: @FormUrlEncoded @POST("customer/account/info/refreshApiToken")
   *                    refreshToken(@Field("refreshToken") String)
   *   返回 RefreshTokenInfo{ token, refreshToken, expires, type }
   * 官方在 RefreshTokenInterceptor 里遇到 30219/405/406/416/401 就先调它，
   * 刷新成功用户完全无感；刷不动才登出。
   */
  static async refreshToken(refreshToken: string, serial: string): Promise<ApiResp> {
    const pairs: string[][] = [['refreshToken', refreshToken]];
    return postForm('/customer/account/info/refreshApiToken', pairs, serial, '');
  }

  /** ③ 上传设备公钥（X.509 DER → Base64） */
  static async uploadPubkey(token: string, userName: string, deviceId: string,
    deviceModel: string, sysVersion: string, devKey: DeviceKey, serial: string): Promise<ApiResp> {
    const body = JSON.stringify({
      userName: userName,
      deviceID: deviceId,
      deviceModel: deviceModel,
      deviceSysVer: sysVersion,
      eccPubkey: b64encode(devKey.pubDer)
    });
    return postJson('/pivot/digitalkey/digitalkey/mobile/eccPubkeyUpload', body, serial, token);
  }

  /** ④ 查钥匙列表 */
  static async getKeyList(token: string, userName: string, deviceId: string, serial: string): Promise<ApiResp> {
    return postJson('/pivot/digitalkey/digitalkey/mobile/getKeyListByUserName',
      JSON.stringify({ userName: userName, deviceID: deviceId }), serial, token);
  }

  /** ④b 查「别人分享给我」的钥匙（被授权账号走这条，车主账号用不上） */
  static async getSharedKeys(token: string, userName: string, serial: string): Promise<ApiResp> {
    return postJson('/pivot/digitalkey/digitalkey/mobile/getSharedKeysByUserName',
      JSON.stringify({ userName: userName, includeDisabled: true }), serial, token);
  }

  /** ④c 按 VIN 查本机在这台车上可用的钥匙（返回体 currentKey 就是它） */
  static async getSharedKeysByVin(token: string, userName: string, deviceId: string,
    vin: string, serial: string): Promise<ApiResp> {
    return postJson('/pivot/digitalkey/digitalkey/mobile/getSharedKeys',
      JSON.stringify({ userName: userName, deviceID: deviceId, vin: vin, VIN: vin }), serial, token);
  }

  /**
   * 【2026-10-28 15:5x】车主分享钥匙给另一个手机号（官方 SDK sharedKeyRequest）。
   * 签名原文（TBOEKeyManager.java:869~892）：
   *   origin = userName + deviceID + VIN + shareToMobileNo + sharedKeyType("2") + startTime秒 + endTime秒 + permissionConfig
   *   signature = Base64( SHA256withECDSA(本机私钥, UTF8(origin)) )
   */
  static async sharedKeyRequest(token: string, userName: string, deviceId: string,
    shareToMobileNo: string, vin: string, startTime: number, endTime: number,
    nickName: string, permissionConfig: string, signature: string,
    serial: string): Promise<ApiResp> {
    const body = JSON.stringify({
      deviceID: deviceId,
      userName: userName,
      sharedKeyType: '2',
      shareToMobileNo: shareToMobileNo,
      VIN: vin,
      startTime: startTime,
      endTime: endTime,
      offlineCount: 10,
      sharedKeyNickName: nickName,
      permissionConfig: permissionConfig,
      signature: signature
    });
    return postJson('/pivot/digitalkey/digitalkey/mobile/sharedKeyRequest', body, serial, token);
  }

  /**
   * 【2026-10-28 16:2x】改分享钥匙的授权期限（官方 updateSharedKeyPeriod）。
   * 请求体（NetworkRequestModule.m913do）：{ userName, deviceID, keyID, endTime, permissionConfig }
   * 不需要签名；endTime 用秒，永久就传官方那个远期值。
   */
  static async updateSharedKeyPeriod(token: string, userName: string, deviceId: string,
    keyID: string, endTime: number, permissionConfig: string, serial: string): Promise<ApiResp> {
    const body = JSON.stringify({
      userName: userName,
      deviceID: deviceId,
      keyID: keyID,
      endTime: endTime,
      permissionConfig: permissionConfig
    });
    return postJson('/pivot/digitalkey/digitalkey/mobile/updateSharedKeyPeriod', body, serial, token);
  }

  /** 官方「永久」用的远期时间戳（服务端 keyList 里永久那把就是它） */
  static readonly FOREVER_END_TIME: number = 3369968496;

  /** ⑤-d 车主撤回分享（按 VIN）：重新分享前先撤回旧的，服务端才会新建一把。
   *  服务端报错原文：需要 userName, deviceID, VIN, shareToMobileNo（少了手机号会 110553）*/
  static async withdrawSharedKeyByVIN(token: string, userName: string, deviceId: string,
    vin: string, shareToMobileNo: string, serial: string): Promise<ApiResp> {
    const body = JSON.stringify({
      userName: userName,
      deviceID: deviceId,
      VIN: vin,
      shareToMobileNo: shareToMobileNo
    });
    return postJson('/pivot/digitalkey/digitalkey/mobile/withdrawSharedKeyByVIN', body, serial, token);
  }

  /** ⑤ 申请车主钥匙 → KEY_DATA */
  static async ownerKeyRequest(token: string, userName: string, deviceId: string,
    vin: string, serial: string): Promise<ApiResp> {
    // 【2026-10-26 17:2x】修正时间单位：协议里 startTime/endTime 是**秒**（见钥匙原文
    // 1792579355 / 3292981091），原来这里传的是毫秒，比协议大 1000 倍。
    // 官方车主钥匙的有效期实测为「签发时刻 + 50 年」（1576800000 秒），这里照抄。
    const nowSec = Math.floor(Date.now() / 1000);
    const body = JSON.stringify({
      userName: userName,
      deviceID: deviceId,
      VIN: vin,
      startTime: nowSec,
      endTime: nowSec + 1576800000,
      offlineCount: 10
    });
    return postJson('/pivot/digitalkey/digitalkey/mobile/ownerKeyRequest', body, serial, token);
  }

  /**
   * ⑤-b 作废车主钥匙（放弃）
   *
   * 来源：官方 6.4.4 未加固反编译（同日拉到的源码）
   *   TBOEKeyManager.abandonOwnerKey(keyID, requestID, callback)
   *   → POST digitalkey/digitalkey/mobile/abandonOwnerKey
   *   → body = WithdrawOwnerKeyReqBean { deviceID, keyID, userName }（没有 VIN、没有签名段）
   *
   * 为什么需要：ownerKeyRequest 在「该账号名下已有车主钥匙」时返回 110202，
   * 而那把老钥匙是按**旧设备公钥**签发的（车端白名单里存的是旧 ECC 公钥），
   * 换到本机后握手验签必然失败。只能先作废、再重签，钥匙才会换到本机公钥上。
   */
  static async abandonOwnerKey(token: string, userName: string, deviceId: string,
    keyID: string, serial: string): Promise<ApiResp> {
    const body = JSON.stringify({
      deviceID: deviceId,
      keyID: keyID,
      userName: userName
    });
    return postJson('/pivot/digitalkey/digitalkey/mobile/abandonOwnerKey', body, serial, token);
  }

  /** ⑥ 激活已有钥匙 → KEY_DATA */
  static async activeKeyByID(token: string, userName: string, deviceId: string,
    keyId: string, serial: string): Promise<ApiResp> {
    return postJson('/pivot/digitalkey/digitalkey/mobile/activeKeyByID',
      JSON.stringify({ userName: userName, deviceID: deviceId, keyID: keyId }), serial, token);
  }

  /** ⑦ 白名单（含本机 keyID 校验） */
  static async whiteList(token: string, userName: string, deviceId: string,
    vins: string[], serial: string): Promise<ApiResp> {
    return postJson('/pivot/digitalkey/digitalkey/mobile/getWhiteListByVINList',
      JSON.stringify({ userName: userName, deviceID: deviceId, VINList: vins }), serial, token);
  }

  /** ⑧ 云端车控：opr 就是指令目录里的 functionId */
  static async rvcCombined(token: string, vin: string, cmds: RvcCmd[], serial: string): Promise<ApiResp> {
    // 云控走设备网关 18444（Android 端 n.DEVICE），发到 18443 会 42500 云服务异常
    const body = JSON.stringify({ vin: vin, combinedCmd: cmds });
    return postJson('/pivot/rvc-api/remoteControl/1.0/rvcCombined', body, serial, token,
      '', 'application/json', ApiConfig.DEVICE_URL);
  }

  /** ⑨ 云控结果轮询 */
  /** 单指令云控（Android 端 D1/o.java:f 用的就是 rvcAll，form body + 参数分支签名） */
  static async rvcAll(token: string, vin: string, opr: number, serial: string,
    value: string = '', params: string = ''): Promise<ApiResp> {
    // 官方 ControlApi.sendSingleCmd(@Field("vin"), @Field("opr"), @Field("params"))
    // —— 云端只认 vin/opr/params 三个字段，value 是我们早期自己加的（服务端忽略），保留仅为兼容。
    const pairs: string[][] = [['opr', String(opr)], ['vin', vin]];
    if (value.length > 0) {
      pairs.push(['value', value]);
    }
    if (params.length > 0) {
      pairs.push(['params', params]);
    }
    return postForm('/pivot/rvc-api/remoteControl/1.0/rvcAll', pairs, serial, token);
  }

  /**
   * 车辆能力位图（GET pivot/common-api/manage/1.0/queryEntryConfiguration?vin=…）
   *
   * 官方用它决定「哪些按钮显示」：返回 22 个数字键 → boolean。
   * 键义来自 com/hezhong/vehicle/control/entity/CarEntryConfigInfo.java 的 @SerializedName。
   * 之前我们照 EP30 的 assets/car_config.json 抄功能表，才出现「天窗没反应」「尾门对不上」
   * 这类错；改成读这台车自己的位图，才不会再猜。
   */
  static async entryConfig(token: string, vin: string, serial: string): Promise<ApiResp> {
    return getSigned('/pivot/common-api/manage/1.0/queryEntryConfiguration',
      [['vin', vin]], serial, token);
  }

  /** 单指令云控（短超时版）—— 桌面卡片点击用：卡片扩展进程存活时间有限，超时压到 4s/6s */
  static async rvcAllFast(token: string, vin: string, opr: number, serial: string,
    value: string = '', params: string = ''): Promise<ApiResp> {
    const pairs: string[][] = [['opr', String(opr)], ['vin', vin]];
    if (value.length > 0) {
      pairs.push(['value', value]);
    }
    if (params.length > 0) {
      pairs.push(['params', params]);
    }
    return postForm('/pivot/rvc-api/remoteControl/1.0/rvcAll', pairs, serial, token, 4000, 6000);
  }

  /**
   * 360 寻车取图：车机拍完会把「四视图」逐张上传云端，用命令返回的 eventId 换图片地址。
   * 官方 com.hezhong.vehicle.entity.FindFileDto(vin, xcallType="8", eventId)
   *      → POST pivot/rescue-api/1.0/findFileUrl → FindFile{createTime, fileList[].url}
   * 这才是「四周都能看」的那条链路；车机上那张 carsearch.jpg 只是车机自己拼的一张，屏幕不亮就不生成。
   */
  static async findFileUrl(token: string, vin: string, eventId: string, serial: string): Promise<ApiResp> {
    const body = JSON.stringify({ vin: vin, xcallType: '8', eventId: eventId });
    return postJson('/pivot/rescue-api/1.0/findFileUrl', body, serial, token);
  }

  /** 云控结果查询（rvcAll 的配对接口，用返回的 eventId 查） */
  static async queryResult(token: string, eventId: string, serial: string): Promise<ApiResp> {
    const pairs: string[][] = [['eventId', eventId]];
    return postForm('/pivot/rvc-api/remoteControl/1.0/queryResult', pairs, serial, token);
  }

  /** ⑦' 下载钥匙原文 —— 非车主（授权用车人）或钥匙已被分享时走这条（p073y1/A0.java 的 else 分支） */
  static async downloadKeyRawDataByKeyIDList(token: string, userName: string, deviceId: string,
    keyIDs: string[], serial: string): Promise<ApiResp> {
    const ids: string[] = [];
    for (let i = 0; i < keyIDs.length; i++) {
      ids.push(keyIDs[i]);
    }
    const body = JSON.stringify({ userName: userName, deviceID: deviceId, keyIDList: ids });
    return postJson('/pivot/digitalkey/digitalkey/mobile/downloadKeyRawDataByKeyIDList', body, serial, token);
  }

  /** 远程车况（18443 的 veh-status 网关，form body）—— 用来判断账号对这台的授权是否真的有效 */
  /** 绑定车辆列表（官方 listBindVehicle）：登录后用来自动确定 VIN 与车型 */
  static async listVehicles(token: string, serial: string): Promise<ApiResp> {
    return postJson('/pivot/mds-api/vehicleAccount/1.0/listBindVehicle', '{}', serial, token);
  }

  /** 切换当前车（官方 updateCurrentVehicle） */
  static async updateCurrentVehicle(token: string, vin: string, serial: string): Promise<ApiResp> {
    const pairs: string[][] = [['vin', vin]];
    return postForm('/pivot/mds-api/vehicleAccount/1.0/updateCurrentVehicle', pairs, serial, token);
  }

  /** 解析绑定车辆列表 */
  static parseVehicles(dataJson: string): VehicleLite[] {
    const out: VehicleLite[] = [];
    if (dataJson.length === 0) {
      return out;
    }
    let arr: Object[] | null = null;
    try {
      const root = JSON.parse(dataJson) as Object;
      if (root instanceof Array) {
        arr = root as Object[];
      } else {
        const o = root as Record<string, Object>;
        if (o['list'] !== undefined && o['list'] !== null) {
          arr = o['list'] as Object[];
        } else if (o['vehicleList'] !== undefined && o['vehicleList'] !== null) {
          arr = o['vehicleList'] as Object[];
        }
      }
    } catch (e) {
      return out;
    }
    if (arr === null) {
      return out;
    }
    for (let i = 0; i < arr.length; i++) {
      const it = arr[i] as Record<string, Object>;
      const v: VehicleLite = {
        vin: it['vin'] === undefined ? '' : String(it['vin']),
        modelCode: it['modelCode'] === undefined ? '' : String(it['modelCode']),
        seriesName: it['seriesName'] === undefined ? '' : String(it['seriesName']),
        plateNumber: it['plateNumber'] === undefined ? '' : String(it['plateNumber']),
        bleProtocol: it['bleProtocol'] === undefined ? '' : String(it['bleProtocol']),
        blePattern: it['blePattern'] === true || String(it['blePattern']) === 'true',
        isCurrent: it['isCurrent'] === true || String(it['isCurrent']) === 'true',
        permissionConfig: it['permissionConfig'] === undefined || it['permissionConfig'] === null
          ? '' : String(it['permissionConfig'])
      };
      if (v.vin.length > 0) {
        out.push(v);
      }
    }
    return out;
  }

  static async vehicleData(token: string, vin: string, serial: string): Promise<ApiResp> {
    const pairs: string[][] = [['types', '0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15'], ['vin', vin]];
    return postForm('/pivot/veh-status/vehicle-status-control/1.0/getAppVehicleData', pairs, serial, token);
  }

  /**
   * 【2026-10-29 23:3x】车况 V2（官方 6.4.4 用的是 getAppVehicleV2Data）。
   * 字段是 V1 的超集（同样带 vehicleBasic / doorCoverStatus），所以解析器不用改；
   * 调用方先试 V2，拿不到再回落 V1。
   */
  static async vehicleDataV2(token: string, vin: string, serial: string): Promise<ApiResp> {
    const pairs: string[][] = [['types', '0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20'], ['vin', vin]];
    return postForm('/pivot/veh-status/vehicle-status-control/1.0/getAppVehicleV2Data', pairs, serial, token);
  }

  /**
   * 【2026-10-30 01:0x 实测通过】车机 OTA 版本查询（GET）。
   * 返回 { vin, version:"1.2.1", releaseNotes:"【标题】…升级公告全文…" }
   * —— 官方 App 的「车机系统升级」页就靠这个；我们现在能显示车机固件版本 + 公告。
   */
  static async otaVersion(token: string, vin: string, serial: string): Promise<ApiResp> {
    return getSigned('/pivot/ota-plat-api/query/vehicle/version', [['vin', vin]], serial, token);
  }

  /**
   * 【实测 20000】车辆配置：{ config:"增程310闪充PRO版", materialCode, normModelCode:"EP32" }
   * 比我们自己按油量猜"纯电/增程"更准，还能给出官方车型名。
   */
  static async carConfig(token: string, vin: string, serial: string): Promise<ApiResp> {
    // 注意：ArkTS 不允许无类型对象字面量，这里直接拼 JSON 串
    return postJson('/pivot/mds-api/vehicle/1.0/selectConfigInfoByVin',
      '{"vin":"' + vin + '"}', serial, token);
  }

  /**
   * 【实测 20000】车辆档案/健康记录（form 传 vin）：
   * currentMileage=18398km、useTime=897 天、saleTime、grade=10、seriesName=L系。
   */
  static async healthRecord(token: string, vin: string, serial: string): Promise<ApiResp> {
    return postForm('/pivot/after-sale-service-mgr/healthData/1.0/getVehicleHealthRecord',
      [['vin', vin]], serial, token);
  }

  /**
   * 【2026-10-30 01:1x 实测 20000】被授权用户列表（POST + query vin）。
   * 返回 total + list：authName / authPhone / startTime / endTime / bindStatus / accountType。
   * ★参数必须在 query 上（放 body 会报 Required String parameter 'vin' is not present）。
   */
  static async userAuthPage(token: string, vin: string, serial: string): Promise<ApiResp> {
    return postJson('/pivot/mds-api/vehicleAccount/1.0/listUserAuthPage', '', serial, token,
      'vin=' + vin + '&pageIndex=1&pageSize=20');
  }

  /**
   * 【实测 20000】绑定车辆列表（POST 空 body）：车牌号、绑定时间、accountType、vehicleType。
   * 车牌我们以前一直没拿到，这个接口直接给。
   */
  static async bindVehicleList(token: string, serial: string): Promise<ApiResp> {
    return postJson('/pivot/mds-api/vehicleAccount/1.0/listBindVehicle', '', serial, token);
  }

  /**
   * MQTT 通道配置（官方 mqttSettingAll）：返回 businessObj 里的 server/port/topics/qos 等。
   *
   * ★【2026-10-29 23:5x 日志实证】不带参数会 code=110411「user must be in query or body」。
   * 官方声明是 `@Query("userName")` + `@Query("deviceId")`，两个都必须带。
   */
  static keyDataFrom(resp: ApiResp): KeyData {
    if (!resp.ok) {
      throw new Error('取 KEY_DATA 失败: ' + resp.code + ' ' + resp.message);
    }
    let raw = resp.data;
    // data 可能是字符串，也可能是对象里带字段
    if (raw.startsWith('{')) {
      const obj = JsonSafe.obj(raw);
      if (obj['keyData'] !== undefined) {
        raw = String(obj['keyData']);
      } else if (obj['KEY_DATA'] !== undefined) {
        raw = String(obj['KEY_DATA']);
      }
    }
    raw = raw.replace(/^"|"$/g, '');
    return parseKeyData(raw);
  }
}

/**
 * ArkTS 不允许索引签名（arkts-no-indexed-signatures），用 Record 表达同样的形状。
 * 注意：构造字面量时 key 必须加引号，如 { 'status': 1 }。
 */
export type RvcParam = Record<string, number | string | boolean>;

export interface RvcCmd {
  opr: number;
  params?: RvcParam[];
}
