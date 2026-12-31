#version 450
// A flat grid, raised by the heights a kernel wrote: they never leave the GPU.
#extension GL_GOOGLE_include_directive : require
#include "frame.glsl"

layout(std430, set = 3, binding = 0) readonly buffer Heights { float heights[]; };

layout(location = 0) in vec3 inPos;
layout(location = 1) in vec2 inUv;

layout(location = 0) out vec2 vUv;
layout(location = 1) out float vHeight;

void main() {
    vUv = inUv;
    vHeight = heights[gl_VertexIndex];
    gl_Position = fr.viewProj * dr.model * vec4(inPos.xy, vHeight, 1.0);
}
