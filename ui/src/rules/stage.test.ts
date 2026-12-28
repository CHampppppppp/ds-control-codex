// TASTE-309: docs/ui-rules.md §立体 step 1 as a check. A 3D scene goes through the stage (core/stage.ts): it is the only
// place that makes a WebGL renderer, and no scene paints a background of its own (the canvas is transparent over the slab).
import { join } from 'node:path'
import { describe, expect, it } from 'vitest'
import { files, named, read, repo, uiSource, withoutComments } from './scan'

const shipped = files(uiSource, ['.ts', '.tsx']).map(named)
  .filter(file => !file.startsWith('ui/src/preview/') && !file.startsWith('ui/src/test/') && !/\.test\.tsx?$/.test(file))
const code = (file: string) => withoutComments(read(join(repo, file)))

describe('ui-rules §立体', () => {
  it('makes a WebGL renderer only in the stage', () => {
    expect(shipped.filter(file => /new\s+WebGLRenderer\s*\(/.test(code(file))), '立体场景用 createStage()（ui/src/core/stage.ts），不自己建渲染器').toEqual(['ui/src/core/stage.ts'])
  })
  it('gives no scene a background of its own', () => {
    expect(shipped.filter(file => /\.background\s*=(?!=)/.test(code(file)) && /from 'three'/.test(code(file))), '画布是透明的，底下是斜板：不设 scene.background').toEqual([])
  })
})
