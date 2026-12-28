// 第 2 / 4 轮样稿入口：现有 App（演示数据）+ 手柄焦点层 + 减负外观切换。不改 App 的任何文件。
import { StrictMode, useEffect, useState } from 'react'
import { createRoot } from 'react-dom/client'
import { App } from '../../App'
import { nativeBridge } from '../../bridge'
import { TooltipProvider } from '../../components/ui/tooltip'
import { previewClient } from '../bridge'
import { PadLayer } from './padLayer'
import '../../styles.css'
import '../preview.css'
import './live.css'
import './declutter.css'

nativeBridge.setActivity(true, 1)

const looks = [['', '现在'], ['a', 'A 轻减'], ['b', 'B 更少']] as const
function LookSwitch() {
  const [look, setLook] = useState(() => { try { return localStorage.getItem('padui-look') ?? 'b' } catch { return 'b' } })
  useEffect(() => {
    if (look) document.documentElement.dataset.look = look; else delete document.documentElement.dataset.look
    try { localStorage.setItem('padui-look', look) } catch { /* 无痕窗口里存不了，不影响 */ }
  }, [look])
  return <span className="look-switch" data-pad-skip>{looks.map(([value, label]) =>
    <button key={value} type="button" aria-pressed={look === value} onClick={() => setLook(value)}>{label}</button>)}</span>
}
createRoot(document.getElementById('root')!).render(<StrictMode><TooltipProvider>
  <div className="preview-banner"><span>样稿 · 现有界面 + 手柄焦点层 · 演示数据，改动不会写进 Mac 应用<LookSwitch /></span>
    <span>方向键 = 十字键 · 回车 = ✕ · Esc = ○ · T = △ · O = Options · Q / E = L1 / R1 · C = R2 · H = PS · 动一下鼠标回到鼠标模式</span></div>
  <App client={previewClient} />
  <PadLayer />
</TooltipProvider></StrictMode>)
