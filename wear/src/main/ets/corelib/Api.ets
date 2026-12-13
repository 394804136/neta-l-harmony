import { http } from '@kit.NetworkKit';
import { sha256Hex, utf8 } from './Hex';

/** 合众云接入常量 —— 与 Android 端 D1/p.java 一致 */
export class ApiConfig {
  static readonly BASE_URL: string = 'https://appapi-pki.chehezhi.cn:18443';
  /** 数字钥匙网关（官方 digitalkey/* 接口都在这里，和车控网关不是同一个域） */
  /** 设备/云控网关：Android 端 n.DEVICE 枚举用的就是 18444（见 D1/p.java 的 a()） */
  static readonly DEVICE_URL: string = 'https://appapi-pki.chehezhi.cn:18444';
  static readonly APP_ID: string = 'YOUR_APP_ID';
  static readonly APP_KEY: string = 'YOUR_APP_KEY';
  static readonly APP_SECRET: string = 'YOUR_APP_SECRET';
  static readonly APP_VERSION: string = '6.4.2';
  static readonly CHANNEL: string = 'android';
  static readonly LOGIN_CHANNEL: string = '1';
}

export interface ApiResp {
  ok: boolean;
  code: number;
  message: string;
  /** 成功时是原始 JSON 字符串，失败时为空串 */
  data: string;
}

/** java.net.URLEncoder.encode(s, "UTF-8") 的等价实现：空格 -> '+'，safe = A-Za-z0-9 . - * _ */
export function javaUrlEncode(s: string): string {
  const bytes = utf8(s);
  let out = '';
  for (let i = 0; i < bytes.length; i++) {
    const b = bytes[i];
    if ((b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5a) || (b >= 0x61 && b <= 0x7a)
      || b === 0x2e || b === 0x2d || b === 0x2a || b === 0x5f) {
      out += String.fromCharCode(b);
    } else if (b === 0x20) {
      out += '+';
    } else {
      out += '%' + b.toString(16).toUpperCase().padStart(2, '0');
    }
  }
  return out;
}

/** D1/w.java:a() */
export async function signPost(path: string, body: string, nonce: string, timestamp: number): Promise<string> {
  let raw = 'POST' + path
    + 'appid:' + ApiConfig.APP_ID
    + 'appkey:' + ApiConfig.APP_KEY
    + 'nonce:' + nonce
    + 'timestamp:' + timestamp
    + 'json:' + body
    + ApiConfig.APP_SECRET;
  const enc = javaUrlEncode(raw);
  return sha256Hex(utf8(enc));
}

export function randomNonce(): string {
  const hex = '0123456789abcdef';
  let s = '';
  for (let i = 0; i < 32; i++) {
    s += hex.charAt(Math.floor(Math.random() * 16));
  }
  return s;
}

export async function buildHeaders(path: string, body: string, nonce: string,
  timestamp: number, deviceId: string, token: string): Promise<Record<string, string>> {
  const h: Record<string, string> = {
    'appId': ApiConfig.APP_ID,
    'appKey': ApiConfig.APP_KEY,
    'appVersion': ApiConfig.APP_VERSION,
    'login_channel': ApiConfig.LOGIN_CHANNEL,
    'channel': ApiConfig.CHANNEL,
    'nonce': nonce,
    'timestamp': timestamp.toString(),
    'sign': await signPost(path, body, nonce, timestamp),
    'Content-Type': 'application/json',
    'Accept': 'application/json',
    'request-id': 'Android-SDK-' + deviceId + '-' + timestamp
  };
  if (token.length > 0) {
    h['Authorization'] = token;
  }
  return h;
}

/**
 * 发起一次签名请求，返回服务端 JSON 原文 + 业务码。
 *
 * 两个实测结论（2026-10-21 真机）：
 *  1. 服务端把 query 纳入签名原文 —— 有 query 却不带进 sign 会返回 30255。
 *  2. HarmonyOS 的 http 不接受 extraData 为空串，会抛 `Parameter error` —— 空 body 时干脆不传该字段。
 */
export async function postJson(path: string, bodyObj: string, deviceId: string, token: string,
  query: string = '', contentType: string = 'application/json',
  base: string = ApiConfig.BASE_URL): Promise<ApiResp> {
  const nonce = randomNonce();
  const ts = Date.now();
  const fullPath = query.length > 0 ? path + '?' + query : path;
  // 关键：签名只用纯 path。实测 V1（body 不变、无 query）验签通过；把 query 拼进签名 path 会 30255。
  const headers = await buildHeaders(path, bodyObj, nonce, ts, deviceId, token);
  headers['Content-Type'] = contentType;
  const request = http.createHttp();
  const url = base + fullPath;
  const opts: http.HttpRequestOptions = {
    method: http.RequestMethod.POST,
    header: headers,
    expectDataType: http.HttpDataType.STRING,
    connectTimeout: 8000,
    readTimeout: 12000
  };
  if (bodyObj.length > 0) {
    opts.extraData = bodyObj;
  }
  try {
    const resp = await request.request(url, opts);
    return parseResp(resp.result as string);
  } finally {
    request.destroy();
  }
}

/** 解析服务端 JSON：业务成功码 200 / 20000 / 0（登录实返回 20000） */
export function parseResp(text: string): ApiResp {
  let code = -1;
  let message = '';
  let data = '';
  try {
    const obj = JSON.parse(text) as Record<string, Object>;
    if (obj['code'] !== undefined) {
      code = Number(obj['code']);
    }
    if (obj['message'] !== undefined) {
      message = String(obj['message']);
    } else if (obj['description'] !== undefined) {
      message = String(obj['description']);
    }
    if (obj['data'] !== undefined && obj['data'] !== null) {
      data = typeof obj['data'] === 'string' ? obj['data'] as string : JSON.stringify(obj['data']);
    } else if (obj['businessObj'] !== undefined && obj['businessObj'] !== null) {
      // 数字钥匙系列接口把业务数据放在顶层 businessObj 里（官方 App 抓包实证），
      // 之前只读 data 导致 keyList / whiteList / keyRawData 全部被误判为空
      data = JSON.stringify(obj['businessObj']);
    }
  } catch (e) {
    return { ok: false, code: -4, message: '响应不是 JSON: ' + text.substring(0, 120), data: '' };
  }
  const okCode = code === 200 || code === 20000 || code === 0;
  return { ok: okCode, code: code, message: message, data: data };
}

/**
 * D1/w.java:a() 的「参数分支」：json 为 null 时，按 `键小写:值` 依次拼接，**中间没有分隔符**。
 * sendCodeAndSignCheck 走的就是这条（Android 端 D1/o.java 调用点 flags=1016 → json=null + form Content-Type）。
 */
export async function signPostParams(path: string, pairs: string[][], nonce: string,
  timestamp: number): Promise<string> {
  let raw = 'POST' + path
    + 'appid:' + ApiConfig.APP_ID
    + 'appkey:' + ApiConfig.APP_KEY
    + 'nonce:' + nonce
    + 'timestamp:' + timestamp;
  // 【2026-10-31 12:5x】关键修正：表单参数必须**按 key 排序**再拼。
  // 官方 NetSignBuild.signResult() 原文：对 FormBody 先 sortedByKey(toMap(body)) 再逐个 `key小写:value`；
  // 我们原来按传入顺序拼 —— 单参数（opr/vin）时两者恰好相同所以一直没暴露，
  // 一带 params（顺序 opr,vin,params → 排序 opr,params,vin）就 30255 签名不一致。
  const sorted: string[][] = pairs.slice();
  sorted.sort((a: string[], b: string[]) => {
    const ka = a[0].toLowerCase();
    const kb = b[0].toLowerCase();
    if (ka < kb) {
      return -1;
    }
    return ka > kb ? 1 : 0;
  });
  for (let i = 0; i < sorted.length; i++) {
    raw += sorted[i][0].toLowerCase() + ':' + sorted[i][1];
  }
  raw += ApiConfig.APP_SECRET;
  return sha256Hex(utf8(javaUrlEncode(raw)));
}

/**
 * POST 表单 + 参数分支签名 —— 与 Android 端 D1/o.java 一致：
 *   body = `k=urlencode(v)&...`，Content-Type: application/x-www-form-urlencoded;charset=utf-8，
 *   签名原文没有 `json:` 段，改为按 `键小写:值` 把参数拼进去（再拼 appSecret）。
 * 2026-10-21 实测：这样发 phone 既不会 400 `phone is not present`，也不会 30255。
 */
export async function postForm(path: string, pairs: string[][], deviceId: string,
  token: string, connectTimeout: number = 8000, readTimeout: number = 12000): Promise<ApiResp> {
  const nonce = randomNonce();
  const ts = Date.now();
  const parts: string[] = [];
  for (let i = 0; i < pairs.length; i++) {
    parts.push(javaUrlEncode(pairs[i][0]) + '=' + javaUrlEncode(pairs[i][1]));
  }
  const body = parts.join('&');
  const headers: Record<string, string> = {
    'appId': ApiConfig.APP_ID,
    'appKey': ApiConfig.APP_KEY,
    'appVersion': ApiConfig.APP_VERSION,
    'login_channel': ApiConfig.LOGIN_CHANNEL,
    'channel': ApiConfig.CHANNEL,
    'nonce': nonce,
    'timestamp': ts.toString(),
    'sign': await signPostParams(path, pairs, nonce, ts),
    'Content-Type': 'application/x-www-form-urlencoded;charset=utf-8',
    'Accept': 'application/json',
    'request-id': 'Android-SDK-' + deviceId + '-' + ts
  };
  if (token.length > 0) {
    headers['Authorization'] = token;
  }
  const request = http.createHttp();
  const opts: http.HttpRequestOptions = {
    method: http.RequestMethod.POST,
    header: headers,
    extraData: body,
    expectDataType: http.HttpDataType.STRING,
    connectTimeout: connectTimeout,
    readTimeout: readTimeout
  };
  try {
    const resp = await request.request(ApiConfig.BASE_URL + path, opts);
    return parseResp(resp.result as string);
  } finally {
    request.destroy();
  }
}


/**
 * GET + 参数分支签名（签名里的 method 用 'GET'，参数仍按 k:v 拼进原文）。
 * 用途：官方的 GET 接口，如 `digitalkey/digitalkey/mobile/mqttSettingAll`。
 * 注意：query 必须是空集，签名原文不能带入 query，否则 30255。
 */
export async function getSigned(path: string, pairs: string[][], deviceId: string,
  token: string, connectTimeout: number = 8000, readTimeout: number = 12000,
  base: string = ApiConfig.BASE_URL): Promise<ApiResp> {
  const nonce = randomNonce();
  const ts = Date.now();
  let raw = 'GET' + path
    + 'appid:' + ApiConfig.APP_ID
    + 'appkey:' + ApiConfig.APP_KEY
    + 'nonce:' + nonce
    + 'timestamp:' + ts;
  for (let i = 0; i < pairs.length; i++) {
    raw += pairs[i][0].toLowerCase() + ':' + pairs[i][1];
  }
  raw += ApiConfig.APP_SECRET;
  const sign = await sha256Hex(utf8(javaUrlEncode(raw)));
  const headers: Record<string, string> = {
    'appId': ApiConfig.APP_ID,
    'appKey': ApiConfig.APP_KEY,
    'appVersion': ApiConfig.APP_VERSION,
    'login_channel': ApiConfig.LOGIN_CHANNEL,
    'channel': ApiConfig.CHANNEL,
    'nonce': nonce,
    'timestamp': ts.toString(),
    'sign': sign,
    'Accept': 'application/json',
    'request-id': 'Android-SDK-' + deviceId + '-' + ts
  };
  if (token.length > 0) {
    headers['Authorization'] = token;
  }
  let url = base + path;
  if (pairs.length > 0) {
    const q: string[] = [];
    for (let i = 0; i < pairs.length; i++) {
      q.push(javaUrlEncode(pairs[i][0]) + '=' + javaUrlEncode(pairs[i][1]));
    }
    url += '?' + q.join('&');
  }
  const request = http.createHttp();
  try {
    const r = await request.request(url, {
      method: http.RequestMethod.GET,
      header: headers,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: connectTimeout,
      readTimeout: readTimeout
    });
    return parseResp(String(r.result));
  } finally {
    request.destroy();
  }
}

/**
 * 【2026-11-07 22:1x 预约接口 code=签名不一致 的修复】
 *
 * 官方主 App 的签名器是 com/hezhong/nezha/util/NetSignBuild.java，规则与数字钥匙那套不同：
 *   sn = method + url.encodedPath()
 *      + ("appid:"+appId + "appkey:"+appKey + "nonce:"+nonce + "timestamp:"+ts)   ← 头块，只这 4 个
 *      + queryParams
 *           GET ：按 URL 顺序  lower(key) + "=" + value
 *           POST：按 key 排序  lower(key) + ":" + value
 *      + body
 *           POST JSON 且非空 → "json:" + body；空 body → 不加
 *      + appSecret
 *   然后删掉 \s \t \r \n → URLEncoder.encode(UTF-8) → sha256 十六进制
 *
 * 我们原来的 getSigned/signPost 是数字钥匙 SDK（D1/w.a）的口径：GET 用 `key:value`、
 * 空 body 也带 "json:"。数字钥匙/车况那些接口照旧，这两个官方口径的函数只给预约接口用。
 */
function officialQuerySegment(query: string, forGet: boolean): string {
  if (query.length === 0) {
    return '';
  }
  const rawParts: string[] = query.split('&');
  const keys: string[] = [];
  const vals: string[] = [];
  for (let i = 0; i < rawParts.length; i++) {
    const part = rawParts[i];
    if (part.length === 0) {
      continue;
    }
    const eq = part.indexOf('=');
    const k = eq >= 0 ? part.substring(0, eq) : part;
    const v = eq >= 0 ? part.substring(eq + 1) : '';
    let dk = k;
    let dv = v;
    try {
      dk = decodeURIComponent(k);
    } catch (e) {
      dk = k;
    }
    try {
      dv = decodeURIComponent(v);
    } catch (e) {
      dv = v;
    }
    keys.push(dk);
    vals.push(dv);
  }
  let out = '';
  if (forGet) {
    // GET：按 URL 顺序，lower(key)=value
    for (let i = 0; i < keys.length; i++) {
      out += keys[i].toLowerCase() + '=' + vals[i];
    }
    return out;
  }
  // POST：按 key 排序，lower(key):value
  for (let i = 0; i < keys.length; i++) {
    for (let j = i + 1; j < keys.length; j++) {
      if (keys[j] < keys[i]) {
        const tk = keys[i];
        keys[i] = keys[j];
        keys[j] = tk;
        const tv = vals[i];
        vals[i] = vals[j];
        vals[j] = tv;
      }
    }
  }
  for (let i = 0; i < keys.length; i++) {
    out += keys[i].toLowerCase() + ':' + vals[i];
  }
  return out;
}

/** 官方口径头块（只含 appId/appKey/nonce/timestamp 四项） */
function officialHeadersBlock(nonce: string, ts: number): string {
  return 'appid:' + ApiConfig.APP_ID + 'appkey:' + ApiConfig.APP_KEY
    + 'nonce:' + nonce + 'timestamp:' + ts;
}

/** 官方口径的 GET（query 用 `=` 连接） */
export async function getSignedOfficial(path: string, pairs: string[][], deviceId: string,
  token: string, connectTimeout: number = 8000, readTimeout: number = 12000): Promise<ApiResp> {
  const nonce = randomNonce();
  const ts = Date.now();
  let query = '';
  const q: string[] = [];
  for (let i = 0; i < pairs.length; i++) {
    q.push(javaUrlEncode(pairs[i][0]) + '=' + javaUrlEncode(pairs[i][1]));
  }
  query = q.join('&');
  let raw = 'GET' + path + officialHeadersBlock(nonce, ts) + officialQuerySegment(query, true)
    + ApiConfig.APP_SECRET;
  const sign = await sha256Hex(utf8(javaUrlEncode(raw)));
  const headers: Record<string, string> = {
    'appId': ApiConfig.APP_ID,
    'appKey': ApiConfig.APP_KEY,
    'appVersion': ApiConfig.APP_VERSION,
    'login_channel': ApiConfig.LOGIN_CHANNEL,
    'channel': ApiConfig.CHANNEL,
    'nonce': nonce,
    'timestamp': ts.toString(),
    'sign': sign,
    'Accept': 'application/json',
    'request-id': 'Android-SDK-' + deviceId + '-' + ts
  };
  if (token.length > 0) {
    headers['Authorization'] = token;
  }
  const url = ApiConfig.BASE_URL + path + (query.length > 0 ? ('?' + query) : '');
  const request = http.createHttp();
  try {
    const r = await request.request(url, {
      method: http.RequestMethod.GET,
      header: headers,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: connectTimeout,
      readTimeout: readTimeout
    });
    return parseResp(String(r.result));
  } finally {
    request.destroy();
  }
}

/** 官方口径的 POST（query 排序后进签名；空 body 不带 "json:"） */
export async function postJsonOfficial(path: string, body: string, deviceId: string,
  token: string, query: string = '', contentType: string = 'application/json',
  connectTimeout: number = 8000, readTimeout: number = 12000): Promise<ApiResp> {
  const nonce = randomNonce();
  const ts = Date.now();
  let raw = 'POST' + path + officialHeadersBlock(nonce, ts) + officialQuerySegment(query, false);
  if (body.length > 0) {
    raw += 'json:' + body;
  }
  raw += ApiConfig.APP_SECRET;
  const sign = await sha256Hex(utf8(javaUrlEncode(raw)));
  const headers: Record<string, string> = {
    'appId': ApiConfig.APP_ID,
    'appKey': ApiConfig.APP_KEY,
    'appVersion': ApiConfig.APP_VERSION,
    'login_channel': ApiConfig.LOGIN_CHANNEL,
    'channel': ApiConfig.CHANNEL,
    'nonce': nonce,
    'timestamp': ts.toString(),
    'sign': sign,
    'Content-Type': contentType,
    'Accept': 'application/json',
    'request-id': 'Android-SDK-' + deviceId + '-' + ts
  };
  if (token.length > 0) {
    headers['Authorization'] = token;
  }
  const url = ApiConfig.BASE_URL + path + (query.length > 0 ? ('?' + query) : '');
  const request = http.createHttp();
  const opts: http.HttpRequestOptions = {
    method: http.RequestMethod.POST,
    header: headers,
    expectDataType: http.HttpDataType.STRING,
    connectTimeout: connectTimeout,
    readTimeout: readTimeout
  };
  if (body.length > 0) {
    opts.extraData = body;
  }
  try {
    const resp = await request.request(url, opts);
    return parseResp(resp.result as string);
  } finally {
    request.destroy();
  }
}

/**
 * 官方口径的 POST（form-urlencoded）。
 *
 * 【2026-11-07 8日 0:0x】官方 NetSignBuild 对 FormBody 的签名规则与 JSON 不同：
 *   body 是表单时，str = 按 key 排序的 lower(key)+":"+value（**不是** "json:"+原文）
 * 用于 `pivot/rc-api/modeSwitchItem/1.0/queryResult`（@FormUrlEncoded @Field("eventId")）。
 */
export async function postFormOfficial(path: string, fields: string[][], deviceId: string,
  token: string, connectTimeout: number = 8000, readTimeout: number = 12000): Promise<ApiResp> {
  const nonce = randomNonce();
  const ts = Date.now();
  // 表单原文
  const parts: string[] = [];
  for (let i = 0; i < fields.length; i++) {
    parts.push(javaUrlEncode(fields[i][0]) + '=' + javaUrlEncode(fields[i][1]));
  }
  const body = parts.join('&');
  // 签名里的 body 段：按 key 排序，lower(key):value
  const keys: string[] = [];
  const vals: string[] = [];
  for (let i = 0; i < fields.length; i++) {
    keys.push(fields[i][0]);
    vals.push(fields[i][1]);
  }
  for (let i = 0; i < keys.length; i++) {
    for (let j = i + 1; j < keys.length; j++) {
      if (keys[j] < keys[i]) {
        const tk = keys[i];
        keys[i] = keys[j];
        keys[j] = tk;
        const tv = vals[i];
        vals[i] = vals[j];
        vals[j] = tv;
      }
    }
  }
  let strSeg = '';
  for (let i = 0; i < keys.length; i++) {
    strSeg += keys[i].toLowerCase() + ':' + vals[i];
  }
  let raw = 'POST' + path + officialHeadersBlock(nonce, ts) + strSeg + ApiConfig.APP_SECRET;
  const sign = await sha256Hex(utf8(javaUrlEncode(raw)));
  const headers: Record<string, string> = {
    'appId': ApiConfig.APP_ID,
    'appKey': ApiConfig.APP_KEY,
    'appVersion': ApiConfig.APP_VERSION,
    'login_channel': ApiConfig.LOGIN_CHANNEL,
    'channel': ApiConfig.CHANNEL,
    'nonce': nonce,
    'timestamp': ts.toString(),
    'sign': sign,
    'Content-Type': 'application/x-www-form-urlencoded',
    'Accept': 'application/json',
    'request-id': 'Android-SDK-' + deviceId + '-' + ts
  };
  if (token.length > 0) {
    headers['Authorization'] = token;
  }
  const request = http.createHttp();
  const opts: http.HttpRequestOptions = {
    method: http.RequestMethod.POST,
    header: headers,
    expectDataType: http.HttpDataType.STRING,
    connectTimeout: connectTimeout,
    readTimeout: readTimeout,
    extraData: body
  };
  try {
    const resp = await request.request(ApiConfig.BASE_URL + path, opts);
    return parseResp(resp.result as string);
  } finally {
    request.destroy();
  }
}
