// TASTE-406 · 动效和音圈配对：表里每一行的时长就是动效变量的时长，提示都在协议里；时刻出现时播一次 moment。
import { render } from '@testing-library/react'
import { describe, expect, it } from 'vitest'
import scale from '../theme/scale.json'
import { drawerOut } from '../blocks/drawer'
import { PadProvider } from './PadLayer'
import { Moment } from '../blocks/moment'
import { motionCues, useMomentCue } from './cues'
import type { PadCue, PadSender } from './protocol'

const sender = () => { const sent: PadCue[] = []; return { sent, sender: { cue: (cue: PadCue) => { sent.push(cue) }, focus: () => undefined, text: () => undefined } satisfies PadSender } }

describe('动效和音圈配对 (TASTE-406)', () => {
  it('每个事件的时长和它的动效一样，退场比进场快', () => {
    expect(motionCues.page.ms).toBe(scale.motion.page)
    expect(motionCues.section.ms).toBe(scale.motion.page)
    expect(motionCues.focus.ms).toBe(scale.motion.focus)
    expect(motionCues.drawerIn.ms).toBe(scale.motion.page)
    expect(motionCues.drawerOut.ms).toBe(drawerOut)
    expect(motionCues.drawerOut.ms).toBeLessThan(motionCues.drawerIn.ms)
    expect(motionCues.moment.ms).toBe(scale.motion.page)
    // Each event has its own cue, except that the value tick and focus are the engine's old ones.
    expect(new Set(Object.values(motionCues).map(row => row.cue)).size).toBe(Object.keys(motionCues).length)
  })

  it('时刻出现时播一次 moment，再出现再播', () => {
    const { sent, sender: own } = sender()
    const Moment = ({ open }: { open: boolean }) => { useMomentCue(open); return null }
    const view = render(<PadProvider sender={own} listen={() => () => undefined}><Moment open={false} /></PadProvider>)
    expect(sent).toEqual([])
    view.rerender(<PadProvider sender={own} listen={() => () => undefined}><Moment open /></PadProvider>)
    view.rerender(<PadProvider sender={own} listen={() => () => undefined}><Moment open /></PadProvider>)
    expect(sent).toEqual(['moment'])
    view.rerender(<PadProvider sender={own} listen={() => () => undefined}><Moment open={false} /></PadProvider>)
    view.rerender(<PadProvider sender={own} listen={() => () => undefined}><Moment open /></PadProvider>)
    expect(sent).toEqual(['moment', 'moment'])
  })

  it('the Moment block plays it as it appears; shown inline in a page it is quiet', () => {
    const { sent, sender: own } = sender()
    const quiet = render(<PadProvider sender={own} listen={() => () => undefined}><Moment inline label="空" title="还没有" /></PadProvider>)
    expect(sent).toEqual([])
    quiet.unmount()
    render(<PadProvider sender={own} listen={() => () => undefined}><Moment label="关" title="来不及" /></PadProvider>)
    expect(sent).toEqual(['moment'])
  })
})
