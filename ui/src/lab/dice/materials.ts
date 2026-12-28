// LAB-DICE: what the dice and the box are made of. Their colours are their own (design.md §3.10 rule 4: a ruby is red
// and a wooden box brown in every theme); the lines of light on the box are the theme's (TASTE-306, REFIT). A material is a look (how the renderer draws it) and a feel (which
// material of the haptics library a hit on it sounds like, and how high). Adding one is one entry here and its name in
// the dictionary.
import type { MeshPhysicalMaterialParameters } from 'three'
import type { Tuning } from './physics'

export const boxes = ['glass', 'metal', 'wood', 'rubber'] as const
export type Box = typeof boxes[number]

export const gems = ['ruby', 'sapphire', 'emerald', 'spessartine', 'pinkDiamond', 'whiteDiamond', 'obsidian', 'metal'] as const
export type Gem = typeof gems[number]

export interface GemLook {
  /** The body of the die. */
  body: MeshPhysicalMaterialParameters
  /** What is printed on it (it glows), and how strongly. */
  ink: string
  glow: number
  /** The faint light the whole die gives off: the colour behind the printing. Black: none. */
  inner: string
  /** The line of light along its edges, and its strength; 0: none. */
  edge: string
  edgeGlow: number
  /** The light it throws on the floor, 0…1; 0: none. */
  halo: number
  /** A hit of one die on another: a material of the haptics library, and its pitch. */
  feel: { material: string; pitch: number }
}

/** A cut stone: coloured glass, clear-coated, lit a little from within. `clear` 0…1: how far one sees into it. */
const stone = (colour: number, deep: number, ink: string, inner: string, edge: string, clear = 0.62): GemLook => ({
  body: { color: colour, metalness: 0.05, roughness: 0.03, transmission: clear, thickness: 0.012, ior: 1.76, attenuationColor: deep, attenuationDistance: 0.014 + (clear - 0.62) * 0.09, clearcoat: 1, clearcoatRoughness: 0.02, envMapIntensity: 5, iridescence: 0.2, iridescenceIOR: 1.4 },
  ink, glow: 1.5, inner, edge, edgeGlow: 2.8, halo: 0.55, feel: { material: 'glass', pitch: 1 },
})
/** A diamond: nearly clear, a high index, and fire. */
const diamond = (colour: number, deep: number, ink: string, inner: string, edge: string, pitch: number): GemLook => ({
  body: { color: colour, metalness: 0, roughness: 0.01, transmission: 0.94, thickness: 0.012, ior: 2.4, dispersion: 6, attenuationColor: deep, attenuationDistance: 0.06, clearcoat: 1, clearcoatRoughness: 0, envMapIntensity: 3.2, iridescence: 0.7, iridescenceIOR: 1.6, specularIntensity: 1 },
  ink, glow: 0.95, inner, edge, edgeGlow: 0.9, halo: 0.18, feel: { material: 'glass', pitch },
})

export const gemLooks: Record<Gem, GemLook> = {
  ruby: stone(0xff2244, 0xe00028, '#ffb4b8', '#4a0014', '#ff2f4f'),
  // Lighter and clearer than the ruby: these two read as solid colour otherwise.
  sapphire: stone(0x6aa2ff, 0x1450e8, '#d6e6ff', '#000c2c', '#4d8bff', 0.9),
  emerald: stone(0x52f0a4, 0x06a85a, '#d2ffe8', '#001c0e', '#2bea90', 0.9),
  spessartine: stone(0xff7d1c, 0xe04c00, '#ffe2b8', '#4a1c00', '#ff8a2a'),
  pinkDiamond: diamond(0xffc4e2, 0xff7fbe, '#ffffff', '#2a0a1c', '#ff9fd2', 1.15),
  whiteDiamond: diamond(0xf4f8ff, 0xd8ecff, '#e6f7ff', '#05070a', '#dcefff', 1.22),
  // Volcanic glass: smoky and dark, but glass — one sees into it. Violet in its printing.
  obsidian: {
    body: { color: 0x9a94b4, metalness: 0, roughness: 0.04, transmission: 0.88, thickness: 0.012, ior: 1.5, attenuationColor: 0x3a2f58, attenuationDistance: 0.013, clearcoat: 1, clearcoatRoughness: 0.03, envMapIntensity: 4 },
    ink: '#cdbcff', glow: 1.6, inner: '#000000', edge: '#8f6dff', edgeGlow: 2, halo: 0.25, feel: { material: 'stone', pitch: 1.15 },
  },
  // Polished steel: no light of its own but its printing, in red.
  metal: {
    body: { color: 0x8f9aa8, metalness: 1, roughness: 0.24, clearcoat: 0.5, clearcoatRoughness: 0.15, envMapIntensity: 1.8 },
    ink: '#ff1a34', glow: 1.7, inner: '#000000', edge: '#ff3a50', edgeGlow: 0.9, halo: 0, feel: { material: 'metal', pitch: 1.1 },
  },
}


/**
 * A box is made of something, and that is its colour (REFIT: as the gems, a wooden box is brown in every theme; only the
 * lines of light on it are the theme's). A surface is `[colour, roughness, metalness]`.
 */
export type Surface = [color: number, roughness: number, metalness: number]

export interface BoxLook {
  /** The floor, the bevel round it and the frame round the top. */
  floor: Surface
  bevel: Surface
  frame: Surface
  /** The sides: glass that brightens towards the rim, or a solid wall. */
  wall: 'glass' | Surface
  /** A hit on the box, and rolling along it. */
  feel: string
  /** How the box plays: its bounce and its grip. */
  tuning: Partial<Tuning>
}

export const boxLooks: Record<Box, BoxLook> = {
  glass: { floor: [0x04080f, 0.45, 0.5], bevel: [0x08121f, 0.3, 0.7], frame: [0x0b1320, 0.3, 0.9], wall: 'glass', feel: 'glass', tuning: { bounce: 0.42, friction: 0.38 } },
  metal: { floor: [0x1b222b, 0.36, 0.95], bevel: [0x2a333f, 0.28, 1], frame: [0x8792a0, 0.25, 1], wall: [0x39434f, 0.32, 1], feel: 'metal', tuning: { bounce: 0.55, friction: 0.22 } },
  wood: { floor: [0x1d120a, 0.75, 0], bevel: [0x3a2414, 0.6, 0], frame: [0x7a4f2a, 0.5, 0], wall: [0x4b2f19, 0.6, 0], feel: 'wood', tuning: { bounce: 0.34, friction: 0.48 } },
  rubber: { floor: [0x08090a, 1, 0], bevel: [0x0e0f11, 0.95, 0], frame: [0x15171a, 0.9, 0], wall: [0x0d0e10, 0.95, 0], feel: 'rubber', tuning: { bounce: 0.72, friction: 0.85 } },
}
