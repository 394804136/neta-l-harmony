import { util } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';

const HEX = '0123456789abcdef';

export function bytesToHex(b: Uint8Array): string {
  let s = '';
  for (let i = 0; i < b.length; i++) {
    const v = b[i] & 0xff;
    s += HEX.charAt(v >> 4) + HEX.charAt(v & 15);
  }
  return s;
}

export function b64encode(b: Uint8Array): string {
  return new util.Base64Helper().encodeToStringSync(b);
}

export function b64decode(s: string): Uint8Array {
  return new util.Base64Helper().decodeSync(s);
}

export function utf8(s: string): Uint8Array {
  return new util.TextEncoder().encodeInto(s);
}

export function fromUtf8(b: Uint8Array): string {
  return util.TextDecoder.create('utf-8').decodeToString(b);
}

export async function digestHex(alg: string, data: Uint8Array): Promise<string> {
  const md = cryptoFramework.createMd(alg);
  await md.update({ data: data });
  const out = await md.digest();
  return bytesToHex(out.data);
}

/** D1/w.java 里用于派生密钥别名 */
export function md5Hex(s: string): Promise<string> {
  return digestHex('MD5', utf8(s));
}

export function sha256Hex(data: Uint8Array): Promise<string> {
  return digestHex('SHA256', data);
}

export function concat(a: Uint8Array, b: Uint8Array): Uint8Array {
  const out = new Uint8Array(a.length + b.length);
  out.set(a, 0);
  out.set(b, a.length);
  return out;
}
