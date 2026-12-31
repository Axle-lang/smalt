// near.glsl — finding the particles within reach of one.
//
// They are in the 3 x 3 rows of cells around it, each a run of particles in memory. Runs are
// read four particles at a time, which keeps a GPU's memory busy.

layout(std430, set = 0, binding = 0) readonly buffer Drops { vec4 drops[]; };    // position, number
layout(std430, set = 0, binding = 1) readonly buffer Places { Place places[]; };
layout(std430, set = 0, binding = 2) readonly buffer Starts { int starts[]; };   // of each cell

const int ROWS = 9;

// Particles of a run that a mask has bits for.
const int MASKED = 32;

// How far 16 bits can move a particle.
const float ROUNDED = 1e-3;

// Row `r` of the nine, from the one in the middle.
ivec2 sideOf(int r) {
    return ivec2(r % 3 - 1, r / 3 - 1);
}

// The run of particles of the row at `side` from `cell` that may be within reach of `at`: its
// first, and one past its last.
ivec2 runBeside(vec3 at, ivec3 cell, ivec2 side) {
    ivec2 row = cell.yz + side;
    if (any(lessThan(row, ivec2(0))) || any(greaterThanEqual(row, p.grid.yz))) {
        return ivec2(0);
    }
    vec2 inside = at.yz - vec2(cell.yz);
    vec2 gap = max(max(vec2(side) - inside, inside - vec2(side + 1)), 0.0);
    float left = 1.0 - dot(gap, gap);
    if (left <= 0.0) {
        return ivec2(0);
    }
    float along = sqrt(left) + ROUNDED;
    ivec2 ends = ivec2(floor((at.x + vec2(-along, along)) * FINE));
    ends = rowAt(row) + clamp(ends, ivec2(0), ivec2(p.grid.x - 1));
    return ivec2(starts[ends.x], starts[ends.y + 1]);
}

// From `other` to a particle at `x`, and `yz` from the middle of the cells of `other`'s row.
vec3 apart(Place other, float x, Real2 yz) {
    return vec3(x - other.x, yz - open2(other.yz));
}

// 1 less the square of the distance to each of the four particles from `j` on: 0 for those out
// of reach, and from `end` on.
vec4 nearness(int j, int end, float x, Real2 yz) {
    vec3 a = apart(places[j], x, yz), b = apart(places[j + 1], x, yz);
    vec3 c = apart(places[j + 2], x, yz), d = apart(places[j + 3], x, yz);
    vec4 near = clamp(1.0 - vec4(dot(a, a), dot(b, b), dot(c, c), dot(d, d)), 0.0, 1.0);
    return mix(vec4(0.0), near, lessThan(ivec4(0, 1, 2, 3), ivec4(end - j)));
}

// A bit for each of four that is near.
uint bitsOf(vec4 near) {
    return uint(dot(vec4(greaterThan(near, vec4(0.0))), vec4(1.0, 2.0, 4.0, 8.0)));
}
