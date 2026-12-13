/**
 * 应用更新：检查版本 → 下载 HAP → 保存到系统「下载」目录
 *
 * 【鸿蒙的限制，先说清楚】
 *   三方应用**不能**自己安装 HAP：本 SDK 里连 `@ohos.bundle.installer` 都不存在，
 *   `ohos.permission.INSTALL_BUNDLE` 是系统级权限，企业 MDM 才有 `ENTERPRISE_INSTALL_BUNDLE`。
 *   所以流程是：App 内检查 + 下载 + 一键存到「下载」目录，最后在文件管理里点一下由系统安装器完成。
 *
 * 更新源：NAS 上的 neta-dist 服务（:8899，指向你放的静态目录）
 *   家里走 LAN 192.168.1.10，在外面走 EasyTier 10.0.0.1，同一个包。
 *   versions.json 由发布脚本生成。
 */
import { http } from '@kit.NetworkKit';
import { JsonSafe } from './JsonSafe';
import { bundleManager } from '@kit.AbilityKit';
import { request } from '@kit.BasicServicesKit';
import { fileIo as fs, picker, fileUri } from '@kit.CoreFileKit';
import { sha256Hex } from './Hex';
import { common, Want, wantConstant } from '@kit.AbilityKit';

export interface UpdateInfo {
  versionCode: number;
  versionName: string;
  fileName: string;
  size: number;
  sha256: string;
  date: string;
  notes: string[];
}

export interface UpdateCheck {
  /** 更新服务器是否连上 */
  reachable: boolean;
  /** 有新版本时才有值 */
  info: UpdateInfo | null;
  /** 本机当前版本在服务器发布记录里的条目（用来显示「本版本更新了什么」） */
  current: UpdateInfo | null;
  host: string;
}

export class Updater {
  /**
   * 更新分发地址（按顺序尝试）
   *  ① 公网域名走 Lucky 反代（HTTPS + ZeroSSL 证书，实测 200）
   *     —— 80/443 被运营商封，Lucky 实际在 10845 上做 HTTPS
   *  ②③ 家里 LAN / 在外 EasyTier，直连 NAS 的 neta-dist 服务（:2027）
   */
  static readonly HOSTS: string[] = [
    'https://neta.example.com:10845',
    'http://192.168.1.10:2027',
    'http://10.0.0.1:2027'
  ];

  static async getText(url: string, timeoutMs: number = 6000): Promise<string> {
    const req = http.createHttp();
    try {
      const r = await req.request(url, {
        method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: timeoutMs,
        readTimeout: timeoutMs,
        header: { 'Cache-Control': 'no-cache' },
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

  /**
   * 【2026-10-30 10:2x 用户反馈「更新提示内容太乱」】
   * 发布说明里混着版本标签、圈码要点、技术细节（code=… / ageSec=…），全塞进弹窗没法看。
   * 这里统一清洗：去掉版本标签行、按圈码/分号拆成要点、摘掉技术噪音、超长截断、去重、最多 6 条。
   */
  static cleanNotes(raw: string[]): string[] {
    const out: string[] = [];
    const circled = '①②③④⑤⑥⑦⑧⑨⑩⑪⑫⑬⑭⑮⑯⑰⑱⑲⑳';
    for (let i = 0; i < raw.length; i++) {
      let t = raw[i].trim();
      if (t.length === 0) {
        continue;
      }
      // 「鸿蒙 b5610」「安卓 b5130」这类是版本标签，不是更新内容
      if (/^(鸿蒙|安卓)\s*b?\d+$/i.test(t)) {
        continue;
      }
      // 圈码前断行：一条长文变成多条要点
      let buf = '';
      for (let c = 0; c < t.length; c++) {
        const ch = t.charAt(c);
        if (circled.indexOf(ch) >= 0 && c > 0) {
          buf += '\n';
        }
        buf += ch;
      }
      t = buf;
      // 分号/句号分段（句号只在后面还接内容时才断）
      t = t.replace(/[；;]/g, '\n');
      const parts = t.split('\n');
      for (let k = 0; k < parts.length; k++) {
        let q = parts[k].trim();
        // 去掉括号里的技术噪音：code=… / ageSec=… / moving=false 之类
        q = q.replace(/[（(][^（()）]*(=|：:)[^（()）]*[）)]/g, '');
        q = q.replace(/[a-zA-Z_]+\s*=\s*[^\s，。、）)]+/g, '');
        q = q.replace(/\s{2,}/g, ' ').trim();
        q = q.replace(/^[，。、·\-\s]+/, '').trim();
        if (q.length === 0 || q === '：' || q === ':') {
          continue;
        }
        // 「xxx：」这种引导语并到下一段，避免出现孤零零的半句
        if ((q.length <= 24 && (q.charAt(q.length - 1) === '：' || q.charAt(q.length - 1) === ':'))
          && k + 1 < parts.length) {
          parts[k + 1] = q + parts[k + 1].trim();
          continue;
        }
        // 一条要点只留第一句：发布说明写长了也不会把弹窗撑成一整段
        const dot = q.indexOf('。');
        if (dot > 8 && dot < q.length - 1) {
          q = q.substring(0, dot);
        }
        if (q.length > 60) {
          q = q.substring(0, 60) + '…';
        }
        if (out.indexOf(q) < 0) {
          out.push(q);
        }
      }
    }
    return out.slice(0, 6);
  }

  static parseInfo(o: Record<string, Object>): UpdateInfo {
    const notes: string[] = [];
    const n = o['notes'];
    if (n !== undefined && n !== null) {
      const arr = n as Object[];
      for (let i = 0; i < arr.length; i++) {
        notes.push(String(arr[i]));
      }
    }
    const info: UpdateInfo = {
      versionCode: parseInt(String(o['versionCode']), 10),
      versionName: String(o['versionName']),
      fileName: String(o['fileName']),
      size: parseInt(String(o['size']), 10),
      sha256: String(o['sha256']),
      date: String(o['date']),
      notes: Updater.cleanNotes(notes)
    };
    return info;
  }

  /** 比对版本；currentCode 是当前已安装包的 versionCode */
  static async check(currentCode: number, log: (m: string) => void): Promise<UpdateCheck> {
    const res: UpdateCheck = { reachable: false, info: null, current: null, host: '' };
    for (let i = 0; i < Updater.HOSTS.length; i++) {
      const base = Updater.HOSTS[i];
      try {
        // 【2026-10-24 17:1x】带上本机版本号：服务端会记录，
        // 这样"手机到底装的哪个版本"不用等日志上传也能确认
        let myVc = 0;
        try {
          const bi = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
          myVc = bi.versionCode;
        } catch (e) {
          myVc = 0;
        }
        const txt = await Updater.getText(base + '/versions.json?vc=' + myVc + '&t=' + Date.now());
        res.reachable = true;
        res.host = base;
        const root = JsonSafe.obj(txt);
        const lt = root['latest'];
        if (lt === undefined || lt === null) {
          log('更新服务器暂无发布版本');
          return res;
        }
        const info = Updater.parseInfo(lt as Record<string, Object>);
        log('服务器最新 ' + info.versionName + '（versionCode ' + info.versionCode
          + '），本机 ' + currentCode);
        if (info.versionCode > currentCode) {
          res.info = info;
        } else {
          // 已是最新：找出本机这一版的发布记录（latest 就是它，或 history 里对应条目）
          if (info.versionCode === currentCode) {
            res.current = info;
          } else {
            const hs = root['history'];
            if (hs !== undefined && hs !== null && Array.isArray(hs)) {
              const arr = hs as Object[];
              for (let i = 0; i < arr.length; i++) {
                const e = arr[i] as Record<string, Object>;
                if (parseInt(String(e['versionCode']), 10) === currentCode) {
                  res.current = Updater.parseInfo(e);
                  break;
                }
              }
            }
          }
        }
        return res;
      } catch (e) {
        log('连接 ' + base + ' 失败: ' + (e as Error).message);
      }
    }
    return res;
  }

  /**
   * 下载到应用沙箱 cache 目录，回调进度 0-100
   *
   * 【2026-10-23 20:1x 现场】用 request.downloadFile + task.on('complete') 的写法
   * 一直卡在「处理中… 0%」——事件回调在某些机型/网络下不触发，且失败也不 reject。
   * 改成普通 http 请求一次性取回整个包（HAP 才 1.3MB），写完再校验大小：
   *   ① 每个 host 轮流试，逐个打日志（带耗时），失败原因看得见
   *   ② 拿到 200 且字节数对得上才算成功
   *   ③ 多个 host 全失败时把最后一次错误抛出去，UI 不会永远停在「处理中」
   */
  static async download(ctx: common.UIAbilityContext, host: string, info: UpdateInfo,
    dir: string, onPct: (p: number) => void, log: (m: string) => void): Promise<string> {
    const bases: string[] = [host];
    for (let i = 0; i < Updater.HOSTS.length; i++) {
      if (Updater.HOSTS[i] !== host) {
        bases.push(Updater.HOSTS[i]);
      }
    }
    let lastErr = '未知错误';
    for (let b = 0; b < bases.length; b++) {
      const url = bases[b] + '/' + info.fileName;
      const dest = dir + '/' + info.fileName;
      const t0 = Date.now();
      const req = http.createHttp();
      try {
        onPct(0);
        log('下载 ' + url);
        const r = await req.request(url, {
          method: http.RequestMethod.GET,
          expectDataType: http.HttpDataType.ARRAY_BUFFER,
          connectTimeout: 8000,
          readTimeout: 60000,
          header: { 'Cache-Control': 'no-cache' },
          // 【2026-10-24 17:4x】强制 IPv4：域名 AAAA 指向过期地址，
          // 手机双栈优先 IPv6 → 现场三个地址全 Operation timeout
          addressFamily: http.AddressFamily.ONLY_V4,
        });
        if (r.responseCode !== 200) {
          throw new Error('HTTP ' + r.responseCode);
        }
        const buf = r.result as ArrayBuffer;
        const n = buf.byteLength;
        log('  ← ' + n + ' 字节，用时 ' + (Date.now() - t0) + 'ms');
        if (info.size > 0 && Math.abs(n - info.size) > 16) {
          throw new Error('大小不符（收到 ' + n + '，应为 ' + info.size + '）');
        }
        try {
          if (fs.accessSync(dest)) {
            fs.unlinkSync(dest);
          }
        } catch (e) {
          // 不存在，忽略
        }
        const f = fs.openSync(dest, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE);
        fs.writeSync(f.fd, buf);
        fs.closeSync(f);
        onPct(100);
        log('下载完成: ' + dest + '（' + n + ' 字节）');
        return dest;
      } catch (e) {
        lastErr = (e as Error).message;
        log('  ✗ ' + bases[b] + ' 失败: ' + lastErr + '（' + (Date.now() - t0) + 'ms）');
      } finally {
        req.destroy();
      }
    }
    throw new Error('所有下载地址都失败：' + lastErr);
  }

  /**
   * 用系统「打开方式」打开刚保存的包 —— 会弹出和微信里一样的应用选择框
   * （你手机上是 HoKit / 流舟文件 / 小白调试助手 / 飞牛，选支持 HAP 安装的那个即可）。
   * 三方应用没权限自己装 HAP，这里只是把文件交给系统选择器。
   */
  static async openSandboxFile(ctx: common.UIAbilityContext, path: string): Promise<string> {
    let uri = '';
    try {
      uri = fileUri.getUriFromPath(path);
    } catch (e) {
      uri = 'file://' + path;
    }
    const want: Want = {
      action: 'ohos.want.action.viewData',
      uri: uri,
      type: 'application/octet-stream',
      flags: wantConstant.Flags.FLAG_AUTH_READ_URI_PERMISSION
    };
    await ctx.startAbility(want);
    return uri;
  }

  static async openWith(ctx: common.UIAbilityContext, uri: string): Promise<void> {
    const want: Want = {
      action: 'ohos.want.action.viewData',
      uri: uri,
      type: 'application/octet-stream',
      flags: wantConstant.Flags.FLAG_AUTH_READ_URI_PERMISSION
    };
    await ctx.startAbility(want);
  }

  /** 把沙箱里的文件写到目标 uri（fd 级复制，避免路径/权限差异） */
  private static copyTo(srcPath: string, targetUri: string): void {
    const src = fs.openSync(srcPath, fs.OpenMode.READ_ONLY);
    const dst = fs.openSync(targetUri, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE);
    try {
      fs.copyFileSync(src.fd, dst.fd);
    } finally {
      fs.closeSync(src);
      fs.closeSync(dst);
    }
  }

  /** 读整个文件算 sha256（用来确认打开/安装的确实是刚下载的包） */
  static async fileSha256(path: string): Promise<string> {
    const st = fs.statSync(path);
    const size = st.size;
    const buf = new ArrayBuffer(size);
    const f = fs.openSync(path, fs.OpenMode.READ_ONLY);
    try {
      fs.readSync(f.fd, buf, { offset: 0, length: size });
    } finally {
      fs.closeSync(f);
    }
    return await sha256Hex(new Uint8Array(buf));
  }

  /** 把 uri 变成"目录"：如果是文件则取父路径 */
  /** 保存位置是不是目录（不存在则按文件处理） */
  /**
   * 存到系统「下载」目录，**用带时间戳的唯一文件名**，并校验大小与 sha256。
   *
   * ★ 为什么必须这样：pickerMode = DOWNLOAD 时 newFileNames 不生效，
   *   而且会沿用上一次保存的文件名。真机踩过：下载了 b0910，但自动打开的却是
   *   下载目录里旧的 b0900.hap → 装完还是 0.9.00。
   *   现在：① 文件名带版本+时间戳，绝不撞名 ② 复制后校验 size 与 sha256
   *        ③ 只在校验通过时才返回路径（调用方据此决定是否弹出安装）
   */
  static async saveToDownload(ctx: common.UIAbilityContext, srcPath: string,
    fileName: string, expectSize: number, expectSha: string,
    log: (m: string) => void): Promise<string> {
    const opt = new picker.DocumentSaveOptions();
    opt.pickerMode = picker.DocumentPickerMode.DOWNLOAD;
    const uris = await new picker.DocumentViewPicker(ctx).save(opt);
    if (uris === undefined || uris === null || uris.length === 0) {
      throw new Error('未取得保存位置');
    }
    // 唯一文件名：neta-L-b09xx-1730001234.hap
    const dot = fileName.lastIndexOf('.');
    const base = dot > 0 ? fileName.substring(0, dot) : fileName;
    const ext = dot > 0 ? fileName.substring(dot) : '.hap';
    const unique = base + '-' + Date.now() + ext;

    // ★ 不再依赖 statSync 判断"返回的是目录还是文件"：
    //   真机上对 picker 返回的目录 uri 调 statSync 会抛异常 → 被当成文件 → 剥掉末段 →
    //   拼出不存在的目录 → "No such file or directory. Open failed"。
    //   改为按候选依次尝试写：先当目录（追加唯一文件名），失败再当文件（直接覆盖它）。
    const u0 = uris[0];
    const cand: string[] = [];
    cand.push(u0.endsWith('/') ? (u0 + unique) : (u0 + '/' + unique));
    if (u0.lastIndexOf('.hap') === u0.length - 4) {
      cand.push(u0); // 若返回的本身就是一个 .hap 文件，直接写它
    }
    let target = '';
    for (let i = 0; i < cand.length; i++) {
      try {
        Updater.copyTo(srcPath, cand[i]);
        target = cand[i];
        log('已写入: ' + cand[i]);
        break;
      } catch (e) {
        log('候选 ' + (i + 1) + ' 写入失败: ' + (e as Error).message);
      }
    }
    if (target.length === 0) {
      throw new Error('写入下载目录失败（候选路径都不可写）');
    }

    // 校验：大小
    const st = fs.statSync(target);
    if (expectSize > 0 && st.size !== expectSize) {
      throw new Error('保存后大小不符（期望 ' + expectSize + '，实际 ' + st.size + '）');
    }
    // 校验：sha256（确认打开的就是这个包，而不是目录里的旧文件）
    if (expectSha.length === 64) {
      const got = await Updater.fileSha256(target);
      log('sha256 校验: ' + got.substring(0, 16) + '… vs ' + expectSha.substring(0, 16) + '…');
      if (got.toLowerCase() !== expectSha.toLowerCase()) {
        throw new Error('保存后 sha256 不一致，已中止（避免装到旧包）');
      }
    }
    // 注：不删除下载目录里的旧包（用户要求保留历史版本）。
    // 防装错靠的是上面的「唯一文件名 + 大小/sha256 校验」，不依赖删除。
    return target;
  }
}
