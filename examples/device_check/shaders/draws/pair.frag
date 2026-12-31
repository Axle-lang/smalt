#version 450
// Two images at once: where the texel is, as a colour and as whole numbers.
layout(location = 0) out vec4 color;
layout(location = 1) out uvec4 place;

void main() {
    uvec2 at = uvec2(gl_FragCoord.xy);
    color = vec4(vec2(at) / 255.0, 0.0, 1.0);
    place = uvec4(at, at.x * at.y, 7u);
}
