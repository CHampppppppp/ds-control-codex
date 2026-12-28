import { useState, type ReactNode } from 'react'
import { ArrowDownWideNarrow, ArrowUpNarrowWide, Search, Undo2 } from 'lucide-react'
import { Button, DeleteButton, DeleteIcon, FieldError, Inline, Moment, Row, Rows, Select, TextField } from '../blocks'
import { t } from '../i18n'

/** Design 14: the search, sort and trash every card list shares (按键, 组合键, 宏, 回收站). */
export type SortBy = 'key' | 'name' | 'time'
export interface Order { by: SortBy; descending: boolean }

/** Newest first by default, so what was just added or changed is on top. */
export const useOrder = () => useState<Order>({ by: 'time', descending: true })

/** 按键位 keeps the given order; never-edited items stay last, in that order. */
export function sortCards<T>(items: T[], order: Order, name: (item: T) => string, time: (item: T) => number | undefined): T[] {
  const rank = (item: T, index: number) => order.by === 'name' ? name(item) : order.by === 'time' ? time(item) ?? null : index
  return items.map((item, index) => ({ item, index, rank: rank(item, index) })).sort((a, b) => {
    if (a.rank === null || b.rank === null) return a.rank === b.rank ? a.index - b.index : a.rank === null ? 1 : -1
    const compared = typeof a.rank === 'string' ? a.rank.localeCompare(b.rank as string, 'zh-Hans-CN') : a.rank - (b.rank as number)
    return (order.descending ? -compared : compared) || a.index - b.index
  }).map(entry => entry.item)
}

export function CardSearch({ title, value, onChange, placeholder }: { title: string; value: string; onChange: (value: string) => void; placeholder: string }) {
  return <TextField live label={t('list.search.label', { name: title })} value={value} onCommit={onChange} placeholder={placeholder} icon={<Search size={15} aria-hidden="true" />} />
}

export function CardSort({ title, order, onChange, sorts = ['key', 'name', 'time'] }: { title: string; order: Order; onChange: (order: Order) => void; sorts?: SortBy[] }) {
  const direction = t(order.descending ? 'list.descending.label' : 'list.ascending.label')
  return <Inline>
    <Select label={t('list.sort.label', { name: title })} value={order.by} onValueChange={next => onChange({ by: next as SortBy, descending: next === 'time' })}>
      {sorts.map(by => <option key={by} value={by}>{t.of('list.sort', `${by}.name`)}</option>)}
    </Select>
    <Button aria-label={`${title}${direction}`} icon={order.descending ? <ArrowDownWideNarrow size={15} aria-hidden="true" /> : <ArrowUpNarrowWide size={15} aria-hidden="true" />}
      onClick={() => onChange({ ...order, descending: !order.descending })}>{direction}</Button>
  </Inline>
}

/** A trash list: restore, or delete for good where `removable`. Sorted like the cards, newest deletion first. */
export function TrashList({ entries, editedAt, onRestore, onForget }: {
  entries: { key: string; label: string; removable: boolean }[]; editedAt?: Record<string, number>
  onRestore: (key: string) => Promise<string | null>; onForget: (key: string) => void
}) {
  const [order, setOrder] = useOrder()
  const [error, setError] = useState<{ key: string; message: string } | null>(null)
  const sorted = sortCards(entries, order, entry => entry.label, entry => editedAt?.[`trash.${entry.key}`])
  const restore = async (key: string) => { const message = await onRestore(key); setError(message ? { key, message } : null) }
  return <section className="combo-trash" aria-label={t('trash.title')}>
    {entries.length > 1 && <CardSort title={t('trash.title')} order={order} onChange={setOrder} sorts={['name', 'time']} />}
    <Rows>{sorted.map(({ key, label, removable }) => <Row key={key} title={label} error={error?.key === key ? error.message : undefined}>
      <Button icon={<Undo2 size={14} aria-hidden="true" />} onClick={() => void restore(key)}>{t('trash.restore.action')}</Button>
      {removable && <DeleteButton label={t('trash.forget.label', { name: label })} onClick={() => onForget(key)} />}
    </Row>)}</Rows>
    {!entries.length && <Moment compact label={t('trash.empty.title')} title={t('trash.empty.title')} sentence={t('trash.empty.hint')} />}   {/* TASTE-521 */}
    <FieldError>{null}</FieldError>
  </section>
}

export const TrashButton = ({ open, count, onClick }: { open: boolean; count: number; onClick: () => void }): ReactNode =>
  <Button aria-pressed={open} icon={<DeleteIcon />} onClick={onClick}>{t('trash.open.action', { count })}</Button>
