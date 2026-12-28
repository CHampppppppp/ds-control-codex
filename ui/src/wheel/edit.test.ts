import { t } from '../i18n'
import { describe, expect, it } from 'vitest'
import type { Config } from '../contracts'
import { selectionFromAction, type BindingSelection } from '../bindings'
import { macroUses, removeMacro } from '../core/profiles'
import { cellProblem, dropWheelCell, putWheelCell } from './edit'

const base = (): Config => ({ schemaVersion: 1, base: {}, macro: {}, macros: { 'user:整理': { steps: [{ text: 'x' }] } as never }, parameters: {}, slashText: '/', atText: '@' })
const keys = (keyCodes: number[]): BindingSelection => ({ category: 'keyboard', action: 'binding', mode: 'tap', keyCodes, text: '' })

describe('skill wheel editing (TSK-WHEEL R5–R7)', () => {
  it('writes an action, a folder, and a droplet inside it', () => {
    let config = putWheelCell(base(), { slot: 'up', inner: null }, 'clipboard', ' 复制 ', selectionFromAction('copy', base()))
    config = putWheelCell(config, { slot: 'downLeft', inner: null }, 'folder', '常用', 'folder')
    config = putWheelCell(config, { slot: 'downLeft', inner: 'upRight' }, 'eraser', '整理', selectionFromAction('user:整理', config))
    expect(config.wheel).toEqual({
      up: { symbol: 'clipboard', name: '复制', action: 'copy' },
      downLeft: { symbol: 'folder', name: '常用', folder: { upRight: { symbol: 'eraser', name: '整理', action: 'user:整理' } } },
    })
    // Renaming the folder keeps what is inside it.
    expect(putWheelCell(config, { slot: 'downLeft', inner: null }, 'folder-open', '工具', 'folder').wheel?.downLeft?.folder).toEqual(config.wheel?.downLeft?.folder)
  })

  it('a key combination gets its own binding plan, which goes when the droplet goes', () => {
    const config = putWheelCell(base(), { slot: 'up', inner: null }, 'command', '全选', keys([55, 0]))
    const id = config.wheel!.up!.action!
    expect(id).toMatch(/^binding:/); expect(config.macros[id]).toEqual({ keyCodes: [55, 0], mode: 'tap' })
    expect(macroUses(config, id)).toEqual([{ app: null, path: 'wheel.up' }])
    expect(dropWheelCell(config, { slot: 'up', inner: null })).not.toHaveProperty(`macros.${id}`)
    expect(dropWheelCell(config, { slot: 'up', inner: null }).wheel).toBeUndefined()
  })

  it('refuses what the app would refuse', () => {
    expect(cellProblem('no-such-symbol', 'x')).toBe(t('wheel.droplet.symbol.error'))
    expect(cellProblem('🚀', 'x')).toBe(t('wheel.droplet.symbol.error'))
    expect(cellProblem('rocket', 'x')).toBeNull()
    expect(cellProblem('rocket', '  ')).toBe('名称须为 1–40 字，请修改')
    const folder = putWheelCell(base(), { slot: 'up', inner: null }, 'folder', 'f', 'folder')
    expect(() => putWheelCell(folder, { slot: 'up', inner: 'down' }, 'folder', 'g', 'folder')).toThrow('文件夹里不能再放文件夹')
    expect(() => putWheelCell(base(), { slot: 'up', inner: null }, 'rocket', 'x', selectionFromAction('none', base()))).toThrow('请选择一个动作')
  })

  it('deleting a macro takes its droplets out of the wheel', () => {
    let config = putWheelCell(base(), { slot: 'up', inner: null }, 'eraser', '整理', selectionFromAction('user:整理', base()))
    config = putWheelCell(config, { slot: 'down', inner: null }, 'folder', 'f', 'folder')
    config = putWheelCell(config, { slot: 'down', inner: 'up' }, 'eraser', '整理', selectionFromAction('user:整理', config))
    expect(macroUses(config, 'user:整理').map(use => use.path)).toEqual(['wheel.up', 'wheel.down.folder.up'])
    expect(removeMacro(config, 'user:整理').wheel).toEqual({ down: { symbol: 'folder', name: 'f', folder: {} } })
  })
})
