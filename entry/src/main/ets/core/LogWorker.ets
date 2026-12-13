
/**
 * 日志文本组装跑在 TaskPool 线程池里（真正的多线程）。
 *
 * 为什么不把网络请求也丢线程池：
 * `http.createHttp()` 本身在 native 层异步执行，不占用 JS 线程，
 * 开多个 Promise 就已经是并发；真正吃 CPU 的是"几万行日志的拼接/去重/截断"，
 * 这类纯计算才值得放到 worker 里，避免卡住 UI。
 */

@Concurrent
export function buildLogText(lines: string[], maxLines: number): string {
  const total = lines.length;
  // 超过上限时：头部（启动阶段）+ 尾部（最近）全留，中间只留关键行
  let chosen: string[] = lines;
  let note = '';
  if (total > maxLines) {
    const keepHead = Math.floor(maxLines / 3);
    const keepTail = maxLines - keepHead;
    const head = lines.slice(0, keepHead);
    const tail = lines.slice(Math.max(keepHead, total - keepTail));
    const mid = lines.slice(keepHead, Math.max(keepHead, total - keepTail));
    const key: string[] = [];
    for (let i = 0; i < mid.length; i++) {
      const s = mid[i];
      // @Concurrent 只能用 import 或局部变量，所以关键行判断内联在这里
      if (s.indexOf('[ack]') >= 0 || s.indexOf('[cold]') >= 0
        || s.indexOf('失败') >= 0 || s.indexOf('异常') >= 0
        || s.indexOf('[link]') >= 0 || s.indexOf('[near]') >= 0
        || s.indexOf('握手完成') >= 0 || s.indexOf('[error]') >= 0) {
        key.push(s);
      }
    }
    chosen = head.concat(key).concat(tail);
    note = '# 原始 ' + total + ' 行，超上限 ' + maxLines + ' → 保留头 ' + keepHead
      + ' + 关键行 ' + key.length + ' + 最近 ' + tail.length + '\n';
  }
  // 连续重复行折叠（同一行内容连着出现 N 次只留一条 + 计数）
  const out: string[] = [];
  let last = '';
  let dup = 0;
  for (let i = 0; i < chosen.length; i++) {
    const l = chosen[i];
    if (l === last) {
      dup++;
    } else {
      if (dup > 0) {
        out.push('… 上一行重复 ' + dup + ' 次');
        dup = 0;
      }
      out.push(l);
      last = l;
    }
  }
  if (dup > 0) {
    out.push('… 上一行重复 ' + dup + ' 次');
  }
  return note + out.join('\n');
}
