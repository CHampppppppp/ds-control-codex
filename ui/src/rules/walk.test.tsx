// UNIFY · 页面布局检查（docs/ui-rules.md §积木 › 页面布局）：每个页签、每个小分页都用布局积木和页面原型。页签和小分页从页面上的
// 翻页条里取，新加的页自动进来，而且必须登记在 `stagePages`：方向键走得到每个控件（§手柄 第 3 条）由那里走，这里不再走第二遍。
import { prototypes } from '../blocks/prototypes'
import { act, render } from '@testing-library/react'
import { describe, expect, it } from 'vitest'
import { App } from '../App'
import { frame } from '../test/padRig'
import { fixture } from '../test/setup'
import { stagePages } from '../test/stagePages'

describe('页面布局：每一页都用积木，每一页都有人走', () => {
  it('every tab and every section of it', async () => {
    const f = fixture()
    render(<App client={f.client} />)
    await act(async () => f.initial())
    const tabs = [...document.querySelectorAll<HTMLElement>('[data-pad-tabs] [role="tab"]')].map(tab => tab.dataset.tab!)
    expect(tabs.length).toBeGreaterThan(3)
    const unlaid: string[] = [], misprototyped: string[] = [], unwalked: string[] = []
    for (const id of tabs) {
      const tab = document.querySelector<HTMLElement>(`[data-pad-tabs] [role="tab"][data-tab="${id}"]`)!, page = tab.textContent!.trim()
      act(() => tab.click())
      await frame()
      const sections = [...document.querySelectorAll<HTMLElement>('[data-pad-page] [data-pad-sections] [role="tab"]')].map(tab => tab.dataset.tab!)
      for (const [index, section] of (sections.length ? sections : [null]).entries()) {
        const inner = section && document.querySelector<HTMLElement>(`[data-pad-sections] [role="tab"][data-tab="${section}"]`)
        if (inner) { act(() => inner.click()); await frame() }
        const name = `${id}${section ? ` › ${section}` : ''}`, label = inner ? inner.textContent!.trim() : undefined
        // The first section is the one the page opens on: it may be listed by the page's name alone.
        if (!stagePages.some(item => item.page === page && (item.section === label || (index === 0 && !item.section)))) unwalked.push(`${page}${label ? ` › ${label}` : ''}`)
        const shown = document.querySelector<HTMLElement>('[data-pad-page]')!, panel = shown.querySelector<HTMLElement>('[data-pad-section]:not([hidden])') ?? shown
        if (!panel.querySelector('[data-layout="list-detail"], [data-layout="card-grid"], [data-layout="settings"], [data-layout="overview"], [data-layout="scene"], [data-layout="figure-side"], [data-layout="canvas"]')) unlaid.push(name)
        // ST-01: a page prototype is one of the four, and a board stands on a slab that covers the page.
        for (const element of panel.querySelectorAll<HTMLElement>('[data-prototype]'))
          if (!(prototypes as readonly string[]).includes(element.dataset.prototype!) || element.hasAttribute('data-uncovered')) misprototyped.push(`${name}: ${element.dataset.prototype}`)
      }
    }
    expect(unwalked, '这些页没有人用手柄走过：在 test/stagePages.tsx 的 `stagePages` 加一行').toEqual([])
    // 页面布局只有这几种：三个过渡期的布局、总览图、场景页 `SceneLayout`、图 + 侧栏 `FigureSide`（docs/ui-rules.md §积木 › 页面布局）。
    expect(unlaid, '页面布局必须是 ListDetail、CardGrid、SettingsColumn、OverviewFigure、SceneLayout、FigureSide 或 SlabPanel canvas（docs/ui-rules.md §积木 › 页面布局）').toEqual([])
    expect(misprototyped, '页面原型只有整幅展示、纸面阅读、时间表、编辑画布；整幅展示的板铺满页面（useSlab(boardSlab())，docs/ui-rules.md §页面原型）').toEqual([])
    f.client.dispose()
  })
})
