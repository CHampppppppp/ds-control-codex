// ST-06 · 键位的作用域和差异（STAGE design.md §4.1「全局与 App 对照」）。纯函数：配置和作用域进，一个键在这一层的状态出。
//
// 作用域就是键位页正在看（也正在改）的方案：`null` 全局，或一个 App 的 bundle ID（useDSControl 的 `profile`）。
// 一个键在一个作用域里只有五种状态，页面、标签、明细和读屏都从这里读，不各自判断：
//
//   unset      全局未设：全局是 none，看的又是全局（或这个 App 没有自己的值）
//   set        全局有动作，看的是全局
//   inherited  看的是 App，这个 App 没有自己的值，沿用全局的动作
//   own        看的是 App，这个 App 有自己的动作（显式覆盖）
//   off        看的是 App，这个 App 把全局的动作停用了（自己的值是 none）
//
// 「覆盖」只算 App 层里真的写了的值（core/profiles 的 writeLayer 把和全局一样的值删掉，所以写了的就是不同的）。
// DS Control 自己的方案例外：它的格子总在层里（withSelf 铺了界面键），和全局一样的那些算沿用，也不算进 App 数。
import type { Config } from '../contracts'
import { selfApp } from './profiles'

export type Scope = string | null
export type KeyState = 'unset' | 'set' | 'inherited' | 'own' | 'off'

const read = (tree: unknown, path: string): string | undefined => {
  // `triggers.hold:cross` → triggers / hold:cross：路径只按第一个点分节，组合键名里的字不拆。
  const dot = path.indexOf('.'), section = dot < 0 ? path : path.slice(0, dot), rest = dot < 0 ? '' : path.slice(dot + 1)
  const node = tree && typeof tree === 'object' ? (tree as Record<string, unknown>)[section] : undefined
  if (!rest) return typeof node === 'string' ? node : undefined
  const value = node && typeof node === 'object' ? (node as Record<string, unknown>)[rest] : undefined
  return typeof value === 'string' ? value : undefined
}

export interface KeyReading {
  state: KeyState
  /** 这个作用域里实际生效的动作（none：什么也不做）。 */
  action: string
  /** 全局的动作（none：全局未设）。 */
  global: string
  /** App 自己写的值；沿用时没有。 */
  own?: string
  /** 另设了这个键的 App 有几个（全局视图里写在标签后面，不随长动作名被截掉）。 */
  apps: number
}

/** 一个键（`base.cross`、`macro.square`、`triggers.hold:cross`）在 `scope` 里的状态。 */
export function readKey(config: Config, path: string, scope: Scope): KeyReading {
  const global = read(config, path) ?? 'none'
  const apps = Object.keys(config.apps ?? {}).filter(app => differs(config, path, app)).length
  if (!scope) return { state: global === 'none' ? 'unset' : 'set', action: global, global, apps }
  const own = read(config.apps?.[scope], path)
  if (!differs(config, path, scope)) return { state: global === 'none' ? 'unset' : 'inherited', action: global, global, apps }
  if (own === 'none') return { state: global === 'none' ? 'unset' : 'off', action: 'none', global, own, apps }
  return { state: 'own', action: own!, global, own, apps }
}

/** `app` 自己写了这个键，而且和全局不同（DS Control 自己的方案里和全局一样的格子不算）。 */
function differs(config: Config, path: string, app: string): boolean {
  const own = read(config.apps?.[app], path)
  return own !== undefined && !(app === selfApp && own === (read(config, path) ?? 'none'))
}

/** 在 App 作用域里和全局不同的键（覆盖和停用）；全局作用域里另设过的键（每个 App 一条）。明细和总数都数这个。 */
export interface KeyDifference { path: string; app: string; reading: KeyReading }

/**
 * `paths` 里的差异，按 `paths` 的顺序（键序不变）。App 作用域：这个 App 的覆盖和停用。全局：每个另设的 App 各一条，
 * 按 App 的名字排（`order`）。不去重：同一个键被三个 App 另设就是三条，范围信息不丢（STAGE §4.1）。
 */
export function differences(config: Config, paths: readonly string[], scope: Scope, order: (apps: string[]) => string[] = apps => apps): KeyDifference[] {
  if (scope) return paths.map(path => ({ path, app: scope, reading: readKey(config, path, scope) }))
    .filter(each => each.reading.state === 'own' || each.reading.state === 'off')
  const apps = order(Object.keys(config.apps ?? {}))
  return paths.flatMap(path => apps.filter(app => differs(config, path, app))
    .map(app => ({ path, app, reading: readKey(config, path, app) })))
}
