import { StrictMode, useEffect, useRef, useState } from 'react'
import { createRoot } from 'react-dom/client'
import { Droplets, type DropletCell } from '../wheel/Droplets'
import { pickSlot, wheelSlots, type WheelSlot } from '../core/wheel'

// TSK-WHEEL design step 1: try the droplets with the mouse. Press and hold = both triggers pulled, the mouse's offset
// from where you pressed = the right stick, let go = run the picked droplet. Only a demo; the real rules live in the app.
type Cell = DropletCell & { folder?: Partial<Record<WheelSlot, DropletCell>> }
const top: Partial<Record<WheelSlot, Cell>> = {
  up: { symbol: 'rocket', name: '打开 GitHub 页面' },
  upRight: { symbol: 'clipboard-paste', name: '粘贴' },
  downRight: { symbol: 'camera', name: '截取选区' },
  down: { symbol: 'mic', name: '随手记录音' },
  downLeft: { symbol: 'folder', name: '常用文本', folder: { up: { symbol: 'hand', name: '你好，我晚点回复' }, upRight: { symbol: 'circle-check', name: '收到' }, downLeft: { symbol: 'heart', name: '谢谢' } } },
}
const reach = 90

function Lab() {
  const [origin, setOrigin] = useState<{ x: number; y: number } | null>(null)
  const [stick, setStick] = useState({ x: 0, y: 0 })
  const [selected, setSelected] = useState<WheelSlot | null>(null)
  const [folder, setFolder] = useState<WheelSlot | null>(null)
  const [fired, setFired] = useState(0)
  const [open, setOpen] = useState(false)
  const [log, setLog] = useState<string[]>([])
  const dwell = useRef<{ since: number; what: string } | null>(null)
  const cells = folder ? top[folder]!.folder! : top
  const filled = new Set(wheelSlots.filter(slot => cells[slot]))

  useEffect(() => {
    if (!open) return
    const timer = setInterval(() => {
      const now = performance.now(), length = Math.hypot(stick.x, stick.y)
      const what = selected && !folder && top[selected]?.folder ? `enter:${selected}` : folder && length < 0.3 ? 'back' : ''
      if (!what) { dwell.current = null; return }
      if (dwell.current?.what !== what) { dwell.current = { since: now, what }; return }
      if (now - dwell.current.since < (what === 'back' ? 200 : 300)) return
      dwell.current = null; setSelected(null)
      setFolder(what === 'back' ? null : selected)
    }, 30)
    return () => clearInterval(timer)
  }, [open, stick, selected, folder])

  const move = (event: React.PointerEvent) => {
    if (!origin) return
    const next = { x: Math.max(-1, Math.min(1, (event.clientX - origin.x) / reach)), y: Math.max(-1, Math.min(1, -(event.clientY - origin.y) / reach)) }
    const length = Math.hypot(next.x, next.y)
    if (length > 1) { next.x /= length; next.y /= length }
    setStick(next); setSelected(previous => pickSlot(next, previous, filled))
  }
  const release = () => {
    if (!open) return
    const cell = selected ? cells[selected] : null
    const run = cell && !('folder' in cell && cell.folder)
    setLog(previous => [run ? `执行：${cell!.name}` : '取消', ...previous].slice(0, 6))
    if (run) setFired(n => n + 1)
    setTimeout(() => { setOpen(false); setOrigin(o => o) }, run ? 160 : 0)
  }

  return <div className="lab" onPointerDown={event => {
    (event.target as Element).setPointerCapture?.(event.pointerId)
    setOrigin({ x: event.clientX, y: event.clientY }); setStick({ x: 0, y: 0 }); setSelected(null); setFolder(null); setOpen(true)
  }} onPointerMove={move} onPointerUp={release}>
    <p className="hint">按住鼠标 = 两个扳机拉满；拖动 = 右摇杆；松开 = 执行。左下 📁 是文件夹，停 0.3 秒展开，在里面回中 0.2 秒退回。</p>
    <ol className="log">{log.map((line, n) => <li key={n}>{line}</li>)}</ol>
    {origin && <div className="wheel" style={{ left: origin.x - 150, top: origin.y - 150 }}>
      <Droplets cells={cells} center={folder ? top[folder] : null} stick={stick} selected={selected} open={open} fired={fired} level={folder ?? ''} />
    </div>}
  </div>
}

const style = document.createElement('style')
style.textContent = `
  html, body, #root { margin: 0; height: 100%; }
  .lab { height: 100%; position: relative; overflow: hidden; touch-action: none; cursor: crosshair;
    background: radial-gradient(circle at 30% 20%, #3a4a6b, #141a2a 70%); font: 14px -apple-system, "PingFang SC", sans-serif; color: #e8ecf6; }
  .hint { position: absolute; left: 16px; right: 16px; top: 12px; margin: 0; opacity: 0.8; }
  .log { position: absolute; left: 16px; bottom: 12px; margin: 0; padding-left: 18px; opacity: 0.75; }
  .wheel { position: absolute; width: 300px; height: 300px; }
`
document.head.append(style)
createRoot(document.getElementById('root')!).render(<StrictMode><Lab /></StrictMode>)
