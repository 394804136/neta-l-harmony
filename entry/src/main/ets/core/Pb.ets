import { util } from '@kit.ArkTS';

/**
 * protobuf 手写编解码 —— 对齐 Android 端 U/a.java (x0 = 长度分隔, y0/z0 = varint)
 * 只实现协议用到的三件事：varint、length-delimited bytes/string、字段遍历。
 */

export interface PbField {
  field: number;
  wire: number;
  num: number;
  bytes: Uint8Array;
}

export class PbWriter {
  private buf: number[] = [];

  varint(v: number): PbWriter {
    let n = Math.floor(v);
    if (n < 0) {
      // 负数按 64 位补码写 10 字节
      let big = BigInt(n);
      big = BigInt.asUintN(64, big);
      while (big > BigInt(127)) {
        this.buf.push(Number(big & BigInt(127)) | 128);
        big >>= BigInt(7);
      }
      this.buf.push(Number(big));
      return this;
    }
    while (n > 127) {
      this.buf.push((n & 127) | 128);
      n = Math.floor(n / 128);
    }
    this.buf.push(n);
    return this;
  }

  tag(field: number, wire: number): PbWriter {
    return this.varint(field * 8 + wire);
  }

  uint(field: number, v: number): PbWriter {
    return this.tag(field, 0).varint(v);
  }

  raw(field: number, b: Uint8Array): PbWriter {
    if (b.length === 0) {
      return this; // Android 端空数组直接跳过
    }
    this.tag(field, 2).varint(b.length);
    for (let i = 0; i < b.length; i++) {
      this.buf.push(b[i]);
    }
    return this;
  }

  str(field: number, s: string): PbWriter {
    if (s.length === 0) {
      return this;
    }
    return this.raw(field, new util.TextEncoder().encodeInto(s));
  }

  done(): Uint8Array {
    return new Uint8Array(this.buf);
  }
}

export class PbReader {
  private data: Uint8Array;
  private pos: number = 0;

  constructor(data: Uint8Array) {
    this.data = data;
  }

  varint(): number {
    let result = 0;
    let shift = 0;
    while (true) {
      if (this.pos >= this.data.length) {
        throw new Error('protobuf 在 varint 中途结束');
      }
      const b = this.data[this.pos++];
      result += (b & 127) * Math.pow(2, shift);
      if ((b & 128) === 0) {
        break;
      }
      shift += 7;
      if (shift > 63) {
        throw new Error('varint 过长');
      }
    }
    return result;
  }

  next(): PbField {
    const key = this.varint();
    const field = Math.floor(key / 8);
    const wire = key & 7;
    if (wire === 0) {
      const n = this.varint();
      return { field: field, wire: wire, num: n, bytes: new Uint8Array(0) };
    }
    if (wire === 2) {
      const len = this.varint();
      if (this.pos + len > this.data.length) {
        throw new Error('protobuf 定长字段越界');
      }
      const slice = this.data.subarray(this.pos, this.pos + len);
      this.pos += len;
      return { field: field, wire: wire, num: len, bytes: slice };
    }
    if (wire === 5) {
      const b = this.data.subarray(this.pos, this.pos + 4);
      this.pos += 4;
      return { field: field, wire: wire, num: 0, bytes: b };
    }
    if (wire === 1) {
      const b = this.data.subarray(this.pos, this.pos + 8);
      this.pos += 8;
      return { field: field, wire: wire, num: 0, bytes: b };
    }
    throw new Error('不支持的 wire 类型 ' + wire);
  }

  done(): boolean {
    return this.pos >= this.data.length;
  }

  /** 遍历所有字段，回调返回 false 可提前结束 */
  each(fn: (f: PbField) => boolean): void {
    while (!this.done()) {
      if (!fn(this.next())) {
        return;
      }
    }
  }
}
