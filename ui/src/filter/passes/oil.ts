// FILTER · 油画 (with 梵高 in it: 2026-12-06 the maintainer made them one filter). Two passes, one algorithm.
//
//   1. paint: a Kuwahara filter — each pixel takes the mean of whichever of its four quarter-neighbourhoods is the
//      calmest. Flat patches of paint, edges kept. `radius` (CSS pixels) is the size of a dab.
//   2. strokes: the paint is smeared along a flow, and a bristle grain is dragged along the same flow (line integral
//      convolution), so every patch shows the direction it was laid on in. The flow follows the picture's own edges
//      (strokes run along the shapes); `swirl` bends it into whirlpools — at 1 it is Van Gogh's sky, with stronger
//      grain and a little more colour.
// The colours are the theme's as drawn, smeared; the filter adds none. Edges of the model are brushed too: the paint
// runs a little past the outline, over the slab. The light bar (the model side's mark) is left as drawn.
import type { FilterDef } from '../pipeline'
import { paramOf } from '../model'

const paint = /* glsl */ `
uniform float u_radius;
void main() {
  // The light bar is the theme's mark: too thin to survive a dab, so it is left as drawn.
  if (isMark(texture2D(tModel, vUv))) { gl_FragColor = texture2D(tInput, vUv); return; }
  float r = max(1.0, u_radius * uRatio);
  float stepPx = r / 4.0;
  vec4 mean[4]; vec3 sq[4];
  for (int q = 0; q < 4; q++) { mean[q] = vec4(0.0); sq[q] = vec3(0.0); }
  for (int j = 0; j <= 4; j++) for (int i = 0; i <= 4; i++) {
    vec2 o = vec2(float(i), float(j)) * stepPx;
    vec4 a = texture2D(tInput, vUv + vec2(-o.x, -o.y) / uSize);
    vec4 b = texture2D(tInput, vUv + vec2( o.x, -o.y) / uSize);
    vec4 c = texture2D(tInput, vUv + vec2(-o.x,  o.y) / uSize);
    vec4 d = texture2D(tInput, vUv + vec2( o.x,  o.y) / uSize);
    mean[0] += a; sq[0] += a.rgb * a.rgb;
    mean[1] += b; sq[1] += b.rgb * b.rgb;
    mean[2] += c; sq[2] += c.rgb * c.rgb;
    mean[3] += d; sq[3] += d.rgb * d.rgb;
  }
  float best = 1e9; vec4 pick = vec4(0.0);
  for (int q = 0; q < 4; q++) {
    vec4 m = mean[q] / 25.0;
    vec3 v = sq[q] / 25.0 - m.rgb * m.rgb;
    float s = v.r + v.g + v.b;
    if (s < best) { best = s; pick = m; }
  }
  gl_FragColor = pick;
}
`

const strokes = /* glsl */ `
uniform float u_radius, u_swirl;
float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float noise(vec2 p) {
  vec2 i = floor(p), f = fract(p);
  vec2 u = f * f * (3.0 - 2.0 * f);
  return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), u.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), u.x), u.y);
}
// The direction a stroke runs at a point (pixels): along the paint's edges, bent toward whirls by swirl.
vec2 flow(vec2 p) {
  float e = max(1.0, u_radius * uRatio);
  float l = luma(texture2D(tInput, (p + vec2(e, 0.0)) / uSize).rgb) - luma(texture2D(tInput, (p - vec2(e, 0.0)) / uSize).rgb);
  float t = luma(texture2D(tInput, (p + vec2(0.0, e)) / uSize).rgb) - luma(texture2D(tInput, (p - vec2(0.0, e)) / uSize).rgb);
  vec2 g = vec2(l, t);
  // No edge nearby: strokes lie on a slant, as a painter's hand goes.
  vec2 along = length(g) > 0.02 ? normalize(vec2(-g.y, g.x)) : normalize(vec2(1.0, 0.6));
  // Whirls: the curl of a smooth noise (its contours), scaled to the canvas so the whirls are a few per model.
  float scale = 70.0 * uRatio;
  vec2 q = p / scale;
  float h = 0.02;
  float nx = noise(q + vec2(h, 0.0)) - noise(q - vec2(h, 0.0));
  float ny = noise(q + vec2(0.0, h)) - noise(q - vec2(0.0, h));
  vec2 curl = vec2(ny, -nx);
  vec2 whirl = length(curl) > 1e-5 ? normalize(curl) : along;
  // On an edge the stroke keeps to it whatever the swirl: the shapes stay readable.
  vec2 d = mix(along, whirl, u_swirl * (1.0 - smoothstep(0.04, 0.25, length(g))));
  return length(d) > 1e-4 ? normalize(d) : along;
}
void main() {
  if (isMark(texture2D(tModel, vUv))) { gl_FragColor = texture2D(tInput, vUv); return; }
  vec2 p0 = vUv * uSize;
  float len = max(1.0, u_radius * uRatio) * (0.6 + 0.25 * u_swirl);
  vec4 colour = texture2D(tInput, vUv), centre = colour;
  // Bristles: threads a quarter of a dab wide (a brush, not a pencil).
  float bristle = max(1.0, u_radius * uRatio * (0.25 + 0.2 * u_swirl));
  float grain = hash(floor(p0 / bristle));
  float weight = 1.0;
  // Both ways along the stroke, re-reading the flow at every step (it curves).
  for (int side = 0; side < 2; side++) {
    vec2 p = p0;
    vec2 dir = flow(p0) * (side == 0 ? 1.0 : -1.0);
    for (int i = 1; i <= 6; i++) {
      p += dir * len * 0.5;
      vec2 next = flow(p);
      dir = dot(next, dir) < 0.0 ? -next : next;
      vec4 there = texture2D(tInput, p / uSize);
      // A stroke does not drag one colour across another (white over the dark grips, the model over the slab). Compared
      // with the colour where the stroke is, not with the running mean: the mean would creep across an edge.
      vec4 diff = there - centre;
      float w = (1.0 - float(i) / 7.0) * exp(-dot(diff, diff) * 12.0);
      colour += there * w;
      grain += hash(floor(p / bristle)) * w;
      weight += w;
    }
  }
  colour /= weight; grain /= weight;
  // Bristle grain: light and dark threads along the stroke. Stronger, and a little more colour, toward Van Gogh.
  vec4 c = unpremul(colour);
  float strength = 0.22 + 0.3 * u_swirl;
  vec3 col = c.rgb * (1.0 + (grain - 0.5) * 2.0 * strength);
  // Each stroke a little lighter or darker than the next (paint is never laid twice the same), at the size of a few dabs.
  col *= 1.0 + (noise(p0 / (u_radius * uRatio * 3.0)) - 0.5) * 0.16;
  col = clamp(mix(vec3(luma(col)), col, 1.0 + 0.35 * u_swirl), 0.0, 1.0);
  gl_FragColor = vec4(col * c.a, c.a);
}
`

export const oil: FilterDef = {
  id: 'oil',
  // Only for the light bar's mark: the strokes leave it as drawn.
  model: 'normal',
  passes: [
    { fragment: paint, uniforms: { u_radius: 4 }, update: (u, step) => { u.u_radius.value = paramOf(step, 'radius') } },
    { fragment: strokes, uniforms: { u_radius: 4, u_swirl: 0 }, update: (u, step) => { u.u_radius.value = paramOf(step, 'radius'); u.u_swirl.value = paramOf(step, 'swirl') } },
  ],
}
