#version 450
// The twelve edges of the tank, as lines: four along each axis.
#extension GL_GOOGLE_include_directive : require
#include "view.glsl"

void main() {
    int edge = gl_VertexIndex / 2, axis = edge / 4;
    vec3 corner;
    corner[axis] = float(gl_VertexIndex & 1);
    corner[(axis + 1) % 3] = float(edge & 1);
    corner[(axis + 2) % 3] = float((edge >> 1) & 1);
    gl_Position = toTarget(corner * view.size.xyz);
}
