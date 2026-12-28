import { expect, it } from 'vitest'
import { PerspectiveCamera, Vector3 } from 'three'
import { screenToWorld } from './scene'

it('keeps input left and up relative to the viewer throughout an orbit', () => {
  const camera = new PerspectiveCamera(50, 1, 0.01, 100)
  const target = new Vector3()
  for (const angle of [0, Math.PI / 2, Math.PI, 2 * Math.PI]) {
    camera.position.set(4 * Math.sin(angle), 2, 4 * Math.cos(angle))
    camera.lookAt(target)
    camera.updateMatrixWorld()
    const left = screenToWorld(new Vector3(-1, 0, 0), camera, target).project(camera)
    const up = screenToWorld(new Vector3(0, 1, 0), camera, target).project(camera)
    expect(left.x).toBeLessThan(0)
    expect(left.y).toBeCloseTo(0)
    expect(up.y).toBeGreaterThan(0)
    expect(up.x).toBeCloseTo(0)
  }
})

it('takes every colour from the theme, except the ink (TASTE-305)', async () => {
  const { readFileSync } = await import('node:fs')
  const { join } = await import('node:path')
  const source = readFileSync(join(__dirname, 'scene.ts'), 'utf8')
  expect(source.match(/#[0-9a-f]{3,8}\b|0x[0-9a-f]{6}\b|Light\(/gi) ?? []).toEqual([])
})
