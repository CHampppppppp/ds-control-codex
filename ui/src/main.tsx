import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import { App } from './App'
import './styles.css'
import './pad/theme.css'
import { applyTheme, connectNativeTheme, currentTheme, subscribeTheme, watchDegrade } from './theme'
import { nativeBridge } from './bridge'
import { connectHostHello } from './core/hostHello'

// TASTE-102: the theme lives on the root. It starts at the default preset; TASTE-105 switches it to the stored one as
// soon as native's first status arrives (`useDSControl`, theme/stored.ts).
applyTheme(currentTheme())
subscribeTheme(theme => applyTheme(theme))
// TASTE-106: reduced motion, Low Power Mode or flips over budget draw 全息 and 辉光 as 平涂 (root marks, theme/degrade.ts).
watchDegrade()
// TASTE-103: native windows and overlays wear the same theme; the page tells them over the bridge.
connectNativeTheme(nativeBridge)
// XP-117: the first request is `hello`: which system the App runs on, and what it can do (core/hostHello.ts).
connectHostHello(nativeBridge)

// UNIFY: icon buttons carry their own name tip (blocks `IconButton`), so the page no longer needs a tooltip provider.
createRoot(document.getElementById('root')!).render(<StrictMode><App /></StrictMode>)
