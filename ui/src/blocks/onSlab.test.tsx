// 维护人 12-08，光网（辉光）下的两处：
// 1. 「这个 3D 模型为什么要有一个方框呢？」—— 立体的主角（data-pad-figure）拿到手柄焦点时四周什么都不画：焦点在模型自己身上。
// 2. 「随手记的底面也感觉不太对劲」—— 站在板上的 inline 时刻不垫自己的底（辉光的板不是一块平的 slab-base，垫了就现出一块暗块）。
// Both hold in every theme and texture: they are rules of the blocks, read here from the stylesheets the app ships.
import { describe, expect, it } from 'vitest'
import { render } from '@testing-library/react'
import { join } from 'node:path'
import { read, uiSource } from '../rules/scan'
import { Moment } from '.'
import { focusForm } from './slice'

const css = (file: string) => read(join(uiSource, file)).replace(/\/\*[\s\S]*?\*\//g, '')
const rules = (file: string) => [...css(file).matchAll(/([^{}]+)\{([^{}]*)\}/g)].map(([, selector, body]) => ({ selector: selector.trim(), body }))

describe('立体的主角四周不画框', () => {
  it('a figure gets the focus form "figure", however tall it is', () => {
    const figure = document.createElement('div')
    figure.setAttribute('data-pad-figure', '')
    Object.defineProperty(figure, 'offsetHeight', { value: 420 })
    expect(focusForm(figure)).toBe('figure')
    const card = document.createElement('div')
    Object.defineProperty(card, 'offsetHeight', { value: 420 })
    expect(focusForm(card)).toBe('frame')
  })

  it('no focus rule draws on a figure: every rule that paints a focused control leaves "figure" out', () => {
    for (const file of ['blocks/blocks.css', 'blocks/refit.css']) {
      const lone = css(file).match(/:not\(\[data-pad-focus="frame"\]\)/g) ?? []
      expect(lone, `${file}：画焦点的规则要写 :not([data-pad-focus="frame"], [data-pad-focus="figure"])`).toEqual([])
      const drawn = rules(file).filter(({ selector }) => /data-pad-focus="figure"/.test(selector) && !/:not\([^)]*data-pad-focus="figure"/.test(selector))
      expect(drawn.map(({ selector }) => selector), `${file}：figure 的焦点在模型自己身上，不描边、不垫片`).toEqual([])
    }
  })

  it('the controller scene is a figure', () => {
    expect(read(join(uiSource, 'components/DualSenseScene.tsx'))).toMatch(/className="controller-semantic-controls"[\s\S]{0,200}data-pad-figure=""/)
  })
})

describe('板上的 inline 时刻不垫底', () => {
  const plateless = rules('blocks/moment.css').find(({ selector, body }) => /data-surface="slab"/.test(selector) && /background:\s*none/.test(body))
  it('moment.css takes the plate away on a surface', () => {
    expect(plateless, 'moment.css：板、底栏、抽屉上的 inline 时刻 background: none').toBeDefined()
  })
  it.each(['slab', 'bar', 'drawer'])('an inline moment on the %s matches it', surface => {
    const view = render(<div data-surface={surface}><Moment inline label="选一条" title="选一条" sentence="在左侧选一条。" /></div>)
    expect(view.container.querySelector('.b-moment')!.matches(plateless!.selector)).toBe(true)
  })
  it('keeps its plate on the ground and in a sheet', () => {
    const ground = render(<Moment inline label="空" title="空" />)
    expect(ground.container.querySelector('.b-moment')!.matches(plateless!.selector)).toBe(false)
    ground.unmount()
    const sheet = render(<div data-surface="slab"><div data-surface="sheet"><Moment inline label="空" title="空" /></div></div>)
    expect(sheet.container.querySelector('.b-moment')!.matches(plateless!.selector)).toBe(false)
  })
})
