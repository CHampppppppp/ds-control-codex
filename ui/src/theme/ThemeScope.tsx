// R3-02 · 主题作用域（design.md §3.13 D）。A part of the window that wears another theme: its own derived colours, cuts,
// texture, shadows and degrade (apply.ts `wearTheme`), and its own slab lean (a `SlabProvider` with that theme). The
// blocks inside are the real ones and read only variables, so they wear it without a change. The sample of
// 工坊 › 主题 (R3-07) is one of these.
//
// Not exported from theme/index.ts: it imports the blocks, which import the theme.
import { useLayoutEffect, useRef, type HTMLAttributes, type ReactNode } from 'react'
import { SlabProvider } from '../blocks/Slab'
import { wearTheme } from './apply'
import type { Theme } from './model'

export function ThemeScope({ theme, children, ...rest }: { theme: Theme; children?: ReactNode } & Omit<HTMLAttributes<HTMLDivElement>, 'children'>) {
  const element = useRef<HTMLDivElement>(null)
  useLayoutEffect(() => element.current ? wearTheme(element.current, theme) : undefined, [theme])
  return <div ref={element} {...rest}><SlabProvider theme={theme}>{children}</SlabProvider></div>
}
