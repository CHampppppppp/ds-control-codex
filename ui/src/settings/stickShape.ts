// ST-14 · 设置 › 光标与按键's stick trial: what the App does with a push of the cursor stick, read-only.
// `shaped` is `Desktop.shaped` (Sources/ds-pad/Desktop.swift) step for step, in Float like Swift (`Math.fround`), so the
// centre, the edge of the dead zone, the axis drop, the outer ring and the extremes come out as the App's. Both sides
// are held to the same cases: Tests/Fixtures/stick-shape-cases.json (stickShape.test.ts here, InputCurveTests in Swift).
const f = Math.fround

/** `Configuration.Parameters.StickShape`: inner dead zone, outer ring, axis dead zone, curve exponent. */
export interface StickShape { dead: number; outer: number; axis: number; exponent: number }
export interface StickPoint { x: number; y: number }

/** A push (x right, y up, each −1…1) → the cursor's share of full speed on each axis (`Desktop.shaped`). */
export function shaped(x0: number, y0: number, shape: StickShape): StickPoint {
  let x = f(x0), y = f(y0)
  const dead = f(shape.dead), outer = f(shape.outer), axis = f(shape.axis)
  const mag = f(Math.hypot(x, y))
  if (mag <= dead) return { x: 0, y: 0 }
  if (axis > 0) {
    if (Math.abs(x) < f(axis * mag)) x = 0
    if (Math.abs(y) < f(axis * mag)) y = 0
  }
  const norm = Math.min(1, f(f(mag - dead) / f(f(1 - dead) - outer)))
  const curve = shape.exponent === 2 ? f(norm * norm) : Math.pow(norm, shape.exponent)
  return { x: f(x / mag) * curve, y: f(y / mag) * curve }
}

type Numbers = Record<string, unknown>
const number = (parameters: Numbers, name: string, fallback: number) => typeof parameters[name] === 'number' ? parameters[name] as number : fallback

/** `Parameters.cursorShape` / `scrollShape`, from the configuration's `parameters` (the App's defaults where one is missing). */
export function shapeOf(parameters: Numbers, stick: 'cursor' | 'scroll'): StickShape {
  return {
    dead: number(parameters, `${stick}Deadzone`, stick === 'cursor' ? 0.1 : 0.12),
    outer: number(parameters, `${stick}OuterDeadzone`, 0),
    axis: number(parameters, `${stick}AxisDeadzone`, 0),
    exponent: number(parameters, `${stick}Curve`, 2),
  }
}

/** Which physical stick moves the cursor (`Desktop.Session.roled`): the right one with `swapSticks`, none without `cursorStick`. */
export function cursorStickSide(parameters: Numbers): 'left' | 'right' | null {
  if (parameters.cursorStick === false) return null
  return parameters.swapSticks === true ? 'right' : 'left'
}

/** Where the output starts and reaches full speed, as a push's length (for the drawing: the two rings). */
export const rings = (shape: StickShape) => ({ inner: Math.min(1, shape.dead), outer: Math.max(0, Math.min(1, 1 - shape.outer)) })
