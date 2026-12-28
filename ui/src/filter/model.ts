// FILTER: the filter model. A filter is a whole look laid over what the theme drew,
// orthogonal to the theme: any theme × any chain. A chain is data — an ordered list of steps, each a filter id and its
// numbers — never code. This file is the page's half of the rules; Swift keeps the same rules (config.json `filter`)
// and the two are held together by tests. No DOM, no three.

/**
 * The first batch. The names the player reads come from the dictionary (`filter.<id>.name`).
 * 2026-12-06, the maintainer: 油画 and 梵高 are one filter (`oil`, its `swirl` turns plain strokes into Van Gogh's
 * whirls); there is no 全息 filter (the 全息 texture is that look already). A low poly filter was tried and dropped.
 */
import type { TextKey } from '../i18n'

export type FilterId = 'pixel' | 'ascii' | 'comic' | 'oil' | 'real'
export const filterIds: readonly FilterId[] = ['pixel', 'ascii', 'comic', 'oil', 'real']
/** The name the player reads (Swift: `FilterCatalog.name`). */
export const filterNameKeys: Record<FilterId, TextKey> = {
  pixel: 'filter.pixel.name', ascii: 'filter.ascii.name', comic: 'filter.comic.name', oil: 'filter.oil.name', real: 'filter.real.name',
}

/** One number a filter takes: its range, its step and the value it has when the chain does not say. */
export interface ParamSpec { min: number; max: number; step: number; value: number }

/** Each filter's numbers, by name. A step's params hold only these names; a missing one is its `value`. */
export const filterParams: Record<FilterId, Record<string, ParamSpec>> = {
  pixel: { size: { min: 2, max: 24, step: 1, value: 6 }, levels: { min: 2, max: 16, step: 1, value: 6 } },
  ascii: { cell: { min: 8, max: 28, step: 1, value: 14 } },
  comic: { levels: { min: 2, max: 6, step: 1, value: 3 }, ink: { min: 0, max: 4, step: 0.5, value: 1.5 }, dots: { min: 0, max: 1, step: 0.05, value: 0.5 } },
  oil: { radius: { min: 2, max: 8, step: 1, value: 4 }, swirl: { min: 0, max: 1, step: 0.05, value: 0 } },
  real: { light: { min: 0, max: 1, step: 0.05, value: 0.6 } },
}

export interface FilterStep {
  id: FilterId
  /** Only the numbers that differ from the defaults need be here. */
  params: Record<string, number>
}

/** Applied first to last. Empty: nothing is laid over the picture (it is drawn exactly as without filters). */
export type Chain = FilterStep[]

/** The longest chain kept. Each step is one full-screen pass (two for some); eight is far past anything useful. */
export const CHAIN_MAX = 8

export const isFilterId = (value: unknown): value is FilterId => typeof value === 'string' && (filterIds as readonly string[]).includes(value)

/** A step's number by name: its own, or the filter's default. */
export const paramOf = (step: FilterStep, name: string): number => step.params[name] ?? filterParams[step.id][name]?.value ?? 0

const clamp = (spec: ParamSpec, value: number): number => {
  const stepped = spec.min + Math.round((value - spec.min) / spec.step) * spec.step
  return Math.min(spec.max, Math.max(spec.min, Number(stepped.toFixed(4))))
}

/** A step as the pipeline takes it: unknown numbers dropped, every number in range and on its step. */
export function normalizeStep(step: FilterStep): FilterStep {
  const specs = filterParams[step.id]
  const params: Record<string, number> = {}
  for (const [name, value] of Object.entries(step.params ?? {})) {
    const spec = specs[name]
    if (spec && Number.isFinite(value)) params[name] = clamp(spec, value)
  }
  return { id: step.id, params }
}

export const normalizeChain = (chain: readonly FilterStep[]): Chain => chain.slice(0, CHAIN_MAX).map(normalizeStep)
