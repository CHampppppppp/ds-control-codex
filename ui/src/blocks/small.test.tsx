// TASTE-214: the small parts on the new scale. Delete is 警, and stays recognisable where 警 is 光 or the slab.
import { describe, expect, it } from 'vitest'
import { render, screen } from '@testing-library/react'
import { join } from 'node:path'
import { t } from '../i18n'
import { read, uiSource } from '../rules/scan'
import { alertNear, applyTheme, presetById, presets } from '../theme'
import { DeleteButton, OpenRow, Rows, Tally } from '.'

const css = (file: string) => read(join(uiSource, file)).replace(/\/\*[\s\S]*?\*\//g, '')

describe('小零件 (TASTE-214)', () => {
  it('draws delete in 警, never the old red', () => {
    const blocks = css('blocks/blocks.css')
    expect(blocks).toMatch(/\.b-icon\[data-tone="danger"\], \.b-delete-icon \{ color: var\(--alert-text\); \}/)
    expect(css('styles.css')).toMatch(/svg\[class\*="lucide-trash"\] \{ color: var\(--alert-text\); \}/)
    // Only the moment-style warnings (TASTE-208) still use the old red.
    const old = blocks.split('\n').filter(line => line.includes('--failure') && !/b-confirm/.test(line))
    expect(old).toEqual([])
    render(<DeleteButton of="喝水" />)
    expect(screen.getByRole('button', { name: `${t('action.delete.action')} 喝水` }).dataset.tone).toBe('danger')
  })

  it('never cuts an option row\'s name or value: it goes on to a second line and the row grows (UI-0.6.1)', () => {
    const rules = css('blocks/blocks.css').split('}').filter(rule => /^\s*(\.b-opt \{|[^{]*\.b-opt-(name|text)\b[^{]*\{)/.test(rule))
    expect(rules.join('}')).toMatch(/\.b-opt-name, \.b-opt-value \.b-opt-text \{[^}]*white-space: normal; overflow-wrap: anywhere;/)
    expect(rules.filter(rule => /text-overflow|overflow: hidden|white-space: nowrap[^}]*\.b-opt-|[ {;]height: var/.test(rule))).toEqual([])
  })

  it('outlines the bin in 墨 where 警 is close to 光 or the slab (混凝土), and only there', () => {
    expect(presets.filter(preset => alertNear(preset.theme)).map(preset => preset.id)).toEqual(['concrete'])
    const sky = presetById('clearSky')!.theme
    expect(alertNear({ ...sky, colors: { ...sky.colors, alert: sky.colors.slab } })).toBe(true)   // 警 = 板 too
    const root = document.createElement('div')
    applyTheme(presetById('concrete')!.theme, root); expect(root.dataset.alert).toBe('near')
    applyTheme(sky, root); expect(root.dataset.alert).toBe('apart')
    // R3-02: near or apart is the nearest theme scope's, as a switch variable (theme/scope.css).
    expect(css('theme/scope.css')).toMatch(/\[data-alert="near"\] \{ --in-near: initial; --out-near: ; \}/)
    expect(css('blocks/blocks.css')).toMatch(/\.ui-button--destructive:not\(\[data-pad-focus\]\)::before \{ background: var\(--in-near, var\(--ink\)\) var\(--out-near, var\(--alert\)\); \}/)
    expect(css('blocks/blocks.css')).toMatch(/:is\(\.b-icon\[data-tone="danger"\] > svg, \.b-delete-icon, \.b-opt\[data-tone="danger"\] svg\) \{\s*filter: var\(--in-near, drop-shadow\(1px 0 0 var\(--ink\)\)/)
  })

  it('makes every button at least 42px high, flat and square, only the primary cut (SHAPE-03)', () => {
    const styles = css('styles.css'), blocks = css('blocks/blocks.css')
    const button = styles.match(/\.ui-button \{([^}]*)\}/)![1]
    expect(button).toMatch(/height: var\(--spacing-callout\)/)
    expect(button).toMatch(/border-radius: 0/)
    expect(styles).not.toMatch(/\.ui-button[^{]*:hover/)   // the mouse puts the focus mark on instead (TASTE-203)
    // Only the primary's fill is cut (SHAPE-03); the focus takes its place in that outline (SHAPE-05), a round one is not cut.
    expect(blocks).toMatch(/\.ui-button--default:not\(\[data-round\]\)::before \{\s*clip-path/)
    expect(blocks).not.toMatch(/\.(ui-button|b-icon)::before[^{]*\{\s*clip-path/)
    expect(blocks).toMatch(/\.ui-button--destructive:not\(\[data-pad-focus\]\)::before \{ background: var\(--alert\); \}/)
  })

  it('has a delete row: its name in 警 and the bin in place of ›', () => {
    render(<Rows><OpenRow title="删除这个闹钟" tone="danger" onOpen={() => undefined} /></Rows>)
    const row = screen.getByRole('button', { name: '删除这个闹钟' })
    expect(row.dataset.tone).toBe('danger')
    expect(row.querySelector('.b-delete-icon')).not.toBeNull(); expect(row.querySelector('.b-opt-go')).toBeNull()
  })

  it('Tally: a bar a value, as tall as its share of the most; each read out with its count; its own colour when given', () => {
    render(<Tally label="点数" color="#7f5af0" columns={[{ label: '1', count: 2 }, { label: '2', count: 8 }, { label: '3', count: 0 }]} />)
    const list = screen.getByRole('list', { name: '点数' })
    expect(list.style.getPropertyValue('--b-tally')).toBe('#7f5af0')
    const items = screen.getAllByRole('listitem')
    expect(items.map(item => item.getAttribute('aria-label'))).toEqual(['1', '2', '3'].map((label, i) => t('tally.item.label', { label, count: [2, 8, 0][i] })))
    expect(items.map(item => item.querySelector('i')!.style.height)).toEqual(['25%', '100%', '0%'])
  })
})

describe('OpenRow label（ST-02 请求）', () => {
  it('reads the title by default, opening or not', () => {
    render(<Rows><OpenRow title="主装备栏" onOpen={() => undefined} /><OpenRow title="只说一句" value="在" /></Rows>)
    expect(screen.getByRole('button', { name: '主装备栏' })).toBeTruthy()
    expect(document.querySelector('[aria-label="只说一句"]')).toBeTruthy()
  })
  it('reads the label instead when one is given, and still shows the title', () => {
    render(<Rows><OpenRow title="右上" label="右上：文件夹，3 个" onOpen={() => undefined} /><OpenRow title="静态" label="静态：在" /></Rows>)
    expect(screen.getByRole('button', { name: '右上：文件夹，3 个' }).textContent).toContain('右上')
    expect(screen.queryByRole('button', { name: '右上' })).toBeNull()
    expect(document.querySelector('[aria-label="静态：在"]')).toBeTruthy()
  })
})
