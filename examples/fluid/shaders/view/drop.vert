#version 450
// A drop: a triangle that faces the eye, around the disc its sphere looks like. Three corners a
// particle, read from the buffers the kernels wrote: there is nothing to feed it.
#extension GL_GOOGLE_include_directive : require
#include "view.glsl"

layout(std430, set = 0, binding = 0) readonly buffer At { vec4 at[]; };
layout(std430, set = 0, binding = 1) readonly buffer Speeds { float speeds[]; };

layout(location = 0) out vec2 vCorner;
layout(location = 1) flat out vec3 vColor;

const vec2 CORNERS[3] = vec2[](vec2(-1.7320508, -1.0), vec2(1.7320508, -1.0), vec2(0.0, 2.0));

// The speed at which water is all foam.
const float FOAM = 28.0;

vec3 colorAt(float speed) {
    float t = clamp(speed / FOAM, 0.0, 1.0);
    vec3 water = mix(vec3(0.02, 0.16, 0.42), vec3(0.10, 0.52, 0.78), smoothstep(0.0, 0.5, t));
    return mix(water, vec3(0.90, 0.97, 1.0), smoothstep(0.4, 1.0, t));
}

void main() {
    int i = gl_VertexIndex / 3;
    vCorner = CORNERS[gl_VertexIndex % 3];
    vColor = colorAt(length(vec3(speeds[i * 3], speeds[i * 3 + 1], speeds[i * 3 + 2])));
    vec3 aside = vCorner.x * view.right.xyz + vCorner.y * view.up.xyz;
    gl_Position = toTarget(at[i].xyz + view.right.w * aside);
}
