/**
 * 应用身份备份 / 恢复
 *
 * 为什么要它：鸿蒙换签名（未签名/调试 → 发布签名）必须卸载重装，卸载会清掉本地数据。
 * 而「设备身份」是云端数字钥匙的绑定依据：
 *   serialNo   → 云端 deviceID / seriesNo（登录与钥匙接口都用它）
 *   devicePriDer/devicePubDer → 设备密钥对（钥匙是按这把公钥签发的）
 *   keyData    → 数字钥匙原文
 * 这三样丢了就等于换了台新设备，必须重新签钥匙。备份/恢复把它们搬回来。
 *
 * 加密（客户端做，服务端只见密文）：
 *   keyMaterial = PBKDF2-SHA256(口令, salt16, 20000 次, 64B)
 *   encKey = 前 32B，macKey = 后 32B
 *   cipher  = AES-256-CBC-PKCS7(iv16, 明文 JSON)
 *   tag     = HMAC-SHA256(macKey, cipher)
 *   blob    = salt(16) | iv(16) | tag(32) | cipher
 */
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { JsonSafe } from './JsonSafe';
import { http } from '@kit.NetworkKit';
import { Store } from './Store';
import { b64encode, b64decode, utf8, fromUtf8 } from './Hex';

/**
 * 备份的「明文旁注」：只有认得出是哪个号的信息，不含任何密钥。
 * 列表接口用它显示「谁 · 哪把钥匙 · 什么时候备份的」。
 */
export interface BackupMeta {
  name: string;
  size: number;
  ts: string;
  label: string;
  phone: string;
  userName: string;
  keyID: string;
  /** 【2026-10-28】备份时的设备码（serialNo）——登录后判断这份备份是不是本机的 */
  serialNo: string;
}

export interface BackupNote {
  label: string;
  phone: string;
  userName: string;
  keyID: string;
  vin: string;
  createdAt: string;
  /** 【2026-10-28】备份时的设备码 */
  serialNo: string;
}

export interface Identity {
  version: number;
  serialNo: string;
  devicePriDer: string;
  devicePubDer: string;
  keyData: string;
  userName: string;
  phone: string;
  vin: string;
  createdAt: string;
  /** 登录令牌：一起加密存进备份，恢复后不用再登录（口令本身就是保护手段，
   *  与设备私钥同等敏感级别，既然私钥都存了就没理由把 token 排除在外） */
  token: string;
  refreshToken: string;
}

/** 备份服务端（与更新服务同一个进程） */
const BACKUP_TOKEN = 'CHANGE_ME_BACKUP_TOKEN';

function rnd(n: number): Uint8Array {
  const out = new Uint8Array(n);
  const r = cryptoFramework.createRandom();
  const b = r.generateRandomSync(n);
  out.set(b.data, 0);
  return out;
}

export class Backup {
  /** 收集当前身份 */
  static collect(userName: string, phone: string, vin: string): Identity {
    const d = new Date();
    const id: Identity = {
      version: 1,
      serialNo: Store.str('serialNo', ''),
      devicePriDer: Store.str('devicePriDer', ''),
      devicePubDer: Store.str('devicePubDer', ''),
      keyData: Store.str('keyData', ''),
      userName: userName,
      phone: phone,
      vin: vin,
      createdAt: d.getFullYear() + '-' + (d.getMonth() + 1) + '-' + d.getDate() + ' '
        + d.getHours() + ':' + d.getMinutes(),
      // ★【2026-10-28 23:3x 用户最终定调】除了「身份备份/恢复」这一栏需要重新用备份名+口令登录，
      // 其它一切影响开门/锁车的都要跟着备份走 —— token/refreshToken 必须带，
      // 否则恢复完云端车控用不了、车开不走。备份本身已被口令加密（设备私钥都在里面）。
      token: Store.str('token', ''),
      refreshToken: Store.str('refreshToken', '')
    };
    return id;
  }

  /** 写回身份（恢复） */
  static apply(id: Identity): void {
    if (id.serialNo.length > 0) {
      Store.setStr('serialNo', id.serialNo);
    }
    if (id.devicePriDer.length > 0) {
      Store.setStr('devicePriDer', id.devicePriDer);
    }
    if (id.devicePubDer.length > 0) {
      Store.setStr('devicePubDer', id.devicePubDer);
    }
    if (id.keyData.length > 0) {
      Store.setStr('keyData', id.keyData);
    }
    if (id.userName.length > 0) {
      Store.setStr('userName', id.userName);
    }
    if (id.phone.length > 0) {
      Store.setStr('phone', id.phone);
    }
    if (id.vin.length > 0) {
      Store.setStr('vin', id.vin);
    }
    // 登录态跟着备份恢复：恢复后云端车控/车况可直接用（token 过期会自动用 refreshToken 续期）
    if (id.token !== undefined && id.token.length > 0) {
      Store.setStr('token', id.token);
    }
    if (id.refreshToken !== undefined && id.refreshToken.length > 0) {
      Store.setStr('refreshToken', id.refreshToken);
    }
  }

  private static concatAll(parts: Uint8Array[]): Uint8Array {
    let total = 0;
    for (let i = 0; i < parts.length; i++) {
      total += parts[i].length;
    }
    const out = new Uint8Array(total);
    let off = 0;
    for (let i = 0; i < parts.length; i++) {
      out.set(parts[i], off);
      off += parts[i].length;
    }
    return out;
  }

  private static async derive(pass: string, salt: Uint8Array): Promise<Uint8Array> {
    const kdf = cryptoFramework.createKdf('PBKDF2|SHA256');
    const spec: cryptoFramework.PBKDF2Spec = {
      algName: 'PBKDF2',
      password: pass,
      salt: salt,
      iterations: 20000,
      keySize: 64
    };
    const okm = await kdf.generateSecret(spec);
    return okm.data;
  }

  private static async aesEnc(encKey: Uint8Array, iv: Uint8Array,
    plain: Uint8Array): Promise<Uint8Array> {
    const gen = cryptoFramework.createSymKeyGenerator('AES256');
    const sym = await gen.convertKey({ data: encKey });
    const c = cryptoFramework.createCipher('AES256|CBC|PKCS7');
    const p: cryptoFramework.IvParamsSpec = {
      algName: 'IvParamsSpec',
      iv: { data: iv }
    };
    await c.init(cryptoFramework.CryptoMode.ENCRYPT_MODE, sym, p);
    const out = await c.doFinal({ data: plain });
    return out.data;
  }

  private static async aesDec(encKey: Uint8Array, iv: Uint8Array,
    cipher: Uint8Array): Promise<Uint8Array> {
    const gen = cryptoFramework.createSymKeyGenerator('AES256');
    const sym = await gen.convertKey({ data: encKey });
    const c = cryptoFramework.createCipher('AES256|CBC|PKCS7');
    const p: cryptoFramework.IvParamsSpec = {
      algName: 'IvParamsSpec',
      iv: { data: iv }
    };
    await c.init(cryptoFramework.CryptoMode.DECRYPT_MODE, sym, p);
    const out = await c.doFinal({ data: cipher });
    return out.data;
  }

  private static async hmac(macKey: Uint8Array, data: Uint8Array): Promise<Uint8Array> {
    const gen = cryptoFramework.createSymKeyGenerator('HMAC');
    const sym = await gen.convertKey({ data: macKey });
    const mac = cryptoFramework.createMac('SHA256');
    await mac.init(sym);
    await mac.update({ data: data });
    const tag = await mac.doFinal();
    return tag.data;
  }

  /** 加密 → Base64 */
  static async encrypt(pass: string, plainText: string): Promise<string> {
    const salt = rnd(16);
    const iv = rnd(16);
    const okm = await Backup.derive(pass, salt);
    const encKey = okm.slice(0, 32);
    const macKey = okm.slice(32, 64);
    const cipher = await Backup.aesEnc(encKey, iv, utf8(plainText));
    const tag = await Backup.hmac(macKey, cipher);
    return b64encode(Backup.concatAll([salt, iv, tag, cipher]));
  }

  /** Base64 → 解密（校验 HMAC 失败则抛错） */
  static async decrypt(pass: string, b64: string): Promise<string> {
    const all = b64decode(b64);
    if (all.length < 16 + 16 + 32 + 16) {
      throw new Error('备份数据长度异常');
    }
    const salt = all.slice(0, 16);
    const iv = all.slice(16, 32);
    const tag = all.slice(32, 64);
    const cipher = all.slice(64);
    const okm = await Backup.derive(pass, salt);
    const encKey = okm.slice(0, 32);
    const macKey = okm.slice(32, 64);
    const calc = await Backup.hmac(macKey, cipher);
    if (calc.length !== tag.length) {
      throw new Error('校验失败');
    }
    let diff = 0;
    for (let i = 0; i < tag.length; i++) {
      diff |= tag[i] ^ calc[i];
    }
    if (diff !== 0) {
      throw new Error('口令错误或备份已损坏');
    }
    const plain = await Backup.aesDec(encKey, iv, cipher);
    return fromUtf8(plain);
  }

  /** 上传地址的连续失败计数 / 冷却截止（毫秒）——与 CarLoc.deadUntil 同一思路。
   *  【2026-11-10 01:0x 日志实测】手机断网的 26 分钟里，三个地址每轮各被试一次
   *  （45 次 `http://192.168.1.10:2027 失败: Operation timeout`、45 次 10.0.0.1、45 次域名解析失败），
   *  而每轮的失败日志又写进日志本体 → 待上传内容从 70136 字符涨到 79955 字符，上传器自己滚雪球。
   *  规则：同一地址连续失败 2 次 → 冷却 3 分钟（不试、不写日志）；成功即清零；手动上传不受限。 */
  private static upFail: number[] = [0, 0, 0];
  private static upDeadUntil: number[] = [0, 0, 0];
  private static UP_DEAD_MS: number = 180000;

  /** 所有上传地址是否都在冷却（true = 这轮没什么可试的，调用方别消耗重试次数） */
  static uploadCoolingDown(): boolean {
    const now = Date.now();
    for (let i = 0; i < Backup.upDeadUntil.length; i++) {
      if (Backup.upDeadUntil[i] <= now) {
        return false;
      }
    }
    return true;
  }

  /**
   * 上传调试日志给开发者看（App 里「上传日志」按钮）。
   * 依次试：公网域名 → 家里 LAN → EasyTier，成功即返回文件名。
   * force=true 忽略冷却（用户手动点上传时用）。
   */
  static async uploadLogs(text: string, name: string, log: (m: string) => void,
    force: boolean = false): Promise<string> {
    const hosts: string[] = ['https://neta.example.com:10845',
      'http://192.168.1.10:2027', 'http://10.0.0.1:2027'];
    let lastErr = '未知错误';
    let tried = 0;
    for (let i = 0; i < hosts.length; i++) {
      // 冷却中的地址直接跳过：不试、不记，免得没网时每轮白等 3 个 8 秒超时
      if (!force && Backup.upDeadUntil[i] > Date.now()) {
        continue;
      }
      tried++;
      const url = hosts[i] + '/log?name=' + encodeURIComponent(name);
      const t0 = Date.now();
      const req = http.createHttp();
      try {
        log('[upload] 日志 → ' + hosts[i] + '（' + text.length + ' 字符）');
        const r = await req.request(url, {
          method: http.RequestMethod.POST,
          header: {
            'Content-Type': 'text/plain; charset=utf-8',
            'X-Backup-Token': BACKUP_TOKEN
          },
          extraData: text,
          connectTimeout: 8000,
          readTimeout: 30000,
          expectDataType: http.HttpDataType.STRING,
          // 【2026-10-24 17:4x】强制 IPv4：域名 AAAA 指向过期地址，
          // 手机双栈优先 IPv6 → 现场三个地址全 Operation timeout
          addressFamily: http.AddressFamily.ONLY_V4,
        });
        if (r.responseCode !== 200) {
          throw new Error('HTTP ' + r.responseCode);
        }
        const body = String(r.result);
        Backup.upFail[i] = 0;
        Backup.upDeadUntil[i] = 0;
        log('[upload] 成功（' + (Date.now() - t0) + 'ms）: ' + body);
        return body;
      } catch (e) {
        lastErr = (e as Error).message;
        log('[upload] ' + hosts[i] + ' 失败: ' + lastErr);
        Backup.upFail[i] = Backup.upFail[i] + 1;
        if (Backup.upFail[i] >= 2 && Backup.upDeadUntil[i] <= Date.now()) {
          Backup.upDeadUntil[i] = Date.now() + Backup.UP_DEAD_MS;
          log('[upload] ' + hosts[i] + ' 连续失败 ' + Backup.upFail[i] + ' 次 → 3 分钟内不再试');
        }
      } finally {
        req.destroy();
      }
    }
    if (tried === 0) {
      throw new Error('日志上传失败：所有上传地址暂不可达（冷却中）');
    }
    throw new Error('日志上传失败：' + lastErr);
  }

  /** base64url（纯 ASCII），用来把中文备注放进 HTTP 头 */
  private static b64url(s: string): string {
    return b64encode(utf8(s)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  }

  private static async post(url: string, body: string, meta: string = ''): Promise<number> {
    const req = http.createHttp();
    try {
      const header: Record<string, string> = {
        'Content-Type': 'application/octet-stream',
        'X-Backup-Token': BACKUP_TOKEN
      };
      if (meta.length > 0) {
        header['X-Backup-Meta'] = Backup.b64url(meta);
      }
      const r = await req.request(url, {
        method: http.RequestMethod.POST,
        header: header,
        extraData: body,
        connectTimeout: 8000,
        readTimeout: 20000,
        // 【2026-10-24 17:4x】强制 IPv4：域名 AAAA 指向过期地址，
        // 手机双栈优先 IPv6 → 现场三个地址全 Operation timeout
        addressFamily: http.AddressFamily.ONLY_V4,
      });
      return r.responseCode;
    } finally {
      req.destroy();
    }
  }

  private static async get(url: string): Promise<string> {
    const req = http.createHttp();
    try {
      const r = await req.request(url, {
        method: http.RequestMethod.GET,
        header: { 'X-Backup-Token': BACKUP_TOKEN },
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 8000,
        readTimeout: 20000,
        // 【2026-10-24 17:4x】强制 IPv4：域名 AAAA 指向过期地址，
        // 手机双栈优先 IPv6 → 现场三个地址全 Operation timeout
        addressFamily: http.AddressFamily.ONLY_V4,
      });
      if (r.responseCode !== 200) {
        throw new Error('HTTP ' + r.responseCode);
      }
      return String(r.result);
    } finally {
      req.destroy();
    }
  }

  /** 备份到服务器（含：本地解密自检 + 上传后回读校验） */
  static async backupTo(host: string, name: string, pass: string, id: Identity,
    note: BackupNote, log: (m: string) => void): Promise<void> {
    const plain = JSON.stringify(id);
    const blob = await Backup.encrypt(pass, plain);
    // ① 自检：能解回来才算可用
    const back = await Backup.decrypt(pass, blob);
    if (back !== plain) {
      throw new Error('加密自检失败（解出来对不上），已中止');
    }
    log('加密自检通过，密文 ' + blob.length + ' 字符');
    // ② 上传
    const code = await Backup.post(host + '/backup?name=' + name, blob,
      JSON.stringify(note));
    if (code !== 200) {
      throw new Error('上传失败 HTTP ' + code);
    }
    // ③ 回读校验
    const got = await Backup.get(host + '/backup?name=' + name);
    if (got.length !== blob.length) {
      throw new Error('回读长度不一致（上传可能被截断）');
    }
    const gotPlain = await Backup.decrypt(pass, got);
    if (gotPlain !== plain) {
      throw new Error('回读解密不一致');
    }
    log('服务器回读校验通过');
  }

  /** 列出服务器上所有备份（每个名字最新一份 + 明文旁注） */
  static async listBackups(host: string, log: (m: string) => void): Promise<BackupMeta[]> {
    const body = await Backup.get(host + '/backup/list');
    log('备份列表原始响应 ' + body.length + ' 字符');
    const obj = JsonSafe.obj(body);
    const arr = obj['list'] as Object[];
    const out: BackupMeta[] = [];
    if (arr === undefined || arr === null) {
      return out;
    }
    for (let i = 0; i < arr.length; i++) {
      const it = arr[i] as Record<string, Object>;
      const meta = (it['meta'] === undefined || it['meta'] === null)
        ? {} as Record<string, Object> : it['meta'] as Record<string, Object>;
      const one: BackupMeta = {
        name: String(it['name']),
        size: Number(it['size']),
        ts: String(it['ts']),
        label: meta['label'] === undefined ? '' : String(meta['label']),
        phone: meta['phone'] === undefined ? '' : String(meta['phone']),
        userName: meta['userName'] === undefined ? '' : String(meta['userName']),
        keyID: meta['keyID'] === undefined ? '' : String(meta['keyID']),
        serialNo: meta['serialNo'] === undefined ? '' : String(meta['serialNo'])
      };
      out.push(one);
    }
    return out;
  }

  /** 从服务器恢复 */
  static async restoreFrom(host: string, name: string, pass: string,
    log: (m: string) => void): Promise<Identity> {
    const blob = await Backup.get(host + '/backup?name=' + name);
    log('已取回密文 ' + blob.length + ' 字符');
    const plain = await Backup.decrypt(pass, blob);
    let id: Identity;
    try {
      id = JSON.parse(plain) as Identity;
    } catch (e) {
      throw new Error('备份内容已损坏，无法解析（口令错或文件被截断）');
    }
    // 老备份（b47xx 之前）没有 token 字段 → 补空串，避免 undefined 崩在 .length 上
    if (id.token === undefined || id.token === null) {
      id.token = '';
    }
    if (id.refreshToken === undefined || id.refreshToken === null) {
      id.refreshToken = '';
    }
    if (id.serialNo === undefined || id.serialNo.length === 0) {
      throw new Error('备份里没有设备身份');
    }
    return id;
  }
}
