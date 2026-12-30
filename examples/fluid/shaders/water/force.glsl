// force.glsl — pushes each particle by those within reach, moves it, and counts it where it goes.
#extension GL_GOOGLE_include_directive : require
#include "halves.glsl"
#include "water.glsl"
#include "near.glsl"

layout(std430, set = 0, binding = 3) readonly buffer Sorted { float sorted[]; };
layout(std430, set = 0, binding = 4) readonly buffer Flows { Kept4 flows[]; };    // speed, room - 1
layout(std430, set = 0, binding = 5) readonly buffer Masks { uint masks[]; };     // ROWS each
layout(std430, set = 0, binding = 6) writeonly buffer At { vec4 at[]; };
layout(std430, set = 0, binding = 7) writeonly buffer Speeds { float speeds[]; };
layout(std430, set = 0, binding = 8) buffer Counts { int counts[]; };
layout(std430, set = 0, binding = 9) writeonly buffer Slots { int slots[]; };

const vec3 OUT_OF_REACH = vec3(2.0);

// What the others do to this one: the push of their pressure, their speeds, and how much of them
// there is to follow.
vec3 push = vec3(0.0), stream = vec3(0.0);
float held = 0.0;

// Pressure of water that takes `room` for each unit of mass, times that room.
float pressed(float roomLess1) {
    return max(-STIFF * roomLess1, 0.0);
}

// Add what a particle `away` does, that has `flow`, to one under `pressure`.
void add(vec3 away, Real4 flow, float pressure) {
    float square = dot(away, away), inverse = inversesqrt(max(square, 1e-12));
    float near = clamp(1.0 - square * inverse, 0.0, 1.0);
    float share = near * float(flow.w) + near;
    push += (near * inverse) * (share * pressure + near * pressed(float(flow.w))) * away;
    stream += share * vec3(flow.xyz);
    held += share;
}

// Take the lowest particle out of `mask`, of those from `from` on; `i` when it is empty.
int next(inout uint mask, int from, int i) {
    int j = mask != 0u ? from + findLSB(mask) : i;
    mask &= mask - 1u;
    return j;
}

// Another particle, as the pushes need it.
struct Other {
    Place place;
    Real4 flow;
    bool itself;
};

Other read(int j, int i) {
    return Other(places[j], open4(flows[j]), j == i);
}

// Add what `other` does to a particle at `x` and `yz`, and nothing if that is itself.
void addOther(Other other, float x, Real2 yz, float pressure) {
    add(other.itself ? OUT_OF_REACH : apart(other.place, x, yz), other.flow, pressure);
}

// Add the particles in `mask`, four at a time: all are read, and then used.
void addThose(uint mask, int from, int i, float x, Real2 yz, float pressure) {
    while (mask != 0u) {
        Other a = read(next(mask, from, i), i), b = read(next(mask, from, i), i);
        Other c = read(next(mask, from, i), i), d = read(next(mask, from, i), i);
        addOther(a, x, yz, pressure);
        addOther(b, x, yz, pressure);
        addOther(c, x, yz, pressure);
        addOther(d, x, yz, pressure);
    }
}

// Which of the 32 particles from `from` on, before `end`, are near.
uint maskFrom(int from, int end, float x, Real2 yz) {
    uint mask = 0u;
    for (int k = 0; k < MASKED && from + k < end; k += 4) {
        mask |= bitsOf(nearness(from + k, end, x, yz)) << k;
    }
    return mask;
}

// Keep a particle in the tank: a wall gives back a part of the speed.
void bounce(inout vec3 to, inout vec3 speed) {
    const float SKIN = 0.01, BOUNCE = -0.3;
    vec3 top = vec3(p.grid) / vec3(FINE, 1.0, 1.0) - SKIN;
    bvec3 hit = bvec3(uvec3(lessThan(to, vec3(SKIN))) | uvec3(greaterThan(to, top)));
    speed = mix(speed, speed * BOUNCE, hit);
    to = clamp(to, vec3(SKIN), top);
}

void main() {
    int i = int(gl_GlobalInvocationID.x);
    if (i >= p.count) {
        return;
    }
    vec4 drop = drops[i];
    ivec3 cell = cellOf(drop.xyz);
    Real2 middle = open2(places[i].yz);
    float room = 1.0 + float(open4(flows[i]).w);
    float pressure = max(STIFF / room - STIFF, 0.0);
    uint found[ROWS];
    for (int r = 0; r < ROWS; r++) {
        found[r] = masks[i * ROWS + r];
    }
    for (int r = 0; r < ROWS; r++) {
        if (found[r] == 0u) {
            continue;
        }
        ivec2 side = sideOf(r), run = runBeside(drop.xyz, cell, side);
        Real2 yz = middle - Real2(side);
        bool isLong = run.y - run.x > MASKED;
        for (int from = run.x; from < run.y; from += MASKED) {
            uint mask = isLong ? maskFrom(from, run.y, drop.x, yz) : found[r];
            addThose(mask, from, i, drop.x, yz, pressure);
        }
    }
    vec3 speed = vec3(sorted[i * 3], sorted[i * 3 + 1], sorted[i * 3 + 2]);
    vec3 force = 0.5 * push + VISCOUS * (stream - held * speed);
    speed += STEP * (force * SPIKY * room + p.gravity);
    vec3 to = drop.xyz + STEP * speed;
    bounce(to, speed);
    at[i] = vec4(to, drop.w);
    for (int axis = 0; axis < 3; axis++) {
        speeds[i * 3 + axis] = speed[axis];
    }
    slots[i] = atomicAdd(counts[cellNumber(cellOf(to))], 1);
}
