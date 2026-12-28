import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import { PanelEditor } from './PanelEditor'
import { post } from '../core/panelChannel'
import '../styles.css'
import '../pad/theme.css'   // 手柄层（焦点框、提示条）用到的 Tailwind 工具类
import './panel.css'
import { receiveNativeTheme } from '../theme'

// PADUI 8.1：面板用 `window.__dsControl.receive(...)` 发手柄事件（和主窗口同样的信封）；先放一个接收口，手柄层会套在它外面。
const page = window as unknown as { __dsControl?: { receive(message: unknown): void } }
page.__dsControl ??= { receive: () => undefined }

// TASTE-103: the theme native code hands over goes on this page's root.
receiveNativeTheme()
createRoot(document.getElementById('root')!).render(<StrictMode><PanelEditor post={post} /></StrictMode>)
