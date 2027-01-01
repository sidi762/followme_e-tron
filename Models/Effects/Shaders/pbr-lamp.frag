$FG_GLSL_VERSION

// Lamps with colored or ribbed glass. The mesh only has the outer glass; what
// lies behind it is found by following the line of sight into the housing. The
// outer face of the glass is the clear coat of Effects/pbr/paint, which this
// effect inherits. Headlamps have a shader of their own, pbr-headlamp.frag.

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

uniform vec3 emissive_factor;
uniform float emissive_gain;
uniform vec3 lamp_color;      // color of the glass, linear
uniform bool lamp_reflector;  // the reflector shows through the front turn signals

// gbuffer_pack.glsl
void gbuffer_pack_pbr_opaque(vec3 normal, vec3 base_color, float metallic,
                             float roughness, float occlusion, vec3 emissive);
// logarithmic_depth.glsl
float logdepth_encode(float z);
// pbr-common.glsl
float car_visibility(vec3 p, vec3 dir);
vec3 ground_reflection(vec3 base_color, float metallic, float roughness, vec3 n, vec3 view, float around, float mirrored);

bool ball(vec3 p, vec3 d, vec3 center, float radius, out vec3 n)
{
    vec3 o = p - center;
    float b = dot(o, d), q = b * b - dot(o, o) + radius * radius;
    if (q < 0.0) return false;
    n = (o + d * (-b - sqrt(q))) / radius;
    return true;
}

// Fine flutes pressed into the glass, 1 where they can be told apart
float flutes_seen(float u)
{
    return 1.0 - smoothstep(0.25, 0.8, fwidth(u));
}

void main()
{
    vec3 car_n = normalize(fs_in.car_normal) * (gl_FrontFacing ? 1.0 : -1.0);
    vec3 d = normalize(transpose(fs_in.car_to_view) * fs_in.view_vector);
    // The line of sight steepens as it enters the glass
    vec3 into = refract(d, car_n, 1.0 / 1.5);
    vec3 p = fs_in.car_pos, n = car_n;
    vec3 color = lamp_color;
    float metallic = 1.0, roughness = 0.12, glow = 0.0, occlusion = 1.0;

    vec3 side = vec3(1.0, p.y < 0.0 ? -1.0 : 1.0, 1.0);
    if (lamp_reflector && p.x < 0.5) {
        // Turn signal below the headlamp: a trough of chromed plastic runs
        // along behind the glass, with a round bowl for the bulb
        vec3 q = p * side, g = car_n * side, v = d * side;
        vec3 out_ = normalize(vec3(g.xy, 0.0)), along = vec3(-out_.y, out_.x, 0.0);
        float u = q.y * 400.0, sharp = flutes_seen(u), row = (q.z - 0.637) / 0.0155, rows = flutes_seen(row * 2.0);
        float flute = cos(u * 6.2832) * sharp, pillow = (fract(row + 0.5) - 0.5) * rows;
        vec3 slope = along * 0.15 * flute + vec3(0.0, 0.0, 0.30 * pillow);
        vec3 e = normalize(v + 0.5 * slope);
        const float MIDDLE = 0.637;
        vec3 h = q + e * (0.026 / max(-dot(e, out_), 0.30));
        float off = h.y - 0.580, up = h.z - MIDDLE;
        float bowl = 1.0 - smoothstep(0.022, 0.028, abs(off));
        float facet = fract(h.y / 0.019) - 0.5;
        vec3 m = normalize(out_ - vec3(0.0, 0.0, 26.0 * up) - along * mix(0.38 * facet, 22.0 * off, bowl));
        vec3 r = normalize(reflect(e, m) + 0.5 * slope), b;
        n = normalize((dot(r, g) > 0.05 ? r : g) - v);
        color = lamp_color * lamp_color * 0.86;
        color *= mix(0.72, 1.0, smoothstep(0.0, 0.10, abs(abs(facet) - 0.5) + bowl));   // joints of the facets
        color *= mix(0.50, 1.0, smoothstep(0.029, 0.021, abs(up)));                      // rim of the trough
        metallic = 0.62; roughness = 0.17 + 0.10 * (1.0 - sharp);
        glow = 0.30 + 1.1 * exp(-(off * off + up * up) / 9e-4);
        vec3 bulb = vec3(0.0, 0.580, MIDDLE);
        bulb.x = q.x + (bulb.y - q.y) * -out_.y / min(out_.x, -0.2) + 0.016;
        if (ball(q, e, bulb, 0.0085, b)) {
            // the ribs blur the bulb
            n = normalize(n + 0.8 * b + 2.0 * slope); color = mix(color, lamp_color * lamp_color * vec3(0.95, 1.35, 1.0), 0.6); glow = 1.4;
        }
        // The glass is thicker at its edges
        color = mix(color, lamp_color * vec3(0.80, 0.62, 0.50), 0.75 * smoothstep(0.0255, 0.0285, abs(q.z - MIDDLE)));
        n *= side;
    } else {
        // Colored glass with fine upright flutes in front of a reflector. Light
        // passes it twice, which makes the glass glow in its own color.
        vec3 h = p + into * (0.010 / max(-dot(into, car_n), 0.35));
        bool lateral = abs(car_n.y) > abs(car_n.x);
        float u = (lateral ? h.x : h.y) * 240.0;
        float seen = flutes_seen(u);
        vec3 across = lateral ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0);
        float course = h.z * 62.0, rib = fract(course) - 0.5;
        float ribs_seen = flutes_seen(course);
        n = normalize(car_n + across * 0.34 * sin(u * 6.2832) * seen + vec3(0.0, 0.0, 0.22 * rib * ribs_seen));
        // The reflector brightens towards the middle of each chamber
        float chamber = 0.5 + 0.5 * cos(h.z * 89.8);
        color *= mix(1.0, 0.90 + 0.10 * cos(u * 6.2832), seen) * (0.72 + 0.28 * chamber);
        metallic = 0.12; roughness = 0.20;
        glow = 0.50 + 0.50 * chamber;
    }
    occlusion *= car_visibility(p, car_n);

    // The bulb shines through the colored glass
    vec3 glass = lamp_color / max(lamp_color.r, max(lamp_color.g, lamp_color.b));
    vec3 emissive = emissive_factor * glass * emissive_gain * glow
        + ground_reflection(color, metallic, roughness, n, d, occlusion, occlusion);
    gbuffer_pack_pbr_opaque(normalize(fs_in.car_to_view * n), color, metallic,
                            roughness, occlusion, emissive);
    gl_FragDepth = logdepth_encode(fs_in.flogz);
}
