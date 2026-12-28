// TASTE-101: the seven preset themes (design.md §3.9), read-only. Values follow docs/design-mock.html.
import type { Theme } from './model'

export interface Preset {
  id: string
  /** Dictionary key of the name the player sees. */
  name: string
  theme: Theme
}

const preset = (id: string, name: string, theme: Theme): Preset => Object.freeze({ id, name, theme: Object.freeze({ ...theme, colors: Object.freeze(theme.colors) }) })

export const presets: readonly Preset[] = Object.freeze([
  preset('clearSky', 'theme.preset.clearSky.label', { shape: 'para', angle: 12, tex: 'flat', colors: { paper: '#ffffff', ink: '#0b1026', slab: '#0062f2', acid: '#d4ff2a', alert: '#ff4b26' } }),
  // The mock lifts the swapped ink to #eef2ff rather than pure white; the mock is the reference for looks.
  preset('nightFlight', 'theme.preset.nightFlight.label', { shape: 'para', angle: 12, tex: 'flat', colors: { paper: '#0b1026', ink: '#eef2ff', slab: '#0062f2', acid: '#d4ff2a', alert: '#ff4b26' } }),
  preset('acidRain', 'theme.preset.acidRain.label', { shape: 'para', angle: -14, tex: 'flat', colors: { paper: '#f1efe4', ink: '#0a0a0a', slab: '#c6ff1f', acid: '#4a2bff', alert: '#ff2e6c' } }),
  preset('redLine', 'theme.preset.redLine.label', { shape: 'para', angle: 0, tex: 'flat', colors: { paper: '#ffffff', ink: '#16181d', slab: '#e41f28', acid: '#19a8f0', alert: '#16181d' } }),
  preset('concrete', 'theme.preset.concrete.label', { shape: 'para', angle: 10, tex: 'flat', colors: { paper: '#d8d4cc', ink: '#121212', slab: '#121212', acid: '#e4231b', alert: '#e4231b' } }),
  preset('fogCoast', 'theme.preset.fogCoast.label', { shape: 'para', angle: -8, tex: 'holo', colors: { paper: '#0a0f14', ink: '#d5e6ee', slab: '#6fd3f0', acid: '#ffb23e', alert: '#ff5a3c' } }),
  preset('grid', 'theme.preset.grid.label', { shape: 'para', angle: 16, tex: 'glow', colors: { paper: '#020509', ink: '#ddf7ff', slab: '#19e3ff', acid: '#d4ff2a', alert: '#ff7a1a' } }),
])

export const defaultPreset = presets[0]

export const presetById = (id: string): Preset | undefined => presets.find(p => p.id === id)
