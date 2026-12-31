// sums.glsl — a table of numbers and, after it, the totals of its blocks, level above level.

const uint BLOCK = 256u;

layout(local_size_x = 256) in;

layout(push_constant) uniform Params {
    int from;        // where the level starts
    int count;       // how many numbers it has
    int above;       // where the next level starts
} p;

layout(std430, set = 0, binding = 0) buffer Numbers { int numbers[]; };
