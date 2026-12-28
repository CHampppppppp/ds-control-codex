// UNIFY: docs/ui-rules.md as checks. Every page file and every native file goes through every rule.
import { describe, expect, it } from 'vitest'
import { customEditors, declaresEditor, rules } from './rules'
import { files, named, pageFiles, read, swiftFiles, uiSource } from './scan'

// R3-19: the pages' own stylesheets too (the 斜排与片 rules read them).
const sources = [...pageFiles(), ...files(uiSource, ['.css']), ...swiftFiles()].map(path => ({ file: named(path), text: read(path) }))

describe.each(rules)('ui-rules §$section ($id)', rule => {
  const found = new Map(sources.filter(({ file }) => rule.applies(file)).map(({ file, text }) => [file, rule.lines(text, file)] as const).filter(([, lines]) => lines.length))

  // RULES-DEBT: the migration list (pending.json) was empty and is gone; any break fails.
  it('no file breaks it', () => {
    const fresh = [...found].map(([file, lines]) => `${file}:${lines.slice(0, 5).join(',')}`)
    expect(fresh, `违反 docs/ui-rules.md「${rule.section}」：${rule.fix}`).toEqual([])
  })
})

describe('ui-rules §宿主: what platform-literal looks for (XP-101)', () => {
  const rule = rules.find(rule => rule.id === 'platform-literal')!
  const hit = (line: string) => rule.lines(line, 'ui/src/somewhere/new.tsx').length > 0
  it('sees each way a page can ask which host or system it is in', () => {
    const asking = [
      'const transport = window.webkit?.messageHandlers?.dsControl',
      '  .webkit?.messageHandlers?.memoEditor',
      'window.chrome.webview.postMessage(message)',
      'const host = window.chrome?.webview',
      "if (navigator.platform.startsWith('Mac')) return '⌘'",
      'const windows = /Windows/.test(navigator.userAgent)',
      'navigator.userAgentData?.platform',
      "process.platform === 'win32'",
    ]
    expect(asking.filter(line => !hit(line))).toEqual([])
  })
  it('leaves the bridge calls and ordinary code alone', () => {
    const fine = [
      "const state = await request('state')",
      "const dispose = on('pad', event => handle(event))",
      'style={{ WebkitLineClamp: 2 }}',
      '// window.webkit.messageHandlers is the host: only bridge.ts names it',
      'const platformName = capabilities.keys',
    ]
    expect(fine.filter(hit)).toEqual([])
  })
  it('covers every file of the page, the blocks and the preview included', () => {
    expect(['ui/src/blocks/Row.tsx', 'ui/src/preview/bridge.ts', 'ui/src/core/keys.ts', 'ui/src/App.tsx'].filter(file => !rule.applies(file))).toEqual([])
  })
})

describe('自定义编辑器 (CLAUDE.md「手柄走遍一切」, TASTE-213)', () => {
  const editors = sources.filter(({ file, text }) => file.startsWith('ui/src/') && file.endsWith('.tsx') && declaresEditor(text)).map(({ file }) => file).sort()
  it('lists every control the controller picks up or walks by its own keys in rules.ts customEditors', () => {
    expect(editors.filter(file => !(file in customEditors)), '登记进 ui/src/rules/rules.ts 的 customEditors：编辑什么、手柄怎么用').toEqual([])
  })
  it('lists only files that still are one', () => {
    expect(Object.keys(customEditors).filter(file => !editors.includes(file)), 'remove from customEditors').toEqual([])
  })
})
