// CFG-REMIND · Workshop part: where someone is speaking, from a source's RMS summary (10 ms cells, dBFS × 10). Used to
// draw speech brighter and to offer 「只留说话的部分」. A plain level gate, not a model:
//   noise floor = the 10th percentile of the cells; threshold = max(−50 dBFS, floor + 12 dB);
//   a run stays open 150 ms after the level drops; runs closer than 60 ms join.
import { cellSeconds } from '../../contracts/workshop'

export const hangover = 0.15, join = 0.06, lift = 120, quietest = -500

export function threshold(rms: number[]): number {
  if (!rms.length) return quietest
  const sorted = [...rms].sort((a, b) => a - b)
  const floor = sorted[Math.floor((sorted.length - 1) * 0.1)]
  return Math.max(quietest, floor + lift)
}

/** Speech as [start, end] in seconds of the source. */
export function speech(rms: number[]): [number, number][] {
  const gate = threshold(rms), hold = Math.round(hangover / cellSeconds), gap = Math.round(join / cellSeconds)
  const runs: [number, number][] = []
  let start = -1
  for (const [index, level] of rms.entries()) {
    if (level >= gate) { if (start < 0) start = index }
    else if (start >= 0) { runs.push([start, index]); start = -1 }
  }
  if (start >= 0) runs.push([start, rms.length])
  const joined: [number, number][] = []
  for (const run of runs) {
    const previous = joined[joined.length - 1]
    if (previous && run[0] - previous[1] < gap) previous[1] = run[1]
    else joined.push([...run])
  }
  const padded: [number, number][] = []
  for (const [a, b] of joined.filter(([a, b]) => b - a >= gap)) {
    const range: [number, number] = [Math.max(0, a - hold), Math.min(rms.length, b + hold)]
    const previous = padded[padded.length - 1]
    if (previous && range[0] <= previous[1]) previous[1] = range[1]
    else padded.push(range)
  }
  return padded.map(([a, b]) => [a * cellSeconds, b * cellSeconds])
}
