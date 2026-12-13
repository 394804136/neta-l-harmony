/**
 * 安全 JSON 解析。
 *
 * 【2026-11-21 23:4x 全局审计】工程里有 8 处 `JSON.parse(...) as Record<string, Object>` 直接裸调，
 * 一旦服务端返回 HTML 错误页、半截 JSON 或空串，就会抛异常 → 异步方法返回 rejected promise
 * → 该页面的后续逻辑整段停摆（日志里表现为"点了没反应"）。
 * 统一走这里：解析失败返回空对象，调用方原有的 `!== undefined` 判空逻辑自然兜住。
 */
export class JsonSafe {
  static obj(text: string): Record<string, Object> {
    if (text === undefined || text === null || text.length === 0) {
      return {};
    }
    try {
      // ArkTS 不允许 any/unknown：直接声明为 Record 并强转，解析失败由 catch 兜住
      const v: Record<string, Object> = JSON.parse(text) as Record<string, Object>;
      return v;
    } catch (e) {
      return {};
    }
  }
}
