import { PbReader } from './Pb';
import { b64decode, fromUtf8 } from './Hex';

/**
 * KEY_DATA 解析。
 *
 * 2026-10-21 用官方 App 的真实响应核对过：KEY_DATA 是 **ASN.1 DER**（base64 包裹），不是 protobuf：
 *   SEQUENCE
 *     INTEGER 1
 *     SEQUENCE
 *       UTF8  keyID / INTEGER keyDataVer / UTF8 keyType / UTF8 startTime / UTF8 endTime
 *       INTEGER offlineCount / UTF8 permissionGroup / UTF8 vehicleSEID
 *       UTF8  mobilePubkey / UTF8 vehiclePubkey
 *     SEQUENCE  (INTEGER 1, OCTETSTRING 服务端 ECDSA 签名)
 * 老的 protobuf 解析器会在第一层就错位（报“不支持的 wire 类型”），故保留 protobuf 分支做兜底。
 */
export interface KeyData {
  keyID: string;
  keyVersion: number;
  type: string;
  seid: string;
  /** 本机（手机）公钥，Base64(X.509 DER) —— 用来确认服务端签发的是我们这把 */
  mobilePubkey: string;
  /** Base64(X.509 DER) —— 车端公钥，握手回包验签用（新版服务端这里可能是空串） */
  vehiclePubkey: string;
  offlineCount: number;
  perm: string;
  fieldCount: number;
  /** 【2026-10-25 22:4x】有效期：服务端签发的起止 Unix 时间戳（秒）；空串=解析不到 */
  startTime: string;
  endTime: string;
  /** 原始 Base64 串，同步白名单时要原样回给车端 */
  raw: string;
}

class DerCursor {
  buf: Uint8Array;
  pos: number = 0;

  constructor(b: Uint8Array) {
    this.buf = b;
  }

  tag(): number {
    const t = this.buf[this.pos];
    this.pos++;
    return t;
  }

  len(): number {
    let l = this.buf[this.pos];
    this.pos++;
    if ((l & 0x80) !== 0) {
      const n = l & 0x7f;
      l = 0;
      for (let i = 0; i < n; i++) {
        l = l * 256 + this.buf[this.pos];
        this.pos++;
      }
    }
    return l;
  }

  bytes(n: number): Uint8Array {
    const s = this.buf.subarray(this.pos, this.pos + n);
    this.pos += n;
    return s;
  }

  str(): string {
    const t = this.tag();
    const n = this.len();
    const v = this.bytes(n);
    if (t === 0x0c || t === 0x13 || t === 0x16) {
      return fromUtf8(v);
    }
    return '';
  }

  uint(): number {
    this.tag();
    const n = this.len();
    const v = this.bytes(n);
    let r = 0;
    for (let i = 0; i < v.length; i++) {
      r = r * 256 + v[i];
    }
    return r;
  }
}

function parseDer(bytes: Uint8Array, b64: string): KeyData {
  const c = new DerCursor(bytes);
  if (c.tag() !== 0x30) {
    throw new Error('KEY_DATA 不是 DER SEQUENCE');
  }
  c.len();
  c.uint();
  if (c.tag() !== 0x30) {
    throw new Error('KEY_DATA 缺少载荷 SEQUENCE');
  }
  const payloadLen = c.len();
  const p = new DerCursor(c.bytes(payloadLen));

  const kd: KeyData = {
    keyID: '', keyVersion: 0, type: '', seid: '', mobilePubkey: '', vehiclePubkey: '',
    offlineCount: 0, perm: '', fieldCount: 0, startTime: '', endTime: '', raw: b64
  };
  kd.keyID = p.str();
  kd.keyVersion = p.uint();
  kd.type = p.str();
  kd.startTime = p.str();
  kd.endTime = p.str();
  kd.offlineCount = p.uint();
  kd.perm = p.str();
  kd.seid = p.str();
  kd.mobilePubkey = p.str();
  kd.vehiclePubkey = p.str();
  kd.fieldCount = 10;
  if (kd.keyID.length === 0) {
    throw new Error('KEY_DATA 缺 keyID（DER）');
  }
  return kd;
}

function parsePb(bytes: Uint8Array, b64: string): KeyData {
  const outer = new PbReader(bytes);
  let item: Uint8Array | null = null;
  outer.each((f) => {
    if (f.field === 1 && f.wire === 2) {
      item = f.bytes;
    }
    return true;
  });
  if (item === null) {
    throw new Error('KEY_DATA 缺少 KeyItem');
  }
  const kd: KeyData = {
    keyID: '', keyVersion: 0, type: '', seid: '', mobilePubkey: '', vehiclePubkey: '',
    offlineCount: 0, perm: '', fieldCount: 0, startTime: '', endTime: '', raw: b64
  };
  const reader = new PbReader(item as Uint8Array);
  reader.each((f) => {
    kd.fieldCount++;
    if (f.field === 0 && f.wire === 2) {
      kd.keyID = fromUtf8(f.bytes);
    } else if (f.field === 1 && f.wire === 0) {
      kd.keyVersion = f.num;
    } else if (f.field === 2 && f.wire === 2) {
      kd.type = fromUtf8(f.bytes);
    } else if (f.field === 3 && f.wire === 2) {
      kd.startTime = fromUtf8(f.bytes);
    } else if (f.field === 4 && f.wire === 2) {
      kd.endTime = fromUtf8(f.bytes);
    } else if (f.field === 5 && f.wire === 0) {
      kd.offlineCount = f.num;
    } else if (f.field === 6 && f.wire === 2) {
      kd.perm = fromUtf8(f.bytes);
    } else if (f.field === 7 && f.wire === 2) {
      kd.seid = fromUtf8(f.bytes);
    } else if (f.field === 8 && f.wire === 2) {
      kd.vehiclePubkey = fromUtf8(f.bytes);
    }
    return true;
  });
  if (kd.keyID.length === 0) {
    throw new Error('KEY_DATA 缺 keyID');
  }
  return kd;
}

export function parseKeyData(b64: string): KeyData {
  const bytes = b64decode(b64);
  if (bytes.length > 4 && bytes[0] === 0x30) {
    return parseDer(bytes, b64);
  }
  return parsePb(bytes, b64);
}
