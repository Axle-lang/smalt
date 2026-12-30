#version 450
// scene.vert — the lit scene's vertex stage, for one draw: its matrix is pushed.
#extension GL_GOOGLE_include_directive : require
#include "frame.glsl"

#define MODEL dr.model
#include "scene_vertex.glsl"
