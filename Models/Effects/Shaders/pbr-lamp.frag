$FG_GLSL_VERSION

// Inside of a lamp. The mesh only has the outer glass; what lies behind it is
// found by following the line of sight into the housing, so the reflectors
// keep their depth as the camera moves. The glass itself is the clear coat of
// Effects/pbr/paint, which this effect inherits.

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
uniform bool lamp_reflector;  // headlamp with reflector bowls, otherwise a prism lens

// gbuffer_pack.glsl
void gbuffer_pack_pbr_opaque(vec3 normal, vec3 base_color, float metallic,
                             float roughness, float occlusion, vec3 emissive);
// logarithmic_depth.glsl
float logdepth_encode(float z);
// pbr-common.glsl
float car_visibility(vec3 p, vec3 dir);
vec3 ground_reflection(vec3 base_color, float metallic, float roughness, vec3 n, vec3 view, float around, float mirrored);

// Where the ray meets a bowl x = vertex.x - r^2 / (4 f) that opens forward (-x).
// at is relative to the vertex.
bool bowl(vec3 p, vec3 d, vec3 vertex, float f, float radius, out vec3 n, out vec3 at)
{
    vec3 o = p - vertex;
    float k = 0.25 / f;
    float a = k * dot(d.yz, d.yz), b = d.x + 2.0 * k * dot(o.yz, d.yz), c = o.x + k * dot(o.yz, o.yz);
    float q = b * b - 4.0 * a * c;
    if (q < 0.0) return false;
    float t = a < 1e-5 ? -c / b : (-b + sqrt(q)) / (2.0 * a);
    at = o + t * d;
    n = normalize(vec3(-1.0, -2.0 * k * at.yz));
    return t > 0.0 && dot(at.yz, at.yz) < radius * radius;
}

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

    if (lamp_reflector) {
        // One aluminized reflector fills the housing, as in the lamps of the
        // first Kangoo: a wide bowl around the bulb that runs out into a
        // bright surround, all of it cut into upright facets
        float side = p.y < 0.0 ? -1.0 : 1.0;
        vec3 mirror_side = vec3(1.0, side, 1.0);
        vec3 q = p * mirror_side, e = normalize(mix(d, into, 0.5)) * mirror_side, g = car_n * mirror_side;
        // Upright flutes in the glass spread the light. They run over the whole
        // lamp and bend what is seen behind them sideways.
        float flute = q.y * 105.0, bow = fract(flute) - 0.5;
        float fluted = flutes_seen(flute);
        vec3 spread = vec3(0.0, 0.42 * bow * fluted, 0.0);
        // A level line divides the glass into the fields for main and dipped beam
        float field = smoothstep(0.0012, 0.0024, abs(q.z - 0.742));

        const vec3 VERTEX = vec3(0.266, 0.578, 0.742), FORWARD = vec3(-1.0, 0.0, 0.18);
        const float FOCUS = 0.040, RIM = 0.088;
        vec3 m, at;
        if (ball(q, e, VERTEX - vec3(0.034, 0.0, 0.0), 0.0125, m)) {
            // cap in front of the bulb
            n = normalize(m + spread * 0.5); color = vec3(0.72, 0.73, 0.75); roughness = 0.14; glow = 0.9;
        } else if (bowl(q, e, VERTEX, FOCUS, RIM, m, at)) {
            float r = length(at.yz);
            // Light bounces between the walls until it leaves forward, so the
            // steep parts look nearly as bright as the flat ones
            n = normalize(mix(m, FORWARD, 0.62) + spread);
            color = vec3(0.90, 0.91, 0.925);
            color *= mix(0.14, 1.0, smoothstep(0.012, 0.022, r));           // hole of the bulb
            color *= mix(1.0, 0.55, smoothstep(RIM - 0.006, RIM, r));       // rolled rim
            metallic = 0.80; roughness = 0.20;
            glow = 0.012 + 0.70 * exp(-r * r / 0.0012);
        } else {
            // the bright surround, 30 mm behind the glass
            n = normalize(mix(g, FORWARD, 0.40) + spread * 0.8);
            color = vec3(0.80, 0.81, 0.83);
            metallic = 0.85; roughness = 0.26;
            glow = 0.004;
        }
        color *= mix(0.72, 1.0, field) * mix(1.0, 0.90 + 0.10 * smoothstep(0.5, 0.40, abs(bow)), fluted);
        n *= mirror_side;
        color *= lamp_color;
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
