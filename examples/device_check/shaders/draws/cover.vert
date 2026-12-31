#version 450
// One triangle at the depth that was pushed, SPAN long from the top left corner: 4 covers the
// whole target, 2 the half above its diagonal. It reads no vertex.
layout(constant_id = 0) const float SPAN = 4.0;
layout(push_constant) uniform Push { vec4 color; float depth; };

void main() {
    vec2 corner = vec2(gl_VertexIndex & 1, gl_VertexIndex >> 1) * SPAN - 1.0;
    gl_Position = vec4(corner, depth, 1.0);
}
