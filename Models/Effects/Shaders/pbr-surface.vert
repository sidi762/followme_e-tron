$FG_GLSL_VERSION

#pragma import_defines(FORWARD_PASS)

// Vertex stage shared by every FollowMe surface. Besides what Effects/model-pbr
// passes on, it hands over the position and normal in the car's own axes
// (x back, y right, z up), which drive the grain of the materials and the
// baked ambient occlusion, and the color of the AC3D material.

layout(location = 0) in vec4 pos;
layout(location = 1) in vec3 normal;
layout(location = 2) in vec4 vertex_color;
layout(location = 3) in vec4 multitexcoord0;

out VS_OUT {
    float flogz;
    vec2 texcoord;
    vec3 vertex_normal;
    vec3 view_vector;
    vec4 ap_color;
    vec3 car_pos;
    vec3 car_normal;
    vec4 material_color;
    flat mat3 car_to_view;
} vs_out;

uniform bool flip_vertically;

uniform mat4 osg_ModelViewMatrix;
uniform mat3 osg_NormalMatrix;
uniform mat4 fg_TextureMatrix;

// logarithmic_depth.glsl
float logdepth_prepare_vs_depth(float z);
// mvr.vert
vec4 mvr_prepare_ls_vert_transform(vec4 ls_pos);
vec3 mvr_vs_norm_transform(vec3 vs_normal);
vec3 mvr_vs_pos_transform(vec3 vs_pos);
#ifdef FORWARD_PASS
// aerial_perspective.glsl
vec4 get_aerial_perspective(vec2 raw_coord, vec3 P);
#endif

void main()
{
    gl_Position = mvr_prepare_ls_vert_transform(pos);
    vs_out.flogz = logdepth_prepare_vs_depth(gl_Position.w);
    vs_out.texcoord = vec2(fg_TextureMatrix * multitexcoord0);
    if (flip_vertically)
        vs_out.texcoord.y = 1.0 - vs_out.texcoord.y;

    vs_out.vertex_normal = mvr_vs_norm_transform(osg_NormalMatrix * normal);
    vs_out.view_vector = mvr_vs_pos_transform((osg_ModelViewMatrix * pos).xyz);
    vs_out.car_pos = pos.xyz;
    vs_out.car_normal = normal;
    vs_out.material_color = vertex_color;
    vs_out.car_to_view = mat3(mvr_vs_norm_transform(osg_NormalMatrix * vec3(1.0, 0.0, 0.0)),
                              mvr_vs_norm_transform(osg_NormalMatrix * vec3(0.0, 1.0, 0.0)),
                              mvr_vs_norm_transform(osg_NormalMatrix * vec3(0.0, 0.0, 1.0)));
#ifdef FORWARD_PASS
    vec2 raw_coord = (gl_Position.xy / gl_Position.w) * 0.5 + 0.5;
    vs_out.ap_color = get_aerial_perspective(raw_coord, vs_out.view_vector);
#else
    vs_out.ap_color = vec4(0.0);
#endif
}
