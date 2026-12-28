// ST-03 · 工坊 › 主题的四个场景 (STAGE design.md §3.2; approved-theme.png). The sample is 「扇盘总览 + 键位、提醒、设置三个
// 场景」 (TASTE §3.18): four small pages of light data, each built of the real blocks inside a theme scope, none of them
// a real page. Nothing in them acts: they are inert, out of the controller's walk, and touch no device, no configuration
// and no other page (themeSample.test.tsx). The overview is in themeSample.tsx.
//
// Each scene says which of its parts can be coloured: `sceneObjects` — a stable id (ST-04 opens the strip by it), the
// colour role it wears, and the outline the focus ring follows (§3.14.10). The canvas (themeCanvas.tsx) finds each part in
// the scene by its selector and lays its colour spot over it; switching scenes and picking colours are the canvas's.
//
// The frame around a scene (`SceneFrame`): the scene tabs (the only live thing in it), a notice count in 警, the scene, and
// a bottom bar in the bar's colours. The showcase (`ThemeSample`) shows the same frame, inert.
import { useLayoutEffect, useRef, useState, type ReactNode } from 'react'
import { ArrowRight, Bell } from 'lucide-react'
import { t } from '../i18n'
import { ThemeScope } from '../theme/ThemeScope'
import type { Theme } from '../theme'
import { DualSenseFirstFrame } from '../components/DualSenseFirstFrame'
import { PadKey } from '../components/input-icons/KeyGlyph'
import { Slab, useSlab, type SlabPlace } from './Slab'
import { Footer } from './Footer'
import { Segmented } from './choices'
import { SwitchRow, AmountRow, OpenRow } from './rows'
import { OptionGroup } from './options'
import { TextField } from './fields'
import { FieldError } from './layout'
import { ActionRow } from './actions'
import { Button } from './buttons'
import { Slice } from './slice'
import { Tag, Tags } from './tag'
import { Curve, OverviewScene, SceneTitle, none, sceneSize, useColumn, useMarkedRow } from './themeSample'
import './themeSample.css'

export type CanvasRole = 'paper' | 'ink' | 'slab' | 'acid' | 'alert'
/** The four scenes, in the order of their tabs. */
export const sceneIds = ['overview', 'keys', 'reminders', 'settings'] as const
export type SceneId = typeof sceneIds[number]

/**
 * How the focus ring follows a part (TB-06, §3.14.10): `page` inside the page's edges; `slab` along the slab's outline;
 * `wedge` along the chosen wedge; `line` along a line; `text` around its words only; `shape` along what it is (a slanted
 * piece's slant, a round thing's roundness, else its box).
 */
export type SceneOutline = 'page' | 'slab' | 'wedge' | 'line' | 'text' | 'shape'
/** One part of a scene that can be coloured. */
export interface SceneObject {
  /** Stable: `<scene>.<part>` (or `frame.<part>` for the frame around every scene). ST-04 and the tests address parts by it. */
  id: string
  role: CanvasRole
  outline: SceneOutline
  /** Where it is inside the scene's theme scope (the `index`th match). */
  selector: string
  index?: number
}

const page = (scene: SceneId): SceneObject => ({ id: `${scene}.paper`, role: 'paper', outline: 'page', selector: `[data-scene="${scene}"]` })
const slab = (scene: SceneId): SceneObject => ({ id: `${scene}.slab`, role: 'slab', outline: 'slab', selector: `[data-scene="${scene}"] svg[data-slab]` })
const rows = (scene: SceneId, index: number) => ({ selector: `[data-scene="${scene}"] .b-sample-rows .b-opt`, index })
const inScene = (scene: SceneId, selector: string, index?: number) => ({ selector: `[data-scene="${scene}"] ${selector}`, index })

/** The frame's parts, in every scene. */
export const frameObjects: readonly SceneObject[] = [
  { id: 'frame.notice', role: 'alert', outline: 'shape', selector: '.b-sample-count' },
  { id: 'frame.footer', role: 'ink', outline: 'shape', selector: '.b-sample-foot .b-footer' },
]

/**
 * Every scene's parts, back to front: the page and the slab under everything, then the small things (the mouse finds the
 * small one first). The ids are stable (ST-03 interface.md); a new part gets a new id, an old one is never reused.
 */
export const sceneObjects: Record<SceneId, readonly SceneObject[]> = {
  overview: [
    page('overview'), slab('overview'),
    { id: 'overview.hub', role: 'slab', outline: 'shape', ...inScene('overview', '.b-sample-fan-hub') },
    { id: 'overview.wedge', role: 'acid', outline: 'wedge', ...inScene('overview', '.b-sample-fan-on') },
    { id: 'overview.wire', role: 'ink', outline: 'line', ...inScene('overview', '.b-sample-wire-out') },
    { id: 'overview.title', role: 'ink', outline: 'text', ...inScene('overview', '.b-sample-title') },
    { id: 'overview.switch', role: 'acid', outline: 'shape', ...inScene('overview', '[role="switch"]') },
    { id: 'overview.amount', role: 'ink', outline: 'shape', ...rows('overview', 1) },
    { id: 'overview.curve', role: 'slab', outline: 'shape', ...inScene('overview', '.b-sample-curve-line') },
    { id: 'overview.flag', role: 'acid', outline: 'shape', ...inScene('overview', '.b-sample-flag') },
  ],
  keys: [
    page('keys'), slab('keys'),
    { id: 'keys.pad', role: 'acid', outline: 'shape', ...inScene('keys', '.b-sample-pad') },
    { id: 'keys.callout', role: 'slab', outline: 'text', ...inScene('keys', '.b-sample-callout') },
    { id: 'keys.title', role: 'ink', outline: 'text', ...inScene('keys', '.b-sample-title') },
    { id: 'keys.row', role: 'ink', outline: 'shape', ...rows('keys', 0) },
    { id: 'keys.focus', role: 'acid', outline: 'shape', ...rows('keys', 2) },
  ],
  reminders: [
    page('reminders'), slab('reminders'),
    { id: 'reminders.reading', role: 'slab', outline: 'text', ...inScene('reminders', '.b-sample-reading') },
    { id: 'reminders.title', role: 'ink', outline: 'text', ...inScene('reminders', '.b-sample-title') },
    { id: 'reminders.focus', role: 'acid', outline: 'shape', ...rows('reminders', 0) },
    { id: 'reminders.row', role: 'ink', outline: 'shape', ...rows('reminders', 1) },
    { id: 'reminders.off', role: 'ink', outline: 'shape', ...rows('reminders', 2) },
    { id: 'reminders.notice', role: 'alert', outline: 'shape', ...inScene('reminders', '.b-sample-notice .b-slice') },
    { id: 'reminders.tag', role: 'ink', outline: 'shape', ...inScene('reminders', '.b-sample-tags .b-tag', 0) },
    { id: 'reminders.overdue', role: 'alert', outline: 'shape', ...inScene('reminders', '.b-sample-tags .b-tag', 1) },
  ],
  settings: [
    page('settings'), slab('settings'),
    { id: 'settings.aim', role: 'acid', outline: 'shape', ...inScene('settings', '.b-sample-aim') },
    { id: 'settings.layers', role: 'paper', outline: 'shape', ...inScene('settings', '.b-sample-layers') },
    { id: 'settings.curve', role: 'slab', outline: 'shape', ...inScene('settings', '.b-sample-curve-line') },
    { id: 'settings.numeral', role: 'slab', outline: 'text', ...inScene('settings', '.b-sample-numeral') },
    { id: 'settings.title', role: 'ink', outline: 'text', ...inScene('settings', '.b-sample-title') },
    { id: 'settings.focus', role: 'acid', outline: 'shape', ...rows('settings', 0) },
    { id: 'settings.switch', role: 'ink', outline: 'shape', ...rows('settings', 1) },
    { id: 'settings.field', role: 'paper', outline: 'shape', ...inScene('settings', '.b-sample-field .b-field') },
    { id: 'settings.error', role: 'alert', outline: 'text', ...inScene('settings', '.b-sample-field .b-error') },
    { id: 'settings.primary', role: 'slab', outline: 'shape', ...inScene('settings', '.b-sample-press .b-action-row > *', 0) },
    { id: 'settings.secondary', role: 'ink', outline: 'shape', ...inScene('settings', '.b-sample-press .b-action-row > *', 1) },
    { id: 'settings.tag', role: 'slab', outline: 'shape', ...inScene('settings', '.b-sample-tags .b-tag[data-tone="solid"]') },
  ],
}

/** The slab of the three task scenes: its right edge a little left of the middle, leaning about the middle's height. */
const taskSlab: SlabPlace = frame => ({ l: null, r: frame.width * 0.46, at: frame.height / 2 })
/** The flat picture of the controller (core/dualsenseFlat.png): 860 × 584. */
const PAD = { width: 860, height: 584 } as const

/** 键位 · 白手柄在板上、按键标签，清单里一行焦点 (STAGE §3.2: 白手柄、斜面、按键和焦点). */
export function KeysScene({ size = sceneSize, looking }: SceneProps) {
  useSlab(taskSlab)
  const list = useRef<HTMLDivElement>(null)
  useMarkedRow(list, 2)
  const { column } = useColumn(size)
  const room = size.width * 0.46 - 96, width = Math.min(room, (size.height - 120) * PAD.width / PAD.height), height = width * PAD.height / PAD.width
  const top = Math.max(24, (size.height - height) / 2 - 24)
  return <div className="b-sample-page" data-scene="keys">
    <div className="b-sample-slab" aria-hidden="true"><Slab /></div>
    <div className="b-sample-on-slab" data-surface="slab">
      <div className="b-sample-pad" style={{ left: 40, top, width, height }}><DualSenseFirstFrame /></div>
      <span className="b-sample-callout" style={{ left: 40, top: top + height + 16 }}><PadKey id="cross" />{t('theme.sample.keys.cross.label')}</span>
    </div>
    <div className="b-sample-column" style={{ left: column }}>
      <SceneTitle title={t('theme.sample.keys.title')} looking={looking} />
      <div ref={list} className="b-sample-rows">
        <OptionGroup>
          <OpenRow title={<><PadKey id="triangle" />{t('theme.sample.keys.triangle.label')}</>} />
          <OpenRow title={<><PadKey id="circle" />{t('theme.sample.keys.circle.label')}</>} />
          <OpenRow title={<><PadKey id="cross" />{t('theme.sample.keys.cross.label')}</>} />
          <OpenRow title={<><PadKey id="square" />{t('theme.sample.keys.square.label')}</>} />
        </OptionGroup>
      </div>
    </div>
  </div>
}

/** 提醒 · 板上是下一次的时刻，纸上是今天的时间表、关着的一项、到点的通知和状态标签 (STAGE §3.2: 时间、通知和状态). */
export function RemindersScene({ size = sceneSize, looking }: SceneProps) {
  useSlab(taskSlab)
  const list = useRef<HTMLDivElement>(null)
  useMarkedRow(list, 0)
  const { column } = useColumn(size)
  return <div className="b-sample-page" data-scene="reminders">
    <div className="b-sample-slab" aria-hidden="true"><Slab /></div>
    <div className="b-sample-on-slab" data-surface="slab">
      <div className="b-sample-reading" style={{ left: 40, top: size.height / 2 - 96 }}>
        <strong>15:30</strong><span>{t('theme.sample.reminders.next.label')}</span><small>{t('theme.sample.reminders.daily.label')}</small>
      </div>
    </div>
    <div className="b-sample-column" style={{ left: column }}>
      <SceneTitle title={t('theme.sample.reminders.title')} looking={looking} />
      <div ref={list} className="b-sample-rows">
        <OptionGroup>
          <OpenRow title={t('theme.sample.reminders.next.label')} value="15:30" />
          <OpenRow title={t('theme.sample.reminders.walk.label')} value="16:00" />
          <SwitchRow title={t('theme.sample.reminders.sleep.label')} checked={false} onChange={none} />
        </OptionGroup>
      </div>
      <div className="b-sample-notice"><Slice fill="alert"><Bell aria-hidden="true" />{t('theme.sample.reminders.due.label')}</Slice></div>
      <div className="b-sample-tags"><Tags>
        <Tag tone="line">{t('theme.sample.reminders.off.label')}</Tag><Tag tone="alert">{t('theme.sample.reminders.late.label')}</Tag>
      </Tags></div>
    </div>
  </div>
}

/** 设置 · 板上是摇杆死区、加速倍率和响应曲线；纸上是滑杆、开关、输入框和它的错误、主次按钮、标签 (STAGE §3.2: 输入、开关、滑杆和曲线). */
export function SettingsScene({ size = sceneSize, looking }: SceneProps) {
  useSlab(taskSlab)
  const list = useRef<HTMLDivElement>(null)
  useMarkedRow(list, 0)
  const { at, column } = useColumn(size)
  const pages = [{ value: 'one', label: t('theme.sample.page.one.label') }, { value: 'two', label: t('theme.sample.page.two.label') }] as const
  // The page number sits in the slab's corner by the edge, clear of the curve beside it.
  const numeral = Math.max(40 + 200 + 12, Math.min(at(size.height), at(size.height - 80)) - 100)
  return <div className="b-sample-page" data-scene="settings">
    <div className="b-sample-slab" aria-hidden="true"><Slab /></div>
    <span className="b-sample-numeral" style={{ left: numeral }} aria-hidden="true">03</span>
    <div className="b-sample-on-slab" data-surface="slab">
      <div className="b-sample-aim" style={{ left: 40, top: 32 }}>
        <svg viewBox="0 0 120 120" aria-hidden="true">
          <circle className="b-sample-aim-ring" cx="60" cy="60" r="56" /><circle className="b-sample-aim-zone" cx="60" cy="60" r="20" />
          <path className="b-sample-aim-cross" d="M60 8V112M8 60H112" /><circle className="b-sample-aim-dot" cx="74" cy="48" r="7" />
        </svg>
        <span>{t('theme.sample.settings.dead.label')}<b>24%</b></span>
      </div>
      <div className="b-sample-layers" style={{ left: 40, top: 184 }}><Segmented label={t('theme.sample.pages.label')} value="one" onChange={none} options={pages} /></div>
      <Curve on="slab" value={50} box={{ left: 40, top: Math.max(240, size.height - 150), width: 200, height: 100 }} />
    </div>
    <div className="b-sample-column" style={{ left: column }}>
      <SceneTitle title={t('theme.sample.settings.title')} looking={looking} />
      <div ref={list} className="b-sample-rows">
        <OptionGroup>
          <AmountRow title={t('theme.sample.slider.label')} value={50} min={0} max={100} onCommit={none} />
          <SwitchRow title={t('theme.sample.settings.scroll.label')} checked onChange={none} />
        </OptionGroup>
      </div>
      <div className="b-sample-field">
        <TextField label={t('theme.sample.field.label')} value={t('theme.sample.field.label')} onCommit={none} />
        <FieldError>{t('theme.sample.warn.label')}</FieldError>
      </div>
      <div className="b-sample-press"><ActionRow>
        <Button kind="primary" onClick={none}>{t('theme.sample.primary.label')}<ArrowRight aria-hidden="true" /></Button>
        <Button onClick={none}>{t('theme.sample.secondary.label')}</Button>
      </ActionRow></div>
      <div className="b-sample-tags"><Tags>
        <Tag tone="line">{t('theme.sample.tag.label')}</Tag><Tag tone="soft">{t('theme.sample.tag.label')}</Tag><Tag tone="solid">{t('theme.sample.tag.label')}</Tag>
      </Tags></div>
    </div>
  </div>
}

interface SceneProps {
  /** The scene's own size: laid out at it (工坊 › 主题 gives its box over the scale). */
  size?: { width: number; height: number }
  /** The colour's name of the part looked at (said in the title's small line, never on the part). */
  looking?: string | null
}

/** One scene by its id. */
export function Scene({ id, ...props }: SceneProps & { id: SceneId }) {
  if (id === 'keys') return <KeysScene {...props} />
  if (id === 'reminders') return <RemindersScene {...props} />
  if (id === 'settings') return <SettingsScene {...props} />
  return <OverviewScene {...props} />
}

const sceneKeys = { overview: 'theme.sample.scene.overview.label', keys: 'theme.sample.scene.keys.label',
  reminders: 'theme.sample.scene.reminders.label', settings: 'theme.sample.scene.settings.label' } as const

/**
 * The frame around a scene: the tabs that change the scene (only the scene: every scene wears the same draft), a notice
 * count in 警, the scene, and a bottom bar as it is on every page. `onScene`: the tabs are live (工坊 › 主题); without it the
 * whole frame is a picture. The body and the bottom bar are always inert and out of the walk.
 */
export function SceneFrame({ scene, onScene, children }: { scene: SceneId; onScene?: (next: SceneId) => void; children: ReactNode }) {
  return <>
    <header className="b-sample-head">
      <Segmented label={t('theme.sample.scenes.label')} value={scene} onChange={onScene ?? none}
        options={sceneIds.map(id => ({ value: id, label: t(sceneKeys[id]) }))} />
      <span className="b-sample-hud" inert data-pad-skip="" aria-hidden="true"><Slice fill="alert" className="b-sample-count"><Bell size={14} aria-hidden="true" />2</Slice></span>
    </header>
    {children}
    <div className="b-sample-foot" inert data-pad-skip="" aria-hidden="true">
      <Footer inline said={t('theme.sample.foot.hint')} hints={[['confirm', t('pad.hint.select.action')], ['back', t('pad.hint.leave.action')]]} />
    </div>
  </>
}

/**
 * A scene wearing `theme` in its frame, all of it a picture (the blocks showcase; the tests). It takes the width it is given
 * and keeps the scene's proportions.
 */
export function ThemeSample({ theme, label, scene = 'overview' }: { theme: Theme; label?: string; scene?: SceneId }) {
  const box = useRef<HTMLElement>(null), inner = useRef<HTMLDivElement>(null)
  const [fit, setFit] = useState({ scale: 1, height: 0 })
  useLayoutEffect(() => {
    const element = box.current, frame = inner.current
    if (!element || !frame) return
    const measure = () => {
      const width = element.clientWidth, scale = width > 0 ? width / sceneSize.width : 1, height = frame.offsetHeight * scale
      setFit(now => now.scale === scale && now.height === height ? now : { scale, height })
    }
    measure()
    const watch = typeof ResizeObserver === 'function' ? new ResizeObserver(measure) : null
    watch?.observe(element)
    return () => watch?.disconnect()
  }, [])
  return <figure ref={box} className="b-sample-fit" aria-label={label ?? t('theme.sample.label')} style={fit.height ? { height: fit.height } : undefined}>
    <div ref={inner} className="b-sample-frame" inert data-pad-skip="" style={{ width: sceneSize.width, transform: `scale(${fit.scale})` }}>
      <ThemeScope theme={theme} className="b-sample">
        <SceneFrame scene={scene}>
          <div className="b-sample-body" style={{ width: sceneSize.width, height: sceneSize.height }}><Scene id={scene} /></div>
        </SceneFrame>
      </ThemeScope>
    </div>
  </figure>
}
