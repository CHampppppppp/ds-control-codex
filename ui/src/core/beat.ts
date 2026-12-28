// WIN-PERF: what moves for as long as it is seen (AIDA breathing, a picture that follows the controller) needs no more than
// about 60 pictures a second. On a 165 Hz display, drawing at every refresh took half of a laptop's graphics. One beat for
// the whole window: callbacks of the same animation frame get the same answer, so what moves together is drawn together.
/** Less than the shortest gap wanted (16.7 ms), so that a 60 Hz display never skips a refresh for a late clock. */
const GAP = 13
let last = -Infinity

/** Whether to draw in the animation frame with this time; if not, ask for the next one. */
export function onBeat(now: number): boolean {
  if (now === last) return true
  // A clock that went back (another window's, a test's) starts over.
  if (now > last && now - last < GAP) return false
  last = now
  return true
}
