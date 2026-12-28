// REC-LEVEL: the one level / waveform / timeline block.
import { describe, expect, it, vi } from 'vitest'
import { fireEvent, render, screen } from '@testing-library/react'
import { NOW_AT, SoundStrip, barLevel, liveTick, rulerTicks, soundStopLine, soundTime } from './soundStrip'
import { t } from '../i18n'

describe('SoundStrip', () => {
  it('reads mm:ss and mm:ss.cc', () => {
    expect(soundTime(65.432)).toBe('01:05.43')
    expect(soundTime(65.432, true)).toBe('01:05')
    expect(soundTime(-3)).toBe('00:00.00')
  })

  it('marks the ruler every 1, 2 or 5 × 10ⁿ seconds, about eight across', () => {
    expect(rulerTicks(20)).toEqual({ step: 5, marks: [0, 5, 10, 15, 20] })
    expect(rulerTicks(20, 4).step).toBe(1)
  })

  it('while recording: a dot, and it says it records and for how long', () => {
    const { container } = render(<SoundStrip label="x" peaks={[0.2, 0.9]} seconds={12.3} live clock={false} />)
    expect(container.querySelector('.b-sound-dot')).not.toBeNull()
    expect(screen.getByRole('img', { name: t('sound.recording.status', { time: '00:12' }) })).toBeTruthy()
  })

  it('in a row: a seek slider over the strip, with the time and the total', () => {
    const seek = vi.fn()
    render(<SoundStrip label={t('player.position.label')} peaks={[0.5, 0.5]} seconds={90} position={30} onSeek={seek} step={10} />)
    const slider = screen.getByRole('slider', { name: t('player.position.label') })
    expect(slider.getAttribute('data-pad-step')).toBe('10')
    expect(slider.getAttribute('aria-valuetext')).toBe(t('sound.position.status', { time: '00:30', total: '01:30' }))
    expect(screen.getByText('00:30 / 01:30')).toBeTruthy()
    fireEvent.change(slider, { target: { value: '40' } })
    expect(seek).toHaveBeenCalledWith(40)
  })

  it('a track lays the playhead at its place and keeps the page\'s own layers', () => {
    const { container } = render(<SoundStrip size="track" label="x" peaks={[]} seconds={10} position={2.5}><span data-testid="mine" /></SoundStrip>)
    expect((container.querySelector('.b-sound-playhead') as HTMLElement).style.left).toBe('25%')
    expect(screen.getByTestId('mine')).toBeTruthy()
  })

  it('a bar shows how loud its moment is, not its one highest cell', () => {
    // Speech: a peak at full scale in every bar, most of it far below (issue 32: every bar stood at the top).
    const speech = [1, 0.7, 0.4, 0.2, 0.1, 0.1, 0.3, 0.6]
    expect(barLevel(speech, 0, 8)).toBeGreaterThan(0.3)
    expect(barLevel(speech, 0, 8)).toBeLessThan(0.6)
    expect(barLevel([1, 1], 0, 2)).toBeLessThan(1)
    expect(barLevel([0.5], 3, 5)).toBe(0)
  })

  it('says in one line what stopped and why', () => {
    expect(soundStopLine('workshop', 'timeout')).toBe(t('sound.stop.line.error', { what: t('sound.stop.recording.name'), why: t('sound.stop.timeout.hint') }))
  })

  // FIX-1208: Voice Memos — a red line is "now"; no ground of its own; the words colour and 警 are the only inks.
  it('while recording: a head row with the dot, the heading and the clock; on 光 with tone acid', () => {
    const { container } = render(<SoundStrip label="x" peaks={[0.2]} seconds={75} live heading="12月8日 16:42" tone="acid" />)
    const head = container.querySelector('.b-sound-head')!
    expect(head.querySelector('.b-sound-dot')).not.toBeNull()
    expect(head.textContent).toBe('12月8日 16:4201:15')
    expect(container.querySelector('.b-sound')!.getAttribute('data-tone')).toBe('acid')
    expect(container.querySelector('.b-sound-seek')).toBeNull()
  })

  it('labels the live ruler so the times do not touch', () => {
    expect(liveTick(100)).toBe(1)
    expect(liveTick(40)).toBe(2)
    expect(liveTick(5)).toBe(15)
  })

  const drawn = () => {
    const fills: { style: string; alpha: number; x: number; w: number; h: number }[] = []
    const context = { setTransform() {}, clearRect() {}, fillText() {}, beginPath() {}, arc() {}, fill() {}, font: '', textBaseline: '', globalAlpha: 1, fillStyle: '',
      fillRect(x: number, _y: number, w: number, h: number) { fills.push({ style: context.fillStyle, alpha: context.globalAlpha, x, w, h }) } }
    vi.spyOn(HTMLCanvasElement.prototype, 'getContext').mockReturnValue(context as unknown as CanvasRenderingContext2D)
    return fills
  }

  it('draws in its words colour and the red playhead in 警, with no ground of its own', () => {
    const fills = drawn()
    const { container } = render(<div style={{ color: 'rgb(1, 2, 3)', ['--alert' as string]: 'rgb(200, 0, 0)' }}>
      <SoundStrip label="x" peaks={Array(100).fill(0.5)} seconds={1} position={0.5} onSeek={() => undefined} /></div>)
    expect(container.querySelector('canvas')).not.toBeNull()
    expect(fills.every(fill => fill.style === 'rgb(1, 2, 3)' || fill.style === 'rgb(200, 0, 0)')).toBe(true)
    expect(fills.some(fill => fill.w >= 600)).toBe(false)   // nothing paints the whole strip
    const head = fills.filter(fill => fill.style === 'rgb(200, 0, 0)')
    expect(head).toHaveLength(1); expect(head[0].x).toBe(299)   // 600 px (jsdom's fallback) × ½, two pixels wide
    expect(fills.some(fill => fill.x < 299 && fill.alpha === 1)).toBe(true)
    expect(fills.some(fill => fill.x > 301 && fill.style === 'rgb(1, 2, 3)' && fill.alpha < 1)).toBe(true)
    vi.restoreAllMocks()
  })

  it('while recording "now" stays put and the newest bar is just left of it', () => {
    const fills = drawn()
    render(<div style={{ color: 'rgb(1, 2, 3)', ['--alert' as string]: 'rgb(200, 0, 0)' }}><SoundStrip label="x" peaks={Array(300).fill(1)} seconds={3} live /></div>)
    const now = Math.round(600 * NOW_AT)
    expect(fills.find(fill => fill.style === 'rgb(200, 0, 0)')!.x).toBe(now - 1)
    const bars = fills.filter(fill => fill.style === 'rgb(1, 2, 3)' && fill.alpha === 1 && fill.w === 3)
    expect(Math.max(...bars.map(bar => bar.x + bar.w))).toBeLessThanOrEqual(now)
    expect(Math.max(...bars.map(bar => bar.x + bar.w))).toBeGreaterThan(now - 6)
    vi.restoreAllMocks()
  })

  it('while recording it runs on every frame between hand-overs, and stops running on a stalled feed', () => {
    const fills = drawn()
    const frames: FrameRequestCallback[] = []
    vi.stubGlobal('requestAnimationFrame', (callback: FrameRequestCallback) => { frames.push(callback); return frames.length })
    vi.stubGlobal('cancelAnimationFrame', () => undefined)
    vi.spyOn(performance, 'now').mockReturnValue(1000)
    render(<div style={{ color: 'rgb(1, 2, 3)', ['--alert' as string]: 'rgb(200, 0, 0)' }}><SoundStrip label="x" peaks={Array(300).fill(1)} seconds={3} live /></div>)
    const newest = () => {
      const bars = fills.filter(fill => fill.style === 'rgb(1, 2, 3)' && fill.alpha === 1 && fill.w === 3)
      return Math.max(...bars.map(bar => bar.x))
    }
    const still = newest()
    fills.length = 0; frames.shift()!(1050)   // 50 ms on: 480 px for 8 s is 60 px a second, so 3 px further left
    expect(newest()).toBeCloseTo(still - 3, 5)
    fills.length = 0; frames.shift()!(5000)   // nothing new for 4 s: it ran on at most 0.15 s, then waits
    expect(newest()).toBeCloseTo(still - 9, 5)
    vi.unstubAllGlobals(); vi.restoreAllMocks()
  })

  it('kept and playing it runs on every frame as while recording, leans towards a late report, jumps on a seek', () => {
    const fills = drawn()
    const frames: FrameRequestCallback[] = []
    vi.stubGlobal('requestAnimationFrame', (callback: FrameRequestCallback) => { frames.push(callback); return frames.length })
    vi.stubGlobal('cancelAnimationFrame', () => { frames.length = 0 })
    let clock = 1000
    vi.spyOn(performance, 'now').mockImplementation(() => clock)
    const strip = (position: number, playing = true) => <div style={{ color: 'rgb(1, 2, 3)', ['--alert' as string]: 'rgb(200, 0, 0)' }}>
      <SoundStrip label="x" peaks={Array(2000).fill(1)} seconds={20} kept playing={playing} position={position} onSeek={() => undefined} /></div>
    /** Where "now" is in the recording, read off a bar: 60 px a second, a bar every 5 px. */
    const at = () => { const bars = fills.filter(fill => fill.style === 'rgb(1, 2, 3)' && fill.w === 3 && fill.alpha === 1); return -bars[0].x / 60 }
    const step = (ms: number) => { clock += ms; fills.length = 0; frames.shift()!(clock); return at() }
    const { rerender } = render(strip(10))
    step(0)
    const from = at(), moves = Array.from({ length: 12 }, () => step(20))
    // The first bar drawn changes as bars leave on the left, so compare within one bar's width (1/12 s).
    const wrap = (value: number) => ((value % (1 / 12)) + 1 / 12) % (1 / 12)
    moves.forEach((value, i) => expect(wrap(value - from - 0.02 * (i + 1) + 1 / 24)).toBeCloseTo(1 / 24, 4))
    // The report says 10.20 where the bars are at 10.24: no step back, only a little slower.
    fills.length = 0; rerender(strip(10.2))
    const before = at(), after = step(20)
    expect(wrap(after - before)).toBeGreaterThan(0.01); expect(wrap(after - before)).toBeLessThan(0.02)
    // A seek is where it says at once; paused, it stands.
    fills.length = 0; rerender(strip(15, false))
    expect(wrap(at() - from - 5 + 1 / 24)).toBeCloseTo(1 / 24, 4)
    expect(frames).toHaveLength(0)
    vi.unstubAllGlobals(); vi.restoreAllMocks()
  })

  it('the thin line of the whole length goes anywhere in the recording; the bars go by their own moments', () => {
    const seek = vi.fn()
    const { container } = render(<SoundStrip label="x" peaks={Array(6000).fill(0.5)} seconds={60} kept overview position={30} onSeek={seek} />)
    const wave = container.querySelector('.b-sound-wave') as HTMLElement
    wave.getBoundingClientRect = () => ({ left: 0, top: 0, right: 500, bottom: 76, width: 500, height: 76 }) as DOMRect
    fireEvent(wave, new MouseEvent('pointerdown', { bubbles: true, clientX: 50, clientY: 70 }))
    expect(seek).toHaveBeenLastCalledWith(6)
    fireEvent(wave, new MouseEvent('pointerdown', { bubbles: true, clientX: 450, clientY: 30 }))
    expect(seek).toHaveBeenLastCalledWith(31)
    expect(container.querySelector('.b-sound-head')).toBeNull()
    expect(screen.getByText('00:30 / 01:00')).toBeTruthy()
  })
})
