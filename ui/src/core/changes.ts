// TASTE-207: how many changes the draft holds, for the footer's 「应用 N 处修改」. A change is one leaf value (or one
// list) that differs from what is in effect; bookkeeping stamps (`editedAt`) do not count.
const skipped = new Set(['editedAt'])
const isObject = (value: unknown): value is Record<string, unknown> => typeof value === 'object' && value !== null && !Array.isArray(value)

export function countChanges(before: unknown, after: unknown): number {
  if (isObject(before) && isObject(after)) {
    let count = 0
    for (const key of new Set([...Object.keys(before), ...Object.keys(after)])) {
      if (!skipped.has(key)) count += countChanges(before[key], after[key])
    }
    return count
  }
  if (isObject(before) || isObject(after)) return Math.max(1, countChanges(isObject(before) ? before : {}, isObject(after) ? after : {}))
  return JSON.stringify(before) === JSON.stringify(after) ? 0 : 1
}
