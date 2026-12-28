import { it as vitestIt } from 'vitest'

/**
 * Splits one slow file of tests over several (vitest runs files in parallel, not tests): the n-th `it` of the file
 * runs in part `plan[n]`. The tests stay in one module under src/test; each `*.N.test.tsx` runs one part.
 */
export function partOf(plan: readonly number[], part: number): typeof vitestIt {
  let n = 0
  const pick = (...args: Parameters<typeof vitestIt>) => { if (plan[n++] === part) vitestIt(...args) }
  return Object.assign(pick, vitestIt) as typeof vitestIt
}
