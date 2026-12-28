// CFG-TRIGGER：从实验室（ds-control-voicecoil @ 9f0ab4e）lab-ui/src/triggers/calibration.edges.test.ts 原样搬来。
// 扳机校准的边界情况（A8 补充，本仓新增）：上游用例在 calibration.test.ts。
import { describe, expect, it } from 'vitest'
import { fitLine, travelToZone, type WallHold } from './calibration'

describe('trigger calibration · edges', () => {
  it('cannot fit a line through holds that all sit on one wall', () => {
    const holds: WallHold[] = [0.31, 0.3, 0.32].map((value) => ({ zone: 3, side: 'R2', value }))
    expect(fitLine(holds)).toBeNull()
  })

  it('a zone of zero width maps to its start; beyond the last zone is 10', () => {
    const zones = [0, 0.1, 0.2, 0.2, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9]
    expect(travelToZone(0.2, zones)).toBe(2)
    expect(travelToZone(1.5, zones)).toBe(10)
    expect(travelToZone(-1, zones)).toBe(0)
  })
})
