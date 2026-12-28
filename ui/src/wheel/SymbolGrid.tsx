import { Search } from 'lucide-react'
import { useEffect, useRef, useState } from 'react'
import { TextField } from '../blocks'
import { t } from '../i18n'
import { SymbolGlyph, symbolGroups } from './symbol'

/** The groups with the names that match `word`: a name that contains it, or every name of a group whose name contains it. */
export function symbolsMatching(word: string): { key: string; title: string; names: readonly string[] }[] {
  const w = word.trim().toLowerCase()
  return symbolGroups.map(group => {
    const title = t.of('wheel.symbol.group', `${group.key}.name`)
    const names = !w || title.toLowerCase().includes(w) ? group.names : group.names.filter(name => name.includes(w))
    return { key: group.key, title, names }
  }).filter(group => group.names.length > 0)
}

/**
 * TB-04: the one way to choose a droplet's symbol (the other icon is a picture: an App's own, or one imported). A search
 * box by name or group, then a scrolling grid in groups. The focus engine walks it like any other buttons (TASTE-211):
 * ↑ ↓ ← → by position, so ↑ ↓ keep the column across a group break and ↑ from the first row reaches the search box;
 * ✕ (Enter) picks, ○ (Esc) closes. The mouse pointing at a symbol gives it the focus, so the d-pad goes on from there.
 */
export function SymbolGrid({ value, onPick, onClose }: { value: string; onPick: (symbol: string) => void; onClose: () => void }) {
  const grid = useRef<HTMLDivElement>(null)
  const [word, setWord] = useState('')
  const groups = symbolsMatching(word)
  useEffect(() => {
    const buttons = [...grid.current?.querySelectorAll<HTMLButtonElement>('button[data-symbol]') ?? []]
    const start = buttons.find(button => button.dataset.symbol === value) ?? buttons[0]
    start?.focus({ preventScroll: true }); start?.scrollIntoView?.({ block: 'nearest' })
  }, []) // eslint-disable-line react-hooks/exhaustive-deps
  return <div className="symbol-picker" data-pad-escape="" onKeyDown={event => { if (event.key === 'Escape') { event.preventDefault(); event.stopPropagation(); onClose() } }}>
    <TextField live label={t('wheel.symbol.search.label')} placeholder={t('wheel.symbol.search.label')} value={word} onCommit={setWord}
      icon={<Search size={16} aria-hidden="true" />} spellCheck={false} autoComplete="off" />
    <div ref={grid} className="symbol-grid" role="listbox" aria-label={t('wheel.icon.choose.label')}
      onPointerMove={event => { const button = (event.target as HTMLElement).closest('button'); if (button && document.activeElement !== button) button.focus({ preventScroll: true }) }}>
      {groups.map(group => <section key={group.key} aria-label={group.title}>
        <h4>{group.title}</h4>
        <div className="symbol-grid-cells">
          {group.names.map(name => <button key={name} type="button" role="option" data-pad-round="" data-symbol={name} aria-selected={name === value}
            aria-label={t('wheel.symbol.label', { name })} title={name} onClick={() => onPick(name)}><SymbolGlyph name={name} size={22} /></button>)}
        </div>
      </section>)}
      {!groups.length && <p className="symbol-grid-none" role="status">{t('wheel.symbol.none.status')}</p>}
    </div>
  </div>
}
