// 第二版（design-v2 第一条「指着 ≠ 打开」）：列表行收起时一行（名字 + 一行摘要）。焦点落在行上只是「指着」，
// 不展开；在行头按 ✕（或鼠标点这一行）才展开。焦点去了别的行或页面别处就收起；行里按 ○ 回到行头并收起（引擎发
// `pad-row-close`）。进弹窗、下拉菜单（都在页面外面）时不收，免得打开的选键面板、菜单被拆掉。
// 用法：列表容器给 ref，每行带 data-pad-row="这一行的键"，行头按钮带 data-pad-row-head，行里点任何地方调用 setActive。
import { useEffect, useState, type RefObject } from 'react'

export function useActiveRow(list: RefObject<HTMLElement | null>): [string | null, (key: string | null) => void] {
  const [active, setActive] = useState<string | null>(null)
  useEffect(() => {
    const moved = (event: FocusEvent) => {
      const target = event.target instanceof Element ? event.target : null
      if (!target?.closest('[data-pad-page]') || target.closest('dialog, [role="dialog"]')) return
      const row = target.closest<HTMLElement>('[data-pad-row]')
      // 指到别的行、页面别处：收起；还在展开的这一行里：不动。
      setActive(current => row && list.current?.contains(row) && row.dataset.padRow === current ? current : null)
    }
    // 在 document 上听（列表可能比这个 hook 晚挂上，ref 那时还是空的）。
    const close = (event: Event) => {
      const row = event.target instanceof HTMLElement ? event.target : null
      if (row && list.current?.contains(row)) setActive(current => current === row.dataset.padRow ? null : current)
    }
    window.addEventListener('focusin', moved)
    document.addEventListener('pad-row-close', close)
    return () => { window.removeEventListener('focusin', moved); document.removeEventListener('pad-row-close', close) }
  }, [list])
  return [active, setActive]
}
