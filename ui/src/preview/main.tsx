import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import { App } from '../App'
import { nativeBridge } from '../bridge'
import { TooltipProvider } from '../components/ui/tooltip'
import { previewClient } from './bridge'
import { connectHostHello } from '../core/hostHello'
import { presets, setCurrentTheme, setDegrade, subscribeTheme } from '../theme'
import '../styles.css'
import '../pad/theme.css'
import './preview.css'
import { applyTheme, defaultPreset } from '../theme'
import type { SmallWindow } from './windows'

// TASTE-102: the theme lives on the root. Until TASTE-105 stores a choice, it is the default preset.
applyTheme(defaultPreset.theme)
// As in the app (main.tsx): the root follows the current theme (FIX-1207: 工坊 › 主题 wears the one being edited).
subscribeTheme(theme => applyTheme(theme))

// The 3D scene observes the native lifecycle directly; activate only its local rendering.
nativeBridge.setActivity(true, 1)
// TASTE-303/306: `#theme=<preset id>` puts the page and its 3D views in another theme (switching it from the UI is TASTE-105).
// TASTE-308: `&degrade=1` draws the page and its 3D views as they fall back (as in Low Power Mode), for the before/after shots.
// R3-01: `&lean=-20` wears the theme at another angle (the edge check runs each page at −20°, 0°, +20°).
const themeFromHash = (): void => {
  const query = new URLSearchParams(location.hash.slice(1))
  setDegrade('lowPower', query.get('degrade') === '1')
  const preset = presets.find(p => p.id === query.get('theme'))
  const angle = query.get('lean')
  // R3-18: `&paint=slab:e41f28,acid:f5ff3a` repaints a preset's colours, for the before/after samples of a proposed change.
  const paint = Object.fromEntries((query.get('paint') ?? '').split(',').map(pair => pair.split(':')).filter(([role, hex]) => role && /^[0-9a-f]{6}$/i.test(hex ?? '')).map(([role, hex]) => [role, `#${hex}`]))
  // 12-08: `&tex=glow` wears a preset in another texture (flat / holo / glow), for the 7 × 3 sweep.
  const tex = query.get('tex')
  if (!preset && angle === null) return
  const base = (preset ?? defaultPreset).theme
  const theme = { ...base, colors: { ...base.colors, ...paint }, ...(angle === null ? {} : { angle: Number(angle) }), ...(tex === 'flat' || tex === 'holo' || tex === 'glow' ? { tex } : {}) } as typeof base
  setCurrentTheme(theme)
  // The page's root variables too, so the 3D views are seen on their own theme's page (in the app: TASTE-105).
  applyTheme(theme)
}
themeFromHash()
window.addEventListener('hashchange', themeFromHash)
// XP-117: the handshake, answered by the preview's stub (`#host=win` for the Windows key caps).
connectHostHello(previewClient)
// R3-01: `?check=1` is the page the checks run on (ui/scripts/checks.mjs): no banner, so the page is the window's size,
// and the checks hung on `window.__dsChecks`. Loaded only then; the preview is not in the app's package.
const query = new URLSearchParams(location.search), checking = query.get('check') === '1'
// UI-0.6.1: `?window=aida` is one of the app's small windows instead of the main one (windows.tsx).
const small = query.get('window') as SmallWindow | null, host = window as unknown as { __dsControl?: { receive(message: unknown): void } }
if (small) host.__dsControl = { receive: () => undefined }
if (checking) void import('../rules/checks/collect').then(checks => { Object.assign(window, { __dsChecks: { ...checks, receive: (message: unknown) => small ? host.__dsControl!.receive(message) : previewClient.receive(message),
  /** The 3D views stop drawing (as when the window is hidden): the controller walk looks at the focus, not at them. */
  still: () => nativeBridge.setActivity(false, 2) } }) })
function PreviewShell() {
  return <>
    {!checking && <div className="preview-banner"><span>前端预览 · 演示数据；更改只在当前页面生效，不会修改 Mac 应用配置</span></div>}
    <App client={previewClient} />
  </>
}
const root = createRoot(document.getElementById('root')!)
if (small) void import('./windows').then(({ Window }) => root.render(<StrictMode><Window name={small} /></StrictMode>))
else root.render(<StrictMode><TooltipProvider>
  <PreviewShell />
</TooltipProvider></StrictMode>)
