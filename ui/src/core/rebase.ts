// PROFILE-VIEW §20: the draft when the configuration was saved from somewhere else (a setting that writes at once, such
// as 手感 and its strength, or `dsctl`). Field by field: what the draft changed since the copy it started from stays,
// what was saved since then comes in. A block (`haptics`) is how the file groups values, not what one write owns: the
// draft's unapplied feels (`haptics.bindings`) must survive a strength change in the same block.
import type { Config } from '../contracts'

type Value = unknown
type Tree = Record<string, Value>
const isTree = (value: Value): value is Tree => typeof value === 'object' && value !== null && !Array.isArray(value)
const keys = (tree: Tree) => Object.keys(tree).filter(key => tree[key] !== undefined)

/** The same JSON value, whatever the key order; a key holding undefined is no key. */
export function same(a: Value, b: Value): boolean {
  if (a === b) return true
  if (Array.isArray(a) || Array.isArray(b)) return Array.isArray(a) && Array.isArray(b) && a.length === b.length && a.every((item, i) => same(item, b[i]))
  if (!isTree(a) || !isTree(b)) return false
  const own = keys(a)
  return own.length === keys(b).length && own.every(key => same(a[key], b[key]))
}

function merge(base: Value, mine: Value, saved: Value, path: string[], own: string[][], conflicts: string[][]): Value {
  if (same(mine, base)) return saved
  if (same(saved, base) || same(mine, saved)) return mine
  if (isTree(mine) && isTree(saved)) {
    const from = isTree(base) ? base : {}, next: Tree = {}
    for (const key of new Set([...keys(mine), ...keys(saved)])) {
      const value = merge(from[key], mine[key], saved[key], [...path, key], own, conflicts)
      if (value !== undefined) next[key] = value
    }
    return next
  }
  // Both changed this one value (a list counts as one value): the write that just happened wins where it is the
  // command's own; anywhere else neither may be dropped without saying so.
  if (!own.some(prefix => prefix.every((part, i) => path[i] === part))) conflicts.push(path)
  return saved
}

/**
 * `draft` moved onto `saved`. `base`: the saved copy the draft was last in step with; `own`: the paths the command that
 * saved wrote (`haptics.feel`), whose saved value wins. `null`: the draft and the saved file changed the same value
 * differently elsewhere — the caller keeps its old revision, so 应用 is refused as stale and 重新读取 asks first.
 */
export function rebase(base: Config, draft: Config, saved: Config, own: readonly string[] = []): Config | null {
  const conflicts: string[][] = []
  const next = merge(base, draft, saved, [], own.map(path => path.split('.')), conflicts) as Config
  return conflicts.length ? null : next
}
