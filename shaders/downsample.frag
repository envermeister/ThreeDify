#version 460 core
#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 uSize;
uniform sampler2D uImage;

out vec4 fragColor;

const int kTaps = 6;

// Titreme yapmayan küçültme: her hedef piksel kapladığı alanın ortalamasıdır.
void main() {
  vec2 origin = floor(FlutterFragCoord().xy);
  vec3 sum = vec3(0.0);
  for (int y = 0; y < kTaps; y++) {
    for (int x = 0; x < kTaps; x++) {
      vec2 offset = (vec2(float(x), float(y)) + 0.5) / float(kTaps);
      sum += texture(uImage, (origin + offset) / uSize).rgb;
    }
  }
  fragColor = vec4(sum / float(kTaps * kTaps), 1.0);
}
