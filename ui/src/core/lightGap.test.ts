import { BoxGeometry } from 'three'
import { describe, expect, it } from 'vitest'
import { gapGeometry } from './lightGap'

describe('the lit gap beside the touchpad', () => {
  it('is beside the pad on both sides and never reaches over its face', () => {
    const at = gapGeometry(new BoxGeometry(0.8, 0.4, 0.1, 8, 24)).getAttribute('position'), xs = Array.from({ length: at.count }, (_, i) => at.getX(i))
    expect(Math.min(...xs.map(Math.abs))).toBeGreaterThan(0.36)
    expect(Math.max(...xs)).toBeCloseTo(-Math.min(...xs), 5)
  })
})
