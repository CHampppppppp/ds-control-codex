// REMIND-WHEEL: the time wheel rolls like a phone's alarm, one click (`ratchet`) the moment each number lands in the band,
// as fast as the stick goes.
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { act, fireEvent, render, screen } from '@testing-library/react'
import { motionCues } from '../pad/cues'

const cues: [string, number | undefined][] = []
vi.mock('../pad/PadLayer', () => ({ usePadCue: () => (cue: string, pan?: number) => { cues.push([cue, pan]) } }))
const { TimeWheel, rollWheel, wheelSteps } = await import('./wheel')

const hold = (element: HTMLElement, on: boolean) => act(() => { element.dispatchEvent(new CustomEvent('padhold', { detail: on, bubbles: true })) })
const key = (element: HTMLElement, name: string) => fireEvent.keyDown(element, { key: name })
/** A key's step glides in first and clicks when it lands. */
const glide = () => act(() => { vi.advanceTimersByTime(wheelSteps.glide) })
const roll = (element: HTMLElement, name: string) => { key(element, name); glide() }

describe('TimeWheel', () => {
  beforeEach(() => { vi.useFakeTimers() })
  afterEach(() => { vi.useRealTimers() })

  it('a column goes round; a step out of the range does not happen', () => {
    expect(rollWheel(9 * 60 + 59, 1, 1, 0, 1439)).toEqual({ value: 9 * 60, round: true, stuck: false })
    expect(rollWheel(23 * 60, 0, 1, 0, 1439)).toEqual({ value: 0, round: true, stuck: false })
    expect(rollWheel(1, 1, -1, 1, 600)).toEqual({ value: 1, round: false, stuck: true })   // 0 小时 0 分 is not an interval
    expect(rollWheel(9 * 60 + 30, 0, 1, 1, 600).stuck).toBe(true)                        // past 10 hours
    expect(rollWheel(23 * 60 + 30, 0, 1, 0, 1440).stuck).toBe(true)                      // 24:30
    expect(rollWheel(23 * 60, 0, 1, 0, 1440).value).toBe(1440)                           // 24:00
  })

  it('✕ picks it up; ↑ ↓ roll with a ratchet tooth each, ← → choose the column; ✕ keeps it', () => {
    cues.length = 0
    const commit = vi.fn()
    render(<TimeWheel label="time" value={9 * 60 + 58} onCommit={commit} />)
    const wheel = screen.getByRole('button', { name: 'time' })
    expect(wheel.getAttribute('data-pad-hold')).toContain('ud:')
    hold(wheel, true)
    key(wheel, 'ArrowDown')
    expect(cues, 'no click while the number is still on its way').toEqual([])
    glide(); expect(cues).toEqual([['ratchet', -0.3]])
    key(wheel, 'ArrowDown'); key(wheel, 'ArrowRight')                                     // a key lands the step in flight
    expect(cues).toEqual([['ratchet', -0.3], ['ratchet', -0.3], ['select', 0.3]])
    key(wheel, 'ArrowRight'); expect(cues.at(-1)?.[0]).toBe('wall')
    roll(wheel, 'ArrowDown'); expect(cues.at(-1)).toEqual(['ratchet', 0.3])
    roll(wheel, 'ArrowDown'); expect(cues.at(-1)).toEqual(['edge', 0.3])                 // 59 → 00
    expect(wheel.getAttribute('aria-description')).toBe('11:00')
    expect(commit).not.toHaveBeenCalled()
    key(wheel, 'Enter'); hold(wheel, false)
    expect(commit).toHaveBeenCalledWith(11 * 60)
  })

  it('○ puts back what it was', () => {
    const commit = vi.fn()
    render(<TimeWheel label="back" value={600} onCommit={commit} />)
    const wheel = screen.getByRole('button', { name: 'back' })
    hold(wheel, true); roll(wheel, 'ArrowUp'); key(wheel, 'Escape'); hold(wheel, false)
    expect(commit).not.toHaveBeenCalled()
    expect(wheel.getAttribute('aria-description')).toBe('10:00')
  })

  it('the right stick rolls as fast as it is pushed: twice the push, twice the steps', () => {
    const steps = (dy: number) => {
      cues.length = 0
      const { unmount } = render(<TimeWheel label={`stick ${dy}`} value={0} max={1440} onCommit={() => undefined} />)
      const wheel = screen.getByRole('button', { name: `stick ${dy}` })
      hold(wheel, true)
      for (let frame = 0; frame < 30; frame++) act(() => { wheel.dispatchEvent(new CustomEvent('padscroll', { detail: { dx: 0, dy }, cancelable: true })) })
      unmount()
      return cues.filter(([cue]) => cue === 'ratchet' || cue === 'edge').length
    }
    expect(steps(wheelSteps.stick / 4)).toBe(7)
    expect(steps(wheelSteps.stick / 2)).toBe(15)
  })

  it('the numbers move with the stick, click as one lands, and fall back when it is let go half way', () => {
    cues.length = 0
    render(<TimeWheel label="follow" value={600} onCommit={() => undefined} />)
    const wheel = screen.getByRole('button', { name: 'follow' })
    const strip = () => wheel.querySelector('.b-wheel-strip') as HTMLElement
    const push = (dy: number) => act(() => { wheel.dispatchEvent(new CustomEvent('padscroll', { detail: { dx: 0, dy }, cancelable: true })) })
    hold(wheel, true)
    push(wheelSteps.stick / 2)
    expect(strip().style.transform).toBe('translateY(-14px)')                            // half way to the next number
    expect(cues).toEqual([])
    push(wheelSteps.stick / 2)
    expect(cues).toEqual([['ratchet', -0.3]])                                             // landed: the click, and the number
    expect(wheel.getAttribute('aria-description')).toBe('11:00')
    push(wheelSteps.stick / 3)
    act(() => { vi.advanceTimersByTime(wheelSteps.rest) })
    expect(strip().getAttribute('data-glide')).toBe('back')
    expect(strip().style.transform).toBe('')
    expect(cues).toHaveLength(1)
  })

  it('a step is a motion with its cue', () => {
    expect(motionCues.wheel.cue).toBe('ratchet')
  })
})
