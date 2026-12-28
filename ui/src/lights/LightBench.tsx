// CFG-LIGHT · Workshop「灯光」小页：一张工作台，上面只有「正在做的这一个灯」——某个状态的颜色、效果、周期、亮度和玩家灯。
// - 一眼能看懂：最上面一块色板按真实的亮度动，下面一条图画出几秒内亮度怎么变；连着手柄时手柄上同时在亮（预览）。
// - 预览：本页显示着、手柄连着、开关开着时，每 0.5 秒续一次（`lightPreview`）；翻走小页、离开 Workshop、关掉开关时马上结束，
//   页面卡住或断开时 App 1.5 秒内（断开时立刻）自己回到真实的灯。总开关关着时手柄保持橙色，不预览。
// - 用在哪：状态的优先级、外部脚本用哪个状态、每个 App 的正常颜色，都在设置页（手柄 › 灯条）里配。
// - 手柄：没有曲线点，所以不用点编辑键；← → 调数值，✕ 选，△ 存回这个状态（按键说明在底栏）。
import { useEffect, useMemo, useRef, useState } from 'react'
import { RotateCcw, Save } from 'lucide-react'
import type { WorkshopContext } from '../workshop/registry'
import type { BridgeClient } from '../bridge'
import { colorPattern, lightEffects, lookRanges, type LightLook } from '../contracts/lights'
import { ActionRow, Button, Card, Hint, Inline, Notice, Row, Rows, Segmented, Select, SettingsColumn, SlabPanel, Slider, SwatchField, Switch, TextField } from '../blocks'
import { unsavedQuestion } from '../workshop/unsaved'
import { brightnessAt, effectLabels, labelOf, lightBlock, lookOf, players, priorityOf, sameLook, shownColor, stateDefaults, themeLight, useLightPreview, useShown } from './model'
import { useUndo } from '../pad/undo'
import { t } from '../i18n'
import { usePens } from '../theme/pens'
import { LIGHT_OFF, PLAYER_LIT, palette } from './palette'

type Props = Pick<WorkshopContext, 'model' | 'intent' | 'emit' | 'done' | 'changed'> & { client: BridgeClient }

/** L-1: what each effect does, one line under the effect row (闪烁 is the square wave people looked for). */
// TASTE-701: an effect's name says what it does; only 「沿用」 needs its sentence, and (L-1) 方波闪烁 its period and lit share.
const effectHints: Partial<Record<LightLook['effect'], string>> = {
  inherit: t('light.inherit.effect.hint'),
  blink: t('light.effect.blink.hint'),
}
// 灯的颜色是内容（自带色），在 palette.ts，理由写在那里；图的底是灭着的灯，线是灯的颜色，线宽从画笔拿。

export function LightBench({ model, client, intent, emit, done, changed }: Props) {
  const states = stateDefaults(model)
  const [name, setName] = useState(() => intent?.open || 'normal')
  // An unknown state from the request falls back to「正常」once the catalog is here.
  useEffect(() => { if (states.length && !states.some(s => s.name === name)) setName('normal') }, [states, name])
  const saved = lookOf(model, name)
  const [look, setLook] = useState<LightLook | null>(saved)
  const [message, setMessage] = useState<{ text: string; error?: boolean } | null>(null)
  const [previewOn, setPreviewOn] = useState(true)
  const [shown, setShown] = useState(true)
  const root = useRef<HTMLDivElement>(null)
  useShown(root, setShown)
  const timed = states.find(s => s.name === name)?.timed ?? false
  const factory = states.find(s => s.name === name)?.look
  const dirty = !!look && !!saved && !sameLook(look, saved)
  const connected = model.snapshot?.connection.state === 'connected'
  // TASTE-605: 「跟着主题」 — 「正常」 wears the theme's 光, so its own colour is greyed while the switch is on.
  const offer = useUndo()
  const following = themeLight(model) !== null
  const themed = following && name === 'normal'
  const follow = (on: boolean) => {
    void model.applyParameter('light.followTheme', on || undefined)
    emit(on ? 'play' : 'stop')
    offer(t(on ? 'light.followTheme.on.status' : 'light.followTheme.off.status'), () => void model.applyParameter('light.followTheme', on ? undefined : true))
  }

  // The catalog arrives after the first render: start from the saved look once it is there.
  useEffect(() => { if (!look && saved) setLook(saved) }, [look, saved])
  useEffect(() => { changed(dirty); return () => changed(false) }, [dirty, changed])

  const color = look ? shownColor(model, name, look) : LIGHT_OFF
  const preview = useMemo(() => look && { ...look, color }, [look, color])
  useLightPreview(client, preview, previewOn && shown && connected)

  const edit = (next: Partial<LightLook>) => { if (look) { setLook({ ...look, ...next }); emit('select') } }
  /** ST-12: another state over unsaved work asks first, as the voice editor does. */
  const pick = async (next: string) => {
    if (next === name || dirty && !await model.confirmDiscard(unsavedQuestion([t('workshop.tool.light.name')]))) return
    setName(next); setLook(lookOf(model, next)); setMessage(null); emit('open')
  }
  const save = async () => {
    if (!look) { emit('save-failed'); return }
    const others = { ...(lightBlock(model).states ?? {}) }
    if (factory && sameLook(look, factory)) delete others[name]; else others[name] = look
    const ok = await model.applyParameter('light.states', others)
    setMessage(ok ? { text: t('light.save.done.status', { name: labelOf(model, name) }) }
      : { text: model.field('light.states') ?? t('trigger.save.failed.error'), error: true })
    emit(ok ? 'saved' : 'save-failed')
    if (ok && intent) await done({ path: name })
  }
  const discard = () => { if (saved) { setLook(saved); setMessage(null); emit('undo') } }
  const reset = () => { if (factory) { setLook(factory); setMessage({ text: t('light.reset.status') }); emit('remove') } }

  // Same root element either way, so `useShown` keeps watching it once the catalog arrives.
  if (!look) return <div ref={root}><SettingsColumn><Hint>{t('light.unavailable.hint')}</Hint></SettingsColumn></div>
  const effect = look.effect
  const ranged = effect !== 'inherit'
  const percent = (value: number) => `${Math.round(value * 100)}%`
  const plain = (value: number) => `${+value.toFixed(2)}`
  /** A value row: applies while it is dragged (the controller shows it at once) and when it is put down. */
  const range = (label: string, value: number, [min, max]: readonly [number, number], step: number, apply: (next: number) => void, format = plain) =>
    <Row title={label}><Slider label={label} value={value} min={min} max={max} step={step} format={format} live onCommit={apply} /></Row>
  const lit = look.player === 'inherit' ? [false, false, false, false, false] : players(look.player)
  // L-1: 方波闪烁 right after 常亮 (the two plain ones first), then the ones that swell.
  const effects = ['inherit', 'solid', 'blink', ...lightEffects.filter(e => e !== 'solid' && e !== 'blink')] as const
  // ST-12 (STAGE 编辑画布): the lamp is the canvas — its bar, its five player lights and how bright it is over a few seconds;
  // beside it the look, under it which state and the one row of actions. L-1: every effect is in sight (a segmented row, not
  // a menu), and the line under it says what the chosen one does (方波闪烁: the period and how much of it is lit).
  return <div ref={root}>
    <SlabPanel canvas label={t('workshop.tool.light.name')} title={labelOf(model, name)}
      hint={connected ? effectLabels[effect] : t('light.disconnected.hint')}
      reading={effect === 'breathe' || effect === 'blink' ? t('light.period.reading.status', { seconds: look.period.toFixed(1) }) : effect === 'inherit' ? undefined : percent(look.max)}
      foot={<>
        <Inline>
          <Select label={t('light.state.label')} value={name} onValueChange={next => void pick(next)}>
            {priorityOf(model).map(s => <option key={s} value={s}>{labelOf(model, s)}</option>)}
          </Select>
          <Button disabled={!factory || sameLook(look, factory)} icon={<RotateCcw size={14} aria-hidden="true" />} onClick={reset}>{t('light.reset.action')}</Button>
        </Inline>
        {message && <Notice tone={message.error ? 'error' : undefined}>{message.text}</Notice>}
        <ActionRow spread>
          <Button size="default" disabled={!dirty} onClick={discard}>{t('workshop.discard.action')}</Button>
          <Button kind="primary" size="default" data-pad-primary="" disabled={!dirty && !intent} icon={<Save size={14} aria-hidden="true" />} onClick={() => void save()}>
            {intent ? t('light.save.back.action') : t('light.save.action', { name: labelOf(model, name) })}
          </Button>
        </ActionRow>
      </>}
      side={<>
        <Card title={t('light.look.title')}>
          <Rows>
            <Row title={t('light.effect.label')} hint={effectHints[effect]}>
              <Segmented label={t('light.effect.label')} value={effect} onChange={next => edit({ effect: next as LightLook['effect'] })}
                options={effects.map(e => ({ value: e, label: effectLabels[e] }))} />
            </Row>
            <Row title={t('light.color.label')} hint={themed ? t('light.followTheme.color.hint') : look.color === 'inherit' ? t('light.inherit.color.hint') : undefined}>
              <Inline label={t('light.color.label')}>
                {/* 「沿用」时没有哪一格颜色是选中的：点任何一格（包括正好是沿用来的那个颜色）都算选它。 */}
                <SwatchField label={t('light.color.label')} colors={palette} none={t('light.effect.inherit.name')} disabled={themed} value={look.color === 'inherit' ? null : look.color} onCommit={next => edit({ color: next ?? 'inherit' })} />
                <TextField label={t('light.hex.label')} disabled={themed} value={look.color === 'inherit' ? '' : look.color} placeholder="#rrggbb" maxLength={7} width="7em"
                  onCommit={typed => { const next = typed.trim().toLowerCase(); if (colorPattern.test(next)) edit({ color: next }) }} />
              </Inline>
            </Row>
            {(effect === 'breathe' || effect === 'blink') && range(t('light.period.label'), look.period, lookRanges.period, 0.1, v => edit({ period: v }))}
            {effect === 'blink' && range(t('light.duty.label'), look.duty, lookRanges.duty, 0.05, v => edit({ duty: v }), percent)}
            {ranged && effect !== 'solid' && range(t('light.min.label'), look.min, lookRanges.min, 0.05, v => edit({ min: Math.min(v, look.max) }), percent)}
            {ranged && range(effect === 'solid' ? t('light.brightness.label') : t('light.max.label'), look.max, lookRanges.max, 0.05, v => edit({ max: Math.max(v, effect === 'solid' ? 0 : look.min) }), percent)}
            {effect === 'reactive' && range(t('light.curve.label'), look.curve, lookRanges.curve, 0.1, v => edit({ curve: v }))}
            {timed && <Row title={t('light.duration.title')} hint={look.duration == null ? t('light.duration.follow.hint') : undefined}>
              <Switch label={t('light.duration.custom.label')} checked={look.duration != null} onChange={on => edit({ duration: on ? (factory?.duration ?? 1) : undefined })} />
            </Row>}
            {timed && look.duration != null && range(t('light.duration.label'), look.duration, lookRanges.duration, 0.05, v => edit({ duration: v }))}
            {/* 5 颗玩家灯：每颗一个开关；「沿用」用下面那个状态的。 */}
            <Row title={t('light.player.label')} hint={lightBlock(model).playerLEDs === true ? undefined : t('light.player.off.hint')}>
              <Inline label={t('light.player.label')}>
                <Button kind={look.player === 'inherit' ? 'primary' : 'secondary'} pressed={look.player === 'inherit'} onClick={() => edit({ player: look.player === 'inherit' ? '00000' : 'inherit' })}>{t('light.effect.inherit.name')}</Button>
                {lit.map((on, i) => <Switch key={i} label={t('light.player.led.label', { index: i + 1 })} checked={on}
                  onChange={() => edit({ player: lit.map((v, j) => (j === i ? !v : v) ? '1' : '0').join('') })} />)}
              </Inline>
            </Row>
          </Rows>
        </Card>
        <Card title={t('light.preview.label')}>
          <Rows>
            <Row title={t('light.preview.label')}>
              <Switch label={t('light.preview.label')} checked={previewOn} onChange={on => { setPreviewOn(on); emit(on ? 'play' : 'stop') }} />
            </Row>
            <Row title={t('light.followTheme.label')} hint={following ? t('light.followTheme.hint') : undefined}>
              <Switch label={t('light.followTheme.label')} checked={following} onChange={follow} />
            </Row>
          </Rows>
        </Card>
      </>}>
      <LightPicture look={look} color={color} lit={lit} />
    </SlabPanel>
  </div>
}

/** 灯条跟着真实亮度动，下面五颗玩家灯（分区）；右边画 4 秒（或两个周期）内的亮度，铺满画布。画布按 devicePixelRatio 清晰绘制。 */
function LightPicture({ look, color, lit }: { look: LightLook; color: string; lit: boolean[] }) {
  const canvas = useRef<HTMLCanvasElement>(null)
  const swatch = useRef<HTMLDivElement>(null)
  const pen = usePens()
  const [size, setSize] = useState('')   // redraws when the canvas is another size
  useEffect(() => {
    const node = canvas.current
    if (!node || typeof ResizeObserver !== 'function') return
    const watch = new ResizeObserver(() => setSize(`${node.clientWidth}x${node.clientHeight}`)); watch.observe(node)
    return () => watch.disconnect()
  }, [])
  const seconds = look.effect === 'breathe' || look.effect === 'blink' ? Math.max(2, Math.min(12, look.period * 2)) : 4
  useEffect(() => {
    const node = canvas.current, ctx = node?.getContext?.('2d')
    if (!node || !ctx) return
    const ratio = window.devicePixelRatio || 1, width = node.clientWidth || 600, height = node.clientHeight || 240
    node.width = Math.round(width * ratio); node.height = Math.round(height * ratio)
    ctx.setTransform(ratio, 0, 0, ratio, 0, 0)
    ctx.clearRect(0, 0, width, height)
    // The lamp's own colours on an unlit lamp: on the slab a blue light would vanish into a blue theme.
    ctx.fillStyle = LIGHT_OFF; ctx.fillRect(0, 0, width, height)
    ctx.strokeStyle = color; ctx.globalAlpha = 0.4; ctx.lineWidth = pen.width.hair
    for (const level of [0.5, 1]) { const y = height - 4 - level * (height - 8); ctx.beginPath(); ctx.moveTo(0, y); ctx.lineTo(width, y); ctx.stroke() }
    ctx.globalAlpha = 1
    ctx.beginPath(); ctx.moveTo(0, height)
    for (let x = 0; x <= width; x += 1) ctx.lineTo(x, height - 4 - brightnessAt(look, x / width * seconds) * (height - 8))
    ctx.lineTo(width, height); ctx.closePath()
    ctx.fillStyle = color; ctx.globalAlpha = 0.35; ctx.fill(); ctx.globalAlpha = 1
    ctx.strokeStyle = color; ctx.lineWidth = pen.width.line; ctx.stroke()
  }, [look, color, seconds, pen, size])
  useEffect(() => {
    let frame = 0
    const start = performance.now()
    const tick = (now: number) => {
      if (swatch.current) swatch.current.style.opacity = String(Math.max(0.04, brightnessAt(look, (now - start) / 1000)))
      frame = requestAnimationFrame(tick)
    }
    frame = requestAnimationFrame(tick)
    return () => cancelAnimationFrame(frame)
  }, [look])
  return <div className="light-picture" aria-label={`${effectLabels[look.effect]} · ${color}`}>
    <div className="light-swatch-big" style={{ background: LIGHT_OFF }}><div ref={swatch} style={{ background: color }} /></div>
    <div className="light-leds" aria-hidden="true">{lit.map((on, i) => <span key={i} className="light-led" style={{ background: on ? PLAYER_LIT : LIGHT_OFF }} />)}</div>
    <div className="light-graph-box"><canvas ref={canvas} className="light-graph" aria-hidden="true" /></div>
    <Hint>{t('light.graph.status', { seconds })}{look.effect === 'reactive' ? t('light.graph.reactive.status') : ''}</Hint>
  </div>
}

