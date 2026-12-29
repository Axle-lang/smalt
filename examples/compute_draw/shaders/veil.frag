#version 450
// A pass that covers the frame with the picture.
#extension GL_GOOGLE_include_directive : require
#include "frame.glsl"
#include "post.glsl"

layout(location = 0) out vec4 outColor;

void main() {
    outColor = vec4(texture(tex, vec3(vUv, 0.0)).rgb, 1.0);
}
