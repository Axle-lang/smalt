#version 450
// A square of a grid of 4 by 4: a corner from one stream, a place and a colour from another.
layout(location = 0) in vec2 corner;
layout(location = 1) in vec2 place;
layout(location = 2) in vec4 color;
layout(location = 0) out vec4 shade;

void main() {
    gl_Position = vec4((place + corner) / 2.0 - 1.0, 0.5, 1.0);
    shade = color;
}
