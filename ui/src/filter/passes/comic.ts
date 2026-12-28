// FILTER · 三渲二美漫: a comic-book page. One pass, with the model side (normals).
//
//   • colour bands: the body's light (normals against one light) in `levels` hard bands multiplies the theme's colour —
//     the plastic is flat colour with hard shadow shapes, the hue untouched;
//   • ink: a line wherever the body's outline or a fold (a jump in its normal) is — `ink` CSS pixels for a fold, 1.6 times
//     that for the outline; drawn in the theme's darkest colour, and outside the outline too, so the figure has a contour;
//   • Ben-Day dots: in the shadow bands, a 45° grid of dots in the darkest colour, bigger where it is darker (`dots`
//     sets how strong);
//   • a touch more saturation, as printed comics are.
// The light bar (the model side's mark) is left as drawn: it glows through the page.
import type { FilterDef } from '../pipeline'
import { paramOf } from '../model'

const fragment = /* glsl */ `
uniform float u_levels, u_ink, u_dots;
const vec3 LIGHT = vec3(-0.45, 0.6, 0.66);
vec3 normalAt(vec4 n) { return normalize(n.xyz * 2.0 - 1.0); }
void main() {
  vec4 src = texture2D(tInput, vUv);
  vec4 n0 = texture2D(tModel, vUv);
  // The light bar is the theme's mark: no ink, no bands over it (it would vanish under the folds' lines).
  if (isMark(n0)) { gl_FragColor = src; return; }
  // Ink: the body's outline (its coverage changes) or a fold (its normal turns sharply), looked for at the line's radius.
  float r = u_ink * uRatio;
  if (r > 0.0) {
    float edge = 0.0;
    for (int i = 0; i < 8; i++) {
      float a = float(i) * 0.785398;
      vec2 dir = vec2(cos(a), sin(a));
      // The outline is drawn heavier than the folds inside it, as a comic's contour is.
      edge = max(edge, abs(texture2D(tModel, vUv + dir * r * 1.6 / uSize).a - n0.a));
      vec4 n = texture2D(tModel, vUv + dir * r / uSize);
      if (n.a > 0.5 && n0.a > 0.5) edge = max(edge, smoothstep(0.2, 0.45, 1.0 - dot(normalAt(n), normalAt(n0))));
    }
    if (edge > 0.5) { gl_FragColor = vec4(uDarkest, 1.0); return; }
  }
  if (src.a < 0.004) { gl_FragColor = vec4(0.0); return; }
  vec4 c = unpremul(src);
  vec3 col = c.rgb;
  float shade = 1.0;
  if (n0.a > 0.5) {
    float lit = clamp(dot(normalAt(n0), normalize(LIGHT)) * 0.5 + 0.5, 0.0, 1.0);
    float levels = max(2.0, u_levels);
    float band = min(floor(lit * levels), levels - 1.0) / (levels - 1.0);
    shade = mix(0.58, 1.0, band);
    col *= shade;
    // Ben-Day dots in the shadow bands, on a grid turned 45°, every 7 CSS pixels.
    if (shade < 0.99 && u_dots > 0.0) {
      float spacing = 7.0 * uRatio;
      vec2 p = mat2(0.7071, -0.7071, 0.7071, 0.7071) * (vUv * uSize) / spacing;
      float d = length(fract(p) - 0.5);
      float radius = sqrt((1.0 - shade) / 0.42) * 0.42 * u_dots;
      col = mix(col, uDarkest, (1.0 - smoothstep(radius - 0.06, radius, d)) * 0.55);
    }
  }
  col = clamp(mix(vec3(luma(col)), col, 1.2), 0.0, 1.0);
  gl_FragColor = vec4(col * c.a, c.a);
}
`

export const comic: FilterDef = {
  id: 'comic',
  model: 'normal',
  passes: [{
    fragment,
    uniforms: { u_levels: 3, u_ink: 1.5, u_dots: 0.5 },
    update: (u, step) => { u.u_levels.value = paramOf(step, 'levels'); u.u_ink.value = paramOf(step, 'ink'); u.u_dots.value = paramOf(step, 'dots') },
  }],
}
