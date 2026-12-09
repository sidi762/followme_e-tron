#version 330 core

// Follow Me e-tron Rainy Glass Vertex Shader (HDR / Core Profile GLSL 330)

in vec4 osg_Vertex;
in vec3 osg_Normal;

uniform mat4 osg_ModelViewProjectionMatrix;
uniform mat4 osg_ModelViewMatrix;
uniform mat3 osg_NormalMatrix;
uniform int pane_type;
uniform float sun_dir_x;
uniform float sun_dir_y;
uniform float sun_dir_z;

out vec2 v_uv;
out vec3 v_clipXYW;
out vec3 v_posFG;
out vec3 v_eyePos;
out vec3 v_eyeNormal;
out vec3 v_worldUpEye;
out vec3 v_sunDirEye;

void main()
{
    gl_Position = osg_ModelViewProjectionMatrix * osg_Vertex;
    v_clipXYW = gl_Position.xyw;
    // SimGear flattens AC3D y-up -> FG z-up (x back, y right, z up) on load
    v_posFG = osg_Vertex.xyz;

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

    vec4 ep = osg_ModelViewMatrix * osg_Vertex;
    v_eyePos = ep.xyz;
    v_eyeNormal = normalize(osg_NormalMatrix * osg_Normal);
    v_worldUpEye = normalize(osg_NormalMatrix * vec3(0.0, 0.0, 1.0));

    vec3 sunFG = normalize(vec3(sun_dir_x, sun_dir_y, sun_dir_z) + vec3(0.0, 0.0, 0.0001));
    v_sunDirEye = normalize(osg_NormalMatrix * sunFG);
}
