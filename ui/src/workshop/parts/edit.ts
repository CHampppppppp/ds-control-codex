// CFG-REMIND · Workshop part: an edit list of pieces, as pure functions. A piece is a stretch of one source; the voice
// is the pieces in order. Times on the edit list ("the voice") run from 0 to `length(list)`. Nothing here touches audio.
import type { Segment } from '../../contracts/workshop'

/** Shorter than this is no piece at all (and no selection). */
export const minimum = 0.01

export const pieceLength = (piece: Segment) => Math.max(0, piece.end - piece.start)
export const length = (list: Segment[]) => list.reduce((total, piece) => total + pieceLength(piece), 0)
const tidy = (list: Segment[]) => list.filter(piece => pieceLength(piece) >= minimum)

/** Where each piece starts on the voice. */
export function offsets(list: Segment[]): number[] {
  const out: number[] = []; let at = 0
  for (const piece of list) { out.push(at); at += pieceLength(piece) }
  return out
}

/** The piece under `at` on the voice, and how far into it. */
export function locate(list: Segment[], at: number): { index: number; into: number } | null {
  let start = 0
  for (const [index, piece] of list.entries()) {
    const end = start + pieceLength(piece)
    if (at < end || index === list.length - 1) return at < start ? null : { index, into: Math.min(pieceLength(piece), at - start) }
    start = end
  }
  return null
}

/** Cuts the voice at `at`: the piece under it becomes two. At an edge nothing changes. */
export function split(list: Segment[], at: number): Segment[] {
  const found = locate(list, at)
  if (!found) return list
  const piece = list[found.index], cut = piece.start + found.into
  if (found.into < minimum || pieceLength(piece) - found.into < minimum) return list
  return [...list.slice(0, found.index), { ...piece, end: cut }, { ...piece, start: cut }, ...list.slice(found.index + 1)]
}

/** The voice between `from` and `to` only (in pieces as they are). */
export function keep(list: Segment[], from: number, to: number): Segment[] {
  const [a, b] = from <= to ? [from, to] : [to, from]
  const out: Segment[] = []
  for (const [index, start] of offsets(list).entries()) {
    const piece = list[index], end = start + pieceLength(piece)
    const lo = Math.max(a, start), hi = Math.min(b, end)
    if (hi - lo >= minimum) out.push({ ...piece, start: piece.start + (lo - start), end: piece.start + (hi - start) })
  }
  return out
}

/** The voice without what lies between `from` and `to`. */
export function remove(list: Segment[], from: number, to: number): Segment[] {
  const [a, b] = from <= to ? [from, to] : [to, from]
  // ST-10: a range shorter than a piece is no selection; removing it must not cut a piece in two.
  if (b - a < minimum) return list
  return tidy([...keep(list, 0, a), ...keep(list, b, length(list))])
}

/** One piece taken out. */
export const drop = (list: Segment[], index: number): Segment[] => list.filter((_, i) => i !== index)
/** Trim one piece using offsets relative to that piece; never changes its neighbours. */
export function trim(list: Segment[], index: number, from: number, to: number): Segment[] {
  const piece = list[index]
  if (!piece || !Number.isFinite(from) || !Number.isFinite(to) || from < 0 || to > pieceLength(piece) || to - from < minimum) return list
  if (from === 0 && to === pieceLength(piece)) return list
  return list.map((item, i) => i === index ? { ...piece, start: piece.start + from, end: piece.start + to } : item)
}
/** A piece moved to `to` (its new index). */
export function move(list: Segment[], from: number, to: number): Segment[] {
  if (from === to || from < 0 || from >= list.length || to < 0 || to >= list.length) return list
  const out = [...list]; const [piece] = out.splice(from, 1); out.splice(to, 0, piece); return out
}
/** Pieces joined at the end (a new source, or another stretch of one). */
export const append = (list: Segment[], pieces: Segment[]): Segment[] => tidy([...list, ...pieces])
/** A whole source as one piece. */
export const whole = (source: { id: string; seconds: number }): Segment => ({ source: source.id, start: 0, end: source.seconds })

/** Undo and redo over edit lists, up to `limit` steps back. */
export interface History { past: Segment[][]; present: Segment[]; future: Segment[][] }
export const historyLimit = 100
export const begin = (present: Segment[] = []): History => ({ past: [], present, future: [] })
export function commit(history: History, next: Segment[]): History {
  if (next === history.present) return history
  return { past: [...history.past, history.present].slice(-historyLimit), present: next, future: [] }
}
export function undo(history: History): History {
  if (!history.past.length) return history
  return { past: history.past.slice(0, -1), present: history.past[history.past.length - 1], future: [history.present, ...history.future] }
}
export function redo(history: History): History {
  if (!history.future.length) return history
  return { past: [...history.past, history.present], present: history.future[0], future: history.future.slice(1) }
}
