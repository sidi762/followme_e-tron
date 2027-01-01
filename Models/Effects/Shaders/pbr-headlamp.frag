$FG_GLSL_VERSION

// Headlamp of the first Kangoo. The mesh only has the outer glass, so the
// inside is traced: the line of sight passes the fluted glass, meets the silver
// frame, the reflector, its side walls or the bulb, and is mirrored on until it
// leaves the lamp again. The G-buffer gets the normal that mirrors straight
// into that final direction, so sky, ground and sun appear where they do in a
// real reflector. The outer face of the glass is the clear coat of
// Effects/pbr/paint, which this effect inherits.
//
// All lengths are in meters in the car's axes (x back, y right, z up). The left
// lamp is traced as the mirror image of the right one.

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
uniform sampler2D detail_tex;   // shape of the lamp, dev/next/make_lamp.py

// gbuffer_pack.glsl
void gbuffer_pack_pbr_opaque(vec3 normal, vec3 base_color, float metallic,
                             float roughness, float occlusion, vec3 emissive);
// logarithmic_depth.glsl
float logdepth_encode(float z);
// pbr-common.glsl
float car_visibility(vec3 p, vec3 dir);
uint hash3(ivec3 c);
vec3 random3(ivec3 c);
vec3 ground_reflection(vec3 base_color, float metallic, float roughness, vec3 n, vec3 view, float around, float mirrored);

const vec3 VERTEX = vec3(0.330, 0.590, 0.738);  // of the reflector, a paraboloid that opens forward
const float CURVE = 0.25 / 0.030;               // 1 / (4 x focal length)
const float BULB = 0.0088, TIP = 0.052, CAP = 0.014, SOCKET = 0.0155;
const float ALUMINIUM = 0.90;
const float FRAME = 0.0200;

// Distance inside the opening of the reflector and the way off its edge
vec3 opening(vec2 yz)
{
    vec3 s = texture(detail_tex, (yz - vec2(0.40, 0.63)) / vec2(0.34, 0.25)).rgb;
    vec2 off = s.gb * 2.0 - 1.0;
    return vec3(s.r * 0.1275 - 0.020, off / max(length(off), 1e-3));
}

// The glass, near enough to tell whether a ray has left the lamp
float glass_x(vec2 yz)
{
    vec2 q = yz - vec2(0.56, 0.74);
    return 0.163 + dot(q, vec2(0.583, 0.522)) + dot(q * q, vec2(1.14, 1.72));
}

const int OUT = 0, BOWL = 1, WALL = 2, GLASS = 3, BLACK = 4;

int trace(vec3 p, vec3 d, out float t, out vec3 n)
{
    vec3 o = p - VERTEX;
    float a = CURVE * dot(d.yz, d.yz), b = d.x + 2.0 * CURVE * dot(o.yz, d.yz), c = min(o.x + CURVE * dot(o.yz, o.yz), 0.0);
    t = a < 1e-4 ? (b > 0.0 ? -c / b : 10.0) : (-b + sqrt(b * b - 4.0 * a * c)) / (2.0 * a);
    int hit = BOWL;

    // The side walls rise straight from the edge of the opening
    float run = length(d.yz);
    if (run > 1e-3) {
        float s = 0.0;
        for (int i = 0; i < 14 && s < t; ++i) {
            float room = opening(p.yz + s * d.yz).x;
            if (room < 0.0006) { t = s; hit = WALL; break; }
            s += room / run;
        }
    }
    vec3 at = o + t * d;
    if (at.x + VERTEX.x < glass_x(at.yz + VERTEX.yz)) hit = OUT;
    n = hit == WALL ? normalize(vec3(-0.10, opening(at.yz + VERTEX.yz).yz)) : normalize(vec3(-1.0, -2.0 * CURVE * at.yz));

    // The bulb stands along the axis, its tip is painted black
    float e = dot(d.yz, d.yz), f = dot(o.yz, d.yz), g = dot(o.yz, o.yz) - BULB * BULB, q = f * f - e * g;
    if (q > 0.0 && e > 1e-6) {
        float u = (-f - sqrt(q)) / e, x = o.x + u * d.x;
        if (u > 1e-4 && u < t && x > -TIP && x < 0.0) {
            t = u; hit = x < CAP - TIP ? BLACK : GLASS;
            n = vec3(0.0, (o.yz + u * d.yz) / BULB);
        }
    }
    vec3 k = o + vec3(TIP, 0.0, 0.0);
    float l = dot(k, d), m = l * l - dot(k, k) + BULB * BULB;
    if (m > 0.0) {
        float u = -l - sqrt(m);
        if (u > 1e-4 && u < t && k.x + u * d.x <= 0.0) { t = u; hit = BLACK; n = (k + u * d) / BULB; }
    }
    return hit;
}

// How well details of this size can be told apart
float seen(float u)
{
    return 1.0 - smoothstep(0.30, 0.85, fwidth(u));
}

// Slope of the optics pressed into the back of the glass: fine upright flutes
// above, a field of small prisms below
vec2 optics(vec2 yz, out float blur)
{
    float upper = smoothstep(0.7455, 0.7465, yz.y);
    vec2 cell = vec2(yz.x / 0.0235, (yz.y - 0.746) / 0.0150), id = floor(cell);
    vec3 r = random3(ivec3(id, 7));
    float pitch = mix(mix(0.0030, 0.0052, r.x), 0.0030, upper);
    float u = yz.x / pitch, sharp = seen(u);
    float flute = 4.0 * abs(fract(u) - 0.5) - 1.0;
    flute = flute * (1.5 - 0.5 * flute * flute);       // round
    vec2 slope = vec2(flute * mix(mix(0.02, 0.07, r.y), 0.08, upper) * sharp, 0.0);
    slope += (1.0 - upper) * vec2(r.z - 0.5, r.x - 0.5) * vec2(0.05, 0.09) * seen(cell.y * 2.0);
    blur = mix(0.10, 0.02, sharp);
    return slope;
}

void main()
{
    vec3 side = vec3(1.0, fs_in.car_pos.y < 0.0 ? -1.0 : 1.0, 1.0);
    vec3 p = fs_in.car_pos * side;
    vec3 g = normalize(fs_in.car_normal) * (gl_FrontFacing ? 1.0 : -1.0) * side;
    vec3 d = normalize(transpose(fs_in.car_to_view) * fs_in.view_vector) * side;
    vec3 n = g, color = vec3(0.0), bounce = vec3(0.0), c;
    float metallic = 1.0, roughness = 0.07, glow = 0.0, occlusion = 1.0;

    // The frame lies just behind the glass
    vec3 q = p + refract(d, g, 1.0 / 1.5) * (0.004 / max(-dot(d, g), 0.45));
    vec3 o = opening(q.yz);
    float pixel = max(length(dFdx(p)), length(dFdy(p)));
    if (o.x < 0.0) {
        float across = clamp(-o.x / FRAME, 0.0, 1.2);       // 0 at the reflector, 1 at the bodywork
        vec3 in_ = vec3(0.0, o.yz);
        float lip = 1.0 - smoothstep(0.10, 0.20, across);
        float fall = smoothstep(0.80, 1.0, across);
        // fine teeth run along the inner lip
        float tooth = atan(q.z - 0.745, q.y - 0.575) * 60.0;
        float teeth = (abs(fract(tooth) - 0.5) * 4.0 - 1.0) * lip * seen(tooth);
        n = normalize(g + in_ * (1.3 * lip - 0.9 * fall + 0.16 * (0.5 - across)) + vec3(0.0, -o.z, o.y) * 0.5 * teeth);
        color = vec3(0.46, 0.465, 0.475) * mix(1.0, 0.16, smoothstep(0.90, 1.0, across));
        metallic = 0.65; roughness = 0.38;
        occlusion = mix(1.0, 0.75, lip);
        glow = 0.004 + 0.02 * lip;
    } else {
        float blur;
        vec2 slope = optics(p.yz, blur);
        // A thin prism turns the light by about half its angle
        vec3 e = normalize(d + 0.5 * vec3(0.0, slope));
        vec3 from = p + d * 0.003;
        float light = 1.0, lit = 0.0;
        roughness = 0.055 + blur;
        int k = OUT;
        for (int i = 0; i < 4; ++i) {
            float t; vec3 m;
            k = trace(from, e, t, m);
            if (k == OUT) break;
            vec3 at = from + t * e;
            if (k >= GLASS) {
                // Clear glass shows the reflector behind it, hence its color
                bool black = k == BLACK;
                color = black ? vec3(0.020) : vec3(0.60, 0.61, 0.62);
                metallic = black ? 0.0 : 0.85;
                roughness = black ? 0.16 : 0.10;
                n = m; lit += black ? 0.02 : 1.0;
                break;
            }
            float socket = k == BOWL ? smoothstep(SOCKET - 0.001, SOCKET + 0.001, length(at.yz - VERTEX.yz)) : 1.0;
            light *= ALUMINIUM * mix(0.10, 1.0, socket);
            vec3 r = reflect(e, m);
            // How close the mirrored ray passes the filament in the focus
            vec3 w = VERTEX - vec3(0.030, 0.0, 0.0) - at;
            float miss = length(w - r * max(dot(w, r), 0.0));
            lit += light * (0.85 * exp(-miss * miss / 1.1e-4) + 0.04 * exp(-miss * miss / 2.5e-3));
            from = at + m * 0.0012;
            e = r;
        }
        if (k < GLASS) {
            e = normalize(e + 0.5 * vec3(0.0, slope));
            n = k == OUT && e.x < 0.35 ? normalize(e - d) : normalize(vec3(-1.0, 0.0, 0.2));
            color = vec3(0.985, 0.99, 1.0) * (k == OUT ? light : 0.12 * light);
        } else {
            color *= light;
        }
        // The seam around the opening
        color *= mix(0.25, 1.0, smoothstep(0.0, 0.0016 + pixel, o.x));
        glow = 0.006 + lit;       // the glass scatters a little of it everywhere
        // Curved mirrors squeeze much of the surroundings into a pixel
        vec3 change = abs(dFdx(n)) + abs(dFdy(n));
        roughness = min(sqrt(roughness * roughness + 0.18 * min(dot(change, change), 0.5)), 0.5);
    }
    occlusion *= car_visibility(fs_in.car_pos, g * side);

    n *= side; d *= side;
    vec3 emissive = emissive_factor * emissive_gain * glow
        + ground_reflection(color, metallic, roughness, n, d, occlusion, occlusion);
    gbuffer_pack_pbr_opaque(normalize(fs_in.car_to_view * n), color, metallic, roughness, occlusion, emissive);
    gl_FragDepth = logdepth_encode(fs_in.flogz);
}
