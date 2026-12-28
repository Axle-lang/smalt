#version 450
// The colour that was pushed.
layout(push_constant) uniform Push { vec4 color; float depth; };
layout(location = 0) out vec4 drawn;

void main() {
    drawn = color;
}
