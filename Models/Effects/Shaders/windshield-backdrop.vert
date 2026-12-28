#version 120
uniform sampler2D far_scene;
varying vec2 uv;

// The mesh only spans a huge bounding box, so that it is never culled. Its
// corners become a screen-filling triangle in the pass that binds far_scene,
// which is recognised by its border alpha, and nothing in any other pass.
void main()
{
    vec2 corner = vec2(gl_Vertex.x > 0.0 ? 2.0 : 0.0, gl_Vertex.y > 0.0 ? 2.0 : 0.0);
    float border = texture2DLod(far_scene, vec2(-1.0), 0.0).a;
    uv = corner;
    gl_Position = abs(border - 0.375) < 0.01 ? vec4(2.0 * corner - 1.0, 0.0, 1.0)
                                             : vec4(2.0, 2.0, 2.0, 1.0);
}
