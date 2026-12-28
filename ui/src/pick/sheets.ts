// The parts as sheets in a window over each screen: a part lies on every screen it reaches, and nowhere else.
import { Part, type Kind } from './parts'

/** The screen's number, and the part's box in its points. */
export type Place = [screen: number, left: number, top: number, width: number, height: number]

export class Sheets {
  private readonly roots: HTMLElement[] = []
  private readonly contents = new Map<string, unknown>()
  private readonly parts = new Map<string, Map<number, Part>>()
  /** `names`: every part, the lowest first. */
  constructor(private readonly names: string[]) { for (const name of names) this.parts.set(name, new Map()) }
  over(screen: number, root: HTMLElement) { this.roots[screen] = root }
  screens(name: string): number[] { return [...this.parts.get(name)?.keys() ?? []] }

  /** Draws the part wherever it lies; one that lies nowhere yet is drawn unseen, for its size. Null: gone. */
  show(name: string, content: unknown): [number, number] | null {
    const parts = this.parts.get(name)
    if (!parts) return null
    if (!content) { this.contents.delete(name); for (const screen of [...parts.keys()]) this.drop(name, screen); return null }
    this.contents.set(name, content)
    if (!parts.size) this.lay(name, 0).sheet.style.visibility = 'hidden'
    return [...parts.values()].map(part => part.show(content as never))[0]
  }
  put(places: Record<string, Place[]>) {
    for (const [name, all] of Object.entries(places)) {
      const parts = this.parts.get(name), content = this.contents.get(name)
      if (!parts || !content) continue
      for (const [screen, left, top, width, height] of all) {
        const part = parts.get(screen) ?? this.lay(name, screen)
        part.show(content as never)
        Object.assign(part.sheet.style, { visibility: '', left: `${left}px`, top: `${top}px`, width: `${width}px`, height: `${height}px` })
      }
      for (const screen of [...parts.keys()]) if (!all.some(([on]) => on === screen)) this.drop(name, screen)
    }
  }
  private lay(name: string, screen: number): Part {
    const root = this.roots[screen], sheet = root.ownerDocument.createElement('div'), part = new Part(name.split('-')[0] as Kind, sheet)
    sheet.style.inset = 'auto'
    sheet.style.zIndex = String(this.names.indexOf(name))
    root.append(sheet)
    this.parts.get(name)!.set(screen, part)
    return part
  }
  private drop(name: string, screen: number) {
    const parts = this.parts.get(name)!
    parts.get(screen)!.sheet.remove()
    parts.delete(screen)
  }
}
