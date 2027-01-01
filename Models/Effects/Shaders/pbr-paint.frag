$FG_GLSL_VERSION

// Car paint, lower layer: the pigment with or without metal flakes, written to
// the G-buffer. The clear coat above it is a second pass, pbr-clearcoat.frag.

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
uniform vec4 base_color_factor;
uniform sampler2D detail_tex;       // grain of bare plastic, see pbr-surface.frag

// gbuffer_pack.glsl
void gbuffer_pack_pbr_opaque(vec3 normal, vec3 base_color, float metallic,
                             float roughness, float occlusion, vec3 emissive);
// color.glsl
vec3 eotf_inverse_sRGB(vec3 srgb);
// logarithmic_depth.glsl
float logdepth_encode(float z);
// pbr-common.glsl
float car_visibility(vec3 p, vec3 dir);
float bounce_visibility(float v, float albedo);
vec3 ground_reflection(vec3 base_color, float metallic, float roughness, vec3 n, vec3 view, float around, float mirrored);
vec3 random3(ivec3 c);
// pbr-paint-common.glsl
void paint_finish(float alpha, out float flakes, out float matte, out float bare);
float road_film(vec3 p, vec3 n);
bool cabin_side(vec3 p, vec3 n);
vec4 livery(sampler2D tex, vec2 uv);

void main()
{
    vec4 texel = livery(base_color_tex, fs_in.texcoord);
    // No pigment is darker than 2 % or lighter than 85 %
    vec3 pigment = 0.02 + 0.80 * eotf_inverse_sRGB(texel.rgb) * base_color_factor.rgb;
    float flakes, matte, bare;
    paint_finish(texel.a, flakes, matte, bare);

    vec3 car_n = normalize(fs_in.car_normal) * (gl_FrontFacing ? 1.0 : -1.0);
    vec3 n = car_n;
    if (flakes > 0.0) {
        // Flakes of about half a millimetre. Farther away than they can be
        // told apart they only widen the highlight.
        vec3 p = fs_in.car_pos * 2000.0;
        float pixel = max(length(dFdx(p)), length(dFdy(p)));
        float seen = 1.0 - smoothstep(0.5, 2.5, pixel);
        if (seen > 0.0)
            n = normalize(n + (random3(ivec3(floor(p))) - 0.5) * 0.45 * seen * flakes);
    }
    vec3 color = mix(pigment, min(pigment * 1.65, vec3(0.92)), flakes);
    float metallic = 0.82 * flakes;
    float roughness = mix(0.62, 0.40, flakes);
    if (bare > 0.0) {
        vec3 w = pow(abs(car_n), vec3(6.0));
        w /= w.x + w.y + w.z;
        vec3 p = fs_in.car_pos * 11.0;
        vec4 dx = texture(detail_tex, p.yz) - 0.5, dy = texture(detail_tex, p.xz) - 0.5, dz = texture(detail_tex, p.xy) - 0.5;
        vec3 slope = w.x * vec3(0.0, dx.xy) + w.y * vec3(dy.x, 0.0, dy.y) + w.z * vec3(dz.xy, 0.0);
        vec2 rb = w.x * dx.zw + w.y * dy.zw + w.z * dz.zw;
        n = normalize(n - (slope - car_n * dot(slope, car_n)) * 0.85 * bare);
        roughness = mix(roughness, 0.50 + 0.25 * rb.x, bare);
        color = mix(color, color * 0.62 * (1.0 + 0.16 * rb.y), bare);
    }

    float dust = road_film(fs_in.car_pos, car_n);
    color = mix(color, vec3(0.30, 0.265, 0.22), dust);
    metallic *= 1.0 - dust;
    roughness = mix(roughness, 0.95, dust);

    // The inner side of the sheet metal is lined, with grey trim
    if (!gl_FrontFacing || cabin_side(fs_in.car_pos, car_n)) {
        // at the pillars, and with pale cloth overhead
        float overhead = smoothstep(1.50, 1.54, fs_in.car_pos.z);
        n = car_n; metallic = 0.0; roughness = mix(0.72, 0.95, overhead);
        color = mix(vec3(0.12, 0.12, 0.125), vec3(0.34, 0.335, 0.325), overhead);
    }

    float around = car_visibility(fs_in.car_pos, car_n);
    float occlusion = bounce_visibility(around, dot(color, vec3(0.2126, 0.7152, 0.0722)));

    vec3 view_car = normalize(transpose(fs_in.car_to_view) * fs_in.view_vector);
    gbuffer_pack_pbr_opaque(normalize(fs_in.car_to_view * n), color, metallic,
                            roughness, occlusion,
                            ground_reflection(color, metallic, roughness, n, view_car, around, around));
    gl_FragDepth = logdepth_encode(fs_in.flogz);
}
