#version 450
// The picture of the water, behind what the renderer draws.
layout(set = 1, binding = 0) uniform sampler2DArray tex;

layout(location = 0) in vec2 vUv;

layout(location = 0) out vec4 outColor;

void main() {
    outColor = vec4(texture(tex, vec3(vUv, 0.0)).rgb, 1.0);
}
