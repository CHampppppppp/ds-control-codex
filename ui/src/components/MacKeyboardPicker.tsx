import { useState, type ReactNode } from 'react'
import { keySymbol } from './input-icons'
import { Button, Drawer, SelectHead } from '../blocks'
import './mac-keyboard.css'
import { t } from '../i18n'
import { hostCap, hostSystem, hostTwin } from '../core/hostKeys'
import { codeForName } from '../core/keyPlans'

// Carbon virtual key codes from Apple's HIToolbox/Events.h. The positions follow
// the ANSI keyboard in W3C UI Events; ISO/JIS and extended keys are below it.
// Every key cap is selectable in chord mode, including both modifier sides.
export type KeyCap = { code?: number; label: string; width?: number }
const key = (code: number, label: string, width = 1): KeyCap => ({ code, label, width })
const fixed = (label: string, width = 1): KeyCap => ({ label, width })

const mainRows: KeyCap[][] = [
  [key(53, 'esc'), key(122, 'F1'), key(120, 'F2'), key(99, 'F3'), key(118, 'F4'), key(96, 'F5'), key(97, 'F6'), key(98, 'F7'), key(100, 'F8'), key(101, 'F9'), key(109, 'F10'), key(103, 'F11'), key(111, 'F12')],
  [key(50, '`'), key(18, '1'), key(19, '2'), key(20, '3'), key(21, '4'), key(23, '5'), key(22, '6'), key(26, '7'), key(28, '8'), key(25, '9'), key(29, '0'), key(27, '−'), key(24, '='), key(51, '⌫', 1.8)],
  [key(48, 'tab', 1.5), key(12, 'Q'), key(13, 'W'), key(14, 'E'), key(15, 'R'), key(17, 'T'), key(16, 'Y'), key(32, 'U'), key(34, 'I'), key(31, 'O'), key(35, 'P'), key(33, '['), key(30, ']'), key(42, '\\', 1.3)],
  [key(57, 'caps', 1.9), key(0, 'A'), key(1, 'S'), key(2, 'D'), key(3, 'F'), key(5, 'G'), key(4, 'H'), key(38, 'J'), key(40, 'K'), key(37, 'L'), key(41, ';'), key(39, "'"), key(36, 'return', 2)],
  [key(56, 'shift ⇧', 2.5), key(6, 'Z'), key(7, 'X'), key(8, 'C'), key(9, 'V'), key(11, 'B'), key(45, 'N'), key(46, 'M'), key(43, ','), key(47, '.'), key(44, '/'), key(60, '⇧ shift', 2.5)],
  [key(63, 'fn', 1.15), key(59, '⌃', 1.15), key(58, '⌥', 1.15), key(55, '⌘', 1.35), key(49, 'space', 5.2), key(54, '⌘', 1.35), key(61, '⌥', 1.15), key(62, '⌃', 1.15)]
]
// A PC keyboard: Ctrl outside the Windows key and Alt, no fn, and one Ctrl where a Mac has ⌃ and ⌘. The Windows key has
// no macOS code: the page's own (XP-104, 2026-12-22), and it reads as the system calls it.
const winKeys = [codeForName('SystemLeft')!, codeForName('SystemRight')!]
const winBottomRow: KeyCap[] = [key(55, '⌘', 1.25), key(winKeys[0], '', 1.1), key(58, '⌥', 1.1), key(49, 'space', 6), key(61, '⌥', 1.1),
  key(winKeys[1], '', 1.1), key(54, '⌘', 1.25)]
const rowsHere = (section: MacKeyboardSection) => section === 'main' && hostSystem() === 'win' ? [...mainRows.slice(0, -1), winBottomRow] : sectionRows[section]

const navigationRows: KeyCap[][] = [
  [key(105, 'F13'), key(107, 'F14'), key(113, 'F15'), key(106, 'F16')],
  [key(114, 'help'), key(115, 'home'), key(116, 'pg↑')],
  [key(117, 'del'), key(119, 'end'), key(121, 'pg↓')],
  [fixed(''), key(126, '↑'), fixed('')],
  [key(123, '←'), key(125, '↓'), key(124, '→')]
]

const keypadRows: KeyCap[][] = [
  [key(71, 'clear'), key(81, '='), key(75, '/'), key(67, '×')],
  [key(89, '7'), key(91, '8'), key(92, '9'), key(78, '−')],
  [key(86, '4'), key(87, '5'), key(88, '6'), key(69, '+')],
  [key(83, '1'), key(84, '2'), key(85, '3'), key(76, 'enter')],
  [key(82, '0', 2), key(65, '.'), fixed('')]
]

const otherRows: KeyCap[][] = [
  [key(64, 'F17'), key(79, 'F18'), key(80, 'F19'), key(90, 'F20'), key(72, t('key.volumeUpCap.name')), key(73, t('key.volumeDownCap.name')), key(74, t('key.mute.name')), key(110, t('key.menu.name'))],
  [key(10, 'ISO §'), key(93, 'JIS ¥'), key(94, 'JIS _'), key(95, 'JIS ,'), key(102, t('key.eisu.name')), key(104, 'かな')]
]

export const allMacKeyboardCodes = [...new Set(
  [...mainRows, ...navigationRows, ...keypadRows, ...otherRows].flatMap(row => row.flatMap(cap => cap.code === undefined ? [] : [cap.code]))
), ...winKeys]

export type MacKeyboardSection = 'main' | 'navigation' | 'keypad'
const sectionRows: Record<MacKeyboardSection, KeyCap[][]> = { main: mainRows, navigation: navigationRows, keypad: keypadRows }
const sectionLabels = { main: 'keyboard.main.label', navigation: 'keyboard.navigation.label', keypad: 'keyboard.keypad.label' } as const
/** How one cap with a code shows and what a click on it does (the picker's choice, the floating keyboard's focus).
 *  `name`: what a screen reader says for it, when not 「label（键码 code）」 (an emoji cap has no key code). */
export interface MacKeyLook { checked?: boolean; disabled?: boolean; label?: string; name?: string; className?: string; mark?: ReactNode; onClick?: () => void }

/** The Mac keyboard's caps: the main block, the function and arrow keys, the keypad. Shared by the key picker and the
 *  floating keyboard (X2). Every cap with a code carries it in `data-code`.
 *  KBD-SHIFT: `edit` changes a section's rows before they are drawn (the floating keyboard's 😊 cap beside fn); `rows`
 *  draws caps of the caller's own in the same look instead of the Mac sections (its emoji page), under `label`. */
export function MacKeyboardCaps({ sections = ['main', 'navigation', 'keypad'], look, edit, rows, label }: {
  sections?: readonly MacKeyboardSection[]; look: (code: number, cap: KeyCap) => MacKeyLook
  edit?: (section: MacKeyboardSection, rows: KeyCap[][]) => KeyCap[][]; rows?: KeyCap[][]; label?: string
}) {
  if (rows) return <div className="mac-keyboard-layout" data-sections="own">
    <div className="mac-keyboard-section mac-keyboard-main" aria-label={label}>{rows.map((row, index) => <MacKeyRow key={index} row={row} look={look} />)}</div>
  </div>
  return <div className="mac-keyboard-layout" data-sections={sections.join(' ')}>
    {sections.map(section => <div key={section} className={`mac-keyboard-section${section === 'main' ? ' mac-keyboard-main' : ''}`} aria-label={t(sectionLabels[section])}>
      {(edit ? edit(section, rowsHere(section)) : rowsHere(section)).map((row, index) => <MacKeyRow key={index} row={row} look={look} />)}
    </div>)}
  </div>
}

function MacKeyRow({ row, look, compact = false }: { row: KeyCap[]; look: (code: number, cap: KeyCap) => MacKeyLook; compact?: boolean }) {
  return <div className="mac-keyboard-keys">
    {row.map((cap, index) => {
      const style = { flexGrow: compact ? 0 : cap.width ?? 1 }
      if (cap.code === undefined) return <span className={`mac-keycap mac-keycap-fixed${cap.label ? '' : ' mac-keycap-empty'}`} style={style} key={`fixed-${index}`}>{cap.label}</span>
      const code = cap.code, shown = look(code, cap), label = shown.label ?? hostCap(code, cap.label) // XP-104: a modifier cap reads as the host system calls it (Ctrl / Alt on Windows); the code is the same
      return <button type="button" className={`mac-keycap${shown.className ? ` ${shown.className}` : ''}`} style={style} key={code} data-code={code}
        aria-label={shown.name ?? t('keyboard.cap.label', { label, code })}
        aria-pressed={shown.checked ?? false} disabled={shown.disabled} onClick={shown.onClick}>{label}{shown.mark}</button>
    })}
  </div>
}

export function MacKeyboardPicker({ name, value, values = [], allowedCodes, holdMode = false, multiple = false, onChange }: {
  name: string
  value: number | string | null
  values?: readonly number[]
  allowedCodes: readonly number[]
  holdMode?: boolean
  multiple?: boolean
  onChange: (code: number) => void
}) {
  const [open, setOpen] = useState(false)
  const allowed = new Set(allowedCodes)
  const selected = new Set(values)

  const look = (code: number): MacKeyLook => {
    // On Windows ⌃ is the Ctrl that ⌘ already is: one cap stands for both codes.
    const twin = hostTwin(code), chosen = (one: number) => multiple ? selected.has(one) : value === one
    const own = twin !== undefined && (chosen(twin) || !allowed.has(code)) ? twin : code, checked = chosen(own)
    return { checked, disabled: !allowed.has(own), mark: multiple && checked && <span className="mac-keycap-check" aria-hidden="true">✓</span>,
      onClick: () => { onChange(own); if (!multiple) setOpen(false) } }
  }

  return <>
    <SelectHead label={t(multiple ? 'keyboard.trigger.chord.label' : 'keyboard.trigger.key.label', { name })} expanded={open} onOpen={() => setOpen(true)}
      placeholder={multiple ? !values.length : value === null}
      shown={multiple ? values.length ? values.map(code => keySymbol(code).label).join(' + ') : t('keyboard.choose.action') : value === null ? t('keyboard.choose.action') : keySymbol(value).label} />
    {/* TASTE-520: a wide edit drawer over whatever opened it (a drawer itself, often); ○, Esc or a click beside it closes it,
        and the focus goes back to the trigger. */}
    {open && <Drawer wide help={{ title: t('keyboard.layout.title'), paragraphs: [{ text: t('keyboard.layout.hint') }] }} title={t(multiple ? 'keyboard.chord.title' : 'keyboard.key.title')} label={t('keyboard.dialog.label', { name })} onClose={() => setOpen(false)}>
      <div className="mac-keyboard-scroll"><MacKeyboardCaps look={look} /></div>
      <div className="mac-keyboard-extended"><span>{t('keyboard.other.title')}</span>{otherRows.map((row, index) => <MacKeyRow key={index} row={row} look={look} compact />)}</div>
      <p className="mac-keyboard-note">{multiple ? t('keyboard.chord.count.status', { count: values.length }) : holdMode ? '' : t('keyboard.key.grey.hint')}</p>
      {multiple && <div className="mac-keyboard-actions"><Button kind="primary" size="default" onClick={() => setOpen(false)}>{t('action.done.action')}</Button></div>}
    </Drawer>}
  </>
}
