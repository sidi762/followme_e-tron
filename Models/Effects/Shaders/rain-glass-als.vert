#version 120

// Follow Me e-tron Rainy Glass Vertex Shader (ALS / Compositor GLSL 120)

uniform int pane_type;
uniform float sun_dir_x;
uniform float sun_dir_y;
uniform float sun_dir_z;

varying vec2 v_uv;
varying vec3 v_clipXYW;
varying vec3 v_posFG;
varying vec3 v_eyePos;
varying vec3 v_eyeNormal;
varying vec3 v_worldUpEye;
varying vec3 v_sunDirEye;

void main()
{
    gl_Position = ftransform();
    v_clipXYW = gl_Position.xyw;
    // gl_Vertex is already in FG model axes (x back, y right, z up): simgear
    // rotates .ac models from AC3D's y-up when it loads them and flattens that
    // rotation into the vertices.
    v_posFG = gl_Vertex.xyz;

    // Metric UVs (1 unit = 1 m, +v up the pane), same formulas as
    // compute_metric_uv() in dev/glass/build_glass.py. Computed here because
    // OSG's AC3D loader keeps no texture coordinates on objects without a
    // texture, so the UVs baked into the .ac never reach the shader.
    vec3 p = v_posFG;
    if (pane_type == 0) {
        v_uv = vec2(p.y, (p.x - 0.94) * 0.764 + (p.z - 1.05) * 0.645);
    } else if (pane_type == 1) {
        v_uv = vec2(p.x - 1.25, (p.z - 0.96) * 0.980 + (p.y + 0.75) * 0.200);
    } else if (pane_type == 2) {
        v_uv = vec2(p.x - 1.25, (p.z - 0.96) * 0.980 + (-p.y + 0.75) * 0.200);
    } else if (pane_type == 3 || pane_type == 4) {
        v_uv = vec2(p.y, (p.z - 1.08) * 0.989 - (p.x - 3.75) * 0.150);
    } else {
        v_uv = vec2(p.y, -(p.x - 2.22) * 0.990 + (p.z - 1.68) * 0.140);
    }

    vec4 ep = gl_ModelViewMatrix * gl_Vertex;
    v_eyePos = ep.xyz;
    v_eyeNormal = normalize(gl_NormalMatrix * gl_Normal);
    v_worldUpEye = normalize(gl_NormalMatrix * vec3(0.0, 0.0, 1.0));

    vec3 sunFG = normalize(vec3(sun_dir_x, sun_dir_y, sun_dir_z) + vec3(0.0, 0.0, 0.0001));
    v_sunDirEye = normalize(gl_NormalMatrix * sunFG);
}
