#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uStrength;
uniform sampler2D uTexture;
out vec4 fragColor;

void main() {
  vec2 texel = 1.0 / uSize;
  vec2 uv = FlutterFragCoord().xy * texel;
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  vec4 center = texture(uTexture, uv);
  vec3 neighbors = texture(uTexture, uv - vec2(texel.x, 0)).rgb
      + texture(uTexture, uv + vec2(texel.x, 0)).rgb
      + texture(uTexture, uv - vec2(0, texel.y)).rgb
      + texture(uTexture, uv + vec2(0, texel.y)).rgb;
  fragColor = vec4(clamp(center.rgb + uStrength * (center.rgb - neighbors * 0.25),
      vec3(0), vec3(center.a)), center.a);
}
