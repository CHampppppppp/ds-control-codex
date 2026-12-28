// TASTE-201: the block showcase (积木陈列页). Preview only: `npm run dev`, then /src/preview/showcase/index.html.
// The bar on top switches the theme and drags the angle; the address can carry it: #<preset>/<angle>/<shape>/<texture>,
// e.g. #grid/-20/trap/glow. The keyboard walks it like the controller does (arrows, Return, Esc; see pad/engine.ts).
import { StrictMode, useEffect, useState, type ReactNode } from 'react'
import { createRoot } from 'react-dom/client'
import * as B from '../../blocks'
import { PadProvider } from '../../pad/PadLayer'
import { previewClient } from '../bridge'
import { applyTheme, currentTheme, presetById, presets, setCurrentTheme, subscribeTheme, textures, type Texture, type Theme } from '../../theme'
import { tables } from '../../i18n'
import { catalogue, type Entry } from './catalogue'
import { showcaseExtras } from './extras'
import '../../styles.css'
import '../../pad/theme.css'
import './showcase.css'

const textureNames: Record<Texture, string> = { flat: '平涂', holo: '全息', glow: '辉光' }
const roles = [['paper', 'ink', '底色'], ['ink', 'paper', '文字'], ['slab', 'on-plate', '板面'], ['acid', 'on-acid', '亮色'], ['alert', 'on-alert', '警示'], ['bar', 'on-bar', '底栏']] as const

/** #<preset>/<angle>/<shape>/<texture>/<光 as rrggbb>: any part may be left out. */
function fromAddress(): { preset: string; theme: Theme } | null {
  const [id, angle, shape, tex, acid] = decodeURIComponent(location.hash.slice(1)).split('/')
  const preset = presetById(id)
  if (!preset) return null
  const theme: Theme = structuredClone(preset.theme) as Theme
  if (angle !== undefined && angle !== '') theme.angle = Number(angle)
  if (textures.includes(tex as Texture)) theme.tex = tex as Texture
  if (acid && /^[0-9a-f]{6}$/i.test(acid)) theme.colors.acid = `#${acid}`
  return { preset: preset.id, theme }
}

function useTheme(): Theme {
  const [theme, setTheme] = useState(currentTheme)
  useEffect(() => subscribeTheme(setTheme), [])
  useEffect(() => applyTheme(theme), [theme])
  return theme
}

function ThemeBar({ theme, preset, onPreset }: { theme: Theme; preset: string; onPreset: (id: string) => void }) {
  const change = (patch: Partial<Theme>) => setCurrentTheme({ ...theme, ...patch })
  return <header className="sc-bar" data-pad-skip>
    <B.Inline label="主题">
      <B.Select label="主题" value={preset} onValueChange={onPreset}>
        {presets.map(p => <option key={p.id} value={p.id}>{tables['zh-Hans'][p.name]}</option>)}
      </B.Select>
      <B.Slider label="斜度" value={theme.angle} min={-20} max={20} live onCommit={angle => change({ angle })} format={v => v === 0 ? '竖直' : `${v > 0 ? '右' : '左'}倾 ${Math.abs(v)}°`} />
      <B.Segmented label="质感" options={textures.map(value => ({ value, label: textureNames[value] }))} value={theme.tex} onChange={tex => change({ tex })} />
    </B.Inline>
  </header>
}

/** The theme's colours with the text the model puts on each: the part of the showcase that already wears the theme. */
const Palette = () => <div className="sc-palette">
  {roles.map(([fill, text, name]) => <span key={fill} style={{ background: `var(--${fill})`, color: `var(--${text})` }}>{name}</span>)}
</div>

function Cell({ state, children }: { state: string; children: ReactNode }) {
  return <figure className="sc-cell" data-sc-state={state}><figcaption>{state}</figcaption><div>{children}</div></figure>
}

function Section({ entry }: { entry: Entry }) {
  return <section className="sc-entry" data-legacy={entry.legacy || undefined} aria-label={entry.title}>
    <h2>{entry.title}<small>{entry.blocks.join(' · ')}{entry.legacy && ' · 未换装'}</small></h2>
    <div className="sc-states">{entry.states.map(({ state, render }) => <Cell key={state} state={state}>{render()}</Cell>)}</div>
  </section>
}

/** Cells marked 焦点 show the focus without being walked to: the same mark the controller and the mouse put on. */
function useForcedFocus() {
  useEffect(() => {
    const undo = [...document.querySelectorAll('[data-sc-state="焦点"]')].flatMap(cell => {
      const control = cell.querySelector<HTMLElement>('button, input, textarea, [role="switch"], [tabindex]')
      return control ? [B.markFocus(control)] : []
    })
    return () => undo.forEach(fn => fn())
  }, [])
}

// Read before the first render, so the theme hook starts from it.
const wanted = fromAddress()
if (wanted) setCurrentTheme(wanted.theme)
const startPreset = wanted?.preset ?? 'clearSky'

function Showcase() {
  const theme = useTheme()
  const [preset, setPreset] = useState(startPreset)
  useForcedFocus()
  const pick = (id: string) => { setPreset(id); const p = presetById(id); if (p) setCurrentTheme(p.theme) }
  return <PadProvider client={previewClient}>
    <ThemeBar theme={theme} preset={preset} onPreset={pick} />
    <main className="sc-page" data-pad-page="showcase">
      <h1>积木陈列</h1>
      <Palette />
      {showcaseExtras.map(extra => <section key={extra.title} className="sc-entry" aria-label={extra.title}>
        <h2>{extra.title}<small>{extra.blocks.join(' · ')}</small></h2>{extra.render()}
      </section>)}
      {catalogue.map(entry => <Section key={entry.title} entry={entry} />)}
    </main>
  </PadProvider>
}

createRoot(document.getElementById('root')!).render(<StrictMode><Showcase /></StrictMode>)
