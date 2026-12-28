import { describe, expect, it } from 'vitest'
import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { keyRows } from './keyCatalog.generated'
import { hostCapLabel, hostKeyRows } from './hostKeys'

describe('host key caps (XP-104)', () => {
  it('the generated table is config/keys.json', () => {
    const json = JSON.parse(readFileSync(join(__dirname, '../../../config/keys.json'), 'utf8')) as { keys: { name: string, mac: number | null, win: number | null }[] }
    expect(keyRows.map(row => [row.name, row.mac, row.win])).toEqual(json.keys.map(row => [row.name, row.mac, row.win]))
  })

  it('a Windows catalog shows Ctrl, Win and Alt; a Mac one ⌘ ⌃ ⌥', () => {
    expect([55, 54, 59, 62, 58, 61].map(code => hostCapLabel(code, '?', 'win'))).toEqual(['Ctrl', 'Ctrl', 'Ctrl', 'Ctrl', 'Alt', 'Alt'])
    expect([55, 59, 58].map(code => hostCapLabel(code, '?', 'mac'))).toEqual(['⌘', '⌃', '⌥'])
    expect(hostKeyRows('win').some(row => row.name === 'SystemLeft')).toBe(true)
    expect(hostKeyRows('mac').some(row => row.name === 'SystemLeft')).toBe(false)
    // Fn is a Mac key only: on Windows it keeps its own cap and is not in the list.
    expect(hostKeyRows('win').some(row => row.name === 'Fn')).toBe(false)
    expect(hostCapLabel(63, 'fn', 'win')).toBe('fn')
    expect(hostCapLabel(8, 'C', 'win')).toBe('C')
  })
})
