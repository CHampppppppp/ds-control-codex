// UNIFY: the section bar is the shared TabBar (blocks/TabBar.tsx). This keeps the old names for pages that still
// pass plain strings; they move to `Sections` from blocks as they are migrated.
import type { ReactNode } from 'react'
import { Sections as BlockSections } from '../blocks/TabBar'
export { Keycap, forgetSections, rememberSection, rememberedSection, useSection } from '../blocks/TabBar'

export function Sections<T extends string>({ sections, ...props }: { label: string; sections: readonly T[]; value: T; onChange: (next: T) => void; panels: Record<T, ReactNode> }) {
  return <BlockSections {...props} sections={sections.map(id => ({ id, name: id }))} />
}
