import { describe, expect, it } from 'vitest'
import type { ControllerInputId } from '../contracts'
import { boardColumns, leaderLines, leadersCross, leaderTarget, pictureSpan, placeCallouts, textUnits, twoLines, untangle, type Box } from './callouts'

// A picture 400 wide at x 300 (y 20) in the figure, with three parts in its own pixels.
const drawing: Box = [300, 20, 400, 300]
const boxes = new Map<ControllerInputId, Box>([['leftTrigger', [60, 10, 50, 20]], ['buttonY', [300, 100, 20, 20]], ['leftStickClick', [120, 180, 40, 40]]])

describe('PROFILE-VIEW: lines from a callout to its key', () => {
  it('ends on the key’s side that faces the callout; a stick direction on that edge of the stick', () => {
    expect(leaderTarget('leftTrigger', 'left', boxes.get('leftTrigger')!)).toEqual([60, 20])
    expect(leaderTarget('buttonY', 'right', boxes.get('buttonY')!)).toEqual([320, 110])
    expect(leaderTarget('leftStickUp', 'left', boxes.get('leftStickClick')!)).toEqual([140, 180])
    expect(leaderTarget('leftStickDown', 'left', boxes.get('leftStickClick')!)).toEqual([140, 220])
    expect(leaderTarget('leftStickRight', 'left', boxes.get('leftStickClick')!)).toEqual([160, 200])
  })
  it('runs level from the column to just outside the controller’s parts, then straight to the key', () => {
    const lines = leaderLines([
      { input: 'leftTrigger', side: 'left', x: 280, y: 60 },
      { input: 'buttonY', side: 'right', x: 720, y: 140 },
      { input: 'leftStickUp', side: 'left', x: 280, y: 200 },
    ], drawing, boxes)
    expect(lines).toEqual([
      { input: 'leftTrigger', points: [[280, 60], [348, 60], [360, 40]] },
      { input: 'buttonY', points: [[720, 140], [632, 140], [620, 130]] },
      { input: 'leftStickUp', points: [[280, 200], [348, 200], [440, 200]] },
    ])
  })
  it('draws nothing for a key the picture does not have yet (the model still loading)', () => {
    expect(leaderLines([{ input: 'touchpad', side: 'right', x: 720, y: 40 }], drawing, boxes)).toEqual([])
  })
  it('swaps two callouts of a column whose lines would cross (PF-01)', () => {
    const order = untangle(['buttonY', 'leftTrigger'] as const, input => input, 'left', 280, [40, 120], drawing, boxes)
    expect(order).toEqual(['leftTrigger', 'buttonY'])
    const [one, other] = order.map((input, at) => leaderLines([{ input, side: 'left', x: 280, y: [40, 120][at] }], drawing, boxes)[0])
    expect(leadersCross(one, other)).toBe(false)
  })
})

describe('PF-01 §3.15.5: the board’s columns and the picture between them', () => {
  it('keeps both columns while the picture between them is wide enough, else gives the picture the whole width', () => {
    expect(pictureSpan(760, boardColumns.wide)).toEqual({ left: 124, width: 512 })
    expect(pictureSpan(640, boardColumns.wide)).toBeNull()
    expect(pictureSpan(574, boardColumns.narrow)).toEqual({ left: 112, width: 350 })
  })
  it('fits words in two lines with the press tag at the end of the second, cutting what is longer', () => {
    expect(textUnits('关闭 tab')).toBeCloseTo(2 + 0.55 * 4)
    expect(twoLines('切换控制另一台电脑', 7, 3)).toBe('切换控制另一台电脑')
    expect(twoLines('切换控制另一台电脑', 6, 4)).toBe('切换控制另一台…')
    expect(twoLines('复制', 6)).toBe('复制')
  })
  it('stands callouts as near their keys as it can, a step apart, and leaves out what does not fit', () => {
    expect(placeCallouts([50, 60, 300], 40, 280, 44)).toEqual([50, 94, 280])
    expect(placeCallouts([0, 0, 0, 0], 0, 88, 44)).toEqual([0, 44, 88])
  })
})
