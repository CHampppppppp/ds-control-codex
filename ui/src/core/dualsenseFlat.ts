// TASTE-304: the flat first frame of the keys scene. `dualsenseFlat.png` (baked by preview/bake/flat.ts) holds, per
// pixel, which of the ten flat-body colours the model draws there at rest; the page paints it with the theme's colours
// (stageMaterials `flatBodyTones`) and shows it until the model's own first frame is on screen.
/** The baked frame: the camera's fitting box in world units (DualSenseScene FIT_WIDTH × FIT_HEIGHT) and its pixels. */
export const FLAT_FRAME = { width: 860, height: 584, world: { width: 0.43, height: 0.292 } } as const
/**
 * How colour i of the ten is stored. The bake writes linear red = (i + 1) × FLAT_STEP / 255 for the nine body tones and
 * MARK_LINEAR for the marks; the renderer sRGB-encodes what it draws, so the file holds the encoded values below.
 */
export const FLAT_STEP = 24
export const MARK_LINEAR = 250
const encode = (linear: number) => { const v = linear / 255; return Math.round(255 * (v <= 0.0031308 ? 12.92 * v : 1.055 * v ** (1 / 2.4) - 0.055)) }
export const FLAT_STORED: readonly number[] = [...Array.from({ length: 9 }, (_, i) => encode((i + 1) * FLAT_STEP)), encode(MARK_LINEAR)]

/** Which colour (0–9) a stored red value means (the nearest stored value), or -1 for an empty pixel. */
export const flatIndex = (red: number, alpha: number): number => {
  if (alpha < 128) return -1
  let best = -1, gap = Infinity
  FLAT_STORED.forEach((stored, i) => { const d = Math.abs(stored - red); if (d < gap) { gap = d; best = i } })
  return gap <= 6 ? best : -1
}

/** Paints the baked indices with `colors` (ten hex colours) into `target` (RGBA, same size). */
export function paintFlat(indices: Uint8ClampedArray, colors: readonly string[], target: Uint8ClampedArray): void {
  const rgb = colors.map(hex => [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16)))
  for (let at = 0; at < indices.length; at += 4) {
    const index = flatIndex(indices[at], indices[at + 3])
    if (index < 0) { target[at + 3] = 0; continue }
    const [r, g, b] = rgb[index]
    target[at] = r; target[at + 1] = g; target[at + 2] = b; target[at + 3] = 255
  }
}
