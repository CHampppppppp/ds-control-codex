// TB-04: a droplet's symbol — one of the Lucide icons listed in symbols.txt, drawn from symbols.json, the drawings
// scripts/gen-wheel-symbols.mjs takes from lucide-react. The settings page and the floating wheel (the same page in a web
// view) both draw from this file; the app only knows the names (Sources/DSConfig/WheelSymbols.swift).
import { createElement, type SVGProps } from 'react'
import data from './symbols.json'

type Node = [string, Record<string, string>]
const symbols = data as unknown as { lucide: string; groups: { key: string; names: string[] }[]; icons: Record<string, Node[]> }

/** The groups in the picker's order; a group's name is `wheel.symbol.group.<key>.name`. */
export const symbolGroups: readonly { key: string; names: readonly string[] }[] = symbols.groups
export const isSymbol = (name: string | undefined): name is string => !!name && Object.hasOwn(symbols.icons, name)
/** What a new droplet wears, and a new folder. */
export const defaultSymbol = 'star', folderSymbol = 'folder'

/** The symbol as an `<svg>` 24 units across, in the text colour around it (`currentColor`). Inside another SVG, place it with
 *  `x`, `y`, `width`, `height`. An unknown name draws nothing. */
export function SymbolGlyph({ name, size, ...rest }: { name: string; size?: number } & Omit<SVGProps<SVGSVGElement>, 'name'>) {
  const nodes = symbols.icons[name]
  if (!nodes) return null
  return <svg viewBox="0 0 24 24" width={size} height={size} fill="none" stroke="currentColor" strokeWidth={2} strokeLinecap="round"
    strokeLinejoin="round" aria-hidden="true" {...rest}>
    {nodes.map(([tag, attributes], i) => createElement(tag, { key: i, ...attributes }))}
  </svg>
}
