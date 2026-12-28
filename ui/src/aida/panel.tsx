import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import { nativeBridge } from '../bridge'
import { post } from '../core/panelChannel'
import { receiveNativeTheme } from '../theme'
import { Chat } from './Chat'
import '../styles.css'
import '../pad/theme.css'
import '../memo/panel.css'   // the theme's colours under the names the shared blocks still read
import './aida.css'

// The main window tells its page when it is on screen, and the 3D scene waits for that word. This window has no such
// message (only `document.hidden`, which the scene follows by itself), so without this the flat first picture stays for good.
nativeBridge.setActivity(true, 1)
// The window sends the controller's keys to `__dsControl.receive`, as the main window does; the controller layer goes around it.
const page = window as unknown as { __dsControl?: { receive(message: unknown): void } }
page.__dsControl ??= { receive: () => undefined }
receiveNativeTheme()
createRoot(document.getElementById('root')!).render(<StrictMode><Chat post={post} /></StrictMode>)
