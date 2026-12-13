/**
 * 设计令牌 —— 按 HarmonyOS Design 视觉规范取值（浅色 / 深色双套）
 *
 * 【2026-11-18 22:0x 用户要求「按鸿蒙规范美化」第三步：深色模式】
 * 鸿蒙标准做法是 resources/dark/element/color.json 让系统自动切换；本工程历史代码
 * 全是 hex 字面量（1814 处 Theme.* + 93 处硬编码），整体改 ResourceColor 风险过大。
 * 折中方案：颜色令牌改成 getter，背后由 dark 开关决定取哪套；启动时读系统 ColorMode，
 * 首次 build 之前定好 → 冷启动即生效。运行中切系统主题需要重启 App（已如实告知）。
 *
 * 浅色：主色 #0A59F7 / 页面底 #F1F3F5 / 卡片 #FFFFFF
 *       文字 主 #182431 · 次 #66727F · 三级 #99A0A8
 * 深色：页面底 #000000 / 卡片 #1C1C1E / 文字 90·60·38% 亮度
 * 圆角：页面大卡 24 · 普通卡 16 · 控件 20（胶囊）· 小标签 8
 * 间距：页面左右 16 · 卡片内 16 · 卡片间 12 · 列表行高 48 / 数据行 36
 * 字号：大标题 24 · 节标题 16 · 正文 14 · 辅助 12 · 标签 10
 */

class Palette {
  bg: string = '#F1F3F5';
  card: string = '#FFFFFF';
  text1: string = '#182431';
  text2: string = '#66727F';
  text3: string = '#99A0A8';
  line: string = '#F0F2F5';
  fill: string = '#F5F6F8';
  track: string = '#EEF1F4';
  brand: string = '#0A59F7';
  brandLight: string = '#EAF0FE';
  brandDark: string = '#0843C4';
  ok: string = '#0AA06E';
  okText: string = '#0A6B4A';
  okBg: string = '#EAF7F1';
  warn: string = '#ED6F21';
  warnText: string = '#8A5A00';
  warnBg: string = '#FFF4E8';
  danger: string = '#E84026';
  dangerText: string = '#C0392B';
  dangerBg: string = '#FDECEA';
  noticeBg: string = '#FFF7E6';
  noticeText: string = '#8A5A00';
}

const LIGHT: Palette = new Palette();

const DARK: Palette = (() => {
  const p: Palette = new Palette();
  p.bg = '#000000';
  p.card = '#1C1C1E';
  p.text1 = '#E6E6E6';
  p.text2 = '#A3A3A3';
  p.text3 = '#6B6B6B';
  p.line = '#2C2C2E';
  p.fill = '#242426';
  p.track = '#2C2C2E';
  p.brand = '#4C8DFF';
  p.brandLight = '#16233D';
  p.brandDark = '#6BA4FF';
  p.ok = '#2FBF87';
  p.okText = '#7BD7B0';
  p.okBg = '#12291F';
  p.warn = '#F08A3C';
  p.warnText = '#E8C27A';
  p.warnBg = '#2A2317';
  p.danger = '#FF6B5A';
  p.dangerText = '#FF9A8C';
  p.dangerBg = '#2C1A18';
  p.noticeBg = '#2A2317';
  p.noticeText = '#E8C27A';
  return p;
})();

export class Theme {
  private static dark: boolean = false;

  /** 页面在首次 build 之前调用（Index.aboutToAppear 读系统 ColorMode） */
  static setDark(v: boolean): void {
    Theme.dark = v;
    // 推版本号：订阅了 darkRev 的组件会因此重渲染（颜色是 getter，重新 build 就取到新色）
    AppStorage.setOrCreate<number>('darkRev', Date.now());
  }

  static isDark(): boolean {
    return Theme.dark;
  }

  private static p(): Palette {
    return Theme.dark ? DARK : LIGHT;
  }

  static get brand(): string { return Theme.p().brand; }
  static get brandLight(): string { return Theme.p().brandLight; }
  static get brandDark(): string { return Theme.p().brandDark; }
  static get bg(): string { return Theme.p().bg; }
  static get card(): string { return Theme.p().card; }
  static get cardDark(): string { return Theme.p().card; }
  static get text1(): string { return Theme.p().text1; }
  static get text2(): string { return Theme.p().text2; }
  static get text3(): string { return Theme.p().text3; }
  static get textOnBrand(): string { return '#FFFFFF'; }
  static get line(): string { return Theme.p().line; }
  static get fill(): string { return Theme.p().fill; }
  static get track(): string { return Theme.p().track; }
  static get ok(): string { return Theme.p().ok; }
  static get okText(): string { return Theme.p().okText; }
  static get okBg(): string { return Theme.p().okBg; }
  static get warn(): string { return Theme.p().warn; }
  static get warnText(): string { return Theme.p().warnText; }
  static get warnBg(): string { return Theme.p().warnBg; }
  static get danger(): string { return Theme.p().danger; }
  static get dangerText(): string { return Theme.p().dangerText; }
  static get dangerBg(): string { return Theme.p().dangerBg; }
  static get noticeBg(): string { return Theme.p().noticeBg; }
  static get noticeText(): string { return Theme.p().noticeText; }

  static readonly rPage: number = 24;
  static readonly rCard: number = 16;
  static readonly rPill: number = 20;
  static readonly rSmall: number = 8;

  // ── 【2026-11-22 07:4x 全量 token 化】间距/圆角按 4 的倍数成一套，
  // 以后调"卡片更圆/留白更多"只改这里，不再满工程改字面量。
  static readonly sp1: number = 4;
  static readonly sp2: number = 8;
  static readonly sp3: number = 12;
  static readonly sp4: number = 16;
  static readonly sp5: number = 20;
  static readonly sp6: number = 24;
  static readonly sp8: number = 32;

  static readonly rBox: number = 12;     // 卡内小块
  static readonly rChip: number = 8;     // 标签/胶囊小件

  /** 卡片内次级块：比卡片再深/浅一档，用来替代 1px 描边做层次 */
  static get card2(): string { return Theme.p().fill; }
  /** 卡片内再深一档（用于进度条底槽、输入框底） */
  static get card3(): string { return Theme.p().track; }

  static readonly padPage: number = 16;
  static readonly padCard: number = 16;
  static readonly gapCard: number = 12;
  static readonly dataRowH: number = 36;

  static readonly fsTitle: number = 24;
  static readonly fsSection: number = 16;
  static readonly fsBody: number = 14;
  static readonly fsSub: number = 12;
  static readonly fsTag: number = 10;

  /** 给色值加透明度：withAlpha('#F1F3F5', 0.9) → '#E6F1F3F5'（ArkUI 用 #AARRGGBB） */
  static withAlpha(hex: string, alpha: number): string {
    const a = Math.round(Math.max(0, Math.min(1, alpha)) * 255).toString(16).padStart(2, '0').toUpperCase();
    let c = hex.startsWith('#') ? hex.substring(1) : hex;
    if (c.length === 8) {
      c = c.substring(2);
    }
    return '#' + a + c.toUpperCase();
  }

}
