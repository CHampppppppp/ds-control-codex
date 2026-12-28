// TASTE-104: docs/ui-rules.md §长相 as checks (design.md §3.4, §3.9). `style.test.ts` runs every rule over every style
// and page file and fails on any break: since RULES-DEBT there is no pending list. A file in `exempt` keeps its literals
// on purpose, with the reason next to it.
import scale from '../theme/scale.json'
import { files, named, pageFiles, uiSource } from './scan'
import { notColors, ownColorExempt } from './ownColors'

export interface StyleRule {
  id: string
  /** What is broken, as the failure message says it. */
  name: string
  /** What to use instead: the variable or the class. */
  fix: string
  /** Lines (1-based) that break it, in a file whose comments are already blanked. */
  lines: (code: string, file: string) => number[]
}

/** Not shipped: the browser preview and its mock pages (same boundary as `previewOnly` in rules.ts). */
const preview = 'ui/src/preview/'

/** Every stylesheet and page file the rules look at. */
export const styleSources = () =>
  [...pageFiles(), ...files(uiSource, ['.css'])].map(named).filter(file => !file.startsWith(preview)).sort()

/**
 * Kept on purpose, by rule and file (or folder, ending in `/`). Each needs a reason a reviewer can check.
 * Colour literals pass only for content colours registered in `ownColors.ts` (design.md §3.10 「自带色」, TASTE-307) and
 * for the few literals that are not a colour anyone sees (`notColors`). Add a content colour there, not here.
 */
export const exempt: Record<string, Record<string, string>> = {
  '*': {
    'ui/src/theme/': '主题的来源：七套预制主题（TASTE-101）、推导公式和生成的 scale.css 本身就是这些数',
  },
  color: { ...ownColorExempt(), ...notColors },
  'font-size': {
    'ui/src/components/appName.css': '名字是招牌（design.md §3.17 名字在顶栏）：DIN 窄体 25px 照样章，不在字号阶梯上，也不进字典',
  },
  spacing: {
    'ui/src/lab/frozen.css': '定版的三页（空中画画、骰子、手感确认）逐像素不变：共用积木的间距改到阶梯上以后，这三页里改了的几处留住旧值（10、3、6px），只在 .lab-body-panel 里',
  },
  gradient: {
    'ui/src/lab/dice/view.ts': '骰子定版（design.md：骰子、空中画画、手感确认这一轮不动）：三处径向渐变是画在 canvas 上的光斑贴图（光池、淡出、落点的光），是立体里的光，不是界面的平涂；改了骰子就不再一模一样',
  },
}
export const exemptReason = (rule: string, file: string): string | undefined => {
  for (const group of ['*', rule]) for (const [path, why] of Object.entries(exempt[group] ?? {})) if (path.endsWith('/') ? file.startsWith(path) : file === path) return why
  return undefined
}

const fontSteps = Object.values(scale.text)
const spaceSteps = [0, ...scale.space]
const css = (file: string) => file.endsWith('.css')

/** Line numbers of every match of `pattern` (global) for which `bad(match)` holds. */
const hits = (code: string, pattern: RegExp, bad: (match: RegExpMatchArray) => boolean = () => true): number[] => {
  const lines = new Set<number>()
  for (const match of code.matchAll(pattern)) if (bad(match)) lines.add(code.slice(0, match.index).split('\n').length)
  return [...lines].sort((a, b) => a - b)
}
/**
 * Where Tailwind classes can be: the whole file for a stylesheet (`@apply`), only string literals in code, so a variable
 * called `rounded` or a sum like `p - 2` is not read as a class. Same length and lines as `code`.
 */
const classText = (code: string, file: string) => css(file) ? code
  : code.replace(/(['"`])((?:\\.|(?!\1)[^\\])*)\1|[^'"`]+/g, (whole, quote: string | undefined, body: string | undefined) =>
    quote ? ` ${body} ` : whole.replace(/[^\n]/g, ' '))
const union = (...groups: number[][]) => [...new Set(groups.flat())].sort((a, b) => a - b)

/** A length as px: `12px`, `0.75rem`, `12` (a bare number in a style object), `0`. `undefined` when it is not a plain length. */
const px = (token: string): number | undefined => {
  const match = /^(-?\d*\.?\d+)(px|rem)?$/.exec(token.trim())
  if (!match) return undefined
  return Math.abs(Number(match[1]) * (match[2] === 'rem' ? 16 : 1))
}
/**
 * Whether a CSS value has a length off `steps`: any `px` / `rem` not on the scale, and any `em` or `%` (relative sizes are
 * not on a scale). What sits inside var() is the variable's business. `1em` and `100%` alone mean "the same as around it".
 */
const offScale = (steps: number[]) => (value: string): boolean => {
  if (/^\s*(?:1em|100%)\s*$/.test(value)) return false
  return [...value.replace(/var\([^)]*\)/g, '').matchAll(/(?<![\w.-])-?\d*\.?\d+(px|rem|em|%)(?![\w-])/g)]
    .some(([token, unit]) => unit === 'em' || unit === '%' || !steps.includes(px(token)!))
}

const colorNames = 'white|black|red|blue|green|gray|grey|orange|yellow|purple|pink|silver|navy|teal|cyan|magenta'
const palette = 'slate|gray|zinc|neutral|stone|red|orange|amber|yellow|lime|green|emerald|teal|cyan|sky|blue|indigo|violet|purple|fuchsia|pink|rose'

export const styleRules: StyleRule[] = [
  {
    id: 'color', name: '颜色字面量',
    fix: '颜色只用主题变量：CSS 写 var(--paper) var(--ink) var(--ink-2) var(--rule) var(--slab) var(--acid) var(--alert) var(--on-slab)…，' +
      'Tailwind 写 bg-paper text-ink border-rule…（ui/src/theme/scale.css）；立体用 core/stageMaterials 发的材质。' +
      '颜色就是内容的（自带色：灯条、宝石、笔迹……）登记进 ui/src/rules/ownColors.ts，写明为什么是内容',
    lines: (code, file) => union(
      hits(code, /(?<![&\w])#(?:[0-9a-fA-F]{3,4}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})(?![\w-])/g),
      hits(code, /\b(?:rgba?|hsla?|hwb|lab|lch|oklab|oklch)\(\s*[-\d.]/g),
      css(file) ? hits(code, new RegExp(`:\\s*[^;{}]*?\\b(?:${colorNames})\\b(?!-)`, 'g'), match => !/^:\s*$/.test(match[0]) && !/(?:white-space|font-family|cursor)/.test(match[0])) : [
        ...hits(code, /\b0x[0-9a-fA-F]{6}\b/g),
        ...hits(code, new RegExp(`\\b(?:color|background|backgroundColor|borderColor|fill|stroke)\\s*:\\s*['"](?:${colorNames})['"]`, 'g')),
      ],
      hits(classText(code, file), new RegExp(`(?<![\\w-])(?:bg|text|border|ring|fill|stroke|outline|divide|accent|caret|decoration|shadow|from|via|to|placeholder)-(?:(?:${palette})-\\d{2,3}|white|black)(?![\\w-])`, 'g')),
    ),
  },
  {
    id: 'font-size', name: '阶梯外的字号',
    fix: `字号只用阶梯 ${fontSteps.join(' / ')}px：Tailwind 写 text-moment text-heading text-option text-hint text-legend text-group，` +
      'CSS 写 var(--text-option) 这类；不用 text-sm text-base 这些 Tailwind 自带档',
    lines: (code, file) => union(
      hits(code, /font-size\s*:\s*([^;}]+)/g, match => offScale(fontSteps)(match[1])),
      hits(code, /(?<![\w-])font\s*:\s*([^;}]+)/g, match => offScale(fontSteps)(match[1].split('/')[0])),
      hits(code, /\bfontSize\s*:\s*([^,}\n]+)/g, match => {
        const value = match[1].trim().replace(/^['"`]|['"`]$/g, '')
        if (/var\(/.test(value)) return false
        const size = px(value)
        return size === undefined || !fontSteps.includes(size)
      }),
      hits(classText(code, file), /(?<![\w-])text-(?:xs|sm|base|lg|xl|[2-9]xl)(?![\w-])/g),
      hits(classText(code, file), /(?<![\w-])text-\[([^\]]+)\]/g, match => /^\d/.test(match[1]) && !fontSteps.includes(px(match[1]) ?? NaN)),
    ),
  },
  {
    id: 'spacing', name: '阶梯外的间距',
    fix: `内外边距和间隙只用阶梯 ${scale.space.join(' / ')}px：CSS 写 var(--space-8) 这类，Tailwind 写 p-1 p-2 p-3 p-4 p-6 p-8 p-12（gap、m 同理）`,
    lines: (code, file) => union(
      hits(code, /(?<![\w-])(?:padding|margin)(?:-[a-z-]+)?\s*:\s*([^;}]+)|(?<![\w-])(?:row-|column-)?gap\s*:\s*([^;}]+)/g, match => offScale(spaceSteps)(match[1] ?? match[2])),
      css(file) ? [] : hits(code, /\b(?:padding|margin|gap|rowGap|columnGap)(?:Top|Right|Bottom|Left|Inline|Block|InlineStart|InlineEnd|BlockStart|BlockEnd)?\s*:\s*(-?\d*\.?\d+|['"`][^'"`]*['"`])/g, match => {
        const value = match[1].replace(/^['"`]|['"`]$/g, '')
        if (/var\(/.test(value)) return false
        return value.split(/\s+/).some(token => { const size = px(token); return size === undefined ? /\d/.test(token) && !/%$/.test(token) : !spaceSteps.includes(size) })
      }),
      hits(classText(code, file), /(?<![\w-])-?(?:p|px|py|pt|pr|pb|pl|ps|pe|m|mx|my|mt|mr|mb|ml|ms|me|gap|gap-x|gap-y|space-x|space-y)-(\d+(?:\.\d+)?|\[[^\]]+\])(?![\w.-])/g, match => {
        const value = match[1]
        if (value.startsWith('[')) { const size = px(value.slice(1, -1)); return size === undefined ? !/var\(/.test(value) : !spaceSteps.includes(size) }
        return !spaceSteps.includes(Number(value) * 4)
      }),
    ),
  },
  {
    id: 'gradient', name: '渐变',
    fix: '不用渐变（design.md §3.9）：平涂一个主题色；光晕只在 data-tex="glow" 下，给板边、焦点、灯条和指向线',
    lines: (code, file) => union(hits(code, /\b(?:repeating-)?(?:linear|radial|conic)-gradient\(|\bcreate(?:Linear|Radial|Conic)Gradient\(/g),
      hits(classText(code, file), /(?<![\w-])bg-(?:gradient|linear|radial|conic)-/g)),
  },
  {
    id: 'rounded', name: '圆角矩形',
    fix: '没有圆角矩形（design.md §3.4）：直角，或用 --cut-tl --cut-tr --cut-br --cut-bl 切成平行四边形；' +
      '圆只给按键图标和轮上的格（border-radius: 50% 或 rounded-full）；别的圆角只取阶梯上的 var(--round-token) / var(--round-hud) / var(--round-panel)（design.md §3.17 圆角阶梯）',
    lines: (code, file) => {
      // The rounding ladder of design.md §3.17: `--round-token` 6, `--round-hud` 10, `--round-panel` 16, as variables only.
      const round = (value: string) => value.trim().split(/\s+/).every(token => /^(?:0|0px|50%|100%|999px|9999px|inherit|var\(--round-(?:token|hud|panel)\))$/.test(token))
      return union(
        hits(code, /border(?:-[a-z]+)*-radius\s*:\s*([^;}]+)/g, match => !round(match[1])),
        css(file) ? [] : hits(code, /\bborder(?:TopLeft|TopRight|BottomLeft|BottomRight|StartStart|StartEnd|EndStart|EndEnd)?Radius\s*:\s*([^,}\n]+)/g, match => !round(match[1].replace(/['"`]/g, ''))),
        hits(classText(code, file), /(?<![\w-])rounded(?:-[trblse]{1,2})?(?:-(?:xs|sm|md|lg|xl|[2-4]xl|\[[^\]]+\]))?(?![\w-])/g),
      )
    },
  },
  {
    id: 'cut', name: '写死的切角',
    fix: '切角和斜度读主题变量：clip-path 用 --cut-tl --cut-tr --cut-br --cut-bl，斜度用 --lean-l --lean-r（ui/src/theme/apply.ts）；不写具体角度',
    lines: (code, file) => union(
      hits(code, /\bskew[XY]?\(\s*-?[\d.]/g),
      hits(classText(code, file), /(?<![\w-])-?skew-[xy]-(?:\d|\[)/g),
      hits(code, /polygon\(([^)]*(?:\([^)]*\)[^)]*)*)\)/g, match => !/var\(/.test(match[1])),
    ),
  },
]

/** For messages: the trimmed source line. */
export const lineText = (text: string, line: number) => text.split('\n')[line - 1]?.trim().slice(0, 100) ?? ''
