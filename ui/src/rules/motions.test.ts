// TASTE-901 · 动效和音圈总表 (design.md §3.4: every motion has a cue as long as itself). `motions.json` lists every
// motion of the App — each CSS animation or transition, and each piece of code that moves something frame by frame — with
// the event it shows and the voice-coil cue that goes with it:
//   引擎 the controller engine plays it (pad/engine.ts); 积木 a block or page plays it (usePadCue);
//   原生 the Mac app plays it (Swift: physical confirmation, the wheel, the lab, reminders);
//   伴随 the motion is part of an event whose cue is already played (named);
//   例外 no cue, and `why` says why (development preview only, mouse only, a state that lasts, nothing really moves).
// A new motion needs a line; a line whose motion is gone goes. The other way round: every interface motion cue of
// TASTE-406 (pad/cues.ts) has at least one motion here.
import { describe, expect, it } from 'vitest'
import { join } from 'node:path'
import table from './motions.json'
import { files, named, read, repo, uiSource, withoutComments } from './scan'
import { motionCues } from '../pad/cues'

const HOW = ['引擎', '积木', '原生', '伴随', '例外']
type Line = { event: string; how: string; cue?: string; why?: string }
const css = table.css as Record<string, Line>
const code = table.code as Record<string, Line>

/** Every `animation` / `transition` that moves something, as `file|selector`. `none`, the reduced-motion and
 *  low-power overrides (`0.01ms`, `-iteration-count`) are not motions. */
function cssMotions(): string[] {
  const found = new Set<string>()
  for (const path of files(uiSource, ['.css'])) {
    const text = withoutComments(read(path))
    for (const block of text.matchAll(/([^{}]*)\{([^{}]*)\}/g)) {
      const selector = block[1].trim().split('\n').pop()!.trim()
      for (const declaration of block[2].split(';')) {
        const match = declaration.match(/^\s*(animation|transition)(-[a-z-]+)?\s*:\s*([\s\S]+)$/)
        if (!match || match[2] === '-iteration-count' || match[2] === '-duration') continue
        const value = match[3].trim()
        if (/^none\b/.test(value)) continue
        found.add(`${named(path)}|${selector}`)
      }
    }
  }
  return [...found]
}

/** Code that moves something frame by frame (`requestAnimationFrame`, a smooth scroll), by file. */
function codeMotions(): string[] {
  return files(uiSource, ['.ts', '.tsx'])
    .filter(path => !/\.test\.tsx?$/.test(path) && !/\/(test|rules|preview)\//.test(path))
    .filter(path => /requestAnimationFrame\(|behavior:[^,}]*'smooth'/.test(withoutComments(read(path))))
    .map(named)
}

describe('动效和音圈总表 (TASTE-901)', () => {
  it('every CSS motion has a line in ui/src/rules/motions.json, and no line is left for one that is gone', () => {
    const motions = cssMotions()
    expect(motions.filter(key => !(key in css)), '加进 ui/src/rules/motions.json 的 css：它表示什么事件、配哪个音圈提示').toEqual([])
    expect(Object.keys(css).filter(key => !motions.includes(key)), '这个动效已经没有了，从 motions.json 里删掉').toEqual([])
  })
  it('every piece of code that moves something frame by frame has a line, and no line is left over', () => {
    const motions = codeMotions()
    expect(motions.filter(file => !(file in code)), '加进 ui/src/rules/motions.json 的 code').toEqual([])
    expect(Object.keys(code).filter(file => !motions.includes(file)), '这个文件已经不动了，从 motions.json 里删掉').toEqual([])
  })
  it('each line names its cue, or says why it has none', () => {
    const lines = [...Object.entries(css), ...Object.entries(code)]
    expect(lines.filter(([, line]) => !HOW.includes(line.how)).map(([key]) => key)).toEqual([])
    expect(lines.filter(([, line]) => line.how === '例外' ? !line.why : !line.cue).map(([key]) => key), '写 cue，或者（例外）写 why').toEqual([])
  })
  it('every interface motion cue of TASTE-406 goes with at least one motion', () => {
    const named = [...Object.values(css), ...Object.values(code)].map(line => line.cue ?? '').join(' ')
    expect(Object.values(motionCues).map(entry => entry.cue).filter(cue => !named.includes(cue))).toEqual([])
  })
  it('the table is the one in the work document', () => {
    expect(read(join(repo, 'docs/motions.md'))).toContain(motionTable())
  })
})

/** The table as Markdown, for docs/motions.md (`npx vitest run src/rules/motions.test.ts` prints it on a miss). */
export function motionTable(): string {
  const row = (where: string, line: Line) => `| ${where} | ${line.event} | ${line.how} | ${line.how === '例外' ? `— ${line.why}` : line.cue} |`
  return ['| 在哪 | 事件 | 谁出声 | 音圈提示 |', '|---|---|---|---|',
    ...Object.entries(css).map(([key, line]) => { const [file, selector] = key.split('|'); return row(`\`${file.replace('ui/src/', '')}\` \`${selector.replaceAll('|', '\\|')}\``, line) }),
    ...Object.entries(code).map(([file, line]) => row(`\`${file.replace('ui/src/', '')}\``, line)),
  ].join('\n')
}
