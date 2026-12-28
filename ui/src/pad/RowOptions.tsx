// 规范 4.2：Options = 当前焦点所在这一行的更多操作，用现有下拉菜单样式。
// 放在列表行（带 data-pad-options 的元素）里面；引擎在这一行上发 `padoptions`，这里打开菜单。
// 鼠标照旧用行尾按钮，菜单里的操作和行尾按钮做的是同一件事。
import { useEffect, useLayoutEffect, useRef, useState, type ReactNode } from 'react'
import { DropdownMenu, DropdownMenuContent, DropdownMenuItem, DropdownMenuTrigger } from '../components/ui/dropdown-menu'
import { t } from '../i18n'

export interface RowOption { label: string; icon?: ReactNode; onSelect: () => void; disabled?: boolean }
export interface RowOptionsPoint { x: number; y: number }

export function RowOptions({ label, items, returnFocus, anchorPoint }: { label: string; items: RowOption[]; returnFocus?: () => HTMLElement | null; anchorPoint?: () => RowOptionsPoint | null }) {
  const anchor = useRef<HTMLSpanElement>(null)
  const back = useRef<HTMLElement | null>(null)
  const content = useRef<HTMLDivElement>(null)
  const [open, setOpen] = useState(false)
  const [point, setPoint] = useState<RowOptionsPoint | null>(null)
  const restore = useRef(returnFocus); restore.current = returnFocus
  // Keep the existing Radix menu / collision handling; only move its anchor for contextual track operations.
  useLayoutEffect(() => {
    if (!open || !anchorPoint) { setPoint(null); return }
    const follow = () => {
      const next = anchorPoint()
      setPoint(previous => previous?.x === next?.x && previous?.y === next?.y ? previous : next)
    }
    follow()
    window.addEventListener('scroll', follow, true)
    window.addEventListener('resize', follow)
    return () => { window.removeEventListener('scroll', follow, true); window.removeEventListener('resize', follow) }
  }, [open, anchorPoint])
  const usable = items.some(item => !item.disabled)   // nothing to choose: no menu (Options says no)
  useEffect(() => {
    const row = anchor.current?.closest<HTMLElement>('[data-pad-options]')
    if (!row) return
    const show = (event: Event) => {
      if (!usable) return
      event.preventDefault()
      back.current = document.activeElement instanceof HTMLElement ? document.activeElement : null
      setOpen(true)
    }
    row.addEventListener('padoptions', show)
    return () => row.removeEventListener('padoptions', show)
  }, [usable])
  // 打开后焦点落在第一项上，方向键直接在项之间走。
  useEffect(() => {
    if (!open) return
    const frame = requestAnimationFrame(() => content.current?.querySelector<HTMLElement>('[role="menuitem"]:not([data-disabled])')?.focus())
    return () => cancelAnimationFrame(frame)
  }, [open])
  return <DropdownMenu open={open} onOpenChange={setOpen} modal={false}>
    <DropdownMenuTrigger asChild><span ref={anchor} aria-hidden="true" tabIndex={-1} data-pad-skip="" className="row-options-anchor pointer-events-none absolute right-4 top-3 h-px w-px"
      style={point ? { position: 'fixed', left: point.x, top: point.y, right: 'auto', width: 1, height: 1 } : undefined} /></DropdownMenuTrigger>
    <DropdownMenuContent ref={content} align={anchorPoint ? 'start' : 'end'} side={anchorPoint ? 'right' : 'bottom'}
      collisionPadding={anchorPoint ? 12 : undefined} updatePositionStrategy={anchorPoint ? 'always' : undefined} aria-labelledby={undefined} aria-label={t('pad.options.label', { label })}
      onCloseAutoFocus={event => {
        event.preventDefault()
        // 选的那一项要是开了弹窗（删除确认），焦点留在弹窗里；弹窗关了引擎再还回这一行（5.4）。
        requestAnimationFrame(() => {
          // A dialog around the row (an editing drawer, TASTE-502) is not one the item opened.
          // Opened by a button outside the row (「播放头操作」): back to that button.
          const outside = back.current && !anchor.current?.closest('[data-pad-options]')?.contains(back.current)
          const target = (outside ? null : restore.current?.()) ?? back.current
          if ([...document.querySelectorAll('dialog[open], [role="dialog"][aria-modal="true"]')].some(dialog => !target || !dialog.contains(target))) return
          if (target?.isConnected) target.focus({ preventScroll: true })
        })
      }}>
      {items.map(item => <DropdownMenuItem key={item.label} disabled={item.disabled} onSelect={item.onSelect}>{item.icon}{item.label}</DropdownMenuItem>)}
    </DropdownMenuContent>
  </DropdownMenu>
}
