#version 120
uniform sampler2D far_scene;
varying vec2 uv;

void main()
{
    gl_FragColor = texture2D(far_scene, uv);
}
