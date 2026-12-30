#version 450
// scene_many.vert — `scene.vert`, for a mesh drawn many times at once: each instance has its
// matrix in a second vertex buffer (`vk_instances`), and they share all else that is pushed.
#extension GL_GOOGLE_include_directive : require
#include "frame.glsl"

layout(location = 5) in mat4 inModel;

#define MODEL inModel
#include "scene_vertex.glsl"
