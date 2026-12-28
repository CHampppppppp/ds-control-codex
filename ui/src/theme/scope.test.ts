// R3-02: theme scopes. A theme can be worn by any element; the CSS reads texture and 警-near-光 as variables of the
// nearest scope, never from a mark on an ancestor; the lookup tells a check which scope an element is in.
import { readFileSync, readdirSync, statSync } from 'node:fs'
import { join } from 'node:path'
import { afterEach, describe, expect, it } from 'vitest'
import { applyTheme, colorKeys, degradeReasons, derive, presetById, resetDegrade, setCurrentTheme, setDegrade, themeScopeOf, themeVariables, wearTheme } from '.'

const theme = (id: string) => presetById(id)!.theme
const src = join(__dirname, '..')

afterEach(() => { resetDegrade(); document.body.replaceChildren(); setCurrentTheme(theme('clearSky'), 'clearSky') })

describe('a theme on an element', () => {
  it('puts every variable and mark of the theme on the element, and nothing on the root', () => {
    applyTheme(theme('clearSky'))
    const root = document.documentElement, before = root.getAttribute('style')
    const area = document.body.appendChild(document.createElement('div'))
    const off = wearTheme(area, theme('grid'))
    for (const [name, value] of Object.entries(themeVariables(theme('grid')))) expect(area.style.getPropertyValue(name), name).toBe(value)
    expect(area.dataset).toMatchObject({ themeScope: '', themeTex: 'glow', tex: 'glow', tone: 'dark', alert: 'apart' })
    expect(root.getAttribute('style')).toBe(before)
    expect(root.dataset.tex).toBe('flat')
    off()
    expect(area.getAttribute('style') ?? '').toBe('')
    expect(area.dataset.themeScope).toBeUndefined()
  })

  it('follows the degrade reasons in the scope, and taking it off stops that', () => {
    const area = document.body.appendChild(document.createElement('div'))
    const off = wearTheme(area, theme('fogCoast'))
    setDegrade('lowPower', true)
    expect(area.dataset).toMatchObject({ themeTex: 'holo', tex: 'flat', degrade: 'lowPower' })
    setDegrade('lowPower', false)
    expect(area.dataset.tex).toBe('holo')
    off()
    setDegrade('lowPower', true)
    expect(area.dataset.tex).toBeUndefined()
  })

  it('does not clear the window\'s over-budget when a scope wears another texture', () => {
    applyTheme(theme('grid'))
    setDegrade('overBudget', true)
    const area = document.body.appendChild(document.createElement('div'))
    wearTheme(area, theme('fogCoast'))
    wearTheme(area, theme('clearSky'))
    expect(degradeReasons()).toContain('overBudget')
  })
})

describe('themeScopeOf', () => {
  it('answers the nearest scope, its theme and its derived colours', () => {
    applyTheme(theme('clearSky'))
    const outer = document.body.appendChild(document.createElement('div'))
    const inner = outer.appendChild(document.createElement('div'))
    const leaf = inner.appendChild(document.createElement('span'))
    wearTheme(outer, theme('acidRain'))
    wearTheme(inner, theme('grid'))
    const scope = themeScopeOf(leaf)
    expect(scope.element).toBe(inner)
    expect(scope.theme).toEqual(theme('grid'))
    expect(scope.tex).toBe('glow')
    expect(scope.colors.slab).toBe(derive(theme('grid')).slab)
    expect(Object.keys(scope.colors)).toEqual([...colorKeys])
    expect(scope.variables['--on-slab']).toBe(derive(theme('grid')).onSlab)
    expect(themeScopeOf(outer).theme).toEqual(theme('acidRain'))
  })

  it('answers the window\'s root, with the current theme, outside any scope', () => {
    setCurrentTheme(theme('concrete'), 'concrete')
    const loose = document.body.appendChild(document.createElement('p'))
    delete document.documentElement.dataset.themeScope
    expect(themeScopeOf(loose).element).toBe(document.documentElement)
    applyTheme(theme('redLine'))
    expect(themeScopeOf(loose).theme).toEqual(theme('redLine'))
  })
})

/** Every stylesheet of the interface (not the preview pages, which have their own stages). */
function stylesheets(dir = src): string[] {
  return readdirSync(dir).flatMap(name => {
    const path = join(dir, name)
    if (statSync(path).isDirectory()) return name === 'preview' || name === 'node_modules' ? [] : stylesheets(path)
    return name.endsWith('.css') ? [path] : []
  })
}

describe('texture and 警-near-光 in the CSS', () => {
  it('are read from the nearest scope, never from a mark on an ancestor', () => {
    // `[data-tex="glow"] .x` would match inside any scope under a glow one. The one exception, the glow that replaces an
    // element's own shadow (blocks/refit.css), carries a :where() that leaves out a non-glow scope inside a glow one (three levels).
    const leaks: string[] = []
    for (const file of stylesheets()) {
      // Comments out, newlines kept, so a comment over several lines is not read as a rule.
      readFileSync(file, 'utf8').replace(/\/\*[\s\S]*?\*\//g, comment => comment.replace(/[^\n]/g, '')).split('\n').forEach((line, index) => {
        const rule = line
        if (/\[data-(?:tex|alert)=[^\]]*\]\)?\s+[^{\s,]|\[data-tone="(?:light|dark)"\]\)?\s+[^{\s,]/.test(rule) &&!line.includes(':not(:where([data-tex="glow"] [data-theme-scope]:not([data-tex="glow"]) *):not(:where('))
          leaks.push(`${file.slice(src.length + 1)}:${index + 1}  ${line.trim()}`)
      })
    }
    expect(leaks).toEqual([])
  })
})
