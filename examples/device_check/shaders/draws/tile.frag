#version 450
// A square's own colour.
layout(location = 0) in vec4 shade;
layout(location = 0) out vec4 drawn;

void main() {
    drawn = shade;
}
