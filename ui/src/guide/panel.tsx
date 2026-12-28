import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import { nativeBridge } from '../bridge'
import { post } from '../core/panelChannel'
import { receiveNativeTheme } from '../theme'
import { Guide } from './Guide'
import '../styles.css'
import '../pad/theme.css'
import '../memo/panel.css'   // the theme's colours under the names the shared blocks still read
import './guide.css'

// As AIDA's window does (aida/panel.tsx): this window does not say when it is on screen, and the 3D scene waits for it.
nativeBridge.setActivity(true, 1)
receiveNativeTheme()
createRoot(document.getElementById('root')!).render(<StrictMode><Guide post={post} /></StrictMode>)
