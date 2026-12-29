#version 450
// The picture a kernel painted, lighter on the crests.
layout(set = 1, binding = 0) uniform sampler2DArray tex;

layout(location = 0) in vec2 vUv;
layout(location = 1) in float vHeight;

layout(location = 0) out vec4 outColor;

void main() {
    outColor = vec4(texture(tex, vec3(vUv, 0.0)).rgb * (0.6 + vHeight), 1.0);
}
