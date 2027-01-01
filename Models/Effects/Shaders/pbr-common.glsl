$FG_GLSL_VERSION

// Helpers shared by the FollowMe surface, paint and glass shaders.

// Ambient occlusion baked over the car's volume (dev/next/bake_ao.py). Each
// texel holds how much of the surroundings a surface facing +x/+y/+z (first
// texture) or -x/-y/-z (second one) sees there.
uniform sampler3D ao_pos_tex;
uniform sampler3D ao_neg_tex;
uniform float ao_constant;    // >= 0: use this value instead, for parts modelled around their own origin

uniform float ao_length;      // of the volume, meters: 4.4, for the limousine 5.9

const vec3 AO_MIN = vec3(-0.20, -1.0, 0.0);

float car_visibility(vec3 p, vec3 dir)
{
    if (ao_constant >= 0.0)
        return ao_constant;
    // Step off the surface, so the cells behind the sheet metal do not count
    vec3 q = (p + dir * 0.045 - AO_MIN) / vec3(ao_length, 2.0, 2.0);
    vec3 edge = smoothstep(vec3(-0.02), vec3(0.01), q) * (1.0 - smoothstep(vec3(0.99), vec3(1.02), q));
    float inside = edge.x * edge.y * edge.z;
    if (inside <= 0.0)
        return 1.0;
    // The slices of the 3D texture run along the car
    vec3 uvw = clamp(q.yzx, 0.0, 1.0);
    vec3 pos = texture(ao_pos_tex, uvw).rgb;
    vec3 neg = texture(ao_neg_tex, uvw).rgb;
    vec3 w = dir * dir;
    float v = dot(w, mix(neg, pos, step(0.0, dir)));
    // Every surface around also sends some light back
    return mix(1.0, pow(v, 0.8), inside);
}

// Light that bounces between light-colored surfaces fills in the occlusion.
// Jimenez et al., "Practical Real-Time Strategies for Accurate Indirect Occlusion" (2016)
float bounce_visibility(float v, float albedo)
{
    float a = 2.0404 * albedo - 0.3324;
    float b = -4.7951 * albedo + 0.6417;
    float c = 2.7552 * albedo + 0.6903;
    return max(v, ((v * a + b) * v + c) * v);
}

uint hash3(ivec3 c)
{
    uint h = uint(c.x) * 0x8da6b343u ^ uint(c.y) * 0xd8163841u ^ uint(c.z) * 0xcb1ab31fu;
    h ^= h >> 15; h *= 0x2c1b3c6du;
    h ^= h >> 12; h *= 0x297a2d39u;
    return h ^ (h >> 15);
}

vec3 random3(ivec3 c)
{
    uint h = hash3(c);
    return vec3(h & 1023u, (h >> 10) & 1023u, (h >> 20) & 1023u) / 1023.0;
}

// Gradient of smooth value noise, used as the slope of a wavy surface
vec3 wave_slope(vec3 p)
{
    vec3 i = floor(p), f = p - i;
    vec3 u = f * f * (3.0 - 2.0 * f), du = 6.0 * f * (1.0 - f);
    ivec3 c = ivec3(i);
    float n[8];
    for (int k = 0; k < 8; ++k)
        n[k] = random3(c + ivec3(k & 1, (k >> 1) & 1, (k >> 2) & 1)).x;
    vec4 a = vec4(n[0], n[2], n[4], n[6]), b = vec4(n[1], n[3], n[5], n[7]);
    vec4 x = mix(a, b, u.x);
    vec2 y = mix(x.xz, x.yw, u.y);
    vec4 dx = (b - a) * du.x;
    vec2 dxy = mix(dx.xz, dx.yw, u.y);
    return vec3(mix(dxy.x, dxy.y, u.z),
                mix(x.y - x.x, x.w - x.z, u.z) * du.y,
                (y.y - y.x) * du.z);
}

// Smooth noise between 0 and 1
float value_noise(vec3 p)
{
    vec3 i = floor(p), f = p - i;
    f = f * f * (3.0 - 2.0 * f);
    ivec3 c = ivec3(i);
    vec4 a = vec4(random3(c).x, random3(c + ivec3(0, 1, 0)).x, random3(c + ivec3(0, 0, 1)).x, random3(c + ivec3(0, 1, 1)).x);
    vec4 b = vec4(random3(c + ivec3(1, 0, 0)).x, random3(c + ivec3(1, 1, 0)).x, random3(c + ivec3(1, 0, 1)).x, random3(c + ivec3(1)).x);
    vec4 x = mix(a, b, f.x);
    vec2 y = mix(x.xz, x.yw, f.y);
    return mix(y.x, y.y, f.z);
}

// Light from the ground. FlightGear's environment map holds the sky only, so
// without this everything that faces or mirrors the ground stays black.
// Nasal/systems/ground-light.nas works out the radiance of the sunlit ground.
uniform float ground_light_r;
uniform float ground_light_g;
uniform float ground_light_b;

vec3 ground_radiance()
{
    return vec3(ground_light_r, ground_light_g, ground_light_b);
}

// Reflected by a matte surface with normal n, per unit of albedo
vec3 ground_diffuse(vec3 n, float visibility)
{
    return ground_radiance() * 0.5 * (1.0 - n.z) * visibility;
}

// Seen in direction r by a mirror of this roughness
vec3 ground_mirror(vec3 r, float roughness, float visibility)
{
    float soft = 0.015 + 0.55 * roughness;
    return ground_radiance() * (1.0 - smoothstep(-soft, soft, r.z + 0.01)) * visibility;
}

// Share of the surroundings a surface mirrors. Karis, "Physically Based Shading on Mobile" (2014)
vec3 mirror_share(vec3 f0, float roughness, float NdotV)
{
    vec4 r = roughness * vec4(-1.0, -0.0275, -0.572, 0.022) + vec4(1.0, 0.0425, 1.04, -0.04);
    float a = min(r.x * r.x, exp2(-9.28 * NdotV)) * r.x + r.y;
    vec2 ab = vec2(-1.04, 1.04) * a + r.zw;
    return f0 * ab.x + ab.y;
}

vec3 ground_reflection(vec3 base_color, float metallic, float roughness, vec3 n, vec3 view, float around, float mirrored)
{
    vec3 f0 = mix(vec3(0.04), base_color, metallic);
    return base_color * (1.0 - metallic) * ground_diffuse(n, around)
        + mirror_share(f0, roughness, max(-dot(n, view), 0.0)) * ground_mirror(reflect(view, n), roughness, mirrored);
}
