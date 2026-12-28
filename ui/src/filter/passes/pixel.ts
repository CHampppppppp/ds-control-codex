// FILTER · 像素: blocks like a voxel game. One pass over the picture, with the model side (normals) for the block look.
//
// Per block of `size` CSS pixels:
//   • coverage: the block is all model or all background (no soft edge): its most covered of five samples decides;
//   • colour: that sample's colour, its hue kept (so 光 stays 光, the theme's roles survive), its value in `levels` steps;
//   • voxel faces: the body's normal at the block, lit in three bands, so the smooth plastic turns into flat faces of
//     blocks;
//   • grain: each block a hair lighter or darker than its neighbour (a fixed hash, not noise in time).
import type { FilterDef } from '../pipeline'
import { paramOf } from '../model'

const fragment = /* glsl */ `
uniform float u_size, u_levels;
float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
void main() {
  float s = max(1.0, u_size * uRatio);
  vec2 px = vUv * uSize;
  vec2 cell = floor(px / s);
  vec2 centre = (cell + 0.5) * s;
  // Five samples: the centre and four inner corners. The most opaque one gives the block its colour.
  vec4 best = texture2D(tInput, centre / uSize);
  float covered = step(0.5, best.a);
  vec2 offsets[4];
  offsets[0] = vec2(-0.3, -0.3); offsets[1] = vec2(0.3, -0.3); offsets[2] = vec2(-0.3, 0.3); offsets[3] = vec2(0.3, 0.3);
  for (int i = 0; i < 4; i++) {
    vec4 c = texture2D(tInput, (centre + offsets[i] * s) / uSize);
    covered += step(0.5, c.a);
    if (c.a > best.a) best = c;
  }
  // A translucent body (the holo texture) is still a block where the model side says there is body.
  vec4 n = texture2D(tModel, centre / uSize);
  if (covered < 2.5 && n.a < 0.5) { gl_FragColor = vec4(0.0); return; }
  vec3 col = unpremul(best).rgb;
  // Its opacity in four steps: solid textures stay solid, a hologram stays see-through, by the block.
  float opacity = ceil(best.a * 4.0 - 0.01) / 4.0;
  // Value steps that keep the hue: the brightest channel is stepped and the others follow it, so a near-white never
  // splits into coloured specks and the acid colour keeps exactly its hue.
  float steps = max(1.0, u_levels - 1.0);
  float value = max(max(col.r, col.g), col.b);
  // Voxel faces from the model side: the light (from the upper left, in front) on the body's normal at the block, in
  // three bands, so neighbouring blocks share a face. Where only a halo or an edge is (no body), no shading.
  float face = 1.0;
  if (n.a > 0.5) {
    float lit = dot(normalize(n.xyz * 2.0 - 1.0), normalize(vec3(-0.45, 0.6, 0.66)));
    face = lit > 0.55 ? 1.0 : lit > 0.15 ? 0.88 : 0.74;
  }
  float stepped = floor(value * face * steps + 0.5) / steps;
  col = value > 0.0 ? col * (stepped / value) : col;
  // Grain: each block a hair lighter or darker than its neighbour, in grey (a fixed hash, not noise in time).
  col *= 1.0 + (hash(cell) - 0.5) * 0.05;
  col = clamp(col, 0.0, 1.0);
  gl_FragColor = vec4(col * opacity, opacity);
}
`

export const pixel: FilterDef = {
  id: 'pixel',
  model: 'normal',
  passes: [{
    fragment,
    uniforms: { u_size: 6, u_levels: 6 },
    update: (u, step) => { u.u_size.value = paramOf(step, 'size'); u.u_levels.value = paramOf(step, 'levels') },
  }],
}
