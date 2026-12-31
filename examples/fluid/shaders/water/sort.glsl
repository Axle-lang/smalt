// sort.glsl — puts the particles in the order of their cells.
#extension GL_GOOGLE_include_directive : require
#include "halves.glsl"
#include "water.glsl"

layout(std430, set = 0, binding = 0) readonly buffer At { vec4 at[]; };
layout(std430, set = 0, binding = 1) readonly buffer Speeds { float speeds[]; };
layout(std430, set = 0, binding = 2) readonly buffer Slots { int slots[]; };
layout(std430, set = 0, binding = 3) readonly buffer Starts { int starts[]; };
layout(std430, set = 0, binding = 4) writeonly buffer Drops { vec4 drops[]; };
layout(std430, set = 0, binding = 5) writeonly buffer Sorted { float sorted[]; };
layout(std430, set = 0, binding = 6) writeonly buffer Places { Place places[]; };

void main() {
    int i = int(gl_GlobalInvocationID.x);
    if (i >= p.count) {
        return;
    }
    vec4 drop = at[i];
    ivec3 cell = cellOf(drop.xyz);
    int to = starts[cellNumber(cell)] + slots[i];
    drops[to] = drop;
    places[to] = Place(drop.x, keep(drop.yz - vec2(cell.yz) - 0.5));
    for (int axis = 0; axis < 3; axis++) {
        sorted[to * 3 + axis] = speeds[i * 3 + axis];
    }
}
