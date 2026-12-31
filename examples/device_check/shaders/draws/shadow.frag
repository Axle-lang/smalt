#version 450
// White where depth 0.5 is in front of the shadow map, black behind it.
layout(set = 0, binding = 0) uniform sampler2DShadow shadows;
layout(location = 0) out vec4 drawn;

void main() {
    vec2 at = gl_FragCoord.xy / vec2(textureSize(shadows, 0));
    drawn = vec4(vec3(texture(shadows, vec3(at, 0.5))), 1.0);
}
