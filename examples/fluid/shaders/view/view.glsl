// view.glsl — how the water is looked at.

layout(push_constant) uniform View {
    mat4 clip;       // from the tank to the target, as calx's cameras have it
    vec4 right;      // towards the right of the target, one long; the radius of a drop
    vec4 up;
    vec4 size;       // of the tank
} view;

// Where a point of the tank goes. Vulkan's rows go down, and its depths from 0 to 1.
vec4 toTarget(vec3 at) {
    vec4 to = view.clip * vec4(at, 1.0);
    return vec4(to.x, -to.y, 0.5 * (to.z + to.w), to.w);
}
