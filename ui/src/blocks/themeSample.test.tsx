// R3-07 · 样张的覆盖 (design.md §3.13 D, 「覆盖有测试」), ST-03 · 按「总和」查 (TASTE §3.18 放宽「固定样章形态」; ST-01
// interface.md): the sample is the overview and three scenes (键位、提醒、设置) in one frame, and what used to be asked of
// the one sample is asked of the four together — every derived colour the theme model gives is painted in one of them,
// every row of the colour pair table is in one of them. A new derived colour no scene uses fails here, so the scenes stay
// the list of every colour pairing in the app. jsdom computes no styles, so this reads the style sheets the scenes' blocks
// use and keeps the rules whose selector matches a node of a rendered scene. Per scene: the word budget, nothing real stood
// in for, nothing acts. And the wedge stays in its slot (TB-05).
import { readFileSync, readdirSync } from 'node:fs'
import { join } from 'node:path'
import { act, fireEvent, render } from '@testing-library/react'
import { describe, expect, it } from 'vitest'
import { colorKeys, cssName } from '../theme/apply'
import { currentTheme, derive, presets, roles } from '../theme'
import { wedgeCorners } from './themeSample'
import { ThemeSample, frameObjects, sceneIds, sceneObjects, type SceneId } from './themeScenes'
import { ThemeRack } from './themeRack'
import { tables, t, type TextKey } from '../i18n'

/**
 * Derived colours no style sheet in the app paints (the model keeps them for code that draws itself: the 3D controller's
 * outline, the context panel's art). The sample cannot show what the app never shows; R3-18 decides whether they go.
 * ST-16G: the quietest level in a drawer stands only in real drawers.
 */
const notPainted = new Set(['slabInk', 'onBar3', 'shellLine', 'artHi', 'dialZone', 'dialDot'])

const src = join(__dirname, '..')
const sheets = [
  ...readdirSync(join(src, 'blocks')).filter(name => name.endsWith('.css')).map(name => join(src, 'blocks', name)),
  join(src, 'wheel/wheel-view.css'), join(src, 'components/topbar.css'), join(src, 'theme/scope.css'), join(src, 'theme/lift.css'),
  join(src, 'components/input-icons/keys.css'),
]

/** Pseudo-classes and elements that a still picture never matches in jsdom but that paint the same nodes. */
const dynamic = /::?(hover|focus-visible|focus-within|focus|active|before|after|placeholder|selection|-webkit-[a-z-]+|-moz-[a-z-]+|marker|first-line)(\([^)]*\))?/g

function usedVariables(root: Element): Set<string> {
  const used = new Set<string>()
  const take = (text: string) => { for (const [, name] of text.matchAll(/var\(--([a-z0-9-]+)/g)) used.add(name) }
  for (const path of sheets) {
    const css = readFileSync(path, 'utf8').replace(/\/\*[\s\S]*?\*\//g, '')
    for (const [, selectors, body] of css.matchAll(/([^{}]+)\{([^{}]*)\}/g)) {
      if (!body.includes('var(--')) continue
      const hit = selectors.split(',').some(selector => {
        const plain = selector.replace(dynamic, '').trim()
        if (!plain || plain.startsWith('@') || plain === ':root') return false
        try { return root.matches(plain) || !!root.querySelector(plain) } catch { return false }
      })
      if (hit) take(body)
    }
  }
  for (const element of [root, ...root.querySelectorAll('*')]) take(element.getAttribute('style') ?? '')
  return used
}

const renderScene = (scene: SceneId, theme = presets[0].theme) => render(<ThemeSample theme={theme} scene={scene} />)
/** Each scene rendered in its own container; `fn` gets them all. */
function eachScene<T>(fn: (container: HTMLElement, scene: SceneId) => T): T[] {
  return sceneIds.map(scene => { const view = renderScene(scene); const result = fn(view.container, scene); view.unmount(); return result })
}
/** The words a scene's page shows (not the frame's tabs and bottom bar: those are the app's words). */
const shownText = (container: HTMLElement) => [...container.querySelectorAll('.b-sample-page *')].filter(element => !element.closest('[aria-hidden="true"], .sr-only'))
  .flatMap(element => [...element.childNodes].filter(node => node.nodeType === 3).map(node => node.textContent ?? '')).filter(text => text.trim())

describe('样章 · 四个场景加起来 (ST-03)', () => {
  it('paints every derived colour of the theme in one scene or another (design.md §3.13 D.8, TASTE §3.18)', () => {
    const used = new Set(eachScene(container => [...usedVariables(container)]).flat())
    const missing = colorKeys.filter(key => !notPainted.has(key) && !used.has(cssName(key)))
    expect(missing).toEqual([])
  })

  it('names the exemptions only while nothing paints them', () => {
    for (const key of notPainted) expect(colorKeys).toContain(key)
  })

  it('has every row of the colour pair table in one scene or another (design.md §3.13 D.2, as §3.14 revised it; STAGE §3.2 补的开关、输入、标签、曲线、底栏与特殊态)', () => {
    // One selector per row; each must find something in at least one scene. 「警当线用」 (the red bin) is not here since
    // TB-02: the sample stands in for no real thing, and the bin is real, in 工坊 › 主题's action bar.
    const rows: Record<string, string[]> = {
      '字、次要字 / 底': ['.b-sample-title h3', '.b-sample-title p', '.b-sample-rows .b-opt'],
      '板上的字 / 板': ['.b-sample-fan-icon', '.b-sample-layers .b-segmented', '.b-sample-callout', '.b-sample-reading'],
      '板色的块和它上面的字': ['.b-sample-press .ui-button--default', '.b-tag[data-tone="solid"]'],
      '片 / 板': ['.b-sample-curve[data-on="slab"] .b-sample-curve-area', '.b-sample-curve-line'],
      '轮的格和格上的字 / 板（轮心的图标）': ['.b-sample-fan-hub > svg'],
      '光和光上的字': ['.b-sample-fan-on', '.b-sample-flag', '.b-sample-rows [data-pad-focus]', '.b-sample-aim-dot'],
      '警和警上的字': ['.b-tag[data-tone="alert"]', '.b-sample-notice .b-slice', '.b-sample-count', '.b-sample-field .b-error'],
      '底栏和它上面的字': ['.b-sample-foot .b-footer'],
      '页码': ['.b-sample-numeral'],
      '指向线': ['.b-sample-wire-in', '.b-sample-wire-out'],
      '分隔线、淡底': ['.b-tag[data-tone="soft"]', '.b-tag[data-tone="line"]', '.b-sample-press .ui-button--outline', '.b-sample-curve-grid'],
      '两种开关、滑杆、输入框': ['[role="switch"][aria-checked="true"]', '[role="switch"][aria-checked="false"]', '.b-sample-rows [role="slider"]', '.b-sample-field input'],
      '页签（场景）': ['.b-sample-head [role="radio"][aria-checked="true"]', '.b-sample-head [role="radio"][aria-checked="false"]'],
      '手柄、按键': ['.b-sample-pad', '.b-sample-rows .padicon'],
    }
    const found = new Set(eachScene(container => Object.values(rows).flat().filter(selector => container.querySelector(selector))).flat())
    const missing = Object.entries(rows).flatMap(([row, selectors]) => selectors.filter(selector => !found.has(selector)).map(selector => `${row}: ${selector}`))
    expect(missing).toEqual([])
  })

  it('every part a scene names is in it, once, by a stable id (ST-04 opens the strip by it)', () => {
    const ids = [...Object.values(sceneObjects).flat(), ...frameObjects].map(part => part.id)
    expect(new Set(ids).size).toBe(ids.length)
    for (const [scene, parts] of Object.entries(sceneObjects)) for (const part of parts) expect(part.id.startsWith(`${scene}.`), part.id).toBe(true)
    eachScene((container, scene) => {
      const sample = container.querySelector('.b-sample')!
      const lost = [...sceneObjects[scene], ...frameObjects].filter(part => !sample.querySelectorAll(part.selector)[part.index ?? 0])
      expect(lost.map(part => part.id), scene).toEqual([])
      // Every colour is a place to colour in every scene (a scene missing one would make that colour unreachable there).
      expect(new Set([...sceneObjects[scene], ...frameObjects].map(part => part.role)), scene).toEqual(new Set(roles))
    })
  })

  it('is a picture: out of the controller walk and the keyboard', () => {
    eachScene((container, scene) => {
      const frame = container.querySelector('.b-sample-frame')!
      expect(frame.hasAttribute('inert'), scene).toBe(true)
      expect(frame.hasAttribute('data-pad-skip'), scene).toBe(true)
    })
  })

  it('says at most 60 characters on each scene (design.md §3.13 D.7, §3.14.5; TASTE §3.18: per scene)', () => {
    eachScene((container, scene) => {
      // A Han character or a run of Latin letters and digits is one; spaces and punctuation are none.
      const count = (shownText(container).join('').match(/\p{Script=Han}|[A-Za-z0-9.%]+/gu) ?? []).length
      expect(count, scene).toBeLessThanOrEqual(60)
    })
  })

  it('says only what each thing is: no 保存, no real thing stood in for (design.md §3.14.2, §3.14.5)', () => {
    const sample = Object.entries(tables['zh-Hans']).filter(([key]) => key.startsWith('theme.sample.'))
    expect(sample.filter(([, text]) => text.includes('保存'))).toEqual([])
    eachScene((container, scene) => {
      const page = container.querySelector('.b-sample-page')!
      // The bin, a name, a state tag are real things in 工坊 › 主题; the sample draws none of them.
      expect(page.querySelector('.b-delete-icon, [data-tone="danger"], .ui-button--destructive'), scene).toBeNull()
      expect(page.textContent, scene).not.toMatch(/保存|试一下|按住|开始/)
    })
  })

  it('abstract words: short labels, no one\'s data (no names, addresses, paths or real numbers of a device)', () => {
    eachScene((container, scene) => {
      // The title's small line is the usage sentence (§3.14.10), the one line that is not a label.
      const usage = new Set([t('theme.sample.hint')])
      for (const text of shownText(container).filter(text => !usage.has(text))) {
        expect([...text.trim()].length, `${scene}: ${text}`).toBeLessThanOrEqual(6)
        expect(text, scene).not.toMatch(/[@/\\]|\.com|~|蓝牙|USB/)
      }
    })
  })

  it('two-character names: the five colours and the four scene tabs (STAGE §3.2)', () => {
    const zh = tables['zh-Hans'] as Record<string, string>
    for (const role of roles) expect([...zh[`theme.role.${role}.label`]].length, role).toBe(2)
    for (const scene of sceneIds) expect([...zh[`theme.sample.scene.${scene}.label`]].length, scene).toBe(2)
  })

  it('no side effect: a scene asks nothing of the device, wears nothing on the window, takes no focus, and its controls do nothing', () => {
    const before = JSON.stringify(currentTheme()), focused = document.activeElement
    const log: unknown[] = []
    eachScene((container, scene) => {
      const page = container.querySelector<HTMLElement>('.b-sample-page')!
      // Not a real page: no 3D stage, no canvas, no page of the app, nothing that could take the focus.
      expect(page.querySelector('canvas, .ds-stage, [data-page], iframe'), scene).toBeNull()
      for (const control of page.querySelectorAll<HTMLElement>('button, [role="switch"], [role="slider"], input')) {
        act(() => { fireEvent.click(control); fireEvent.keyDown(control, { key: 'ArrowRight' }) })
      }
      expect(page.querySelector('.b-popover[open], [role="dialog"]'), scene).toBeNull()
      log.push(scene)
    })
    expect(log).toEqual([...sceneIds])
    expect(JSON.stringify(currentTheme())).toBe(before)
    expect(document.activeElement).toBe(focused)
  })
})

describe('微缩样章 (ST-03)', () => {
  it('each theme on the shelf is its own sample in small: its slab at its lean, 光, 字 and 警 in its own colours', () => {
    const themes = presets.map(preset => ({ id: preset.id, name: t(preset.name as TextKey), theme: preset.theme, group: t('theme.workshop.preset.status') }))
    const view = render(<ThemeRack label="rack" themes={themes} looking={presets[1].id} worn={presets[0].id} onLook={() => undefined} onPick={() => undefined} shelf
      end={{ label: t('theme.workshop.new.action'), onPress: () => undefined }} />)
    const items = [...view.container.querySelectorAll<HTMLElement>('.b-rack-list [data-theme-id]')]
    expect(items.map(item => item.dataset.themeId)).toEqual(presets.map(preset => preset.id))
    for (const [index, item] of items.entries()) {
      const d = derive(presets[index].theme), painted = new Set([...item.querySelectorAll('svg[data-mini] *')].flatMap(node => [node.getAttribute('fill'), node.getAttribute('stroke')]))
      for (const color of [d.paper, d.slabBase, d.acid, d.ink, d.alert]) expect(painted.has(color), `${presets[index].id} ${color}`).toBe(true)
    }
    // One group with its name; the end action pinned outside the scrolling list.
    expect(view.container.querySelector('.b-rack-group')?.getAttribute('aria-label')).toBe(t('theme.workshop.preset.status'))
    expect(view.container.querySelector('.b-rack-list [data-rack-end]')).toBeNull()
    expect(view.container.querySelector('.b-rack-ends [data-rack-end]')?.textContent).toBe(t('theme.workshop.new.action'))
    expect(view.container.querySelector('[aria-pressed="true"]')?.getAttribute('data-theme-id')).toBe(presets[1].id)
    view.unmount()
  })
})

// TB-05 (§3.14.10): the chosen wedge stays in its slot. Its two sides are the slot's own lines (the same angle, the same gap
// as every other gap), and the push only slides it out along its middle line.
describe('样章的扇片', () => {
  const sideOf = (a: { x: number; y: number }, b: { x: number; y: number }) => Math.atan2(b.y - a.y, b.x - a.x)
  /** Distance of `p` from the ray at `degrees` through the wheel's middle (132, 132). */
  const off = (p: { x: number; y: number }, degrees: number) => {
    const a = degrees * Math.PI / 180
    return Math.abs((p.x - 132) * Math.sin(a) - (p.y - 132) * Math.cos(a))
  }
  for (const n of [0, 1, 2, 3, 4, 5]) it(`第 ${n + 1} 片顶出来还在槽里`, () => {
    const still = wedgeCorners(n), out = wedgeCorners(n, 10)
    const [a0, b0, e0, f0] = still.corners, [a1, b1, e1, f1] = out.corners
    // The same side lines: parallel to the slot's sides, as far from the lines between cells as the still one (the gap).
    expect(sideOf(f1, a1)).toBeCloseTo(sideOf(f0, a0), 6)
    expect(sideOf(e1, b1)).toBeCloseTo(sideOf(e0, b0), 6)
    const from = n * 60 - 120, to = n * 60 - 60
    for (const p of [a0, f0, a1, f1]) expect(off(p, from)).toBeCloseTo(4, 6)
    for (const p of [b0, e0, b1, e1]) expect(off(p, to)).toBeCloseTo(4, 6)
    // Moved along its own middle line, by the push.
    const mid = (n * 60 - 90) * Math.PI / 180
    expect(Math.hypot(out.shift.x, out.shift.y)).toBeCloseTo(10, 6)
    expect(Math.atan2(out.shift.y, out.shift.x)).toBeCloseTo(Math.atan2(Math.sin(mid), Math.cos(mid)), 6)
    // Symmetric about that line: both outer corners as far out from the middle.
    expect(Math.hypot(a1.x - 132, a1.y - 132)).toBeCloseTo(Math.hypot(b1.x - 132, b1.y - 132), 6)
  })
})
