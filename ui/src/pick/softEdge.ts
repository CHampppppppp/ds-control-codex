// The glow round a screen, the same picture as `box-shadow: inset 0 0 0 rim edge, inset 0 0 2σ colour`, but small: a blur this
// wide has no detail, so it is worked out at a fraction of the size and stretched. A shadow would be kept by the browser as
// large as the screen, once at rest and once at the height of its beat. Only the rim is
// sharp: four thin strips, which meet the middle without lying under it.
export type RGB = [number, number, number]
export const rgb = (hex: string): RGB => [1, 3, 5].map(at => parseInt(hex.slice(at, at + 2), 16)) as RGB

/** The normal distribution's share below `x` (Abramowitz and Stegun 7.1.26). */
export function below(x: number): number {
  const z = Math.abs(x) / Math.SQRT2, t = 1 / (1 + 0.3275911 * z)
  const tail = t * (0.254829592 + t * (-0.284496736 + t * (1.421413741 + t * (-1.453152027 + t * 1.061405429)))) * Math.exp(-z * z) / 2
  return x < 0 ? tail : 1 - tail
}

/** No glow is wider than this many of the screen's own pixels; the system says so (`__dsOver`, main.ts). */
export const widest = { pixels: Infinity }

export interface SoftEdge { size: [number, number]; blur: number; color: string; strength: number; rim: number; edge: string; edgeAlpha: number }

/** The middle and the four strips of the rim. */
export function softEdge(doc: Document, { size: [width, height], blur: wanted, color, strength, rim, edge, edgeAlpha }: SoftEdge): HTMLElement[] {
  const blur = Math.min(wanted, widest.pixels / (doc.defaultView?.devicePixelRatio ?? 1))
  const step = Math.max(1, blur / 5), glow = rgb(color), line = rgb(edge)
  const within = (at: number, length: number) => below(at / blur) - below((at - length) / blur)
  const piece = (left: number, top: number, w: number, h: number, rimmed: number) => {
    const canvas = doc.createElement('canvas')
    canvas.width = Math.max(1, Math.ceil(w / step)); canvas.height = Math.max(1, Math.ceil(h / step))
    Object.assign(canvas.style, { position: 'absolute', left: `${left}px`, top: `${top}px`, width: `${w}px`, height: `${h}px` })
    const context = canvas.getContext('2d')
    if (!context) return canvas
    const picture = context.createImageData(canvas.width, canvas.height)
    const across = Array.from({ length: canvas.width }, (_, x) => within(left + (x + 0.5) * w / canvas.width, width))
    for (let y = 0; y < canvas.height; y++) {
      const down = within(top + (y + 0.5) * h / canvas.height, height)
      for (let x = 0; x < canvas.width; x++) {
        const glowing = strength * (1 - across[x] * down) * (1 - rimmed), alpha = rimmed + glowing, at = (y * canvas.width + x) * 4
        for (let i = 0; i < 3; i++) picture.data[at + i] = alpha ? (line[i] * rimmed + glow[i] * glowing) / alpha : 0
        picture.data[at + 3] = alpha * 255
      }
    }
    context.putImageData(picture, 0, 0)
    return canvas
  }
  const inner = height - 2 * rim
  return [piece(rim, rim, width - 2 * rim, inner, 0), ...(rim > 0 ? [
    piece(0, 0, width, rim, edgeAlpha), piece(0, height - rim, width, rim, edgeAlpha),
    piece(0, rim, rim, inner, edgeAlpha), piece(width - rim, rim, rim, inner, edgeAlpha)] : [])]
}
