#version 460 core
#include <flutter/runtime_effect.glsl>

// 页面头尾渐进光学模糊着色器（配合 ui.ImageFilter.shader + BackdropFilter 使用）：
// 模糊半径从内侧边界的 0.0px 沿 smoothstep 连续渐变至屏边 uMaxRadius，
// 零不透明色带、零硬裁切线，标题栏/输入栏保持全透明即可自然融合滚动内容
//
// Uniform 约定（ImageFilter.shader）：
// 0..1 必须为引擎自动填入的 vec2 uSize，sampler 0 必须为 uBackdrop
uniform vec2 uSize;        // 0..1  物理像素尺寸（引擎填充）
uniform float uBandTop;    // 2     模糊带顶边相对屏高 [0..1]（y 向下）
uniform float uBandBottom; // 3     模糊带底边相对屏高 [0..1]（y 向下）
uniform float uDirection;  // 4     0.0 = 顶部（上强下 0），1.0 = 底部（上 0 下强）
uniform float uMaxRadius;  // 5     最大模糊半径相对屏宽

uniform sampler2D uBackdrop;

out vec4 fragColor;

void main() {
  vec2 fragPx = FlutterFragCoord().xy;
  vec2 uv = fragPx / uSize;
  float yFrac = uv.y;
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif

  float span = max(uBandBottom - uBandTop, 1.0e-4);
  float raw = clamp((yFrac - uBandTop) / span, 0.0, 1.0);
  float t = uDirection < 0.5 ? (1.0 - raw) : raw;

  // C1 平滑曲线：内侧边界值与一阶导数同为 0（零接缝），中段快速抬升至饱满柔焦
  float st = t * t * (3.0 - 2.0 * t);
  float ease = 1.0 - (1.0 - st) * (1.0 - st);
  float radiusPx = ease * uMaxRadius * uSize.x;

  vec4 center = texture(uBackdrop, uv);
  if (radiusPx <= 0.35) {
    fragColor = center;
    return;
  }

  // 每像素固定蓝噪相位旋转 Vogel 螺旋，32 采样 + 扁平高斯核消除中心锐影，获得浓郁光学磨砂
  const int kTaps = 32;
  const float kGolden = 2.399963229728653;
  float ign = fract(52.9829189 * fract(dot(fragPx, vec2(0.06711056, 0.00583715))));
  float baseAng = ign * 6.28318530718;

  vec2 pxToUv = vec2(1.0) / uSize;
  vec3 sum = center.rgb * 0.4;
  float wsum = 0.4;

  for (int i = 0; i < kTaps; i++) {
    float s = (float(i) + 0.5) / float(kTaps);
    float rad = sqrt(s) * radiusPx;
    float ang = baseAng + float(i) * kGolden;
    float w = exp(-1.5 * s);
    vec2 sampleUv = clamp(
      uv + vec2(cos(ang), sin(ang)) * rad * pxToUv,
      vec2(0.001),
      vec2(0.999)
    );
    sum += texture(uBackdrop, sampleUv).rgb * w;
    wsum += w;
  }

  fragColor = vec4(sum / wsum, center.a);
}
