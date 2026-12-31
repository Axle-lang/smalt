// water.glsl — what the kernels of the water share: its constants and its grid.
//
// Lengths are in reaches: two particles act on each other when less than 1 apart. A cell of the
// grid is 1 across and 1/FINE along x, the way its numbers go up: the particles of neighbouring
// cells of a row are then one run in memory, cut close to those within reach.
//
// `src/water/physics.axle` has the same constants for the CPU.

layout(local_size_x = 64) in;

layout(push_constant) uniform Params {
    ivec3 grid;      // cells along x, y and z
    int count;       // particles
    vec3 gravity;
} p;

const float PI = 3.14159265358979;
const float MASS = 0.125, STIFF = 4000.0, VISCOUS = 2.0, STEP = 0.002;
const float POLY = MASS * 315.0 / (64.0 * PI), SPIKY = MASS * 45.0 / PI;
const float FINE = 4.0;

// The cell of a particle.
ivec3 cellOf(vec3 at) {
    return clamp(ivec3(floor(at * vec3(FINE, 1.0, 1.0))), ivec3(0), p.grid - 1);
}

// The number of the first cell of row `yz`.
int rowAt(ivec2 yz) {
    return (yz.y * p.grid.y + yz.x) * p.grid.x;
}

int cellNumber(ivec3 cell) {
    return rowAt(cell.yz) + cell.x;
}
