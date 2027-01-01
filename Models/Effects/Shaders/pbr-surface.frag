$FG_GLSL_VERSION

// G-buffer pass of every opaque FollowMe material. The mesh needs no texture
// coordinates for its grain: the detail texture is projected along the car's
// axes. Most parts of the car have no coordinates at all.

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
uniform sampler2D normal_tex;
uniform sampler2D orm_tex;
uniform sampler2D emissive_tex;
// RG: surface slope, B: roughness, A: brightness, all around 0.5
uniform sampler2D detail_tex;

uniform vec4 base_color_factor;
uniform float metallic_factor;
uniform float roughness_factor;
uniform vec3 emissive_factor;
uniform float emissive_gain;
uniform float night_dimming;    // 1 for displays
uniform float sun_angle;        // from the zenith, radians
uniform float ao_constant, ao_length;   // pbr-common.glsl
uniform float alpha_cutoff;
uniform float material_color_amount;
uniform float picture_amount;   // 0 on parts that share the name, and so the livery, of a painted one
uniform float detail_scale;
uniform float detail_slope;
uniform float detail_roughness;
uniform float detail_brightness;
uniform bool turned;            // brake disc: the grain runs around the axle
uniform bool cabin_mirror;      // rear-view mirror: looks through the cabin and out at the back
uniform float grille_pitch;     // expanded metal in front of a dark opening, meters, 0: none

// gbuffer_pack.glsl
void gbuffer_pack_pbr_opaque(vec3 normal, vec3 base_color, float metallic,
                             float roughness, float occlusion, vec3 emissive);
// color.glsl
vec3 eotf_inverse_sRGB(vec3 srgb);
// normalmap.glsl
vec3 perturb_normal(vec3 N, vec3 V, vec2 texcoord, sampler2D tex);
// logarithmic_depth.glsl
float logdepth_encode(float z);
// pbr-common.glsl
float car_visibility(vec3 p, vec3 dir);
float bounce_visibility(float v, float albedo);
float value_noise(vec3 p);
vec3 ground_radiance();
vec3 ground_mirror(vec3 r, float roughness, float visibility);
vec3 ground_reflection(vec3 base_color, float metallic, float roughness, vec3 n, vec3 view, float around, float mirrored);

float box(vec2 p, vec2 center, vec2 half_size, float corner, float soft)
{
    vec2 d = abs(p - center) - half_size + corner;
    return 1.0 - smoothstep(-soft, soft, length(max(d, 0.0)) + min(max(d.x, d.y), 0.0) - corner);
}

// How much of the outside the rear-view mirror shows in direction r, and how
// bright the cabin is there. The windows, seats and lining are laid out by hand.
float through_cabin(vec3 p, vec3 r, out float lining)
{
    lining = 0.0;
    if (r.x < 0.05) return 0.0;
    float back = (3.68 - p.x) / r.x, wall = (0.72 * sign(r.y) - p.y) / r.y;
    vec3 h = p + r * min(back, wall);
    float open;
    if (back < wall)
        open = max(box(h.yz, vec2(-0.285, 1.335), vec2(0.255, 0.255), 0.07, 0.006),
                   box(h.yz, vec2(0.345, 1.335), vec2(0.215, 0.245), 0.07, 0.006));
    else
        open = max(box(h.xz, vec2(2.53, 1.27), vec2(0.33, 0.235), 0.06, 0.008),
                   box(h.xz, vec2(3.20, 1.27), vec2(0.27, 0.225), 0.06, 0.008));
    lining = 0.35 + 0.35 * smoothstep(1.2, 1.7, h.z);
    vec3 row = p + r * ((2.80 - p.x) / r.x);
    float seats = max(max(box(row.yz, vec2(-0.40, 1.17), vec2(0.125, 0.075), 0.05, 0.004),
                          box(row.yz, vec2(0.40, 1.17), vec2(0.125, 0.075), 0.05, 0.004)),
                      box(row.yz, vec2(0.0, 0.72), vec2(0.66, 0.33), 0.06, 0.006));
    lining = mix(lining, 0.16, seats);
    return open * (1.0 - seats);
}

// 1 inside the cabin. The limousine is longer behind the front seats.
float in_cabin(vec3 p)
{
    vec3 low = vec3(1.05, -0.77, p.x < 2.80 ? 0.28 : 0.62), high = vec3(3.68 + ao_length - 4.4, 0.77, 1.76);
    vec3 d = min(p - low, high - p);
    return smoothstep(0.0, 0.03, min(d.x, min(d.y, d.z)));
}

void main()
{
    vec4 texel = texture(base_color_tex, fs_in.texcoord);
    if (texel.a * base_color_factor.a < alpha_cutoff)
        discard;
    vec3 picture = mix(vec3(1.0), eotf_inverse_sRGB(texel.rgb), picture_amount);
    vec3 base_color = picture * base_color_factor.rgb
        * mix(vec3(1.0), eotf_inverse_sRGB(fs_in.material_color.rgb), material_color_amount);

    vec3 orm = texture(orm_tex, fs_in.texcoord).rgb;
    float roughness = orm.g * roughness_factor;
    float metallic = orm.b * metallic_factor;

    float side = gl_FrontFacing ? 1.0 : -1.0;
    vec3 car_n = normalize(fs_in.car_normal) * side;
    vec3 n = car_n;
    float opening = 1.0;
    if (turned) {
        vec2 c = fs_in.car_pos.xz - vec2(fs_in.car_pos.x < 1.9 ? 0.677 : 3.165, 0.290);
        float r = length(c);
        vec2 out_ = c / max(r, 1e-4);
        vec4 s = texture(detail_tex, vec2(atan(c.y, c.x) * 0.95, r * detail_scale)) - 0.5;
        // the lathe's fine groove on top of what the pads scored
        vec3 slope = vec3(out_.x, 0.0, out_.y) * s.y;
        n = normalize(car_n - (slope - car_n * dot(slope, car_n)) * 2.0 * detail_slope);
        roughness += s.z * 2.0 * detail_roughness;
        base_color *= 1.0 + s.w * 2.0 * detail_brightness;
    } else if (grille_pitch > 0.0) {
        vec2 q = fs_in.car_pos.yz / grille_pitch;
        vec2 u = vec2(q.x * 0.5 + q.y, q.x * 0.5 - q.y);
        vec2 c = fract(u) - 0.5, a = abs(c);
        float pixel = max(length(dFdx(u)), length(dFdy(u)));
        float bar = smoothstep(0.34 - pixel, 0.34 + pixel, max(a.x, a.y));
        opening = mix(0.05, 1.0, bar);
        vec2 lean = a.x > a.y ? vec2(sign(c.x), sign(c.x)) : vec2(sign(c.y), -sign(c.y));
        float rim = bar * (1.0 - smoothstep(0.3, 0.8, pixel)) * (0.42 - max(a.x, a.y)) * 9.0;
        n = normalize(car_n + vec3(0.0, lean * rim));
        base_color *= opening;
        roughness = mix(1.0, roughness, bar);
    } else if (detail_scale > 0.0) {
        vec3 w = pow(abs(car_n), vec3(6.0));
        w /= w.x + w.y + w.z;
        vec3 p = fs_in.car_pos * detail_scale;
        vec4 dx = texture(detail_tex, p.yz) - 0.5;
        vec4 dy = texture(detail_tex, p.xz) - 0.5;
        vec4 dz = texture(detail_tex, p.xy) - 0.5;
        vec3 slope = w.x * vec3(0.0, dx.xy) + w.y * vec3(dy.x, 0.0, dy.y) + w.z * vec3(dz.xy, 0.0);
        vec2 rb = w.x * dx.zw + w.y * dy.zw + w.z * dz.zw;
        slope -= car_n * dot(slope, car_n);
        n = normalize(car_n - slope * 2.0 * detail_slope);
        roughness += rb.x * 2.0 * detail_roughness;
        base_color *= 1.0 + rb.y * 2.0 * detail_brightness;
    }
    // Nothing in a car is blacker than 1.5 %
    base_color = max(base_color, vec3(0.015));
    roughness = clamp(roughness, 0.03, 1.0);

    vec3 N = normalize(fs_in.car_to_view * n);
    N = perturb_normal(N, fs_in.view_vector, fs_in.texcoord, normal_tex);

    // A rough surface gathers light around its normal, a glossy one from
    // where it reflects
    vec3 view_car = normalize(transpose(fs_in.car_to_view) * fs_in.view_vector);
    float around = car_visibility(fs_in.car_pos, car_n);
    float mirrored = car_visibility(fs_in.car_pos, reflect(view_car, n));
    float gloss = (1.0 - roughness) * mix(0.5, 1.0, metallic);
    float albedo = dot(base_color, vec3(0.2126, 0.7152, 0.0722));
    float occlusion = opening * orm.r * mix(bounce_visibility(around, albedo), mirrored, gloss * gloss);

    vec3 emissive = eotf_inverse_sRGB(texture(emissive_tex, fs_in.texcoord).rgb)
        * picture * emissive_factor * emissive_gain
        // down to 1/110 from the sun at 20 degrees above to 6 degrees below the horizon
        * exp2(-6.8 * night_dimming * pow(clamp((sun_angle - 1.22) / 0.46, 0.0, 1.0), 1.7))
        + ground_reflection(base_color, metallic, roughness, n, view_car, around * opening, mirrored * opening);
    // What comes in through the windows bounces on between seats, doors and lining
    float closed = ao_constant < 0.0 ? in_cabin(fs_in.car_pos) : 0.0;
    vec3 f0 = mix(vec3(0.04), base_color, metallic);
    emissive += ground_radiance() * 0.30 * closed * opening * orm.r
        * (base_color * (1.0 - metallic) * (1.0 - around) + f0 * (1.0 - mirrored));

    if (cabin_mirror) {
        // Adjusted for the driver, whatever the tilt of the modelled glass: halfway
        // between the eyes and the middle of the rear windows
        n = vec3(0.955, -0.296, 0.022);
        vec3 r = reflect(view_car, n);
        float lining, outside = through_cabin(fs_in.car_pos, r, lining);
        // The sky comes from the environment map, the ground and the cabin from here
        N = normalize(fs_in.car_to_view * n);
        occlusion = outside * 0.94;
        vec3 ground = ground_mirror(r, 0.0, 1.0);
        vec2 spot = r.xy / max(-r.z, 0.02);
        ground *= 0.80 + 0.40 * value_noise(vec3(spot * 2.5, 0.0));
        emissive = base_color * (ground * outside * 0.94 + ground_radiance() * 0.10 * lining * (1.0 - outside));
    }

    gbuffer_pack_pbr_opaque(N, base_color, metallic, roughness, occlusion, emissive);
    gl_FragDepth = logdepth_encode(fs_in.flogz);
}
