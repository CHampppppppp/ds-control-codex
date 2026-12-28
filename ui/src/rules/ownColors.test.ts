// TASTE-307: the register of content colours is the only way a colour literal passes the style rules.
import { existsSync } from 'node:fs'
import { join } from 'node:path'
import { describe, expect, it } from 'vitest'
import { read, repo, withoutComments } from './scan'
import { exempt, styleRules, styleSources } from './style'
import { notColors, ownColors } from './ownColors'

const colorRule = styleRules.find(rule => rule.id === 'color')!
const literals = (file: string) => colorRule.lines(withoutComments(read(join(repo, file))), file)
/** The files that make up 3D: the stage and its materials, the controller scene, the lab's two scenes. */
const threeD = (file: string) => file.startsWith('ui/src/core/') || file.startsWith('ui/src/lab/') || file === 'ui/src/components/DualSenseScene.tsx'

describe('the register of content colours', () => {
  it('says what each entry is and why it is content, once per id and once per file', () => {
    for (const entry of ownColors) {
      expect(entry.what.length, entry.id).toBeGreaterThan(0)
      expect(entry.why.length, entry.id).toBeGreaterThan(10)
    }
    expect(new Set(ownColors.map(entry => entry.id)).size).toBe(ownColors.length)
    const files = ownColors.flatMap(entry => entry.files)
    expect(new Set(files).size).toBe(files.length)
    for (const file of files) expect(existsSync(join(repo, file)), file).toBe(true)
  })

  it('names the four content colours of design.md §3.10 and the light presets', () => {
    expect(ownColors.map(entry => entry.id)).toEqual(expect.arrayContaining(['lightBar', 'lightPresets', 'appIcons', 'gems', 'strokes']))
  })

  it('is the colour exemption: nothing passes the colour rule except registered files and literals that are not colours', () => {
    const registered = new Set(ownColors.flatMap(entry => entry.files))
    expect(Object.keys(exempt.color).filter(file => !registered.has(file) && !(file in notColors))).toEqual([])
  })

  it('leaves no colour literal in a 3D file outside the register', () => {
    const registered = new Set([...ownColors.flatMap(entry => entry.files), ...Object.keys(notColors)])
    expect(styleSources().filter(threeD).filter(file => !registered.has(file) && literals(file).length)).toEqual([])
  })
})
