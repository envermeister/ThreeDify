#version 460 core
#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 uSize;
uniform vec2 uLowSize;
uniform sampler2D uImage;
uniform sampler2D uLowImage;
uniform sampler2D uLowDepth;

out vec4 fragColor;

const float kColorSigma = 0.09;
const float kSpatialSigma = 1.1;

// Enlarges the low-resolution depth while fitting it to the colour edges of the
// video (joint bilateral upsampling).
void main() {
  vec2 uv = FlutterFragCoord().xy / uSize;
  vec3 color = texture(uImage, uv).rgb;
  vec2 position = uv * uLowSize - 0.5;
  vec2 base = floor(position + 0.5);

  float sum = 0.0;
  float total = 0.0;
  for (int y = -2; y <= 2; y++) {
    for (int x = -2; x <= 2; x++) {
      vec2 texel = clamp(base + vec2(float(x), float(y)), vec2(0.0), uLowSize - 1.0);
      vec2 lowUv = (texel + 0.5) / uLowSize;
      vec2 distance = texel - position;
      vec3 difference = texture(uLowImage, lowUv).rgb - color;
      float weight =
          exp(-dot(distance, distance) / (2.0 * kSpatialSigma * kSpatialSigma) -
              dot(difference, difference) / (2.0 * kColorSigma * kColorSigma)) +
          1e-5;
      sum += texture(uLowDepth, lowUv).r * weight;
      total += weight;
    }
  }
  fragColor = vec4(vec3(sum / total), 1.0);
}
