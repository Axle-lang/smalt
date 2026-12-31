#version 450
// The sphere on a drop's triangle, lit from above.
#extension GL_GOOGLE_include_directive : require
#include "view.glsl"

layout(location = 0) in vec2 vCorner;
layout(location = 1) flat in vec3 vColor;

layout(location = 0) out vec4 outColor;

const vec3 LIGHT = vec3(0.36, 0.80, 0.48);

void main() {
    float square = dot(vCorner, vCorner);
    if (square > 1.0) {
        discard;
    }
    vec3 back = cross(view.right.xyz, view.up.xyz);
    vec3 normal = vCorner.x * view.right.xyz + vCorner.y * view.up.xyz + sqrt(1.0 - square) * back;
    outColor = vec4(vColor * (0.45 + 0.65 * max(dot(normal, LIGHT), 0.0)), 1.0);
}
