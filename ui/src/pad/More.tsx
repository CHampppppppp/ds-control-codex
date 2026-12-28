// 规范 1.1：很少改、又容易改坏的设置收在一组最后的「更多」里（双机切换的说明收在「这是什么？」里）。
// ✕ 或点击展开 / 收起；展开时 ○ 收起并回到这一行（data-pad-escape：引擎把 ○ 交给这里）。
import { useRef, useState, type ReactNode } from 'react'
import { ChevronRight } from 'lucide-react'

export function More({ label, children }: { label: string; children: ReactNode }) {
  const [open, setOpen] = useState(false)
  const head = useRef<HTMLButtonElement>(null)
  const close = (event: React.KeyboardEvent) => {
    if (event.key !== 'Escape' || !open) return
    event.preventDefault(); event.stopPropagation()
    setOpen(false); head.current?.focus()
  }
  return <div className="pad-more" data-open={open} data-pad-escape={open ? '' : undefined} onKeyDown={close}>
    <button type="button" ref={head} className="pad-more-head" aria-expanded={open} onClick={() => setOpen(!open)}>
      <ChevronRight size={14} aria-hidden="true" />{label}
    </button>
    {/* 收起时照样挂着（只是不显示），免得正在改的值丢掉。 */}
    <div className="pad-more-body" hidden={!open}>{children}</div>
  </div>
}
