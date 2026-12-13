import { fileIo as fs } from '@kit.CoreFileKit';
import { Store } from './Store';

/**
 * 【2026-10-24 19:5x】把运行日志落盘
 *
 * 起因：App 的日志只在内存缓冲（400 行）里，只能靠"上传日志"按钮送到 NAS；
 * 一旦网络/端口出问题就完全看不到现场。现在同时写一份到沙箱
 *   <filesDir>/app.log     （滚动，超过 512KB 时转存 app.log.1）
 * 电脑/NAS 用 hdc 直接 file recv 就能拉走，不依赖网络与按钮：
 *   hdc -t <ip>:8710 file recv /data/app/el2/100/base/app.netal.hm/haps/entry/files/app.log .
 */
export class LogFile {
  private static buf: string[] = [];
  private static timer: number = -1;
  private static path: string = '';
  private static readonly MAX_BYTES: number = 512 * 1024;

  /** 【2026-10-24 23:3x】重复行抑制：车况/车锁这类每 15 秒一条、内容完全相同的日志，
   *  120 秒内只落一行并附重复次数，避免把 512KB 的滚动窗口在几小时内刷满。 */
  private static lastBody: string = '';
  private static lastBodyAt: number = 0;
  private static dupCount: number = 0;

  /** 去掉时间前缀，只比较内容（"23:06:45 [lock] …" → "[lock] …"） */
  private static bodyOf(line: string): string {
    const i = line.indexOf(' ');
    if (i > 0 && line.length > 6 && line.charAt(2) === ':') {
      const j = line.indexOf(' ', i + 1);
      return j > 0 ? line.substring(j + 1) : line;
    }
    return line;
  }

  /** 追加一行（异步落盘，2 秒批量刷一次） */
  static append(line: string): void {
    const body = LogFile.bodyOf(line);
    const now = Date.now();
    // 【2026-10-25 08:1x】关键行不折叠：扫描/RSSI/走动/链路/握手，否则排查时看不出"扫描到底有没有跑"
    const keep = body.indexOf('[scan]') >= 0 || body.indexOf('[rssi]') >= 0
      || body.indexOf('[walk]') >= 0 || body.indexOf('[链路]') >= 0
      || body.indexOf('扫描') >= 0 || body.indexOf('握手') >= 0 || body.indexOf('[mtu]') >= 0;
    if (!keep && body === LogFile.lastBody && now - LogFile.lastBodyAt < 120000) {
      LogFile.dupCount++;
      LogFile.lastBodyAt = now;
      return;                     // 重复内容不落盘，只计数
    }
    if (LogFile.dupCount > 0 && LogFile.lastBody.length > 0) {
      LogFile.buf.push('（上一条重复出现 ' + LogFile.dupCount + ' 次，已折叠）');
      LogFile.dupCount = 0;
    }
    LogFile.lastBody = body;
    LogFile.lastBodyAt = now;
    LogFile.buf.push(line);
    if (LogFile.buf.length > 200) {
      LogFile.buf = LogFile.buf.slice(-200);
    }
    if (LogFile.timer < 0) {
      LogFile.timer = setInterval(() => {
        LogFile.flush();
      }, 2000) as number;
    }
  }

  static flush(): void {
    if (LogFile.buf.length === 0) {
      // 没东西可写就把定时器停掉，等下次 write() 再启动；否则这个 2 秒定时器会常驻整个 App 生命周期
      if (LogFile.timer >= 0) {
        clearInterval(LogFile.timer);
        LogFile.timer = -1;
      }
      return;
    }
    const dir = Store.filesDir();
    if (dir.length === 0) {
      return;
    }
    if (LogFile.path.length === 0) {
      LogFile.path = dir + '/app.log';
    }
    const chunk = LogFile.buf.join('\n') + '\n';
    LogFile.buf = [];
    try {
      // 超过上限就滚动一次（保留上一份，方便回看）
      try {
        const st = fs.statSync(LogFile.path);
        if (st.size > LogFile.MAX_BYTES) {
          fs.renameSync(LogFile.path, LogFile.path + '.1');
        }
      } catch (e) {
        // 文件还不存在，正常
      }
      const f = fs.openSync(LogFile.path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.APPEND);
      fs.writeSync(f.fd, chunk);
      fs.closeSync(f);
    } catch (e) {
      // 落盘失败不影响 App 运行
    }
  }
}
