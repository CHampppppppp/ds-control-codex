// FILTER · ASCII: the model as a picture made of characters. One pass, with the model side (normals).
//
// Per character cell (`cell` CSS pixels tall, 0.6 of that wide, like a monospaced font):
//   • density: how lit the body is there (its normals against one light) picks a character from a ramp, sparse to dense —
//     the shape comes from the model's light and shade, not from its colours;
//   • edges: where the outline of the body crosses the cell, a stroke along it (| / - \) instead of a ramp character;
//   • colour: the cell's own colour as the theme drew it (white shell, dark parts, 光 on the light bar), so the roles stay;
//     where that is too close to the slab under it to read, it is pulled toward the theme's text-on-slab colour.
// Between the characters the canvas stays clear: the slab shows through.
//
// The characters are drawn once into a small texture (an atlas) from the system's monospaced font. They are the
// picture's material, not text the player reads, so they are not in the dictionary (like the pips on a die).
import { CanvasTexture, LinearFilter, type Texture } from 'three'
import { WHITE } from '../../theme/color'
import type { FilterDef } from '../pipeline'
import { paramOf } from '../model'

/** Sparse to dense, then the four strokes. */
const RAMP = ' .:-=+*#%@'
const STROKES = '|/-\\'
const GLYPHS = RAMP + STROKES
const GW = 48, GH = 80

let atlas: Texture | null = null
/** The characters side by side, white on clear. Made on first use (it needs a document). */
function glyphAtlas(): Texture {
  if (atlas) return atlas
  const canvas = document.createElement('canvas')
  canvas.width = GW * GLYPHS.length; canvas.height = GH
  const c = canvas.getContext('2d')
  if (c) {
    c.fillStyle = WHITE
    c.font = `bold ${Math.round(GH * 0.78)}px ui-monospace, Menlo, monospace`
    c.textAlign = 'center'; c.textBaseline = 'middle'
    ;[...GLYPHS].forEach((g, i) => c.fillText(g, GW * (i + 0.5), GH * 0.54))
  }
  atlas = new CanvasTexture(canvas)
  atlas.minFilter = LinearFilter; atlas.magFilter = LinearFilter; atlas.generateMipmaps = false
  return atlas
}

const fragment = /* glsl */ `
uniform float u_cell;
uniform sampler2D tGlyphs;
const float RAMP = ${RAMP.length}.0;
const float GLYPHS = ${GLYPHS.length}.0;
const vec3 LIGHT = vec3(-0.45, 0.6, 0.66);
float lum(vec3 c) { return luma(pow(c, vec3(2.2))); }
float contrast(vec3 a, vec3 b) { float x = lum(a), y = lum(b); return (max(x, y) + 0.05) / (min(x, y) + 0.05); }
// Sums one sample of the cell: colour (premultiplied), body coverage, lit, and the silhouette's gradient.
void main() {
  vec2 cellSize = vec2(0.6, 1.0) * max(4.0, u_cell * uRatio);
  vec2 px = vUv * uSize;
  vec2 cell = floor(px / cellSize);
  vec2 local = px / cellSize - cell;
  vec4 colour = vec4(0.0);
  float body = 0.0, lit = 0.0, alpha = 0.0;
  vec2 grad = vec2(0.0);
  for (int y = 0; y < 3; y++) for (int x = 0; x < 3; x++) {
    vec2 o = vec2(float(x), float(y)) / 2.0;        // 0, ½, 1 across the cell
    vec2 at = (cell + 0.15 + o * 0.7) * cellSize / uSize;
    vec4 c = texture2D(tInput, at);
    vec4 n = texture2D(tModel, at);
    colour += c; alpha += c.a;
    body += step(0.5, n.a);
    if (n.a > 0.5) lit += clamp(dot(normalize(n.xyz * 2.0 - 1.0), normalize(LIGHT)), 0.0, 1.0);
    grad += (o - 0.5) * c.a;
  }
  alpha /= 9.0;
  // Coverage: the picture's, or the body's where the picture is see-through (the holo texture).
  float cover = max(alpha, body / 9.0);
  if (cover < 0.12) { gl_FragColor = vec4(0.0); return; }
  vec3 col = colour.rgb / max(colour.a, 1e-4);
  // Density from the body's light where there is a body; from the picture's own brightness elsewhere (a glowing edge).
  // The light's useful range (0.15…0.95) is spread over the whole ramp, so the shape reads in sparse and dense marks.
  float density = body > 0.5 ? smoothstep(0.15, 0.95, lit / body) : luma(col);
  density *= smoothstep(0.1, 0.6, cover);
  float glyph = floor(clamp(density, 0.0, 0.999) * (RAMP - 1.0) + 1.0);
  // The silhouette crosses the cell: a stroke along it. Its direction is across the gradient of coverage.
  if (cover < 0.9 && length(grad) > 0.6 * max(alpha / cover, 0.2)) {
    float angle = atan(grad.y, grad.x);                     // gradient direction
    float k = mod(floor((angle + 3.14159 / 8.0) / (3.14159 / 4.0)), 4.0); // 0: →, 1: ↗, 2: ↑, 3: ↖
    // The stroke runs perpendicular to the gradient: → gives |, ↗ gives \\, ↑ gives -, ↖ gives /.
    glyph = RAMP + (k == 0.0 ? 0.0 : k == 1.0 ? 3.0 : k == 2.0 ? 2.0 : 1.0);
  }
  // Characters stand on the slab: one that is nearly the slab's colour (a dark body on a dark slab: the grid and concrete presets) is
  // pulled toward the theme's text-on-slab colour until it stands apart from the slab's fill (2:1), keeping as much of its
  // own colour as it can. The other themes' characters already do and are untouched.
  for (int i = 0; i < 4; i++) if (contrast(col, uSlabBase) < 2.0) col = mix(col, uOnSlab, 0.35);
  // A character is more opaque than the faint body it stands for, or a hologram's characters could not be read.
  float a = texture2D(tGlyphs, vec2((glyph + local.x) / GLYPHS, local.y)).a * clamp(alpha / cover * 3.0, 0.7, 1.0);
  gl_FragColor = vec4(col * a, a);
}
`

export const ascii: FilterDef = {
  id: 'ascii',
  model: 'normal',
  passes: [{
    fragment,
    uniforms: { u_cell: 10, tGlyphs: null },
    update: (u, step) => { u.u_cell.value = paramOf(step, 'cell'); u.tGlyphs.value = glyphAtlas() },
  }],
}
