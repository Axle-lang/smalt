// scene_vertex.glsl — one corner of a triangle, through the model and the camera: what
// `scene.vert` and `scene_many.vert` have in common. Each defines `MODEL` first, the matrix that
// places the mesh, wherever it comes from.
//
// The vertex is smalt's GPU vertex, 32 bytes (see `gpu/mesh_builder.axle`):
//   0 position  float x3     12 uv  float x2     20 normal  snorm8 x4
//  24 colour    unorm8 x4    28 layer  uint (bits 0 .. 7; the rest are the program's)

layout(location = 0) in vec3 inPos;
layout(location = 1) in vec2 inUv;
layout(location = 2) in vec4 inNormal;
layout(location = 3) in vec4 inColor;
layout(location = 4) in uint inLayer;

layout(location = 0) out vec3 vWorld;
layout(location = 1) out vec3 vNormal;
layout(location = 2) out vec2 vUv;
layout(location = 3) out vec4 vColor;
layout(location = 4) flat out uint vLayer;

void main() {
    vec4 world = MODEL * vec4(inPos, 1.0);
    vWorld = world.xyz;
    // The normal follows the model as a direction. Exact for the rigid and
    // uniformly scaled transforms a game uses (the CPU device says the same).
    vNormal = mat3(MODEL) * inNormal.xyz;
    vUv = inUv;
    vColor = inColor;
    // Bits 8 .. 31 of the layer word are the program's (`MeshBuilder::vertexRaw`).
    vLayer = inLayer & 0xFFu;
    gl_Position = fr.viewProj * world;
}
