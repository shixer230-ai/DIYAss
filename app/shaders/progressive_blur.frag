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

  // 每像素固定蓝噪相位旋转（仅 1 次 sin/cos + 32 核离线预计算 Vogel 偏移与归一化高斯权重）
  float ign = fract(52.9829189 * fract(dot(fragPx, vec2(0.06711056, 0.00583715))));
  float baseAng = ign * 6.28318530718;
  float ca = cos(baseAng);
  float sa = sin(baseAng);
  vec2 rUv = radiusPx / uSize;
  mat2 rotUv = mat2(ca * rUv.x, sa * rUv.y, -sa * rUv.x, ca * rUv.y);

  const vec2 uvMin = vec2(0.001);
  const vec2 uvMax = vec2(0.999);

  vec3 sum = center.rgb * 0.0235686;
  sum += texture(uBackdrop, clamp(uv + rotUv * vec2(+0.1250000, +0.0000000), uvMin, uvMax)).rgb * 0.0575567;
  sum += texture(uBackdrop, clamp(uv + rotUv * vec2(-0.1596450, +0.1462479), uvMin, uvMax)).rgb * 0.0549210;
  sum += texture(uBackdrop, clamp(uv + rotUv * vec2(+0.0244362, -0.2784383), uvMin, uvMax)).rgb * 0.0524060;
  sum += texture(uBackdrop, clamp(uv + rotUv * vec2(+0.2012222, +0.2624588), uvMin, uvMax)).rgb * 0.0500061;
  sum += texture(uBackdrop, clamp(uv + rotUv * vec2(-0.3692676, -0.0653182), uvMin, uvMax)).rgb * 0.0477162;
  sum += texture(uBackdrop, clamp(uv + rotUv * vec2(+0.3498025, -0.2225157), uvMin, uvMax)).rgb * 0.0455311;
  sum += texture(uBackdrop, clamp(uv + rotUv * vec2(-0.1170021, +0.4352419), uvMin, uvMax)).rgb * 0.0434461;
  sum += texture(uBackdrop, clamp(uv + rotUv * vec2(-0.2231357, -0.4296341), uvMin, uvMax)).rgb * 0.0414565;
  sum += texture(uBackdrop, clamp(uv + rotUv * vec2(+0.4841151, +0.1767981), uvMin, uvMax)).rgb * 0.0395581;
  sum += texture(uBackdrop, clamp(uv + rotUv * vec2(-0.5036411, +0.2078957), uvMin, uvMax)).rgb * 0.0377466;
  sum += texture(uBackdrop, clamp(uv + rotUv * vec2(+0.2427883, -0.5188245), uvMin, uvMax)).rgb * 0.0360180;
  sum += texture(uBackdrop, clamp(uv + rotUv * vec2(+0.1794144, +0.5720013), uvMin, uvMax)).rgb * 0.0343687;
  sum += texture(uBackdrop, clamp(uv + rotUv * vec2(-0.5407570, -0.3133797), uvMin, uvMax)).rgb * 0.0327948;
  sum += texture(uBackdrop, clamp(uv + rotUv * vec2(+0.6343695, -0.1394644), uvMin, uvMax)).rgb * 0.0312930;
  sum += texture(uBackdrop, clamp(uv + rotUv * vec2(-0.3871458, +0.5506751), uvMin, uvMax)).rgb * 0.0298600;
  sum += texture(uBackdrop, clamp(uv + rotUv * vec2(-0.0894397, -0.6901996), uvMin, uvMax)).rgb * 0.0284926;
  sum += texture(uBackdrop, clamp(uv + rotUv * vec2(+0.5490718, +0.4627583), uvMin, uvMax)).rgb * 0.0271878;
  sum += texture(uBackdrop, clamp(uv + rotUv * vec2(-0.7388785, +0.0305549), uvMin, uvMax)).rgb * 0.0259428;
  sum += texture(uBackdrop, clamp(uv + rotUv * vec2(+0.5389551, -0.5363323), uvMin, uvMax)).rgb * 0.0247548;
  sum += texture(uBackdrop, clamp(uv + rotUv * vec2(-0.0360582, +0.7797915), uvMin, uvMax)).rgb * 0.0236212;
  sum += texture(uBackdrop, clamp(uv + rotUv * vec2(-0.5128175, -0.6145268), uvMin, uvMax)).rgb * 0.0225395;
  sum += texture(uBackdrop, clamp(uv + rotUv * vec2(+0.8123596, +0.1093018), uvMin, uvMax)).rgb * 0.0215074;
  sum += texture(uBackdrop, clamp(uv + rotUv * vec2(-0.6883106, +0.4789086), uvMin, uvMax)).rgb * 0.0205225;
  sum += texture(uBackdrop, clamp(uv + rotUv * vec2(+0.1880861, -0.8360614), uvMin, uvMax)).rgb * 0.0195827;
  sum += texture(uBackdrop, clamp(uv + rotUv * vec2(+0.4350333, +0.7591911), uvMin, uvMax)).rgb * 0.0186859;
  sum += texture(uBackdrop, clamp(uv + rotUv * vec2(-0.8504484, -0.2713162), uvMin, uvMax)).rgb * 0.0178302;
  sum += texture(uBackdrop, clamp(uv + rotUv * vec2(+0.8261024, -0.3816803), uvMin, uvMax)).rgb * 0.0170137;
  sum += texture(uBackdrop, clamp(uv + rotUv * vec2(-0.3578882, +0.8551556), uvMin, uvMax)).rgb * 0.0162346;
  sum += texture(uBackdrop, clamp(uv + rotUv * vec2(-0.3194073, -0.8880338), uvMin, uvMax)).rgb * 0.0154912;
  sum += texture(uBackdrop, clamp(uv + rotUv * vec2(+0.8499086, +0.4466882), uvMin, uvMax)).rgb * 0.0147818;
  sum += texture(uBackdrop, clamp(uv + rotUv * vec2(-0.9440346, +0.2488445), uvMin, uvMax)).rgb * 0.0141049;
  sum += texture(uBackdrop, clamp(uv + rotUv * vec2(+0.5365958, -0.8345298), uvMin, uvMax)).rgb * 0.0134590;

  fragColor = vec4(sum, center.a);
}
