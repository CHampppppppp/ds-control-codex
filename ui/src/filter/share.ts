// FILTER: a chain as a short text to paste somewhere and back: `dsfilter:1/real+comic:ink=2,levels=4/夜里的漫画`.
// `1` is the format's version. Steps are joined by `+`; a step is its id, then `:` and its numbers as `name=value`
// joined by `,`. An empty chain is nothing between the slashes. The name is the rest of the text as written.
// Swift reads and writes the same text (`FilterShare`, Configuration+Filter.swift), so a text from `dsctl filter export`
// pastes into the page and the other way round.
import { CHAIN_MAX, filterIds, filterParams, isFilterId, type Chain } from './model'
import { validChainName, NAME_LENGTH } from './stored'
import type { TextKey } from '../i18n'

export const SHARE_PREFIX = 'dsfilter:'
export const SHARE_VERSION = 1

/** Two places at most, no trailing zeros: Swift's `CLIText.number`. */
const number = (value: number): string => {
  const rounded = Math.round(value * 100) / 100
  return Number.isInteger(rounded) ? String(rounded) : String(Number(rounded.toFixed(2)))
}

export function encodeChain(name: string, chain: Chain): string {
  const steps = chain.map(step => {
    const numbers = Object.keys(step.params).sort().map(key => `${key}=${number(step.params[key])}`)
    return numbers.length ? `${step.id}:${numbers.join(',')}` : step.id
  })
  return `${SHARE_PREFIX}${SHARE_VERSION}/${steps.join('+')}/${name}`
}

export type DecodedChain = { ok: true; name: string; chain: Chain } | { ok: false; error: TextKey; values: Record<string, string | number> }

/** The text back into a name and a chain, or what is wrong with it (a dictionary key and its values). */
export function decodeChain(input: string): DecodedChain {
  const fail = (error: TextKey, values: Record<string, string | number> = {}): DecodedChain => ({ ok: false, error, values })
  const text = input.trim()
  if (!text.startsWith(SHARE_PREFIX)) return fail('filter.share.prefix.error', { prefix: SHARE_PREFIX })
  const parts = text.slice(SHARE_PREFIX.length).split('/')
  if (parts[0] !== String(SHARE_VERSION)) return fail('filter.share.version.error', { version: parts[0] ?? '', known: String(SHARE_VERSION) })
  if (parts.length < 3) return fail('filter.share.parts.error')
  const name = parts.slice(2).join('/')
  const chain: Chain = []
  for (const word of parts[1] === '' ? [] : parts[1].split('+')) {
    const colon = word.indexOf(':')
    const id = colon < 0 ? word : word.slice(0, colon)
    if (!isFilterId(id)) return fail('filter.share.id.error', { value: id, options: filterIds.join(', ') })
    const params: Record<string, number> = {}
    if (colon >= 0) {
      for (const pair of word.slice(colon + 1).split(',')) {
        const eq = pair.indexOf('=')
        const key = eq < 0 ? '' : pair.slice(0, eq), value = eq < 0 ? '' : pair.slice(eq + 1)
        const spec = Object.hasOwn(filterParams[id], key) ? filterParams[id][key] : undefined
        const n = Number(value)
        if (eq < 0 || !spec || Object.hasOwn(params, key) || !/^-?\d+(\.\d+)?$/.test(value) || n < spec.min || n > spec.max) {
          return fail('filter.share.number.error', { value: pair, filter: id })
        }
        params[key] = n
      }
    }
    chain.push({ id, params })
  }
  if (chain.length > CHAIN_MAX) return fail('filter.share.long.error', { max: String(CHAIN_MAX) })
  if (!validChainName(name)) return fail('theme.share.name.error', { max: String(NAME_LENGTH) })
  return { ok: true, name, chain }
}
