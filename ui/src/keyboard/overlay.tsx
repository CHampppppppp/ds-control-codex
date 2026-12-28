// X2 (GH#4): the floating keyboard — the App's Mac keyboard (`MacKeyboardCaps`, the key picker's caps) in a panel that
// never takes focus. The app drives it: `window.__dsKeyboard` moves the focus over the caps (the pad layer's geometry,
// `nearest`), puts it on a cap, flashes a pressed one and shows shift, the latched modifiers and 中/英. Nothing here is
// clickable; the keys go out from the app, through the same key path as macros.
// KBD-SHIFT: a second page of emoji (Options or the 😊 cap): a recently-used row and one category at a time, turned by
// L1 / R1 (the TabBar block). Its caps are walked like the letters; the app inserts the focused one as text.
// KBD-GLIDE: a finger sliding on the touchpad moves the focus as a trackpad moves a pointer (`slide`). KBD-MORE: Options is 中/英, L2 + the
// right stick the keyboard's size (the app zooms the whole page); △ deletes and □ is space.
import { StrictMode, useEffect, useRef, useState } from 'react'
import { createRoot } from 'react-dom/client'
import { flushSync } from 'react-dom'
import { MacKeyboardCaps, type KeyCap, type MacKeyboardSection } from '../components/MacKeyboardPicker'
import { TabBar } from '../blocks'
import { InputModeContext } from '../pad/inputMode'
import { say } from '../core/panelChannel'
import { BoardKey, PadKey, type PadKeyId } from '../components/input-icons/KeyGlyph'
import { legend } from './legends'
import { emojiCapCode, emojiCapLabel, emojiColumns, emojiSections, recentBase, recentCount, rowsOf, sectionBase, sectionOf } from './emoji'
import { boxOf } from '../pad/engine'
import { closestTo, nearest, panAt, wallPan } from '../pad/geometry'
import type { PadDirection } from '../pad/protocol'
import { receiveNativeTheme } from '../theme'
import { t } from '../i18n'
import { hostCap } from '../core/hostKeys'
import '../styles.css'
import '../pad/theme.css'
import './keyboard.css'

/** What the app pushes: shift held (L2), the modifier caps latched for the next key, 中/英, ✕ and ○ swapped; KBD-SHIFT:
 *  the emoji page up, and the recently-used emoji (most used first, kept by the app on this Mac). */
export interface KeyboardState { open: boolean; shift: boolean; latched: number[]; chinese: boolean; swapConfirm: boolean; emoji?: boolean; recent?: string[] }
/** Where the focus is after a step: the cap's key code and where it sits (-1 left … 1 right); `wall` when nothing is that
 *  way; `text` the emoji on an emoji cap. */
export interface KeyboardStep { code: number; pan: number; wall: boolean; text?: string }
export interface KeyboardApi {
  update(state: KeyboardState): boolean
  /** The focus to the page's home: G on the letters (or the cap it left them from), the category's first emoji. */
  home(): KeyboardStep
  move(direction: PadDirection): KeyboardStep
  focus(code: number): KeyboardStep
  press(code: number): boolean
  /** KBD-SHIFT: the emoji page's category back or on (it goes round); the focus keeps its place. */
  section(step: number): KeyboardStep
  /** KBD-SHIFT: the focus onto `emoji` (in the recent row, or its category turned up); null when the page has none. */
  find(emoji: string): KeyboardStep | null
  /** KBD-GLIDE: the focus moved by a finger's slide on the touchpad, in keys (1 is one letter cap across, one row down);
   *  `fresh`: from the middle of the focused cap. It stays on the cap until the slide is clearly past its edge. */
  slide(x: number, y: number, fresh: boolean): KeyboardStep | null
}
declare global { interface Window { __dsKeyboard?: KeyboardApi } }

/** The floating keyboard's part of the Mac keyboard: the main block and the arrows (the keypad repeats the digits). */
export const keyboardSections: readonly MacKeyboardSection[] = ['main', 'navigation']
/** Where the focus starts: G, near the middle. */
export const homeCode = 5
/** The fn cap is the 🌐 key, which switches the input source on a Mac: here it is 中/英. */
export const langCode = 63
/** The two ⇧ caps: pressed, they latch shift for one key (as the other modifiers do), and they light while shift is on. */
export const shiftCodes = [56, 60]
/** KBD-SHIFT: the controller button that turns to the emoji page and back (`PadKeyboard.pageButton` in the app). */
export const pageKey: PadKeyId = 'create'
/** KBD-MORE: the button that switches 中/英 (`PadKeyboard.langButton` in the app). */
export const langKey: PadKeyId = 'options'
/** KBD-GLIDE: how far past the focused cap's edge a slide goes before the focus leaves it, in keys. */
export const slideHold = 0.3
const closed: KeyboardState = { open: false, shift: false, latched: [], chinese: false, swapConfirm: false }

/** KBD-SHIFT: the bottom row gets the 😊 cap beside 中/英; the space bar gives up its width. */
function withEmojiCap(section: MacKeyboardSection, rows: KeyCap[][]): KeyCap[][] {
  if (section !== 'main') return rows
  // A PC keyboard has no fn cap; 中/英 stands in its place all the same.
  return rows.map(row => !row.some(cap => cap.code === 49) ? row : (row.some(cap => cap.code === langCode) ? row : [{ code: langCode, label: 'fn', width: 1.15 }, ...row]).flatMap(cap =>
    cap.code === langCode ? [cap, { code: emojiCapCode, label: emojiCapLabel, width: 1.15 }]
      : cap.code === 49 ? [{ ...cap, width: (cap.width ?? 1) - 1.15 }] : [cap]))
}

/** The emoji on cap `code` of the emoji page, if it is one. */
function emojiAt(code: number, recent: readonly string[], section: number): string | undefined {
  if (code >= sectionBase) return emojiSections[section]?.emoji[code - sectionBase]
  if (code >= recentBase) return recent[code - recentBase]
  return undefined
}

function caps(root: HTMLElement | null) {
  return [...(root?.querySelectorAll<HTMLButtonElement>('button[data-code]') ?? [])].map(item => ({ item, box: boxOf(item) }))
}

const within = (value: number, low: number, high: number) => Math.min(Math.max(value, low), high)
const middle = (sizes: number[]) => [...sizes].sort((a, b) => a - b)[Math.floor(sizes.length / 2)]

export function FloatingKeyboard() {
  const [state, setState] = useState(closed)
  const [focus, setFocus] = useState(homeCode)
  const [down, setDown] = useState<number | null>(null)
  const [section, setSection] = useState(0)
  const root = useRef<HTMLDivElement>(null)
  const focusRef = useRef(homeCode)
  const stateRef = useRef(closed), sectionRef = useRef(0)
  /** The letters cap the focus left for the emoji page (the 😊 cap, mostly): it goes back there. */
  const lettersFocus = useRef<number | null>(null)
  /** KBD-GLIDE: where the slide has got to, and the cap it had the focus on then. */
  const cursor = useRef<{ code: number; x: number; y: number } | null>(null)

  useEffect(() => {
    const at = (code: number, wall = false, direction?: PadDirection): KeyboardStep => {
      const cap = root.current?.querySelector<HTMLElement>(`button[data-code="${code}"]`)
      const pan = wall && direction ? wallPan(direction) : cap ? panAt(boxOf(cap), window.innerWidth) : 0
      const text = stateRef.current.emoji ? emojiAt(code, stateRef.current.recent ?? [], sectionRef.current) : undefined
      return text === undefined ? { code, pan, wall } : { code, pan, wall, text }
    }
    const put = (code: number) => { focusRef.current = code; setFocus(code); return at(code) }
    const turn = (index: number) => { sectionRef.current = index; flushSync(() => setSection(index)) }
    let timer = 0
    window.__dsKeyboard = {
      update: next => {
        if (next.emoji && !stateRef.current.emoji) lettersFocus.current = focusRef.current
        if (!next.open) lettersFocus.current = null
        stateRef.current = next
        // Drawn now, so the steps asked right after (home, find) measure the caps this state shows.
        flushSync(() => setState(next))
        return true
      },
      home: () => {
        if (stateRef.current.emoji) return put(sectionBase)
        const back = lettersFocus.current ?? homeCode
        lettersFocus.current = null
        return put(back)
      },
      move: direction => {
        const from = root.current?.querySelector<HTMLElement>(`button[data-code="${focusRef.current}"]`)
        const next = from && nearest(boxOf(from), direction, caps(root.current))
        return next ? put(Number(next.dataset.code)) : at(focusRef.current, true, direction)
      },
      focus: code => root.current?.querySelector(`button[data-code="${code}"]`) ? put(code) : at(focusRef.current),
      press: code => { setDown(code); window.clearTimeout(timer); timer = window.setTimeout(() => setDown(null), 90); return true },
      section: step => {
        if (!stateRef.current.emoji) return at(focusRef.current)
        const count = emojiSections.length
        turn(((sectionRef.current + step) % count + count) % count)
        // The same place in the new category (they are all as long; a shorter one would take its last).
        const code = focusRef.current
        if (code >= sectionBase) return put(Math.min(code, sectionBase + emojiSections[sectionRef.current].emoji.length - 1))
        return at(code)
      },
      slide: (x, y, fresh) => {
        const all = caps(root.current), from = all.find(c => Number(c.item.dataset.code) === focusRef.current)
        if (!from) return null
        const { box } = from
        // A key: the page's ordinary cap (the middle one by size), whatever size the keyboard is drawn.
        const key = { width: middle(all.map(c => c.box.width)), height: middle(all.map(c => c.box.height)) }
        const was = cursor.current
        // From the middle of the focused cap, unless this slide already brought the focus here.
        const start = !fresh && was?.code === focusRef.current ? was : { x: box.left + box.width / 2, y: box.top + box.height / 2 }
        const edges = { left: Math.min(...all.map(c => c.box.left)), right: Math.max(...all.map(c => c.box.left + c.box.width)),
          top: Math.min(...all.map(c => c.box.top)), bottom: Math.max(...all.map(c => c.box.top + c.box.height)) }
        let px = within(start.x + x * key.width, edges.left, edges.right), py = within(start.y + y * key.height, edges.top, edges.bottom)
        const outX = Math.max(box.left - px, px - box.left - box.width) > key.width * slideHold
        const outY = Math.max(box.top - py, py - box.top - box.height) > key.height * slideHold
        if (!outX && !outY) { cursor.current = { code: focusRef.current, x: px, y: py }; return at(focusRef.current) }
        // Past one side only: what it wandered the other way is dropped, so it does not land a row (or a cap) off.
        if (!outY) py = within(py, box.top, box.top + box.height)
        if (!outX) px = within(px, box.left, box.left + box.width)
        const code = Number(closestTo(px, py, all)!.dataset.code)
        cursor.current = { code, x: px, y: py }
        return put(code)
      },
      find: emoji => {
        if (!stateRef.current.emoji) return null
        const recent = (stateRef.current.recent ?? []).slice(0, recentCount).indexOf(emoji)
        if (recent >= 0) return put(recentBase + recent)
        const index = sectionOf(emoji)
        if (index < 0) return null
        if (index !== sectionRef.current) turn(index)
        return put(sectionBase + emojiSections[index].emoji.indexOf(emoji))
      },
    }
    say({ type: 'ready' })
    return () => { delete window.__dsKeyboard; window.clearTimeout(timer) }
  }, [])

  const confirm: PadKeyId = state.swapConfirm ? 'circle' : 'cross', back: PadKeyId = state.swapConfirm ? 'cross' : 'circle'
  // KBD-SHIFT: L2 held or a ⇧ cap latched — the caps show what shift makes of them, and the ⇧ caps light.
  const shifted = state.shift || state.latched.some(code => shiftCodes.includes(code))
  const emoji = state.emoji === true
  // KBD-MORE: with L2 held the right stick sizes the keyboard instead of moving it, and its hint says so. Create (left on
  // the controller) comes before Options (right), as they sit.
  const hints: [PadKeyId[], string][] = emoji
    ? [[[confirm], 'type'], [['triangle'], 'delete'], [['square'], 'space'], [['r2'], 'enter'], [[pageKey], 'letters'], [['rs'], 'move'], [[back], 'back']]
    : [[[confirm], 'type'], [['triangle'], 'delete'], [['square'], 'space'], [['r2'], 'enter'],
      [['l2'], 'shift'], [['l1', 'r1'], 'caret'], [[pageKey], 'emoji'], [[langKey], 'lang'], [['rs'], state.shift ? 'size' : 'move'], [[back], 'close']]
  const capClass = (code: number, ...more: string[]) =>
    [code === focus ? 'is-focus' : '', code === down ? 'is-down' : '', ...more].filter(Boolean).join(' ') || undefined
  return <div className="floating-keyboard" data-open={state.open} data-shift={shifted} data-page={emoji ? 'emoji' : 'letters'} ref={root} aria-label={t('keyboard.floating.title')}>
    {emoji ? <EmojiPage recent={state.recent ?? []} section={section} swapConfirm={state.swapConfirm} capClass={capClass}
      onSection={index => { sectionRef.current = index; setSection(index) }} />
      : <MacKeyboardCaps sections={keyboardSections} edit={withEmojiCap} look={(code, cap) => ({
        checked: state.latched.includes(code) || (shifted && shiftCodes.includes(code)),
        label: code === langCode ? t(state.chinese ? 'keyboard.floating.lang.zh.name' : 'keyboard.floating.lang.en.name')
          : code === emojiCapCode ? undefined : legend(code, hostCap(code, cap.label), { shift: shifted, chinese: state.chinese }),
        name: code === emojiCapCode ? t('keyboard.floating.hint.emoji.label') : undefined,
        className: capClass(code, shifted && shiftCodes.includes(code) ? 'is-lit' : ''),
      })} />}
    <footer className="floating-keyboard-hints">
      {hints.map(([keys, word]) => <span key={word}>{keys.map(key => <PadKey key={key} id={key} />)}
        {/* KBD-SHIFT: L2 is Shift — the ⇧ key icon and its name (TASTE §3.8 keeps key names in the original), not 「大写」. */}
        {word === 'shift' ? <><BoardKey id="shift" />{t('keycap.board.shift.name')}</> : t.of('keyboard.floating.hint', `${word}.label`)}</span>)}
    </footer>
  </div>
}

/** KBD-SHIFT: the emoji page — the category bar (L1 / R1, the TabBar block, drawn with the controller's keys), the
 *  recently-used row, the open category in rows of the Mac keyboard's caps. */
function EmojiPage({ recent, section, swapConfirm, capClass, onSection }: {
  recent: readonly string[]; section: number; swapConfirm: boolean
  capClass: (code: number) => string | undefined; onSection: (index: number) => void
}) {
  const shown = recent.slice(0, recentCount)
  const recentRow: KeyCap[] = [{ label: t('keyboard.floating.emoji.recent.name'), width: 1 },
    ...(shown.length ? shown.map((emoji, i): KeyCap => ({ code: recentBase + i, label: emoji })) : [{ label: t('keyboard.floating.emoji.recent.empty.status'), width: emojiColumns - 1 }]),
    // Empty places to the row's end, so its caps line up with the category's.
    ...Array.from({ length: shown.length ? recentCount - shown.length : 0 }, (): KeyCap => ({ label: '' }))]
  const sectionRows = rowsOf(emojiSections[section].emoji.map((emoji, i): KeyCap => ({ code: sectionBase + i, label: emoji })))
  return <InputModeContext.Provider value={{ source: 'pad', swapConfirm }}>
    <TabBar level="page" label={t('keyboard.floating.emoji.sections.label')} value={emojiSections[section].id}
      tabs={emojiSections.map(({ id }) => ({ id, name: t.of('keyboard.floating.emoji', `${id}.name`) }))}
      onChange={id => onSection(emojiSections.findIndex(s => s.id === id))} />
    <MacKeyboardCaps rows={[recentRow, ...sectionRows]} label={t('keyboard.floating.emoji.sections.label')}
      look={(code, cap) => ({ name: cap.label, className: capClass(code) })} />
  </InputModeContext.Provider>
}

// TASTE-103: the theme native code hands over goes on this page's root.
if (document.getElementById('root')) {
  receiveNativeTheme()
  createRoot(document.getElementById('root')!).render(<StrictMode><FloatingKeyboard /></StrictMode>)
}
