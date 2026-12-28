// UNIFY: the source rules of docs/ui-rules.md, one entry each. `rules.test.ts` runs them over every file.
// Any break fails: the migration list (pending.json) emptied with UNIFY and was removed with RULES-DEBT.
import { chineseLines, withoutComments } from './scan'
import { t } from '../i18n'

export interface Rule {
  id: string
  /** The section of docs/ui-rules.md this enforces. */
  section: string
  /** What to do instead. */
  fix: string
  /** Which files it looks at (path relative to the repository). */
  applies: (file: string) => boolean
  /** Lines (1-based) that break it. */
  lines: (text: string, file: string) => number[]
}

/** Not part of the app: the browser preview (`preview.html`, `npm run dev`) with its demo data and demo bridge. It is not built into the app. */
export const previewOnly = 'ui/src/preview/'
const page = (file: string) => file.startsWith('ui/src/') && !file.startsWith('ui/src/blocks/') && !file.startsWith('ui/src/components/ui/') && !file.startsWith('ui/src/i18n/') && !file.startsWith(previewOnly)
const tsx = (file: string) => file.endsWith('.tsx')
const css = (file: string) => file.endsWith('.css')
/**
 * 有意保留的例外（docs/ui-rules.md §积木）: raw elements that belong to a custom editor, by rule, file and count.
 * More hits than the count in such a file fail as usual, so a new raw control there is still caught.
 */
export const kept: Record<string, Record<string, { count: number; why: string }>> = {
  input: {
    'ui/src/components/MarkdownEditor.tsx': { count: 1, why: 'the Markdown source box: the toolbar element rewrites its DOM value directly and the app focuses it by selector, which a draft field cannot carry' },
    'ui/src/aida/Chat.tsx': { count: 1, why: 'the chat box: Return sends and the text goes, and it has the keyboard the whole time the window is open; there is no draft to confirm or give up' },
    'ui/src/guide/Guide.tsx': { count: 1, why: 'the first-run guide\'s practice box: dictation writes into it and the key that sends is what the step waits for; nothing in it is kept, so there is no draft to confirm or give up' },
    'ui/src/workshop/parts/Waveform.tsx': { count: 2, why: "invisible range inputs: the waveform's playhead and in / out handles for the controller's pick-up" },
    'ui/src/pad/RowOptions.tsx': { count: 1, why: "the controller layer's own row menu, built on the menu primitive like a block" },
  },
  segmented: {
    'ui/src/workshop/parts/Timeline.tsx': { count: 1, why: 'the clip strip of the timeline editor: ← → walks between clips' },
  },
}
/**
 * 自定义编辑器（CLAUDE.md「手柄走遍一切」）: a control the controller picks up (`data-pad-hold`) or walks by its own
 * keys (`data-pad-widget`) instead of a block's row. Each one is listed here with what it edits and how the controller
 * drives it; `rules.test.ts` fails on one that is not listed, and on a listed file that no longer is one.
 */
export const customEditors: Record<string, { what: string; how: string }> = {
  'ui/src/aida/Chat.tsx': { what: 'AIDA 的输入框（data-pad-widget）', how: '✕ 发送，← → 移光标、到头走出去，↑ 走到回答和会话菜单，○ 停下或收起；打字、删除、换行、语音照用户自己的键' },
  'ui/src/blocks/colorPicker.tsx': { what: '颜色（ColorField，TASTE-213）', how: '✕ 拿起；右摇杆或方向键调色相、饱和，L2 / R2 调明暗，△ 换色板里下一个颜色；✕ 留下，○ 放回' },
  'ui/src/blocks/colorSpectrum.tsx': { what: '小色谱（ColorSpectrum，ST-04：工坊 › 主题的五行和样章）', how: '✕ 拿起这一块；← → 饱和，↑ ↓ 明暗，L2 / R2 色相，右摇杆饱和和明暗，△ 下一个候选色；每一下音圈 detent，到头 wall，色相转一圈 edge；✕ 留下并收起，○ 放回打开前的颜色并收起' },
  'ui/src/blocks/themeCanvas.tsx': { what: '按住对照（CompareButton，ST-04）', how: '✕ 拿起 = 按住，显示改之前的主题；✕ 或 ○ 放下 = 松开，回到草稿；走开也算松开' },
  'ui/src/blocks/wheel.tsx': { what: '时间滚轮（TimeWheel，REMIND-WHEEL）', how: '✕ 拿起；↑ ↓ 或右摇杆滚这一列，← → 换时 / 分；每一格一下棘轮音圈（ratchet），转过头 edge，出范围 wall；✕ 留下，○ 放回' },
  'ui/src/guide/Guide.tsx': { what: '新手引导：认按键的一排，和练习说话、发送、编辑的输入框（data-pad-widget）', how: '认按键时按要的那个键就往下走，按错了响一下拒绝，↓ 走到「跳过」；输入框里 ✕ 不发送（发送正是要学的），方向键走出去，○ 回上一步' },
  'ui/src/haptics/Envelope.tsx': { what: '震动包络（data-pad-widget）', how: '✕ 开始编辑，← → 挑一个点，↑ ↓ 上下移动它，✕ 再按一下收起' },
  'ui/src/triggers/TriggerGraph.tsx': { what: '扳机阻力曲线', how: '✕ 拿起，方向键挪点，△ 加点，Options 删点；每一下有音圈提示' },
  'ui/src/triggers/Triggers.tsx': { what: '试手感（扳机台）', how: '✕ 拿起后 L2 / R2 留给扳机本身（data-pad-triggers="feel"），○ 放下' },
}
/** A file that declares a custom editor. */
export const declaresEditor = (text: string) => /data-pad-(?:hold|widget)\b/.test(withoutComments(text))

const matching = (pattern: RegExp, rule?: string) => (text: string, file?: string) => {
  const lines = withoutComments(text).split('\n').flatMap((line, index) => pattern.test(line) ? [index + 1] : [])
  const allowed = rule && file ? kept[rule]?.[file]?.count ?? 0 : 0
  return lines.length <= allowed ? [] : lines
}

/** Developer tools and logs keep their text in the source (docs/ui-rules.md §文字「不进字典」). */
export const swiftTextExempt: Record<string, string> = {
  'Sources/AHAPConversion/': 'command-line converter: developer output',
  'Sources/DSTesting/': 'the test kit: never in the App, its words are made up for the tests',
  'Sources/VoiceCoil/': 'library errors surfaced only by the command-line tools',
  'Sources/ds-haptic-convert/': 'command-line tool',
  'Sources/ds-probe/': 'command-line probe',
  'Sources/ds-trigger-test/': 'command-line test tool',
  'Sources/DSRuntime/UsageReport.swift': 'command-line usage report',
  'Sources/DSRuntime/AppLogEvent.swift': 'log file plumbing: the fixed lines the log may hold',
  'Sources/DSRuntime/HapticPresets.swift': 'the built-in preset table (data, checked byte for byte); what the user reads is looked up by preset name (app.hapticPreset.*, trigger.preset.*)',
  'Sources/DSConfig/ShippedConfiguration.swift': "the shipped default configuration; the macro's name in it is the user's data",
}
/** A Swift line whose Chinese is a log message or a developer diagnostic. */
const swiftLog = /\b(log|logLine|debugLog|NSLog|print|fputs|fatalError|precondition|assert|assertionFailure)\s*\(|\.log\(|Log\.|logger\./

/** Page files whose Chinese is data, not text for the user. */
export const textExempt: Record<string, string> = {
  'ui/src/core/markdownPreview.ts': "the name of a note's image folder on disk (shared with the app)",
}

/**
 * XP-101: the page does not ask which host or system it runs in. One page is
 * shown by both systems' web views; today's host names sit in the two files of `hostNamesExempt`, and XP-117 moves
 * them into the single transport adapter.
 */
export const hostNamesExempt: Record<string, string> = {
  'ui/src/bridge.ts': 'the transport itself',
  'ui/src/core/panelChannel.ts': "the small windows' (the memo panel, AIDA) own web views have their own channel until XP-117 joins the two",
}
export const hostNames = /\bmessageHandlers\b|\bwindow\??\.webkit\b|\bchrome\??\.webview\b|\bnavigator\??\.(?:platform|userAgent|userAgentData|appVersion|vendor)\b|\bprocess\.platform\b/

export const rules: Rule[] = [
  { id: 'text', section: '文字', fix: '把文字放进 locales/zh-Hans.json，用 t(key) 取',
    applies: file => page(file) && !css(file) && !(file in textExempt), lines: text => chineseLines(text) },
  { id: 'native-text', section: '文字', fix: '把文字放进 locales/zh-Hans.json，用 L10n.t(key) 取；日志除外',
    applies: file => file.startsWith('Sources/') && file.endsWith('.swift') && !Object.keys(swiftTextExempt).some(prefix => file.startsWith(prefix)),
    lines: text => {
      const code = withoutComments(text).split('\n'), raw = text.split('\n')
      // `// l10n: data (why)` marks a line whose Chinese is a name on disk or in a file format, not text for the user.
      return chineseLines(text).filter(line => !swiftLog.test(code[line - 1]) && !raw[line - 1].includes('l10n: data'))
    } },
  { id: 'input', section: '积木 › 输入框', fix: '用 blocks 里的 TextField / TextArea / IntegerField / DecimalField / ColorField / Slider / Select',
    applies: file => page(file) && tsx(file), lines: matching(/<(input|textarea|select|Input)\b|components\/ui\/|from '\.\/ui\//, 'input') },
  { id: 'delete', section: '积木 › 按钮', fix: '删除用 blocks 里的 DeleteButton（红色垃圾桶）',
    applies: file => page(file) && tsx(file), lines: matching(/\bTrash2?\b/) },
  { id: 'segmented', section: '积木 › 选择', fix: '用 blocks 里的 Segmented',
    applies: file => page(file) && tsx(file), lines: matching(/role="radio(group)?"|data-pad-segments/, 'segmented') },
  { id: 'tabs', section: '积木 › 翻页', fix: '用 blocks 里的 TabBar',
    applies: file => page(file) && tsx(file), lines: matching(/role="tab(list)?"|data-pad-(tabs|sections)\b/) },
  { id: 'row', section: '积木 › 行', fix: '用 blocks 里的 Row，不写页面自己的行 / 字段样式',
    applies: file => page(file) && tsx(file), lines: matching(/className=(["'`{])[^>]*?\b[\w-]+-(row|field)\b/) },
  { id: 'platform-literal', section: '宿主', fix: '页面不认宿主、不判断系统：和宿主收发只走 ui/src/bridge.ts 的 request / on，不写 webkit、chrome.webview，不读 navigator.platform、userAgent、process.platform',
    applies: file => file.startsWith('ui/src/') && !(file in hostNamesExempt), lines: matching(hostNames) },
  // R3-19 · design.md §3.13 (docs/ui-rules.md §斜排与片). Pages are .tsx and their own .css.
  { id: 'popover-width', section: '斜排与片 › 浮层', fix: '浮层的宽由 Popover 自己定（按内容，至少 320px，不超过窗口）；页面不给浮层写宽，内容放不下就换 across / beside / rows',
    applies: file => page(file) && css(file), // Popover takes no style or class: the type already says no in a .tsx
    lines: matching(/\.b-popover[^\n]*(?:min-|max-)?(?:width|inline-size)\s*:/) },
  { id: 'edge-offset', section: '斜排与片 › 斜排', fix: '挨着板边的一列是直的，由积木排（ListDetail / SettingsColumn / SceneLayout / SlabPanel）；页面不按斜度、切角算偏移去躲板边',
    applies: file => page(file) && (tsx(file) || css(file)),
    lines: matching(/(?:margin|padding|inset|left|right|translate|transform|text-indent|shape-outside)[\w-]*\s*:[^;]*(?:--cut-|--lean-|--b-edge|--b-drawer-slant|\btan\(|\blean\b)/i) },
  { id: 'surface', section: '斜排与片 › 片', fix: '面由积木定：板、底栏、抽屉上的输入积木自己成片（sheet.css），别的用 blocks 里的 Sheet；页面不写 data-surface',
    applies: file => page(file) && tsx(file), lines: matching(/\bdata-surface\s*=/) },
  // ST-01 · STAGE 的页面原型（docs/ui-rules.md §页面原型）：构图是积木的参数，页面不自己标，也不自己量栏高、栏宽。
  { id: 'prototype', section: '页面原型', fix: '页面原型由积木的参数定（OverviewFigure board、ListDetail detailOn / detailSide / listShare、SlabPanel canvas、SceneLayout folded）；页面不写 data-layout / data-prototype，不写 --b-pane / --b-list / --b-measure',
    applies: file => page(file) && (tsx(file) || css(file)),
    // Setting them is the block's; reading the measured height (`height: var(--b-pane)`) is fine. A page's own `data-layout`
    // for its own modes (ControllerFigure's wide / list) is not a page layout's name.
    lines: matching(/\bdata-prototype\s*=|\bdata-layout\s*=\s*\{?\s*["'`](?:list-detail|card-grid|settings|overview|scene|figure-side|canvas)\b|--b-(?:pane|list|list-gap|measure|canvas-min)\s*:|["'`]--b-(?:pane|list|list-gap|measure|canvas-min)["'`]/) },
  { id: 'native-accent', section: '斜排与片 › 不用系统色', fix: '原生界面的颜色从 ThemeHub.shared 的主题取（slab / acid / alert / onSlab…），不用系统强调色和系统蓝',
    applies: file => file.startsWith('Sources/ds-pad/') && file.endsWith('.swift'),
    lines: matching(/controlAccentColor|\bsystem(?:Blue|Purple|Pink|Red|Orange|Yellow|Green|Teal|Indigo|Mint|Cyan|Brown)\b|\bselected\w*Color\b|alternateSelected\w*Color|keyboardFocusIndicatorColor|\blinkColor\b|findHighlightColor|\.accentColor\b/) },
]
