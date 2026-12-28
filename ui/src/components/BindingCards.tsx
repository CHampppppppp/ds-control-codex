import { useEffect, useRef, useState, type ReactNode } from 'react'
import { ChevronDown, Globe2 } from 'lucide-react'
import type { DSControlModel } from '../hooks/useDSControl'
import { selectionFromAction } from '../bindings'
import { selectionSummary, type PickerTarget } from './ActionPicker'
import { MappingActionEditor } from './MappingActionEditor'
import { InstalledAppPicker } from './InstalledAppPicker'
import { keySymbol } from './input-icons'
import { CardSearch, CardSort, sortCards, useOrder } from './CardTools'
import { RowOptions, type RowOption } from '../pad/RowOptions'
import { useActiveRow } from '../pad/rows'
import { selfApp } from '../core/profiles'
import { AddButton, Button, Card, CardGrid, DeleteButton, Drawer, FieldError, Hint, Inline, Moment, OpenRow, OptionGroup, Rows, type HelpTopic } from '../blocks'
import { t } from '../i18n'
import './binding-cards.css'

/** One bindable thing: a key, an L1 combo or a trigger, at `path` (`base.cross`, `triggers.hold:triangle`). */
export interface BindingItem { path: string; label: ReactNode; name: string; search: string; target: PickerTarget; holdAllowed: boolean; note?: string; tools?: ReactNode; onRemove?: () => void; options?: RowOption[]
  /** Its help layer (Options on the card, or the ? after its name), when it has one. */
  help?: HelpTopic
  /** 只有 DS Control 自己的 Profile 有这个格子（摇杆）：全局那一行只说明，不能改。 */
  selfOnly?: boolean }

const read = (tree: unknown, path: string): string | undefined =>
  path.split('.').reduce<unknown>((node, part) => node && typeof node === 'object' ? (node as Record<string, unknown>)[part] : undefined, tree) as string | undefined

/**
 * Cards with a Global box and one box per app that sets its own action. An added app first follows Global;
 * 「沿用全局」 deletes the app's entry, so the layer only ever holds real differences.
 */
export function BindingCards({ model, title, prefix = title, note, items, empty, tools, top, bottom, back }: {
  model: DSControlModel; title: string; prefix?: string; note?: string; items: BindingItem[]; empty?: ReactNode; tools?: ReactNode; top?: ReactNode; bottom?: ReactNode
  /** The drawer the cards are in, if any: an app's editor opens a step deeper, back to it. */
  back?: string
}) {
  const [search, setSearch] = useState('')
  const [customOnly, setCustomOnly] = useState(false)
  const [order, setOrder] = useOrder()
  const [expanded, setExpanded] = useState<Set<string>>(new Set())
  const appBoxes = useBindingApps(model, path => { setExpanded(previous => toggle(previous, path, true)); setCustomOnly(false) })
  // 规范 3.10：焦点（或鼠标点）进到哪一行，哪一行展开。
  const cardsRef = useRef<HTMLDivElement>(null)
  const [active, setActive] = useActiveRow(cardsRef)
  // 手柄 ○ 收起这一行：鼠标点出来的「保持展开」也一起收。手柄 ✕ 只展开不钉住（上面 detail 为 0 的点按）。
  useEffect(() => {
    const close = (event: Event) => {
      const row = event.target as HTMLElement, path = row.dataset.padRow
      if (path && cardsRef.current?.contains(row)) setExpanded(previous => previous.has(path) ? toggle(previous, path) : previous)
    }
    document.addEventListener('pad-row-close', close)
    return () => document.removeEventListener('pad-row-close', close)
  }, [])
  const focused = useRef<HTMLElement | null>(null)
  useEffect(() => { focused.current?.scrollIntoView?.({ block: 'nearest', behavior: 'smooth' }) }, [model.focus])
  const config = model.fullDraft, catalog = model.envelope?.catalog
  if (!config || !catalog) return null
  const { overrides, rows } = appBoxes
  const summary = (action: string | undefined) => selectionSummary(selectionFromAction(action ?? 'none', config), catalog)
  const query = search.toLocaleLowerCase()
  const visible = items.filter(item => {
    const apps = rows(item.path)
    const text = `${item.name} ${item.search} ${summary(read(config, item.path))} ${apps.map(app => `${model.appName(app)} ${summary(read(config.apps?.[app], item.path))}`).join(' ')}`
    return text.toLocaleLowerCase().includes(query) && (!customOnly || overrides(item.path).length > 0)
  })
  // By name compares the Global action.
  const sorted = sortCards(visible, order, item => summary(read(config, item.path)), item => config.editedAt?.[item.path])
  return <section className="binding-cards" aria-label={title}>
    <CardGrid bar={<>
      {(!back || note) && <div className="binding-cards-heading">{!back && <h2>{title}</h2>}{note && <Hint>{note}</Hint>}</div>}
      {/* The page's own actions come first: changing section lands on a button, not in the search box (where [ ] would type). */}
      {tools}
      <CardSearch title={title} value={search} onChange={setSearch} placeholder={t('binding.search.hint')} />
      <Button aria-pressed={customOnly} onClick={() => setCustomOnly(value => !value)}>{t('binding.customized.action')}</Button>
      <CardSort title={title} order={order} onChange={setOrder} />
    </>}>
    {top}
    <div className="scene-cards" ref={cardsRef} data-pad-list="">
      {sorted.map(item => {
        const apps = rows(item.path), global = read(config, item.path) ?? 'none'
        const bodyId = `cards-${item.path.replace(/[^a-z0-9]/gi, '-')}`
        const focus = model.focus?.path === item.path ? model.focus : null
        const pinned = expanded.has(item.path), open = pinned || active === item.path || !!focus
        return <article key={item.path} data-pad-row={item.path} data-card-path={item.path} className="scene-card" data-expanded={open} data-active={active === item.path ? '' : undefined}
          data-pad-options={item.options?.length ? '' : undefined}
          data-focus={focus ? focus.message ? 'refused' : 'edited' : undefined}
          ref={focus ? (node => { focused.current = node }) : undefined} onClick={() => setActive(item.path)}>
          {item.options?.length ? <RowOptions label={item.name} items={item.options} /> : null}
          <div className="scene-card-head">
            <button type="button" data-pad-row-head="" className="scene-card-identity" aria-expanded={open} aria-controls={bodyId}
              title={pinned ? t('binding.collapse.hint') : t('binding.expand.hint')} onClick={event => { if (event.detail > 0) setExpanded(previous => toggle(previous, item.path)) }}>
              <strong>{item.label}</strong>
              <small>{item.selfOnly ? t(item.path === 'base.leftStick' ? 'binding.stick.cursor.status' : 'binding.stick.scroll.status', { own: summary(read(config.apps?.[selfApp], item.path)) })
                : apps.length ? t('binding.overridden.status', { summary: summary(global), count: apps.length, apps: apps.map(model.appName).join(t('list.separator.label')) }) : summary(global)}</small>
              <ChevronDown className="scene-card-chevron" size={16} aria-hidden="true" />
            </button>
            <span className="scene-card-tools">
              {item.tools}
              {item.onRemove && <DeleteButton label={t('handback.remove.label', { name: item.name })} onClick={item.onRemove} />}
            </span>
          </div>
          {/* 收起时只用样式藏起来（不卸载），弹出的下拉、选键面板不会因为焦点离开而被拆掉。 */}
          <div className="scene-card-detail"><BindingEditor model={model} item={item} prefix={prefix} apps={appBoxes} bodyId={bodyId} back={back} /></div>
        </article>
      })}
      {!visible.length && (empty ?? <Moment compact label={t('binding.empty.title')} title={t('binding.empty.title')} sentence={t('binding.empty.hint', { title })} />)}   {/* TASTE-521 */}
    </div>
    {bottom}
    </CardGrid>
    {appBoxes.picker}
  </section>
}

const toggle = <T,>(set: Set<T>, value: T, on = !set.has(value)) => { const next = new Set(set); if (on) next.add(value); else next.delete(value); return next }

/** Which apps have a box for each binding (their own action, or just added and still following Global), and how to change that. */
export type BindingApps = ReturnType<typeof useBindingApps>

/**
 * The app boxes of a set of bindings: the apps that set their own action, plus apps just added (they follow Global until
 * changed). `picker` is the app chooser while one is being added; `onAdded` hears the binding an app was added to.
 */
export function useBindingApps(model: DSControlModel, onAdded?: (path: string) => void) {
  const [added, setAdded] = useState<Record<string, string[]>>({})
  const [editing, setEditing] = useState<Set<string>>(new Set())
  const [adding, setAdding] = useState<BindingItem | null>(null)
  const config = model.fullDraft
  const overrides = (path: string) => Object.entries(config?.apps ?? {}).filter(([, layer]) => read(layer, path) !== undefined).map(([app]) => app)
  const rows = (path: string) => [...new Set([...overrides(path), ...added[path] ?? []])]
  const drop = (path: string, app: string) => {
    if (read(config?.apps?.[app], path) !== undefined) model.editBinding(path, app, null)
    setAdded(previous => ({ ...previous, [path]: (previous[path] ?? []).filter(id => id !== app) }))
    setEditing(previous => toggle(previous, `${path}|${app}`, false))
  }
  const picker = adding && <InstalledAppPicker model={model} title={t('binding.app.add.title', { name: adding.name })} used={rows(adding.path)} onClose={() => setAdding(null)}
    onPick={app => { setAdded(previous => ({ ...previous, [adding.path]: [...previous[adding.path] ?? [], app] })); onAdded?.(adding.path); setAdding(null) }} />
  return { overrides, rows, drop, editing, setEditing, setAdding, picker }
}

/**
 * Everything one binding can change: its Global action (and feel), its note, and the apps that differ (own action,
 * follow Global, remove). The cards show it under a key; the keys page's editing drawer shows it alone (TASTE-501).
 * FIX-1207 §5: the apps are rows under a small heading (name, then what it does there), each opening its editor one
 * drawer deeper; with none, only 添加 App and one quiet line, never a big empty block.
 */
export function BindingEditor({ model, item, prefix, apps, bodyId, back }: { model: DSControlModel; item: BindingItem; prefix: string; apps: BindingApps; bodyId?: string
  /** The title of the drawer this editor is in: an app opens a step deeper, back to it. Default: the binding's name. */
  back?: string }) {
  const config = model.fullDraft!, catalog = model.envelope!.catalog
  const summary = (action: string | undefined) => selectionSummary(selectionFromAction(action ?? 'none', config), catalog)
  const global = read(config, item.path) ?? 'none'
  const focus = model.focus?.path === item.path ? model.focus : null
  const { editing, setEditing } = apps
  const [openApp, setOpenApp] = useState<string | null>(null)
  const list = apps.rows(item.path)
  const ownOf = (app: string) => read(config.apps?.[app], item.path)
  const customOf = (app: string) => ownOf(app) !== undefined || editing.has(`${item.path}|${app}`)
  const inherit = (app: string) => { if (ownOf(app) !== undefined) model.editBinding(item.path, app, null); setEditing(previous => toggle(previous, `${item.path}|${app}`, false)) }
  /** One app's own action: its editor when it has one, else what it follows and the way to give it its own. */
  const appBody = (app: string) => {
    const name = model.appName(app), own = ownOf(app)
    // DS Control 自己那一行能选界面键（它的格子另有一份可选动作）。
    const target = (app === selfApp && item.path.startsWith('base.') ? model.baseSlots(app).find(slot => `base.${slot.id}` === item.path) : undefined) ?? item.target
    return customOf(app)
      ? <MappingActionEditor model={model} path={item.path} app={app} action={own ?? global} target={target} holdAllowed={item.holdAllowed} name={`${prefix} ${item.name} ${name}`} />
      : <Inline spread><span>{t('binding.app.inherited.status', { summary: summary(global) })}</span>
        <Button onClick={() => setEditing(previous => toggle(previous, `${item.path}|${app}`, true))}>{t('binding.app.customize.action')}</Button></Inline>
  }
  const appTools = (app: string, after?: () => void) => <>
    {customOf(app) && !item.selfOnly && <Button kind="quiet" onClick={() => inherit(app)}>{t('binding.app.inherit.action')}</Button>}
    {app !== selfApp && <DeleteButton label={t('binding.app.remove.label', { name: item.name, app: model.appName(app) })} onClick={() => { apps.drop(item.path, app); after?.() }} />}
  </>
  const add = !item.selfOnly && <AddButton onClick={() => apps.setAdding(item)}>{t('handback.add.action')}</AddButton>
  const globalCard = <Card as="div" title={<><Globe2 size={15} aria-hidden="true" /> {t('wheel.scope.global.name')}</>}>
    {item.selfOnly ? <Hint>{t('binding.sticks.hint')}</Hint>
      : <MappingActionEditor model={model} path={item.path} app={null} action={global} target={item.target} holdAllowed={item.holdAllowed} name={t('binding.global.label', { prefix, name: item.name })} />}
  </Card>
  return <>
    {globalCard}
    {item.note && <Hint>{item.note}</Hint>}
    <FieldError>{focus?.message}</FieldError>
    <div id={bodyId} className="scene-card-body">
      <OptionGroup title={t('binding.apps.title')}>
        {list.length > 0 && <Rows>{list.map(app => <OpenRow key={app} title={model.appName(app)}
          value={customOf(app) ? summary(ownOf(app) ?? global) : t('binding.app.follows.status')} onOpen={() => setOpenApp(app)} />)}</Rows>}
        {item.selfOnly ? null : <Inline>{add}{!list.length && <Hint>{t('binding.apps.none.hint')}</Hint>}</Inline>}
      </OptionGroup>
      {openApp && list.includes(openApp) && <Drawer title={model.appName(openApp)} back={back ?? item.name} onClose={() => setOpenApp(null)}>
        <Hint>{t('binding.app.front.label')}</Hint>
        {appBody(openApp)}
        <Inline spread>{appTools(openApp, () => setOpenApp(null))}</Inline>
      </Drawer>}
    </div>
  </>
}

/** ST-06: what one action says on a key label: a key pressed once by its keys alone (「⌘ + `」), else its summary; '' for none. */
export function actionText(model: DSControlModel, action: string): string {
  if (action === 'none') return ''
  const selection = selectionFromAction(action, model.fullDraft!)
  return selection.category === 'keyboard' && selection.mode !== 'hold' && selection.keyCodes.length ? selection.keyCodes.map(code => keySymbol(code).label).join(' + ')
    : selectionSummary(selection, model.envelope!.catalog)
}

/** The text a binding's label shows: its Global action, and how many apps set their own; empty when it does nothing. */
export function bindingText(model: DSControlModel, item: BindingItem, apps: BindingApps): string {
  const config = model.fullDraft!, global = read(config, item.path) ?? 'none'
  const own = item.selfOnly ? read(config.apps?.[selfApp], item.path) : undefined
  const selection = selectionFromAction(own ?? global, config)
  // A key pressed once is said by its keys alone (「⌘ + `」): the label is short, the drawer says the rest.
  const summary = global === 'none' && own === undefined ? ''
    : selection.category === 'keyboard' && selection.mode !== 'hold' && selection.keyCodes.length ? selection.keyCodes.map(code => keySymbol(code).label).join(' + ')
    : selectionSummary(selection, model.envelope!.catalog)
  const count = apps.overrides(item.path).length
  return count && !item.selfOnly ? t('keys.overview.apps.status', { summary: summary || t('keys.overview.empty.status'), count }) : summary
}
