// halves.glsl — numbers that wait in memory in 16 bits.
//
// With HALVES the GPU reads and computes them as they are (Cap::Float16 and Cap::Storage16).
// Without, the same bytes are packed and unpacked by hand, which every GPU can do.

#ifdef HALVES
#extension GL_EXT_shader_explicit_arithmetic_types_float16 : require
#extension GL_EXT_shader_16bit_storage : require

#define Real2 f16vec2
#define Real4 f16vec4
#define Kept2 f16vec2
#define Kept4 f16vec4

Kept2 keep(vec2 v) { return f16vec2(v); }
Kept4 keep(vec4 v) { return f16vec4(v); }
Real2 open2(Kept2 v) { return v; }
Real4 open4(Kept4 v) { return v; }
#else
#define Real2 vec2
#define Real4 vec4
#define Kept2 uint
#define Kept4 uvec2

Kept2 keep(vec2 v) { return packHalf2x16(v); }
Kept4 keep(vec4 v) { return uvec2(packHalf2x16(v.xy), packHalf2x16(v.zw)); }
Real2 open2(Kept2 v) { return unpackHalf2x16(v); }
Real4 open4(Kept4 v) { return vec4(unpackHalf2x16(v.x), unpackHalf2x16(v.y)); }
#endif

// Where a particle is, in 8 bytes: across the row from the middle of its cell, where 16 bits do.
struct Place {
    float x;
    Kept2 yz;
};
