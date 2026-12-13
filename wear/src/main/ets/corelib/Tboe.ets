/**
 * TBOE 分片帧 —— 从 Android 端 p073y1/o1.java:q() 的 smali 还原
 *
 * 8 字节头：
 *   +0  0x00 固定
 *   +1  flags: bit7=多包, bit6=响应, bit0-4=msgId
 *   +2  总包数（单包为 0）
 *   +3  包序号（单包为 0）
 *   +4  rid 低字节      +5 rid 高字节       （uint16 小端）
 *   +6  本片长度低字节  +7 本片长度高字节   （uint16 小端）
 *   +8.. 数据分片，每片 = MTU - 11
 *
 * 帧本身无加密、无 CRC；安全性由 msgId 0 握手（ECDSA 双向验签）+ 车端白名单保证。
 */

export class TboeConst {
  static readonly SERVICE_UUID: string = '0000fff1-0000-1000-8000-00805f9b34fb';
  static readonly CHAR_UUID: string = '0000fff2-0000-1000-8000-00805f9b34fb';
  /**
   * 2026-10-21 HCI 抓包实测（characteristic declaration，type 0x2803）：
   *   handle 0x000E  properties 0x10 (NOTIFY)          value handle 0x000F  UUID 0xfff1
   *   handle 0x0011  properties 0x0C (WRITE|WRITE_NO)  value handle 0x0012  UUID 0xfff2
   * 即通知与写入是两个不同特征，不是单特征复用。保留 CHAR_UUID 作为老固件兜底。
   */
  static readonly NOTIFY_CHAR_UUID: string = '0000fff1-0000-1000-8000-00805f9b34fb';
  static readonly WRITE_CHAR_UUID: string = '0000fff2-0000-1000-8000-00805f9b34fb';
  /**
   * 【2026-10-23 00:16】官方 App 抓包实测：MTU 协商结果是 **119**（每片写 116 字节）。
   * 我们一直用 247，分片数不同。既然要逐项对齐官方行为，这里改成 119。
   */
  // 【2026-10-23 21:4x】原来 119：握手帧 181 字节要分 2~3 片写，日志里出现过
  // 写特征值失败 2900099（分片写到一半对端报错，紧接着车端重锁）。
  // 抬到 247，让 181 字节一帧写完；车端不接受时系统会自动协商成较小的值。
  static readonly WANT_MTU: number = 247;
  static readonly HEADER: number = 8;
  static readonly OVERHEAD: number = 11; // 8 字节头 + 3 字节协议余量
}

export interface TboeFrame {
  /** 方向位：0x00 = 手机→车，0x01 = 车→手机（不是魔数！） */
  dir: number;
  isResponse: boolean;
  multi: boolean;
  msgId: number;
  total: number;
  index: number;
  rid: number;
  payload: Uint8Array;
}

export function buildFrames(msgId: number, rid: number, payload: Uint8Array,
  isResponse: boolean, mtu: number): Uint8Array[] {
  const chunk = Math.max(1, mtu - TboeConst.OVERHEAD);
  const total = payload.length === 0 ? 1 : Math.ceil(payload.length / chunk);
  const frames: Uint8Array[] = [];
  for (let i = 0; i < total; i++) {
    const off = i * chunk;
    const end = Math.min(off + chunk, payload.length);
    const part = payload.subarray(off, end);
    const flags = (isResponse ? 0x40 : 0) | (total > 1 ? 0x80 : 0) | (msgId & 0x1f);
    const f = new Uint8Array(TboeConst.HEADER + part.length);
    f[0] = 0x00;
    f[1] = flags;
    f[2] = total > 1 ? total : 0;
    f[3] = total > 1 ? i : 0;
    f[4] = rid & 0xff;
    f[5] = (rid >> 8) & 0xff;
    f[6] = part.length & 0xff;
    f[7] = (part.length >> 8) & 0xff;
    f.set(part, TboeConst.HEADER);
    frames.push(f);
  }
  return frames;
}

export function parseFrame(buf: Uint8Array): TboeFrame {
    if (buf.length < TboeConst.HEADER) {
      throw new Error('帧过短');
    }
    // 【2026-10-22 现场实测：27B 挑战码帧 01 02 0000 0000 1300 …】
    // 首字节是【方向位】：0x00 = 手机→车，0x01 = 车→手机。
    // 原来这里硬要求 buf[0] === 0x00，于是车端推来的挑战码全被当成"非法帧"丢弃，
    // 握手只能退化成 md5(keyID)，必然验签失败。改为只做"方向位 + 长度"健全性校验。
    const dir = buf[0];
    if (dir !== 0x00 && dir !== 0x01) {
      throw new Error('方向位异常: 0x' + dir.toString(16));
    }
    const flags = buf[1];
    const len = buf[6] | (buf[7] << 8);
    if (TboeConst.HEADER + len > buf.length) {
      throw new Error('长度字段与包长不符: len=' + len + ' 实际=' + (buf.length - TboeConst.HEADER));
    }
    return {
      dir: dir,
      isResponse: (flags & 0x40) !== 0,
      multi: (flags & 0x80) !== 0,
      msgId: flags & 0x1f,
      total: buf[2],
      index: buf[3],
      rid: buf[4] | (buf[5] << 8),
      payload: buf.subarray(TboeConst.HEADER, TboeConst.HEADER + len)
    };
  }

/** 把多包拼回完整 payload；单包直接返回 */
export class FrameAssembler {
  private parts: Uint8Array[] = [];
  private expect: number = 0;
  private rid: number = -1;
  private msgId: number = -1;

  feed(frame: TboeFrame): Uint8Array | null {
    if (!frame.multi) {
      this.reset();
      return frame.payload;
    }
    const total = frame.total;
    if (this.expect !== total || this.rid !== frame.rid || this.msgId !== frame.msgId) {
      this.reset();
      this.expect = total;
      this.rid = frame.rid;
      this.msgId = frame.msgId;
    }
    this.parts[frame.index] = frame.payload;
    let got = 0;
    for (let i = 0; i < this.expect; i++) {
      if (this.parts[i] !== undefined) {
        got++;
      }
    }
    if (got < this.expect) {
      return null;
    }
    let size = 0;
    for (let i = 0; i < this.expect; i++) {
      size += this.parts[i].length;
    }
    const out = new Uint8Array(size);
    let off = 0;
    for (let i = 0; i < this.expect; i++) {
      out.set(this.parts[i], off);
      off += this.parts[i].length;
    }
    this.reset();
    return out;
  }

  private reset(): void {
    this.parts = [];
    this.expect = 0;
    this.rid = -1;
    this.msgId = -1;
  }
}
