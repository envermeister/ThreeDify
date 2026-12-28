#version 460 core
#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 uSize;         // Çizim alanı, mantıksal piksel
uniform float uPixelRatio;  // Fiziksel / mantıksal piksel
uniform vec4 uVideoRect;    // Videonun göz görüntüsündeki yeri (x, y, en, boy; 0-1)
uniform float uFormat;      // OutputFormat.shaderIndex; 5 = derinlik haritası
uniform float uSource;      // SourceLayout.shaderIndex
uniform float uDisparity;   // En büyük göz farkı, video genişliğine oranla
uniform float uConvergence; // Ekran düzlemindeki derinlik
uniform float uSwapEyes;
uniform float uGhosting;
uniform float uEyeHeight;   // Alt alta kaynakta tek gözün payı; arada boşluk yoksa 0.5
uniform float uSourceRows;  // Satır aralıklı kaynağın satır sayısı
uniform float uShownEye;    // Aktif gözlükte bu yenilemede gösterilen göz
uniform sampler2D uVideo;
uniform sampler2D uDepth;

out vec4 fragColor;

const int kSteps = 16;

float depthAt(vec2 uv) {
  return texture(uDepth, uv).r;
}

// Hedef gözde bu noktada görünen kaynak pikseli bulur. Yakından uzağa arandığı
// için öndeki nesne arkadakini örter; açılan boşluğu arka plan doldurur.
vec2 displace(vec2 uv, float eye) {
  float reach = uDisparity * max(uConvergence, 1.0 - uConvergence);
  uv = 0.5 + (uv - 0.5) * (1.0 - reach);

  float side = eye < 0.5 ? -0.5 : 0.5;
  float scale = side * uDisparity;
  float previousPlane = 1.0;
  float previousGap = 0.0;
  float plane = 1.0;
  for (int i = 0; i <= kSteps; i++) {
    plane = 1.0 - float(i) / float(kSteps);
    float gap = plane - depthAt(vec2(uv.x + scale * (plane - uConvergence), uv.y));
    if (gap <= 0.0) {
      if (i > 0) {
        plane = mix(previousPlane, plane, previousGap / max(previousGap - gap, 1e-4));
      }
      break;
    }
    previousPlane = plane;
    previousGap = gap;
  }
  return vec2(uv.x + scale * (plane - uConvergence), uv.y);
}

vec3 eyeColor(vec2 view, float eye) {
  vec2 uv = (view - uVideoRect.xy) / uVideoRect.zw;
  if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) {
    return vec3(0.0);
  }
  if (uSource > 2.5) {
    float pair = clamp(floor(uv.y * uSourceRows * 0.5), 0.0, uSourceRows * 0.5 - 1.0);
    uv.y = (pair * 2.0 + eye + 0.5) / uSourceRows;
  } else if (uSource > 1.5) {
    uv.y = clamp(uv.y, 0.001, 0.999) * uEyeHeight + (1.0 - uEyeHeight) * eye;
  } else if (uSource > 0.5) {
    uv.x = clamp(uv.x, 0.001, 0.999) * 0.5 + 0.5 * eye;
  } else {
    uv = displace(uv, eye);
  }
  return texture(uVideo, uv).rgb;
}

vec3 finalColor(vec2 view, float eye) {
  if (uSwapEyes > 0.5) {
    eye = 1.0 - eye;
  }
  vec3 color = eyeColor(view, eye);
  if (uGhosting > 0.0) {
    vec3 leak = eyeColor(view, 1.0 - eye);
    color = clamp((color - uGhosting * leak) / (1.0 - uGhosting), 0.0, 1.0);
  }
  return color;
}

void main() {
  vec2 size = floor(uSize * uPixelRatio + 0.5);
  vec2 pixel = FlutterFragCoord().xy * uPixelRatio;
  vec2 view = pixel / size;
  vec3 color;

  if (uFormat < 0.5) {
    // 3D videoyu 2D izlerken tek göz gösterilir.
    color = eyeColor(view, uSwapEyes);
  } else if (uFormat < 1.5) {
    // Satır çiftinin ikisi de aynı kaynak yüksekliğinden örneklenir; böylece
    // gözler arasında dikey kayma oluşmaz ve iki satır ortalanır.
    float row = floor(pixel.y);
    float pair = floor(row * 0.5);
    view.y = (pair * 2.0 + 1.0) / size.y;
    color = finalColor(view, row - pair * 2.0);
  } else if (uFormat < 2.5) {
    float eye = step(0.5, view.x);
    color = finalColor(vec2(view.x * 2.0 - eye, view.y), eye);
  } else if (uFormat < 3.5) {
    float eye = step(0.5, view.y);
    color = finalColor(vec2(view.x, view.y * 2.0 - eye), eye);
  } else if (uFormat < 4.5) {
    // Dubois kırmızı-camgöbeği matrisleri
    vec3 left = eyeColor(view, uSwapEyes);
    vec3 right = eyeColor(view, 1.0 - uSwapEyes);
    color = clamp(
        vec3(dot(left, vec3(0.456, 0.500, 0.176)) + dot(right, vec3(-0.043, -0.088, -0.002)),
             dot(left, vec3(-0.040, -0.038, -0.016)) + dot(right, vec3(0.378, 0.734, -0.018)),
             dot(left, vec3(-0.015, -0.021, -0.005)) + dot(right, vec3(-0.072, -0.113, 1.226))),
        0.0, 1.0);
  } else if (uFormat > 5.5) {
    color = finalColor(view, uShownEye);
  } else {
    vec2 uv = (view - uVideoRect.xy) / uVideoRect.zw;
    bool outside = uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0;
    color = outside ? vec3(0.0) : vec3(depthAt(uv));
  }
  fragColor = vec4(color, 1.0);
}
