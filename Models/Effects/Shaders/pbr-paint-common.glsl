$FG_GLSL_VERSION

// What the two layers of the car paint have in common.

uniform float road_film_amount;

// pbr-common.glsl
float value_noise(vec3 p);

// The alpha channel of a livery picks the finish of the paint under it:
// 255 solid color, 128 metallic, 64 matte, 16 no paint at all but grained black
// plastic, as on the bumpers and sills of a work van. Values above 180 are all
// solid, so that a livery without an alpha channel gets plain gloss paint.
void paint_finish(float alpha, out float flakes, out float matte, out float bare)
{
    bare = 1.0 - smoothstep(0.10, 0.20, alpha);
    matte = (1.0 - smoothstep(0.28, 0.42, alpha)) * (1.0 - bare);
    flakes = (1.0 - smoothstep(0.50, 0.70, alpha)) * (1.0 - matte) * (1.0 - bare);
}

// Dust that the wheels throw at the lower body, 0 (clean) to 1
float road_film(vec3 p, vec3 n)
{
    float low = 1.0 - smoothstep(0.18, 0.62, p.z);
    float cloud = 0.25 + 0.75 * (0.6 * value_noise(p * vec3(4.0, 4.0, 9.0)) + 0.4 * value_noise(p * vec3(17.0, 17.0, 31.0)));
    return road_film_amount * low * low * cloud * (1.0 - 0.6 * abs(n.z));
}

// The body is a single skin. Where it faces the cabin it stands for the lining.
bool cabin_side(vec3 p, vec3 n)
{
    return p.x > 1.20 && p.x < 3.68 && p.z > 0.70 && p.z < 1.25 && abs(p.y) < 0.76
        && n.y * sign(p.y) < 0.10;
}

// The livery, 2048 pixels for a whole car, shows steps along slanted edges from
// close by. A cubic B-spline rounds them off as soon as it is magnified.
vec4 livery(sampler2D tex, vec2 uv)
{
    vec2 size = vec2(textureSize(tex, 0));
    vec2 st = uv * size;
    float pixel = max(length(dFdx(st)), length(dFdy(st)));
    vec4 plain = texture(tex, uv);
    float amount = 1.0 - smoothstep(0.45, 0.95, pixel);
    if (amount <= 0.0)
        return plain;
    vec2 i = floor(st - 0.5), f = st - 0.5 - i, g = 1.0 - f;
    vec2 w0 = g * g * g / 6.0, w3 = f * f * f / 6.0;
    vec2 w1 = (4.0 - 6.0 * f * f + 3.0 * f * f * f) / 6.0, w2 = 1.0 - w0 - w1 - w3;
    vec2 a = w0 + w1, b = w2 + w3;
    vec2 p = (i - 0.5 + w1 / a) / size, q = (i + 1.5 + w3 / b) / size;
    vec4 soft = a.y * (a.x * textureLod(tex, vec2(p.x, p.y), 0.0) + b.x * textureLod(tex, vec2(q.x, p.y), 0.0))
              + b.y * (a.x * textureLod(tex, vec2(p.x, q.y), 0.0) + b.x * textureLod(tex, vec2(q.x, q.y), 0.0));
    return mix(plain, soft, amount);
}
