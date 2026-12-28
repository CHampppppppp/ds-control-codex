// ST-05 · The native side of the theme for tests: `useTheme` / `saveTheme` kept in the fixture's configuration the way
// AppBridge+Theme.swift keeps them in config.json (警 held, 32 at most, removing the one worn puts 晴空 back), and the status
// native sends after every write. The page, the model, the bridge and the focus engine are the real ones.
import { act } from '@testing-library/react'
import { stageFixture } from '../test/padRig'
import { MAX_MINE } from './ThemeWorkshop'
import { guardTheme } from './model'
import { storedTheme, type OwnTheme, type ThemeBlock } from './stored'

export function themeNative(block: ThemeBlock = {}) {
  const native = stageFixture()
  const config = native.envelope.config as { theme?: ThemeBlock }
  config.theme = structuredClone(block)
  native.snapshot.theme = storedTheme(config.theme)
  const push = () => native.client.receive({ version: 1, type: 'status', payload: { ...structuredClone(native.snapshot), config: { ...native.snapshot.config, revision: { ...native.envelope.revision } } } })
  /** Writes the block as native would, from the page, `dsctl` or 撤销 alike; the status follows. */
  const write = (change: (theme: ThemeBlock) => void) => {
    const theme = structuredClone(config.theme ?? {})
    change(theme)
    config.theme = theme
    native.envelope.revision = { ...native.envelope.revision, counter: native.envelope.revision.counter + 1 }
    native.snapshot.theme = storedTheme(theme)
    setTimeout(() => act(push), 0)
  }
  native.answers.useTheme = payload => { write(theme => { theme.current = String(payload.id) }); return { current: payload.id } }
  native.answers.saveTheme = payload => {
    const id = String(payload.id), given = payload.theme as OwnTheme | null
    if (given && !(id in (config.theme?.mine ?? {})) && Object.keys(config.theme?.mine ?? {}).length >= MAX_MINE) throw new Error('native refuses more than 32: the page must not ask')
    write(theme => {
      if (given) theme.mine = { ...theme.mine, [id]: { ...given, ...guardTheme(given) } }
      else { delete theme.mine?.[id]; if (theme.current === id) theme.current = 'clearSky' }
    })
    return { id }
  }
  return { ...native, write, block: () => config.theme!,
    /** What the page asked native to write, in order. */
    writes: () => native.messages.filter(message => message.type === 'saveTheme' || message.type === 'useTheme') }
}
