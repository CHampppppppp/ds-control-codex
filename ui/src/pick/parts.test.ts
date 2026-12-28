import { afterEach, describe, expect, it } from 'vitest'
import { Part, type Contents } from './parts'
import { Sheets } from './sheets'
import { below, softEdge } from './softEdge'
import { shorten } from './shorten'

const sheet = () => { const element = document.createElement('div'); document.body.append(element); return element }
afterEach(() => document.body.replaceChildren())

describe('the parts of the Agent’s marks', () => {
  it('keep the glow beating while only the place or the brightness changes', () => {
    const at = sheet(), ring = new Part('ring', at), glow: Contents['ring']['glow'] = { rim: 2, rimAlpha: 1, radius: 9, opacity: 0.35, gain: 1, pulse: { cycle: 1, keyTimes: [0, 1], radii: [9, 20], opacities: [0.3, 1], lift: [0, 1] } }
    ring.show({ box: [60, 60, 90, 30], color: '#4b6bfb', glow })
    const beat = at.querySelector('[data-beat]')
    expect(beat).not.toBeNull()
    ring.show({ box: [80, 60, 40, 30], color: '#4b6bfb', glow: { ...glow, gain: 0.5 } })
    expect(at.querySelector('[data-beat]')).toBe(beat)
    ring.show({ box: [80, 60, 40, 30], color: '#ff0000', glow })
    expect(at.querySelector('[data-beat]')).not.toBe(beat)
  })
  it('are empty after null, and say their size only when words decide it', () => {
    const at = sheet(), banner = new Part('banner', at)
    expect(banner.show({ margin: 60, text: 'a <b>' })).toHaveLength(2)
    expect(at.textContent).toBe('a <b>')
    expect(banner.show(null)).toBeNull()
    expect(at.childElementCount).toBe(0)
    expect(new Part('marks', sheet()).show({ color: '#4b6bfb', dots: [[1, 2]], candidates: [] })).toBeNull()
  })
  it('lie as sheets on the screens they reach, one over the other in their order', () => {
    const roots = [sheet(), sheet()], sheets = new Sheets(['ring', 'banner'])
    roots.forEach((root, screen) => sheets.over(screen, root))
    expect(sheets.show('banner', { margin: 60, text: 'b' })).toHaveLength(2)
    expect((roots[0].firstElementChild as HTMLElement).style.visibility).toBe('hidden')
    sheets.put({ banner: [[1, 10, 20, 100, 40]] })
    expect(roots.map(root => root.textContent)).toEqual(['', 'b'])
    sheets.put({ banner: [[0, 990, 20, 100, 40], [1, -10, 20, 100, 40]] })
    sheets.show('banner', { margin: 60, text: 'c' })
    expect(roots.map(root => root.textContent)).toEqual(['c', 'c'])
    expect(sheets.screens('banner')).toEqual([1, 0])
    expect((roots[0].firstElementChild as HTMLElement).style.zIndex).toBe('1')
    sheets.show('banner', null)
    expect(roots.map(root => root.childElementCount)).toEqual([0, 0])
  })
  it('draw the glow round a screen small, its rim in four strips that do not lie on one another', () => {
    expect([0, 1, -1, 2].map(x => Number(below(x).toFixed(4)))).toEqual([0.5, 0.8413, 0.1587, 0.9772])
    const pieces = softEdge(document, { size: [1463, 914], blur: 40, color: '#4b6bfb', strength: 1, rim: 3, edge: '#ffffff', edgeAlpha: 1 }) as HTMLCanvasElement[]
    const of = (canvas: HTMLElement) => ['width', 'height'].map(side => parseFloat(canvas.style.getPropertyValue(side)))
    expect(pieces.map(of).reduce((sum, [width, height]) => sum + width * height, 0)).toBe(1463 * 914)
    expect(pieces.reduce((sum, canvas) => sum + canvas.width * canvas.height, 0)).toBeLessThan(1463 * 914 / 50)
  })
  it('shorten from the middle, with one “…”', () => {
    expect(shorten('点「保存」这个按钮的后面', 'middle', text => text.length <= 7)).toBe('点「保…的后面')
    expect(shorten('abc…xyz', 'middle', text => text.length <= 5)).toBe('ab…yz')
    expect(shorten('abcdef', 'end', text => text.length <= 4)).toBe('abc…')
  })
})
