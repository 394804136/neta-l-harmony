/**
 * 日志脱敏（隐私规范）
 *
 * 只处理**个人信息**，不碰调试数据：
 *   - 手机号 → 135****4091
 *   - 邮箱 → a***@domain
 * 帧数据 / hex / 响应原文保持原样 —— 那些是排障的依据，脱掉就没法查问题了。
 */

/** 手机号打码：1[3-9]xxxxxxxxx → 前 3 + **** + 后 4 */
export function maskPhone(s: string): string {
  if (s.length < 11) {
    return s;
  }
  return s.replace(new RegExp('1[3-9]\\d{9}', 'g'), (m: string) => {
    return m.substring(0, 3) + '****' + m.substring(m.length - 4);
  });
}

/** 邮箱打码：用户名的首字符 + *** + 域名 */
export function maskEmail(s: string): string {
  if (s.indexOf('@') < 0) {
    return s;
  }
  return s.replace(new RegExp('([A-Za-z0-9._%+-])[A-Za-z0-9._%+-]*(@[A-Za-z0-9.-]+)', 'g'),
    (m: string, a: string, b: string) => {
      return a + '***' + b;
    });
}

/** 一行日志的完整脱敏（log() 的唯一入口调用） */
export function maskLogLine(s: string): string {
  return maskEmail(maskPhone(s));
}
