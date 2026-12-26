#version 460 core
#include <flutter/runtime_effect.glsl>
#include "include/sdf.glsl"
#include "include/glass.glsl"

// Liquid Glass material, applied to the live backdrop via ImageFilter.shader.
//
// Uniform contract (ImageFilter.shader): the FIRST uniform must be a vec2 (the
// engine fills it with the input texture size) and the FIRST sampler is the
// backdrop. All other floats are packed by LiquidGlassUniforms in this exact
// order — keep Dart and GLSL in lockstep (see uniform_packing_test).
//
// As a BackdropFilter, FlutterFragCoord and uSize span the whole backdrop
// (≈ the screen), not the bar. So geometry (uThickness, uBlend, uShapeData) is
// packed as a FRACTION of uSize and rebuilt to pixels here via `frac * uSize`;
// this stays correct regardless of dpr and of where the bar sits on screen.

uniform vec2 uSize;            // 0..1  (engine: texture size in px)
uniform float uThickness;      // 2     bevel depth, fraction of width
uniform float uRefractiveIndex;// 3
uniform float uLightAngle;     // 4     radians
uniform float uLightIntensity; // 5
uniform float uAmbient;        // 6
uniform vec4 uGlassColor;      // 7..10 rgb + tint alpha
uniform float uSaturation;     // 11
uniform float uOutline;        // 12    inner specular sheen
uniform float uChromatic;      // 13    chromatic aberration (0 = off)
uniform float uShapeCount;     // 14
uniform float uBlend;          // 15    smin radius, fraction of width
uniform float uBlur;           // 16    frosted blur radius, fraction of width
uniform float uShapeData[48];  // 17..64  8 shapes × (kind,cx,cy,halfW,halfH,r)
                               //          cx,cy,halfW,halfH,r are uSize fractions

uniform sampler2D uBackdrop;   // sampler 0 (engine: filter input)

out vec4 fragColor;

const int kMaxShapes = 8;

// Signed distance of one rounded-box shape. Values are the raw packed floats
// (cx, cy, halfW, halfH, cornerR, all as backdrop fractions) — passed by value
// so the caller indexes uShapeData with literal constants (see below).
float shapeSDF(vec2 p, float cx, float cy, float hw, float hh, float r) {
  vec2 c = vec2(cx, cy) * uSize;
  vec2 b = vec2(hw, hh) * uSize;
  float rr = r * uSize.x;
  return sdRoundedBox(p - c, b, rr);
}

// Combined signed distance of all active shapes, smin-blended. Geometry is
// stored as a fraction of the backdrop; multiply by uSize to get pixels in the
// same space as FlutterFragCoord. Scalars (corner radius, blend) use uSize.x —
// the per-axis ratio is identical, so x and y share one scale.
//
// The shape loop is fully unrolled with literal uShapeData indices: Impeller's
// SkSL compiler rejects indexing a uniform array with a loop induction variable
// ("index expression must be constant"), so each of the kMaxShapes slots is
// sampled explicitly and guarded by `count > n` (the runtime shape count).
float sceneSDF(vec2 p) {
  float d = 1.0e9;
  int count = int(uShapeCount + 0.5);
  float blendPx = uBlend * uSize.x;

  if (count > 0) {
    d = shapeSDF(p, uShapeData[1], uShapeData[2], uShapeData[3], uShapeData[4], uShapeData[5]);
  }
  if (count > 1) {
    d = sminPoly(d, shapeSDF(p, uShapeData[7], uShapeData[8], uShapeData[9], uShapeData[10], uShapeData[11]), blendPx);
  }
  if (count > 2) {
    d = sminPoly(d, shapeSDF(p, uShapeData[13], uShapeData[14], uShapeData[15], uShapeData[16], uShapeData[17]), blendPx);
  }
  if (count > 3) {
    d = sminPoly(d, shapeSDF(p, uShapeData[19], uShapeData[20], uShapeData[21], uShapeData[22], uShapeData[23]), blendPx);
  }
  if (count > 4) {
    d = sminPoly(d, shapeSDF(p, uShapeData[25], uShapeData[26], uShapeData[27], uShapeData[28], uShapeData[29]), blendPx);
  }
  if (count > 5) {
    d = sminPoly(d, shapeSDF(p, uShapeData[31], uShapeData[32], uShapeData[33], uShapeData[34], uShapeData[35]), blendPx);
  }
  if (count > 6) {
    d = sminPoly(d, shapeSDF(p, uShapeData[37], uShapeData[38], uShapeData[39], uShapeData[40], uShapeData[41]), blendPx);
  }
  if (count > 7) {
    d = sminPoly(d, shapeSDF(p, uShapeData[43], uShapeData[44], uShapeData[45], uShapeData[46], uShapeData[47]), blendPx);
  }
  return d;
}

// Outward-pointing gradient of the scene SDF (central differences).
vec2 sceneGrad(vec2 p) {
  const float e = 1.0;
  float dx = sceneSDF(p + vec2(e, 0.0)) - sceneSDF(p - vec2(e, 0.0));
  float dy = sceneSDF(p + vec2(0.0, e)) - sceneSDF(p - vec2(0.0, e));
  return normalize(vec2(dx, dy) + vec2(1.0e-6));
}

// Frosted (Apple-like) blur of the backdrop around [uv], radius in pixels.
// Sampling the full, *un-clipped* backdrop here — rather than pre-blurring via
// ImageFilter.compose — is what avoids the clip/bounds artifacts a
// BackdropFilter blur produces inside a ClipRRect (ghost reflection below the
// bar, edge falloff, and the horizontal seam across it).
//
// Samples are placed on a golden-angle (Vogel) spiral with a Gaussian weight,
// precomputed offline into normalized constants (zero per-pixel sqrt/exp/sin/cos).
vec3 frostedSample(vec2 uv, vec2 pxToUv, float radiusPx) {
  if (radiusPx <= 0.5) {
    return texture(uBackdrop, uv).rgb;
  }
  vec2 scale = radiusPx * pxToUv;
  vec3 sum = vec3(0.0);
  sum += texture(uBackdrop, uv + vec2(+0.1443376, +0.0000000) * scale).rgb * 0.0924700;
  sum += texture(uBackdrop, uv + vec2(-0.1843422, +0.1688726) * scale).rgb * 0.0850765;
  sum += texture(uBackdrop, uv + vec2(+0.0282165, -0.3215128) * scale).rgb * 0.0782742;
  sum += texture(uBackdrop, uv + vec2(+0.2323514, +0.3030613) * scale).rgb * 0.0720157;
  sum += texture(uBackdrop, uv + vec2(-0.4263934, -0.0754230) * scale).rgb * 0.0662577;
  sum += texture(uBackdrop, uv + vec2(+0.4039171, -0.2569390) * scale).rgb * 0.0609600;
  sum += texture(uBackdrop, uv + vec2(-0.1351024, +0.5025741) * scale).rgb * 0.0560859;
  sum += texture(uBackdrop, uv + vec2(-0.2576549, -0.4960988) * scale).rgb * 0.0516015;
  sum += texture(uBackdrop, uv + vec2(+0.5590080, +0.2041488) * scale).rgb * 0.0474757;
  sum += texture(uBackdrop, uv + vec2(-0.5815547, +0.2400573) * scale).rgb * 0.0436798;
  sum += texture(uBackdrop, uv + vec2(+0.2803478, -0.5990869) * scale).rgb * 0.0401873;
  sum += texture(uBackdrop, uv + vec2(+0.2071699, +0.6604902) * scale).rgb * 0.0369741;
  sum += texture(uBackdrop, uv + vec2(-0.6244124, -0.3618598) * scale).rgb * 0.0340178;
  sum += texture(uBackdrop, uv + vec2(+0.7325068, -0.1610396) * scale).rgb * 0.0312979;
  sum += texture(uBackdrop, uv + vec2(-0.4470375, +0.6358649) * scale).rgb * 0.0287955;
  sum += texture(uBackdrop, uv + vec2(-0.1032760, -0.7969739) * scale).rgb * 0.0264931;
  sum += texture(uBackdrop, uv + vec2(+0.6340135, +0.5343472) * scale).rgb * 0.0243748;
  sum += texture(uBackdrop, uv + vec2(-0.8531834, +0.0352818) * scale).rgb * 0.0224259;
  sum += texture(uBackdrop, uv + vec2(+0.6223318, -0.6193032) * scale).rgb * 0.0206329;
  sum += texture(uBackdrop, uv + vec2(-0.0416364, +0.9004257) * scale).rgb * 0.0189831;
  sum += texture(uBackdrop, uv + vec2(-0.5921507, -0.7095944) * scale).rgb * 0.0174653;
  sum += texture(uBackdrop, uv + vec2(+0.9380321, +0.1262109) * scale).rgb * 0.0160689;
  sum += texture(uBackdrop, uv + vec2(-0.7947927, +0.5529960) * scale).rgb * 0.0147841;
  sum += texture(uBackdrop, uv + vec2(+0.2171831, -0.9654005) * scale).rgb * 0.0136020;
  return sum;
}

vec3 frostedTapRgb(vec2 uvR, vec2 uvG, vec2 uvB, vec2 off) {
  return vec3(
    texture(uBackdrop, uvR + off).r,
    texture(uBackdrop, uvG + off).g,
    texture(uBackdrop, uvB + off).b
  );
}

vec3 frostedSampleChromatic(vec2 uvR, vec2 uvG, vec2 uvB, vec2 pxToUv, float radiusPx) {
  if (radiusPx <= 0.5) {
    return vec3(
      texture(uBackdrop, uvR).r,
      texture(uBackdrop, uvG).g,
      texture(uBackdrop, uvB).b
    );
  }
  vec2 scale = radiusPx * pxToUv;
  vec3 sum = vec3(0.0);
  sum += frostedTapRgb(uvR, uvG, uvB, vec2(+0.1443376, +0.0000000) * scale) * 0.0924700;
  sum += frostedTapRgb(uvR, uvG, uvB, vec2(-0.1843422, +0.1688726) * scale) * 0.0850765;
  sum += frostedTapRgb(uvR, uvG, uvB, vec2(+0.0282165, -0.3215128) * scale) * 0.0782742;
  sum += frostedTapRgb(uvR, uvG, uvB, vec2(+0.2323514, +0.3030613) * scale) * 0.0720157;
  sum += frostedTapRgb(uvR, uvG, uvB, vec2(-0.4263934, -0.0754230) * scale) * 0.0662577;
  sum += frostedTapRgb(uvR, uvG, uvB, vec2(+0.4039171, -0.2569390) * scale) * 0.0609600;
  sum += frostedTapRgb(uvR, uvG, uvB, vec2(-0.1351024, +0.5025741) * scale) * 0.0560859;
  sum += frostedTapRgb(uvR, uvG, uvB, vec2(-0.2576549, -0.4960988) * scale) * 0.0516015;
  sum += frostedTapRgb(uvR, uvG, uvB, vec2(+0.5590080, +0.2041488) * scale) * 0.0474757;
  sum += frostedTapRgb(uvR, uvG, uvB, vec2(-0.5815547, +0.2400573) * scale) * 0.0436798;
  sum += frostedTapRgb(uvR, uvG, uvB, vec2(+0.2803478, -0.5990869) * scale) * 0.0401873;
  sum += frostedTapRgb(uvR, uvG, uvB, vec2(+0.2071699, +0.6604902) * scale) * 0.0369741;
  sum += frostedTapRgb(uvR, uvG, uvB, vec2(-0.6244124, -0.3618598) * scale) * 0.0340178;
  sum += frostedTapRgb(uvR, uvG, uvB, vec2(+0.7325068, -0.1610396) * scale) * 0.0312979;
  sum += frostedTapRgb(uvR, uvG, uvB, vec2(-0.4470375, +0.6358649) * scale) * 0.0287955;
  sum += frostedTapRgb(uvR, uvG, uvB, vec2(-0.1032760, -0.7969739) * scale) * 0.0264931;
  sum += frostedTapRgb(uvR, uvG, uvB, vec2(+0.6340135, +0.5343472) * scale) * 0.0243748;
  sum += frostedTapRgb(uvR, uvG, uvB, vec2(-0.8531834, +0.0352818) * scale) * 0.0224259;
  sum += frostedTapRgb(uvR, uvG, uvB, vec2(+0.6223318, -0.6193032) * scale) * 0.0206329;
  sum += frostedTapRgb(uvR, uvG, uvB, vec2(-0.0416364, +0.9004257) * scale) * 0.0189831;
  sum += frostedTapRgb(uvR, uvG, uvB, vec2(-0.5921507, -0.7095944) * scale) * 0.0174653;
  sum += frostedTapRgb(uvR, uvG, uvB, vec2(+0.9380321, +0.1262109) * scale) * 0.0160689;
  sum += frostedTapRgb(uvR, uvG, uvB, vec2(-0.7947927, +0.5529960) * scale) * 0.0147841;
  sum += frostedTapRgb(uvR, uvG, uvB, vec2(+0.2171831, -0.9654005) * scale) * 0.0136020;
  return sum;
}

void main() {
  vec2 fragPx = FlutterFragCoord().xy;
  vec2 uv = fragPx / uSize;
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif

  float sd = sceneSDF(fragPx);

  // Outside the glass: pass the backdrop through (ClipRRect removes it anyway).
  if (sd > 0.0) {
    fragColor = texture(uBackdrop, uv);
    return;
  }

  float thicknessPx = uThickness * uSize.x; // fraction → pixels
  vec2 pxToUv = vec2(1.0) / uSize;

  // Bubble lensing — radial and uniform. The whole displacement is driven by
  // the SDF gradient (the outward rim normal), so every edge AND corner bends
  // the same way, like Apple's material. Both axes share one sign on purpose:
  // giving X and Y opposite signs shears the field diagonally (one corner grows
  // while the opposite shrinks).
  vec2 grad = sceneGrad(fragPx);
  vec3 n = glassNormal(sd, grad, thicknessPx);

  // Gather the SURROUNDING content into the rim — the defining Liquid-Glass
  // move. Snell's law: the horizontal drift of the view ray as it crosses the
  // glass is tan(angle) * thickness, and tan(angle) DIVERGES as the bevel
  // steepens toward the edge. That divergence (1 / n.z, where the surface tips
  // from facing the viewer to nearly horizontal at the rim) is what pulls a wide
  // band of the content from OUTSIDE the bar inward and compresses it at the
  // edge — not just the pixels directly under it.
  //
  // The displacement runs outward along the rim normal (grad), so it stays
  // radially symmetric (a per-axis sign shears it into one-corner-grows). n.z is
  // clamped so the rim reach stays finite.
  const float kReach = 1.0;     // overall gather strength
  const float kRimClamp = 0.13; // caps the rim divergence (1 / 0.13 ≈ 7.7x)
  const float kBand = 1.6;      // how far inward the refracting rim band reaches
  float edge = clamp(1.0 + sd / (max(thicknessPx, 1.0) * kBand), 0.0, 1.0); // 0 centre → 1 rim
  float reach = thicknessPx * kReach / max(n.z, kRimClamp);
  // Radial, continuous, INWARD. The displacement runs along the rim normal but
  // points inward (-grad), so the rim compresses and bends the content from
  // BEHIND/inside the edge instead of reaching outward. -grad rotates smoothly
  // around the rounded corners → one unbroken ring, symmetric, no break at the
  // corners — and no dark margin dragged in at the sides (a full-width bar has
  // nothing colourful beside it to pull outward, so we look inward instead).
  vec2 gather = -grad * edge * reach * pxToUv;

  float blurPx = uBlur * uSize.x; // fraction → pixels
  vec3 col;
  if (uChromatic > 0.0) {
    // Chromatic dispersion: channels gather from slightly different distances
    // while sharing the precomputed kernel offsets.
    col = frostedSampleChromatic(
      uv + gather * (1.0 + uChromatic),
      uv + gather,
      uv + gather * (1.0 - uChromatic),
      pxToUv,
      blurPx
    );
  } else {
    col = frostedSample(uv + gather, pxToUv, blurPx);
  }

  // Tint + vibrancy (adaptive), ambient lift.
  col = applyGlassColor(col, uGlassColor, uSaturation);
  col += uAmbient * 0.05;

  // Directional edge light: a bright, crisp highlight on the rim facing the
  // light; a subtle shade on the opposite rim (rounded-edge 3D cue); a faint
  // all-around inner sheen. This is the signature Apple "rim of light".
  //
  // The vertical component is negated because this fragment/SDF space runs
  // y-down, so a light "from above" must point toward smaller y. (The capsule
  // is vertically symmetric, so the shape looks right either way — but without
  // this, the highlight lands on the bottom edge instead of the top.)
  vec2 L = vec2(cos(uLightAngle), -sin(uLightAngle));
  float facing = dot(normalize(n.xy + vec2(1e-5)), L); // -1..1
  float rim = glassFresnel(n);                         // 0 centre → 1 edge
  col += rim * smoothstep(0.0, 1.0, facing) * uLightIntensity * 0.9;
  col -= rim * smoothstep(0.0, 1.0, -facing) * 0.10;
  col += rim * uOutline * 0.12;

  fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
}
