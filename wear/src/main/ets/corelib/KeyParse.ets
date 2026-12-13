/**

 * KeyParse.ets —— 钥匙接口返回的纯解析函数
 *
 * 【2026-10-31 08:0x 从 Index.ets 抽出来（B 档拆分第一步）】
 * 这五个函数原来在页面里，全是纯解析（只吃 JSON 字符串、不碰任何 @State），
 * 放在 11000 行的页面里既搜不到也测不了，所以先搬出来。
 * 搬的时候一行逻辑没改，只是把 `private xxx(` 改成 `export function xxx(`。
 */
import { b64decode, fromUtf8 } from './Hex';
import { PbReader } from './Pb';

export function keyIDsOf(dataJson: string): string[] {
    const out: string[] = [];
    try {
      const obj = JSON.parse(dataJson) as Record<string, Object>;
      let arr: Object[] | null = null;
      const kl = obj['keyList'];
      if (kl !== undefined && kl !== null && Array.isArray(kl)) {
        arr = kl as Object[];
      } else if (Array.isArray(obj)) {
        arr = obj as Object[];
      }
      if (arr !== null) {
        for (let i = 0; i < arr.length; i++) {
          const e = arr[i] as Record<string, Object>;
          if (e['keyID'] !== undefined && e['keyID'] !== null) {
            const id = String(e['keyID']);
            if (id.length > 0 && out.indexOf(id) < 0) {
              out.push(id);
            }
          }
        }
      }
    } catch (e) {
      // 结构不认识就返回空，日志里已有原文
    }
    return out;
  }

export function whiteListKeyIDs(dataJson: string): string[] {
    const out: string[] = [];
    try {
      const obj = JSON.parse(dataJson) as Record<string, Object>;
      let bo: Record<string, Object> = obj;
      const b = obj['businessObj'];
      if (b !== undefined && b !== null) {
        bo = b as Record<string, Object>;
      }
      const wl = bo['whiteLists'];
      if (wl === undefined || wl === null || !Array.isArray(wl)) {
        return out;
      }
      const arr = wl as Object[];
      if (arr.length === 0) {
        return out;
      }
      const first = arr[0] as Record<string, Object>;
      const raw = first['whiteListRawData'];
      if (raw === undefined || raw === null || String(raw).length === 0) {
        return out;
      }
      const r = new PbReader(b64decode(String(raw)));
      while (!r.done()) {
        const f = r.next();
        if (f.field === 4 && f.wire === 2) {
          const id = fromUtf8(f.bytes);
          if (id.length > 0 && out.indexOf(id) < 0) {
            out.push(id);
          }
        }
      }
    } catch (e) {
      // 解析失败就当白名单为空
    }
    return out;
  }

export function sharedKeyIDsOf(dataJson: string): string[] {
    const out: string[] = [];
    try {
      const root = JSON.parse(dataJson) as Record<string, Object>;
      let bo: Record<string, Object> = root;
      const b = root['businessObj'];
      if (b !== undefined && b !== null && !Array.isArray(b)) {
        bo = b as Record<string, Object>;
      }
      const cur = bo['currentKey'];
      if (cur !== undefined && cur !== null && !Array.isArray(cur)) {
        const id = (cur as Record<string, Object>)['keyID'];
        if (id !== undefined && id !== null && String(id).length > 0) {
          out.push(String(id));
        }
      }
      const lists: string[] = ['sharedKeyIDList', 'otherKeyIDList', 'MYsharedKeyList', 'additionalKeyList', 'keyList'];
      for (let k = 0; k < lists.length; k++) {
        const v = bo[lists[k]];
        if (v === undefined || v === null || !Array.isArray(v)) {
          continue;
        }
        const arr = v as Object[];
        for (let i = 0; i < arr.length; i++) {
          const e = arr[i] as Record<string, Object>;
          const id = e['keyID'];
          if (id !== undefined && id !== null && String(id).length > 0 && out.indexOf(String(id)) < 0) {
            out.push(String(id));
          }
        }
      }
    } catch (e) {
    }
    return out;
  }

export function ownerKeyIDsOf(dataJson: string): string[] {
    const out: string[] = [];
    try {
      const obj = JSON.parse(dataJson) as Record<string, Object>;
      let arr: Object[] | null = null;
      const kl = obj['keyList'];
      if (kl !== undefined && kl !== null && Array.isArray(kl)) {
        arr = kl as Object[];
      } else if (Array.isArray(obj)) {
        arr = obj as Object[];
      }
      if (arr !== null) {
        for (let i = 0; i < arr.length; i++) {
          const e = arr[i] as Record<string, Object>;
          const t = e['keyType'];
          const id = e['keyID'];
          if (id !== undefined && id !== null && t !== undefined && t !== null && String(t) === '1') {
            const sid = String(id);
            if (sid.length > 0 && out.indexOf(sid) < 0) {
              out.push(sid);
            }
          }
        }
      }
    } catch (e) {
      // 结构不认识就返回空，日志里已有原文
    }
    return out;
  }
