import { webSocket } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';

/**
 * LiveFeed —— 订阅 NAS 的状态推送（ws://NAS:2998）
 *
 * 【2026-11-19 21:3x 用户定调：改成「变化才推」】
 *   现状：App 每 2 秒拉 /car/status（1496 B）、每 1 秒拉 /lock（152 B）
 *        → 实测约 3.2 MB/h ≈ 77 MB/天（车停着也一样）
 *   现在：连一条 WS，NAS 只在车机状态真的变化时推一条（空闲实测 23.5 KB/h），
 *        App 收到就立刻拉一次快照 —— 延迟从「最多等 2 秒」变成「变化即到」。
 *
 * 设计取舍：推送只当"通知"，数据仍走 HTTP 那一份（避免两套解析）。
 * 连不上/断开就静默重连，调用方继续用轮询兜底，最坏情况跟以前一样。
 */
export class LiveFeed {
  private ws: webSocket.WebSocket | null = null;
  private urls: string[] = [];
  private idx: number = 0;
  private stopped: boolean = true;
  private retry: number = 0;
  private reconnectTimer: number = -1;
  private onState: (groups: string) => void = (g: string) => {};
  private onAlive: () => void = () => {};
  private onLog: (s: string) => void = (s: string) => {};
  /** 最近一次收到推送的时间（调用方据此决定要不要退回轮询） */
  public lastMsgAt: number = 0;
  public connected: boolean = false;

  start(urls: string[], onState: (groups: string) => void, onAlive: () => void, onLog: (s: string) => void): void {
    this.urls = urls;
    this.onState = onState;
    this.onAlive = onAlive;
    this.onLog = onLog;
    this.stopped = false;
    this.connect();
  }

  stop(): void {
    this.stopped = true;
    if (this.reconnectTimer >= 0) {
      clearTimeout(this.reconnectTimer);
      this.reconnectTimer = -1;
    }
    try {
      if (this.ws !== null) {
        this.ws.close();
      }
    } catch (e) {
      // 忽略
    }
    this.ws = null;
    this.connected = false;
  }

  private urlNow(): string {
    return this.urls[this.idx % this.urls.length];
  }

  /** 手表亮屏通知（由 /ws 下发） */
  onWatchWake: (() => void) | null = null;

  private connect(): void {
    if (this.stopped || this.urls.length === 0) {
      return;
    }
    const url = this.urlNow();
    try {
      const ws = webSocket.createWebSocket();
      this.ws = ws;
      ws.on('open', () => {
        this.connected = true;
        this.retry = 0;
        this.onLog('[feed] 已连接 ' + url);
      });
      ws.on('message', (err: Error, data: string | ArrayBuffer) => {
        if (err) {
          return;
        }
        if (typeof data !== 'string') {
          return;
        }
        this.lastMsgAt = Date.now();
        this.onAlive();
        try {
          const o = JSON.parse(data) as Record<string, Object>;
          const t = String(o['type'] ?? '');
          if (t === 'watch_wake') {
            // 手表亮屏（或刚连上）时的唤醒：让手机立刻起一轮扫描连车
            if (this.onWatchWake !== null) {
              this.onWatchWake();
            }
            return;
          }
          if (t === 'hello' || t === 'state') {
            const g = o['groups'] as Object[];
            const gs = Array.isArray(g) ? g.join(',') : '';
            this.onState(gs);
          }
        } catch (e) {
          // 坏包忽略
        }
      });
      ws.on('close', () => {
        this.connected = false;
        this.scheduleReconnect('close');
      });
      ws.on('error', (err: BusinessError) => {
        this.connected = false;
        const code = err === undefined || err === null ? -1 : err.code;
        const msg = err === undefined || err === null ? '' : err.message;
        // 【2026-11-21 11:1x】之前这里只说 "error"，查不出是 DNS、拒绝、还是握手失败
        this.onLog('[feed] error code=' + code + ' msg=' + msg);
        this.scheduleReconnect('error');
      });
      ws.connect(url, (err: BusinessError) => {
        if (err) {
          this.connected = false;
          this.onLog('[feed] connect 失败 code=' + err.code + ' msg=' + err.message + ' url=' + url);
          this.scheduleReconnect('connect-fail');
        }
      });
    } catch (e) {
      this.scheduleReconnect('exception');
    }
  }

  private scheduleReconnect(why: string): void {
    if (this.stopped || this.reconnectTimer >= 0) {
      return;
    }
    this.retry++;
    // 换下一个地址重试（局域网 / 组网地址互为备份）
    this.idx++;
    // 【2026-11-21 14:0x】实测这台手机上 ws:// 永远握手失败（error 200），
    // 别每 3 秒重连一次：前 3 次 3 秒，之后 5 分钟一次，只记关键日志。
    const gap = this.retry <= 3 ? 3000 : 300000;
    if (this.retry === 1 || this.retry === 4) {
      this.onLog('[feed] 断开(' + why + ') → ' + gap + 'ms 后重连 ' + this.urlNow());
    }
    this.reconnectTimer = setTimeout(() => {
      this.reconnectTimer = -1;
      this.connect();
    }, gap) as number;
  }
}
