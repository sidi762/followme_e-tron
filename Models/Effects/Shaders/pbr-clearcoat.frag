$FG_GLSL_VERSION

// Car paint, upper layer: the clear coat. It is a thin film of lacquer (index
// 1.5) which mirrors the sky, the ground and the sun over the finished pigment
// layer and takes that share of light away from it. The result is
// premultiplied: color is what the coat mirrors, alpha what it holds back.

in VS_OUT {
    float flogz;
    vec2 texcoord;
    vec3 vertex_normal;
    vec3 view_vector;
    vec4 ap_color;
    vec3 car_pos;
    vec3 car_normal;
    vec4 material_color;
    flat mat3 car_to_view;
} fs_in;

uniform sampler2D base_color_tex;
uniform sampler2D dfg_tex;
uniform float coat_roughness;

FG_VIEW_GLOBAL
uniform mat4 fg_ViewMatrixInverse[FG_NUM_VIEWS];

// shading_transparent.glsl
vec3 eval_lights_transparent(vec3 base_color, float metallic, float roughness,
                             float occlusion, vec3 emissive,
                             vec3 P, vec3 N, vec3 V, vec4 ap,
                             mat4 view_matrix_inverse);
// logarithmic_depth.glsl
float logdepth_encode(float z);
// forward_pack.glsl
void forward_pack(vec4 color, float flogz);
// pbr-common.glsl
float car_visibility(vec3 p, vec3 dir);
vec3 wave_slope(vec3 p);
vec3 ground_mirror(vec3 r, float roughness, float visibility);
// exposure.glsl
vec3 apply_exposure(vec3 color);
// pbr-paint-common.glsl
void paint_finish(float alpha, out float flakes, out float matte, out float bare);
float road_film(vec3 p, vec3 n);
bool cabin_side(vec3 p, vec3 n);
vec4 livery(sampler2D tex, vec2 uv);

void main()
{
    if (!gl_FrontFacing || cabin_side(fs_in.car_pos, normalize(fs_in.car_normal)))
        discard;
    float flakes, matte, bare;
    paint_finish(livery(base_color_tex, fs_in.texcoord).a, flakes, matte, bare);
    if (bare > 0.98)
        discard;

    vec3 car_n = normalize(fs_in.car_normal);
    // Sprayed lacquer never levels out completely: fine orange peel on top of
    // the faint waves of pressed sheet metal
    vec3 p = fs_in.car_pos;
    float pixel = max(length(dFdx(p)), length(dFdy(p)));
    vec3 slope = 0.0022 * wave_slope(p * 7.0)
        + 0.0060 * (1.0 - smoothstep(0.002, 0.006, pixel)) * wave_slope(p * 130.0);
    vec3 n = normalize(car_n - slope + car_n * dot(slope, car_n));

    vec3 N = normalize(fs_in.car_to_view * n);
    vec3 V = normalize(-fs_in.view_vector);
    float NdotV = max(dot(N, V), 1e-3);

    float dust = road_film(p, car_n);
    float roughness = mix(coat_roughness, 0.55, max(matte, dust));
    float amount = (1.0 - 0.75 * dust) * (1.0 - bare);

    vec3 view_car = normalize(transpose(fs_in.car_to_view) * fs_in.view_vector);
    vec3 towards = reflect(view_car, n);
    float mirrored = car_visibility(p, towards);

    // A black dielectric is nothing but its specular reflection
    vec3 mirror = eval_lights_transparent(vec3(0.0), 0.0, roughness, mirrored, vec3(0.0),
                                          fs_in.view_vector, N, V, fs_in.ap_color,
                                          fg_ViewMatrixInverse[FG_VIEW_ID]);
    vec2 dfg = texture(dfg_tex, vec2(NdotV, roughness)).rg;
    float held_back = 0.04 * dfg.x + dfg.y;
    mirror += apply_exposure(ground_mirror(towards, roughness, mirrored)) * held_back;

    forward_pack(vec4(mirror * amount, clamp(held_back * amount, 0.0, 1.0)), fs_in.flogz);
    gl_FragDepth = logdepth_encode(fs_in.flogz);
}
