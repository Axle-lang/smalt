// density.glsl — how dense the water is around each particle, and which others are within reach.
#extension GL_GOOGLE_include_directive : require
#include "halves.glsl"
#include "water.glsl"
#include "near.glsl"

layout(std430, set = 0, binding = 3) readonly buffer Sorted { float sorted[]; };
layout(std430, set = 0, binding = 4) writeonly buffer Flows { Kept4 flows[]; };   // speed, room - 1
layout(std430, set = 0, binding = 5) writeonly buffer Masks { uint masks[]; };    // ROWS each

void main() {
    int i = int(gl_GlobalInvocationID.x);
    if (i >= p.count) {
        return;
    }
    vec3 at = drops[i].xyz;
    ivec3 cell = cellOf(at);
    Real2 middle = open2(places[i].yz);
    float sum = 0.0;
    uint found[ROWS];
    for (int r = 0; r < ROWS; r++) {
        ivec2 side = sideOf(r), run = runBeside(at, cell, side);
        Real2 yz = middle - Real2(side);
        uint mask = 0u;
        for (int j = run.x; j < run.y; j += 4) {
            vec4 near = nearness(j, run.y, at.x, yz);
            sum += dot(near * near, near);
            // A longer run fills the mask with nonsense: `force.glsl` does not read it then.
            mask |= bitsOf(near) << ((j - run.x) & (MASKED - 1));
        }
        found[r] = mask;
    }
    // Together, once all is read: a write between two reads costs more than both.
    for (int r = 0; r < ROWS; r++) {
        masks[i * ROWS + r] = found[r];
    }
    vec3 speed = vec3(sorted[i * 3], sorted[i * 3 + 1], sorted[i * 3 + 2]);
    flows[i] = keep(vec4(speed, 1.0 / (POLY * sum) - 1.0));
}
