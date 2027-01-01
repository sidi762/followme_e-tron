$FG_GLSL_VERSION

// Follow Me e-tron rainy glass for the HDR pipeline.
//
// The water on the panes (beads, runs, sheets, impacts and what the wipers
// leave) is the simulation of the earlier rain-glass shader. How it looks is
// left to the renderer: glass and water mirror the environment map and the sun
// by Fresnel's law, and each drop is a lens that shows the surroundings upside
// down. The result is premultiplied.

uniform int pane_type;        // 0:windshield, 1:side_l, 2:side_r, 3:rear_l(wiper), 4:rear_r, 5:sunroof
uniform int is_exterior;      // 0:cabin inward shell, 1:exterior outward shell
uniform float tint_alpha;     // Base dry glass opacity (0.06 clear .. 0.56 Limo privacy tint)
uniform float rear_pivot_x;   // 3.774554 (EV) or 5.293658 (Limo)

uniform float rain_rate;
uniform float wetness;
uniform float rear_spray;
uniform float sim_time;

uniform float air_fwd_mps;
uniform float air_lat_mps;
uniform float catch_side_l;
uniform float catch_side_r;

uniform float ws_vel_u;
uniform float ws_vel_v;
uniform float ws_flow_u;
uniform float ws_flow_v;
uniform float side_vel_u;
uniform float side_vel_v;
uniform float side_flow_u;
uniform float side_flow_v;
uniform float rear_vel_u;
uniform float rear_vel_v;
uniform float rear_flow_u;
uniform float rear_flow_v;
uniform float roof_vel_u;
uniform float roof_vel_v;
uniform float roof_flow_u;
uniform float roof_flow_v;


// The pbr animation in the vehicle's model file writes the state of this car's
// own wipers (phase, speed, time since the last wipe) into these two
uniform vec3 emissive_factor;
uniform vec4 base_color_factor;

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

uniform samplerCube prefiltered_envmap_tex;

FG_VIEW_GLOBAL
uniform mat4 fg_ViewMatrixInverse[FG_NUM_VIEWS];

// shading_transparent.glsl
vec3 eval_lights_transparent(vec3 base_color, float metallic, float roughness,
                             float occlusion, vec3 emissive,
                             vec3 P, vec3 N, vec3 V, vec4 ap,
                             mat4 view_matrix_inverse);
// exposure.glsl
vec3 apply_exposure(vec3 color);
// logarithmic_depth.glsl
float logdepth_encode(float z);
// forward_pack.glsl
void forward_pack(vec4 color, float flogz);
// pbr-common.glsl
float car_visibility(vec3 p, vec3 dir);
vec3 ground_mirror(vec3 r, float roughness, float visibility);

// Position on the pane, see pane_uv()
vec2 v_uv;

const float TWO_PI = 6.28318531;

float hash21(vec2 p)
{
    p = fract(p * vec2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

vec2 hash22(vec2 p)
{
    vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.xx + p3.yz) * p3.zy);
}

// Isotropic C2-smooth 2D Simplex Noise with exact analytical gradient: returns vec3(grad.x, grad.y, value).
// Uses hash22 directly on triangular lattice vertices (no mod-289 reciprocal wrap seams, zero square grids!).
vec3 snoiseGrad2D(vec2 v)
{
    const float C0 = 0.2113248654;
    const float C1 = 0.3660254038;
    const float C2 = -0.5773502692;

    vec2 i = floor(v + (v.x + v.y) * C1);
    vec2 x0 = v - i + (i.x + i.y) * C0;
    vec2 i1 = (x0.x > x0.y) ? vec2(1.0, 0.0) : vec2(0.0, 1.0);
    vec2 x1 = x0 - i1 + C0;
    vec2 x2 = x0 + C2;

    float val = 0.0;
    vec2 grad = vec2(0.0);

    float m0 = max(0.5 - dot(x0, x0), 0.0);
    if (m0 > 0.0) {
        vec2 h0 = hash22(i);
        float a0 = h0.x * TWO_PI;
        vec2 g0 = vec2(cos(a0), sin(a0));
        float m0_2 = m0 * m0;
        float m0_3 = m0_2 * m0;
        float m0_4 = m0_2 * m0_2;
        float gx0 = dot(g0, x0);
        val += m0_4 * gx0;
        grad += m0_4 * g0 - (8.0 * m0_3 * gx0) * x0;
    }

    float m1 = max(0.5 - dot(x1, x1), 0.0);
    if (m1 > 0.0) {
        vec2 h1 = hash22(i + i1);
        float a1 = h1.x * TWO_PI;
        vec2 g1 = vec2(cos(a1), sin(a1));
        float m1_2 = m1 * m1;
        float m1_3 = m1_2 * m1;
        float m1_4 = m1_2 * m1_2;
        float gx1 = dot(g1, x1);
        val += m1_4 * gx1;
        grad += m1_4 * g1 - (8.0 * m1_3 * gx1) * x1;
    }

    float m2 = max(0.5 - dot(x2, x2), 0.0);
    if (m2 > 0.0) {
        vec2 h2 = hash22(i + vec2(1.0, 1.0));
        float a2 = h2.x * TWO_PI;
        vec2 g2 = vec2(cos(a2), sin(a2));
        float m2_2 = m2 * m2;
        float m2_3 = m2_2 * m2;
        float m2_4 = m2_2 * m2_2;
        float gx2 = dot(g2, x2);
        val += m2_4 * gx2;
        grad += m2_4 * g2 - (8.0 * m2_3 * gx2) * x2;
    }

    return vec3(grad, val) * 76.0;
}

float snoise2D(vec2 v)
{
    return snoiseGrad2D(v).z;
}

// Quadratic smooth-minimum with analytical blend weight for liquid-bridge coalescence
vec2 sminWeight(float a, float b, float k)
{
    float h = max(k - abs(a - b), 0.0) / max(k, 0.0001);
    float m = h * h * 0.5;
    float s = m * k * 0.5;
    return (a < b) ? vec2(a - s, m) : vec2(b - s, 1.0 - m);
}

// Phase of the sweep (below zero while parked), sweeps per second and seconds parked before
// it (999 for never wiped), from the color that wiperGlassTracker in rain-glass.nas fills in.
vec3 wiperState(vec4 color)
{
    return vec3(color.r > 0.0 ? color.r : -1.0,
                color.g * 4.0,
                color.b > 0.0011 ? 1.0 / color.b - 1.0 : 999.0);
}

// Outbound crank phase where the blade reaches a point in the swept sector.
float outboundPhaseAt(float uTheta)
{
    return acos(1.0 - 2.0 * clamp(uTheta, 0.0, 1.0)) / TWO_PI;
}

float timeSinceWipe(float phiU, vec3 wState)
{
    float phase = wState.x;
    float rate = max(wState.y, 0.10);
    float gap = wState.z;

    if (phase < 0.0) {
        return gap + phiU / rate;
    }
    if (phase <= 0.5) {
        if (phiU <= phase) {
            return (phase - phiU) / rate;
        }
        return (phase + phiU) / rate + gap;
    }
    float phiRet = 1.0 - phiU;
    if (phiRet <= phase) {
        return (phase - phiRet) / rate;
    }
    return (phase - phiU) / rate;
}

// Use the same swept sector for the blade, beads and running water.
// The long wheelbase model retains the offset, dog-legged arm.
void rearSweep(vec3 posFG, float pivotX, out float r, out float angDeg,
               out float uTheta, out float rMin, out float rMax)
{
    bool limo = pivotX > 4.5;
    vec3 center = limo ? vec3(pivotX, -0.077783, 0.985567) : vec3(pivotX, -0.029804, 1.038048);
    vec3 axisUnit = limo ? vec3(0.99012, -0.03941, 0.13455) : vec3(0.998573, -0.008099, 0.052780);
    vec3 e0 = limo ? vec3(-0.13008, 0.09982, 0.98647) : vec3(-0.016676, -0.986293, 0.164156);
    vec3 e1 = limo ? vec3(-0.05230, -0.99423, 0.09370) : vec3(-0.050727, 0.164802, 0.985021);
    vec3 d = posFG - center;
    vec3 dPerp = d - axisUnit * dot(d, axisUnit);
    r = length(dPerp);
    angDeg = degrees(atan(dot(dPerp, e1), dot(dPerp, e0)));
    if (limo) {
        rMin = 0.150;
        rMax = 0.464;
        float tInner = clamp((0.463 - r) / (0.463 - 0.154), 0.0, 1.0);
        uTheta = (77.0 - 42.4 * pow(tInner, 2.42) - angDeg) / 70.0;
    } else {
        rMin = 0.17312;
        rMax = 0.47560;
        float offset = asin(0.07697 / clamp(r, rMin, rMax)) - asin(0.07697 / rMax);
        uTheta = (angDeg - degrees(offset)) / 70.0;
    }
}

float rearSectorMask(vec3 posFG, float pivotX)
{
    float r, angDeg, uTheta, rMin, rMax;
    rearSweep(posFG, pivotX, r, angDeg, uTheta, rMin, rMax);
    float rMask = smoothstep(rMin - 0.014, rMin + 0.014, r)
                * (1.0 - smoothstep(rMax - 0.014, rMax + 0.014, r));
    float aMask = smoothstep(-0.022, 0.022, uTheta) * (1.0 - smoothstep(0.978, 1.022, uTheta));
    return rMask * aMask;
}

float postWipeWetness(float unwipedWet, float incomingFlux, float dtSec)
{
    float recRate = (incomingFlux > 0.003) ? (0.06 + 0.85 * incomingFlux) : 0.0;
    float recovered = 1.0 - exp(-recRate * max(dtSec, 0.0));
    return min(unwipedWet, recovered);
}

// Compute surface wetness behind a blade, including the brief interval while
// the rubber lip pushes the previous film aside. Times are in seconds.
float frontBladeWetness(float wet, float flux, float age, float phi, vec3 state, float contactTime)
{
    if (age >= 900.0) return wet;
    float cleared = postWipeWetness(wet, flux, age);
    if (age >= contactTime) return cleared;

    bool lastWasReturn = state.x < phi || state.x >= 1.0 - phi;
    float rate = max(state.y, 0.10);
    float interval = lastWasReturn ? (1.0 - 2.0 * phi) / rate : state.z + 2.0 * phi / rate;
    float previous = (age + interval >= 900.0) ? wet : postWipeWetness(wet, flux, age + interval);
    return mix(previous, cleared, smoothstep(0.0, contactTime, age));
}

vec4 evalFrontArm(
    vec3 posFG,
    vec3 center,
    vec3 axisUnit,
    vec3 e0,
    vec3 e1,
    float rMin,
    float rMax,
    float chordOffset,
    float maxAngleRad,
    vec3 wState,
    float wet,
    float flux,
    float edgeGrain,
    out float armWet
)
{
    vec3 d = posFG - center;
    vec3 dPerp = d - axisUnit * dot(d, axisUnit);
    float r = length(dPerp);
    float ang = atan(dot(dPerp, e1), dot(dPerp, e0));

    float rClamped = clamp(r, rMin, rMax);
    float bladeOffset = asin(clamp(chordOffset / max(rClamped, 0.12), -0.95, 0.95))
                      - asin(clamp(chordOffset / rMax, -0.95, 0.95));
    float uTheta = (ang - bladeOffset) / maxAngleRad;

    float arcLength = rClamped * maxAngleRad;
    float phi = outboundPhaseAt(uTheta + (edgeGrain - 0.5) * 0.006 / arcLength);
    float rawDt = timeSinceWipe(phi, wState);
    float bladeSpeed = arcLength * 0.5 * TWO_PI * max(wState.y, 0.10) * sin(TWO_PI * phi);
    float contactTime = clamp(mix(0.008, 0.018, edgeGrain) / max(bladeSpeed, 0.15), 0.006, 0.08);

    // Signed distance inside the swept footprint, in metres at both the tip
    // and the heel. Water at the edge creeps back in short, irregular fingers.
    float radialEdge = min(r - rMin, rMax - r);
    float angularEdge = min(uTheta, 1.0 - uTheta) * arcLength;
    float creep = smoothstep(0.02, 0.75, rawDt) * edgeGrain * 0.012;
    float edge = min(radialEdge, angularEdge) + (edgeGrain - 0.5) * 0.016 - creep;
    float width = mix(0.011, 0.025, edgeGrain);
    float sector = smoothstep(-width, width, edge);

    // Blend recovered water amounts: interpolating the parked time (999 s)
    // here would saturate even a nearly fully swept pixel.
    armWet = mix(wet, frontBladeWetness(wet, flux, rawDt, phi, wState, contactTime), sector);

    float activeSweep = (wState.x >= 0.0) ? 1.0 : 0.0;
    float groove = 0.60 + 0.40 * sin(r * 920.0 + uTheta * 18.0);
    float sheen = sector * activeSweep * (1.0 - smoothstep(0.0, 0.06, rawDt)) * groove;

    float recent = 1.0 - smoothstep(4.0, 16.0, rawDt);
    float rim = 1.0 - smoothstep(0.001, 0.008, abs(edge + 0.003));
    float ridge = rim * recent * smoothstep(0.26, 0.76, edgeGrain);

    return vec4(sector, sheen, ridge, rawDt);
}

vec4 evalRearArm(vec3 posFG, float pivotX, vec3 wState)
{
    float r, angDeg, uTheta, rMin, rMax;
    rearSweep(posFG, pivotX, r, angDeg, uTheta, rMin, rMax);
    float rMask = smoothstep(rMin - 0.004, rMin + 0.005, r)
                * (1.0 - smoothstep(rMax - 0.004, rMax + 0.003, r));
    float aMask = smoothstep(-0.018, 0.004, uTheta)
                * (1.0 - smoothstep(0.996, 1.016, uTheta));
    float sector = rMask * aMask;

    float rawDt = timeSinceWipe(outboundPhaseAt(uTheta), wState);
    float dt = mix(999.0, rawDt, sector);

    float activeSweep = (wState.x >= 0.0) ? 1.0 : 0.0;
    float groove = 0.60 + 0.40 * sin(r * 860.0 + uTheta * 15.0);
    float sheen = sector * activeSweep * (1.0 - smoothstep(0.0, 0.06, rawDt)) * groove;

    float recent = 1.0 - smoothstep(5.0, 18.0, rawDt);
    float outerBand = exp(-pow((r - rMax) / 0.0055, 2.0)) * aMask * smoothstep(0.02, 0.09, uTheta);
    float stopBand = exp(-pow((uTheta - 1.005) / 0.015, 2.0)) * rMask;
    float hb = snoise2D(vec2(r * 50.0, angDeg * 0.6)) * 0.5 + 0.5;
    float beadMod = 0.35 + 0.65 * smoothstep(0.25, 0.75, hb);
    float ridge = clamp(outerBand + stopBand, 0.0, 1.0) * recent * beadMod;

    return vec4(dt, sheen, ridge, rawDt);
}

// Lagrangian-advected wetness for moving water streams crossing wiper boundaries
float evalAdvectedWet(
    vec3 posCheck,
    vec3 dirAlong3D,
    float speedAlong,
    float dtNear,
    float unwipedWet,
    float incomingFlux,
    int pType,
    float pivotX
)
{
    if (pType != 3 || dtNear >= 900.0) {
        return unwipedWet;
    }

    float inCenter = rearSectorMask(posCheck, pivotX);
    if (inCenter <= 0.001) {
        return unwipedWet;
    }

    float dBack = clamp(speedAlong * dtNear, -0.90, 0.90);
    vec3 posOrigin = posCheck - dirAlong3D * dBack;
    float inOrigin = rearSectorMask(posOrigin, pivotX);
    float wipedFrac = inCenter * inOrigin;

    float localWetHere = postWipeWetness(unwipedWet, incomingFlux, dtNear);
    float advSurv = 1.0 - 0.25 * smoothstep(0.28, 0.78, abs(dBack));
    float advWet = max(localWetHere, unwipedWet * mix(1.0, advSurv, inCenter));
    return mix(advWet, localWetHere, wipedFrac);
}

vec3 evalWaterMeniscus(
    vec2 pLocal,
    float rBase,
    vec2 shapeHarmonic,
    vec2 axAcross,
    vec2 axAlong,
    float scale,
    float uvFootprint,
    float floodSoft
)
{
    if (rBase <= 0.0005) return vec3(0.0);

    float rawLen = length(pLocal);
    vec2 dir = (rawLen > 0.0001) ? (pLocal / rawLen) : vec2(1.0, 0.0);
    float c2 = dir.x * dir.x - dir.y * dir.y;
    float s2 = 2.0 * dir.x * dir.y;
    float contour = 1.0 + (0.10 + 0.06 * floodSoft) * (c2 * shapeHarmonic.x + s2 * shapeHarmonic.y);

    float rEff = rBase * contour;
    float u = rawLen / max(rEff, 0.0001);
    float pxW = clamp((uvFootprint * scale) / max(rEff, 0.025) + 0.20 * floodSoft, 0.10, 0.55);
    float aa = 1.0 - smoothstep(1.0 - pxW, 1.0 + pxW * 0.60, u);
    if (aa <= 0.001) return vec3(0.0);

    bool sidePane = pane_type == 1 || pane_type == 2;
    float sinContact = sidePane ? 0.90 : mix(0.80, 0.36, floodSoft);
    vec2 nLocal = (pLocal / max(rEff, 0.0001)) * sinContact;
    vec2 n2d = (axAcross * nLocal.x + axAlong * nLocal.y) * aa;
    if (sidePane) {
        float uCap = min(u, 1.0);
        float dome = (sqrt(1.0 - 0.81 * uCap * uCap) - 0.43589) / (1.0 - 0.43589);
        return vec3(n2d, aa * (0.30 + 0.70 * dome));
    }
    return vec3(n2d, aa);
}

vec3 mergeDrops(vec3 a, vec3 b)
{
    float wB = smoothstep(a.z - 0.18, a.z + 0.18, b.z) * step(0.001, b.z);
    return vec3(mix(a.xy, b.xy, wB), max(a.z, b.z));
}

// Bins only accelerate the search. Two independent sites can land anywhere
// in a bin. Thinning them keeps a similar density while allowing close
// pairs and empty patches even in heavy rain.
vec3 pinnedSideBeads(float scale, float coverage, float seed, vec2 along, float lean, float footprint)
{
    if (coverage <= 0.025) return vec3(0.0);
    vec2 p = v_uv * scale + vec2(seed * 13.7, seed * 29.1);
    vec2 first = floor(p - 0.5);
    vec2 fromFirst = p - first;
    vec2 salt = vec2(seed * 0.37 + 9.1 * float(pane_type), seed * 0.71);
    vec2 across = vec2(-along.y, along.x);
    vec3 beads = vec3(0.0);

    // Largest visible radius, including lean, contour and antialiasing:
    // 0.19 * 1.24 * 1.10 * 1.33 < 0.35 bin. At most four bins can overlap.
    const float reach = 0.35;
    for (int j = 0; j < 2; ++j) {
        for (int i = 0; i < 2; ++i) {
            vec2 offset = vec2(float(i), float(j));
            vec2 q = fromFirst - offset;
            vec2 outside = max(abs(q - 0.5) - 0.5, 0.0);
            if (dot(outside, outside) > reach * reach) continue;

            vec2 bin = first + offset;
            for (int k = 0; k < 2; ++k) {
                vec2 site = vec2(2.0 * bin.x + float(k), bin.y) + salt;
                vec2 delta = q - hash22(site);
                if (dot(delta, delta) > reach * reach) continue;

                vec2 start = hash22(site + vec2(7.3, 19.7));
                float time = sim_time * (0.024 + 0.036 * start.y) + 7.13 * start.x;
                vec2 key = site + floor(time) * vec2(17.31, 3.91);
                vec2 rnd = hash22(key + vec2(12.1, 6.7));
                float threshold = 0.03 + 1.76 * rnd.x;
                if (coverage <= threshold) continue;

                float appear = smoothstep(threshold, threshold + 0.13, coverage);
                float age = fract(time);
                float growth = smoothstep(0.0, 0.05, age) * (1.0 - smoothstep(0.93, 1.0, age));
                float radius = (0.105 + 0.085 * rnd.y) * sqrt(appear) * growth;
                float y = dot(delta, along);
                vec2 local = vec2(dot(delta, across), y / (1.0 + (y < 0.0 ? 0.24 : -0.08) * lean));
                vec2 harmonic = normalize(hash22(key + vec2(11.3, 2.9)) - 0.5 + vec2(0.001));
                vec3 drop = evalWaterMeniscus(local, radius, harmonic, across, along, scale, footprint, 0.0);
                // Fade highlights below pixel size, especially on the far side window.
                float resolved = smoothstep(0.15, 0.65, radius / max(scale * footprint, 0.0001));
                beads = mergeDrops(beads, drop * resolved);
            }
        }
    }
    return beads;
}

// Merge neighbouring pinned caps before evaluating their common meniscus.
vec3 coalescedWetLayer(
    vec2 uvGlass,
    vec2 gridScale,
    float coverage,
    float flood,
    float timeSec,
    float uvFootprint,
    vec2 fixedAlong,
    float signedLean,
    float sparsity,
    float seed,
    float epoch
)
{
    if (coverage <= 0.02) return vec3(0.0);

    float meanScale = 0.5 * (gridScale.x + gridScale.y);
    vec3 wN = snoiseGrad2D(uvGlass * (meanScale * 0.26) + vec2(seed * 5.3, seed * 2.7));
    vec2 organicWarp = vec2(wN.z, wN.x * 0.30) * 0.15;

    vec2 p = uvGlass * gridScale + organicWarp + vec2(seed * 13.7, seed * 29.1);
    vec2 pShift = p - 0.5;
    vec2 baseId = floor(pShift);
    vec2 fracP = pShift - baseId;
    vec2 perpS = vec2(-fixedAlong.y, fixedAlong.x);

    float dAcc = 4.0;
    vec2 nAcc = vec2(0.0);
    float kBridge = mix(0.04, 0.16, flood);
    float sizeGrow = mix(1.0, 1.32, flood);

    for (int j = 0; j <= 1; j++) {
        for (int i = 0; i <= 1; i++) {
            vec2 off = vec2(float(i), float(j));
            vec2 id = baseId + off;
            vec2 gv = fracP - off;

            vec2 r0 = hash22(id + vec2(seed * 0.37, seed * 0.71));
            // Very calm droplet replacement cycle (~35..70s) with gentle fade-in/out
            float lifeFreq = 0.014 + 0.014 * r0.y;
            float lifeT = timeSec * lifeFreq + r0.x * 7.13;
            float cycle = floor(lifeT);
            float life = fract(lifeT);
            vec2 key = id + vec2(cycle * 17.31 + epoch * 5.77, cycle * 3.91 - epoch * 11.13);

            vec2 rnd = hash22(key);
            float thresh = sparsity + rnd.x * (0.90 - sparsity);
            float appear = smoothstep(thresh, thresh + 0.18, coverage);
            if (appear <= 0.001) continue;

            float ageSec = life / lifeFreq;
            float popIn = smoothstep(0.0, 0.10, ageSec) * (1.0 - smoothstep(0.90, 1.0, life));

            vec2 jitter = (hash22(key + vec2(4.7, 9.2)) - 0.5) * 0.42;
            vec2 delta = gv - jitter;

            // Fixed streamline axis with gentle signed lean (never rotates sideways!)
            float dAlong = dot(delta, fixedAlong);
            float dAcross = dot(delta, perpS);
            float lean = signedLean * dAlong;
            float asym = 1.0 + clamp(lean, -0.10, 0.18);
            vec2 pLocal = vec2(dAcross, dAlong / asym);

            float rawLen = length(pLocal);
            vec2 dir = (rawLen > 0.0001) ? (pLocal / rawLen) : vec2(1.0, 0.0);
            vec2 harm = normalize(hash22(key + vec2(11.3, 2.9)) - 0.5 + vec2(0.001));
            float c2 = dir.x * dir.x - dir.y * dir.y;
            float s2 = 2.0 * dir.x * dir.y;
            float contour = 1.0 + 0.10 * (c2 * harm.x + s2 * harm.y);

            float baseR = 0.080 + 0.115 * rnd.y * rnd.y;
            float rEff = min(baseR * sizeGrow * (0.75 + 0.25 * appear) * popIn * contour, 0.28);
            if (rEff <= 0.001) continue;

            float dCell = rawLen - rEff;
            vec2 nCell = ((perpS * pLocal.x + fixedAlong * pLocal.y) / max(rEff, 0.001))
                       * smoothstep(0.0, 0.40, appear) * popIn;

            vec2 sm = sminWeight(dAcc, dCell, kBridge);
            dAcc = sm.x;
            nAcc = mix(nAcc, nCell, sm.y);
        }
    }

    float pxW = clamp(uvFootprint * meanScale + 0.07 * flood, 0.02, 0.13);
    float aa = 1.0 - smoothstep(-pxW * 0.85, pxW * 0.80, dAcc);
    if (aa <= 0.001) return vec3(0.0);

    float sinContact = mix(0.80, 0.26, flood);
    float nLen = length(nAcc);
    vec2 nFinal = (nLen > 1.0) ? (nAcc / nLen) : nAcc;
    vec2 n2d = nFinal * sinContact * aa;
    return vec3(n2d, aa);
}

// Delicate hollow circular splash rings when heavy raindrops hit the wet water film
vec3 rainImpactRipples(vec2 uv, float timeSec, float rainRate, float flood)
{
    float strength = smoothstep(0.22, 0.95, rainRate) * (0.20 + 0.80 * flood);
    if (strength <= 0.01) return vec3(0.0);

    vec2 p = uv * 28.0 + vec2(3.7, 9.1);
    vec2 pShift = p - 0.5;
    vec2 baseId = floor(pShift);
    vec2 fracP = pShift - baseId;

    vec2 nSum = vec2(0.0);
    float hSum = 0.0;

    for (int j = 0; j <= 1; j++) {
        for (int i = 0; i <= 1; i++) {
            vec2 off = vec2(float(i), float(j));
            vec2 id = baseId + off;
            vec2 r0 = hash22(id);
            float freq = (1.3 + 1.5 * r0.y) * (0.50 + 0.70 * rainRate);
            float t = timeSec * freq + r0.x * 11.3;
            float cyc = floor(t);
            float life = fract(t);
            vec2 rnd = hash22(id + vec2(cyc * 7.13, cyc * 13.9));
            if (rnd.x > 0.35 + 0.50 * rainRate) continue;

            vec2 jitter = (rnd - 0.5) * 0.42;
            vec2 d = (fracP - off) - jitter;
            float dist = length(d);
            float ringR = 0.05 + 0.24 * life;
            float fade = (1.0 - life) * (1.0 - life) * smoothstep(0.0, 0.07, life);
            float band = exp(-pow((dist - ringR) / 0.036, 2.0)) * fade;
            if (band <= 0.002) continue;

            vec2 dir = (dist > 0.0001) ? (d / dist) : vec2(1.0, 0.0);
            float wave = sin((dist - ringR) * 80.0);
            nSum += dir * (wave * band * 0.38);
            hSum += band * abs(wave) * 0.28;
        }
    }
    return vec3(nSum * strength, clamp(hSum * strength, 0.0, 0.50));
}

vec3 floodedWaterSheet(
    vec2 uv,
    vec2 axAcross,
    vec2 axAlong,
    float flowAlong,
    float timeSec,
    float flood,
    float rainRate
)
{
    if (flood <= 0.01) return vec3(0.0);

    vec2 s1 = vec2(dot(uv, axAcross) * 16.0, dot(uv, axAlong) * 4.5 - flowAlong * 4.2);
    vec3 n1 = snoiseGrad2D(s1 + vec2(11.3, -timeSec * 0.14));

    float tRip = timeSec * (0.40 + 0.95 * rainRate);
    vec2 s2 = vec2(dot(uv, axAcross) * 34.0, dot(uv, axAlong) * 10.5 - flowAlong * 8.5)
            + vec2(n1.z * 0.40, -tRip);
    vec3 n2 = snoiseGrad2D(s2);

    vec2 gradS = vec2(n1.x * 0.15 + n2.x * 0.08 * (0.30 + 0.70 * rainRate),
                      n1.y * 0.08 + n2.y * 0.05 * (0.30 + 0.70 * rainRate));
    vec2 gradUV = axAcross * gradS.x + axAlong * gradS.y;
    float thick = clamp(0.50 + 0.28 * n1.z + 0.18 * n2.z, 0.0, 1.0);
    return vec3(gradUV * flood, thick * flood);
}

// Slender, clear-centered running water drops & rivulets (3.5..7 mm wide) along streamlines:
// Gated by actual net motion `abs(velAlong)` so drops never sit frozen/stretched near aerodynamic balance speed!
vec4 mobileDropLayer(
    vec2 q,
    vec2 axAcross,
    vec2 axAlong,
    vec3 posFG,
    vec3 dirAcross3D,
    vec3 dirAlong3D,
    float flowAlong,
    float velAlong,
    float airSpeed,
    float scale,
    float unwipedWet,
    float incomingFlux,
    float dtNear,
    vec2 coalRange,
    float driveScale,
    float weight,
    float uvFootprint,
    int pType,
    float pivotX,
    float seed
)
{
    float velGate = smoothstep(0.018, 0.095, abs(velAlong));
    float effWeight = weight * velGate;
    if (effWeight <= 0.005 || unwipedWet <= coalRange.x * 0.5) return vec4(0.0);

    float lx = q.x * scale + seed * 7.3;
    float lane = floor(lx);
    float lf = fract(lx) - 0.5;
    vec2 lr = hash22(vec2(lane, seed * 3.1 + 0.37));

    float windBoost = smoothstep(5.0, 24.0, airSpeed);
    float flowFracBase = clamp(0.14 + 0.56 * abs(velAlong) + 0.18 * windBoost * velGate, 0.0, 0.72);

    float actMax = clamp(smoothstep(coalRange.x, coalRange.y, unwipedWet) * driveScale, 0.0, 1.0) * effWeight;
    float maxRunFrac = actMax * flowFracBase;
    if (lr.x < 1.0 - maxRunFrac - 0.001) return vec4(0.0);

    float speedMul = 0.58 + 1.08 * lr.y;
    float stepLen = 1.40 / scale;
    float sg = flowAlong * speedMul / stepLen + lr.x * 13.7;
    float stickSlip = (floor(sg) + smoothstep(0.36, 1.0, fract(sg))) * stepLen;
    float smoothRun = sg * stepLen;
    float travel = mix(stickSlip, smoothRun, smoothstep(5.0, 15.0, airSpeed));

    float cellAspect = 4.8;
    float cellLen = cellAspect / scale;
    float ay = (q.y - travel) / cellLen + lr.y * 3.7;
    float cell = floor(ay);
    vec2 cr = hash22(vec2(lane * 1.37 + cell * 0.71 + seed, cell * 1.13 + seed * 5.3));
    if (cr.x < 0.42) return vec4(0.0);

    float y = (fract(ay) - 0.5) * cellAspect - (cr.y - 0.5) * 1.15;
    float wig = 0.11 * sin(q.y * scale * 0.48 + lr.x * 20.0)
              + 0.04 * sin(q.y * scale * 1.18 + lr.y * 13.0)
              + (cr.x - 0.68) * 0.16;
    // Each windshield run has a fixed lateral offset within its streamline.
    float laneOffset = (pType == 0) ? (cr.y - 0.5) * 0.52 : wig;
    float x = lf - laneOffset;

    vec3 dropCenterFG = posFG - dirAcross3D * (x / scale) - dirAlong3D * (y / scale);
    float effWet = evalAdvectedWet(
        dropCenterFG, dirAlong3D, velAlong * speedMul, dtNear, unwipedWet, incomingFlux, pType, pivotX
    );
    float effAct = clamp(smoothstep(coalRange.x, coalRange.y, effWet) * driveScale, 0.0, 1.0) * effWeight;
    float runFrac = effAct * flowFracBase;
    float laneOn = smoothstep(1.0 - runFrac, 1.0 - runFrac + 0.12, lr.x);
    if (laneOn <= 0.001) return vec4(0.0);

    float sgn = clamp(velAlong * 8.0, -1.0, 1.0);
    float fore = y * sgn;
    float dropFlood = (pType == 1 || pType == 2) ? 0.0 : smoothstep(0.35, 0.85, effWet);
    float stretch = 1.0 + (0.45 + 0.70 * windBoost + 0.65 * dropFlood) * abs(sgn);
    float yHead = y / mix(1.0, stretch, 1.0 - smoothstep(-0.32, 0.08, fore));

    float R = (0.095 + 0.050 * cr.y) * mix(0.92, 1.18, dropFlood) * (0.85 + 0.15 * laneOn);
    vec2 harm = normalize(cr - 0.5 + vec2(0.001));
    vec3 headDrop = evalWaterMeniscus(vec2(x, yHead), R, harm, axAcross, axAlong, scale, uvFootprint, dropFlood * 0.80);

    float behind = -fore;
    float motionMag = smoothstep(0.03, 0.22, abs(velAlong));
    float trailLen = (2.40 + 1.60 * windBoost) * motionMag;
    // Keep the windshield tail inside the same moving cell as its head.
    if (pType == 0) trailLen = min(trailLen, 1.75);
    float inTrail = (1.0 - smoothstep(R * 0.80, max(R, trailLen), behind))
                  * smoothstep(R * 0.45, R * 1.05, behind)
                  * motionMag;
    float tailHalfW = R * (0.48 + 0.22 * dropFlood);
    float tailU = abs(x) / max(tailHalfW, 0.01);
    float tailAA = (1.0 - smoothstep(0.35, 1.05, tailU)) * inTrail * (0.35 + 0.40 * dropFlood);
    vec3 tailRibbon = vec3(axAcross * (clamp(x / max(tailHalfW, 0.01), -1.0, 1.0) * 0.45 * tailAA), tailAA * 0.65);

    float wakeBand = 1.0 - smoothstep(R * 0.55, R * 1.20, abs(x));
    float clearWake = clamp(inTrail * wakeBand + headDrop.z, 0.0, 1.0) * laneOn;

    vec3 combined = mergeDrops(tailRibbon, headDrop) * laneOn;
    return vec4(combined, clearWake);
}

vec3 sideRivulets(vec2 uv, float airFwd, float flowPrimary, int pType, float activeWet, float uvFootprint)
{
    float fastMask = smoothstep(13.0, 27.0, abs(airFwd)) * activeWet;
    if (fastMask <= 0.005) return vec3(0.0);

    float sAcross = uv.y + 0.27 * uv.x;
    float sAlong = uv.x - flowPrimary * 1.22;
    vec2 acrossDir = normalize(vec2(0.27, 1.0));

    float scale = 78.0;
    float lane = sAcross * scale;
    float laneId = floor(lane);
    float laneF = fract(lane) - 0.5;
    float rnd = hash21(vec2(laneId, float(pType) * 7.1));
    if (rnd < 0.55) return vec3(0.0);

    float wiggle = 0.11 * sin(sAlong * 22.0 + rnd * 15.0);
    float dx = laneF - wiggle;
    float seg = smoothstep(0.28, 0.72, sin(sAlong * 13.0 + rnd * 31.0) * 0.5 + 0.5);
    float halfW = 0.075;
    float u = abs(dx) / halfW;
    float pxW = clamp((uvFootprint * scale) / halfW, 0.10, 0.45);
    float aa = (1.0 - smoothstep(1.0 - pxW, 1.0 + pxW * 0.5, u)) * seg * fastMask;
    if (aa <= 0.001) return vec3(0.0);

    float nx = clamp(dx / halfW, -1.0, 1.0) * 0.82;
    float uCap = min(u, 1.0);
    float dome = sqrt(1.0 - 0.80 * uCap * uCap);
    return vec3(acrossDir * (nx * aa), aa * dome * 0.85);
}

// A cell owns one impact at a time. Its event clock is independent of speed,
// so accelerating changes how many hits are visible without moving old hits.
vec3 windshieldImpact(vec2 uv, float footprint, vec4 wipes)
{
    float drive = smoothstep(6.0, 26.0, air_fwd_mps);
    if (drive <= 0.001 || rain_rate <= 0.001) return vec3(0.0);

    const float scale = 28.0;
    vec2 grid = uv * scale + vec2(3.8, 0.7);
    vec2 cell = floor(grid);
    vec2 clockSeed = hash22(cell + vec2(21.5, 7.2));
    float period = mix(0.47, 1.16, clockSeed.y);
    float tick = sim_time / period + clockSeed.x;
    float age = fract(tick) * period;

    vec2 key = cell + floor(tick) * vec2(4.7, 13.1);
    vec2 rnd = hash22(key);
    float admission = drive * rain_rate;
    float strength = 1.0 - smoothstep(admission * 0.8, admission * 0.8 + 0.05, rnd.x);
    strength *= drive * smoothstep(0.0, 0.12, rain_rate);
    // A hit older than the last blade crossing was swept away. A later hit
    // appears immediately, even on an otherwise clean part of the windshield.
    strength *= 1.0 - wipes.y * step(wipes.x, age);
    strength *= 1.0 - wipes.w * step(wipes.z, age);
    if (strength < 0.005) return vec3(0.0);

    vec2 d = fract(grid) - 0.5 - (hash22(key + 7.1) - 0.5) * 0.39;
    if (dot(d, d) > 0.12) return vec3(0.0);
    float spread = smoothstep(0.0, 0.045, age);
    float settle = smoothstep(0.045, 0.21, age);
    vec2 drift = vec2(clamp(air_lat_mps * 0.03, -0.6, 0.6), 1.0);
    d -= drift * (0.033 * spread + 0.085 * settle);
    float radius = mix(0.034, 0.102 + 0.042 * rnd.y, spread) * (1.0 - 0.58 * settle);
    vec2 harm = vec2(cos(rnd.y * TWO_PI), sin(rnd.y * TWO_PI));
    vec2 across = vec2(1.0, 0.0), along = vec2(0.0, 1.0);
    vec2 cap = d / vec2(1.0 + 0.32 * spread * (1.0 - settle), 1.0);
    vec3 splash = evalWaterMeniscus(cap, radius, harm, across, along, scale, footprint, 0.0);
    // The flattened head retracts into a small bead until it drains or is
    // wiped. The satellites are visible only during the initial splash.
    float retention = 1.0 - smoothstep(period * 0.55, period, age);
    float spray = 1.0 - smoothstep(0.14, 0.30, age);
    if (spray <= 0.001) return splash * strength * retention;
    for (int i = 0; i < 3; ++i) {
        vec2 seed = hash22(key + vec2(float(i) * 5.1 + 1.7, 8.9));
        if (seed.y > 0.55 + 0.40 * drive) continue;
        float angle = (float(i) + seed.x * 0.75) * 2.0944;
        vec2 flight = vec2(cos(angle), sin(angle)) * (0.11 + seed.y * 0.054);
        vec2 offset = flight * smoothstep(0.012, 0.11, age);
        vec3 bead = evalWaterMeniscus(d - offset, 0.015 + seed.x * 0.014, harm,
                                      across, along, scale, footprint, 0.0);
        splash = mergeDrops(splash, bead * spray * smoothstep(0.012, 0.045, age));
    }
    return splash * strength * retention;
}

// Metric coordinates on the pane: 1 unit is 1 m, +v points up the pane. Same
// formulas as compute_metric_uv() in dev/glass/build_glass.py.
vec2 pane_uv(vec3 p)
{
    if (pane_type == 0)
        return vec2(p.y, (p.x - 0.94) * 0.764 + (p.z - 1.05) * 0.645);
    if (pane_type == 1)
        return vec2(p.x - 1.25, (p.z - 0.96) * 0.980 + (p.y + 0.75) * 0.200);
    if (pane_type == 2)
        return vec2(p.x - 1.25, (p.z - 0.96) * 0.980 + (-p.y + 0.75) * 0.200);
    if (pane_type == 3 || pane_type == 4)
        return vec2(p.y, (p.z - 1.08) * 0.989 - (p.x - 3.75) * 0.150);
    return vec2(p.y, -(p.x - 2.22) * 0.990 + (p.z - 1.68) * 0.140);
}

// Reflectance of a pane: both surfaces of a plate of index 1.52, unpolarized
float pane_reflectance(float cos_i)
{
    float cos_t = sqrt(1.0 - (1.0 - cos_i * cos_i) / (1.52 * 1.52));
    float rs = (cos_i - 1.52 * cos_t) / (cos_i + 1.52 * cos_t);
    float rp = (1.52 * cos_i - cos_t) / (1.52 * cos_i + cos_t);
    float r = 0.5 * (rs * rs + rp * rp);
    return 2.0 * r / (1.0 + r);
}

vec3 surroundings(vec3 view_dir, float blur)
{
    vec3 dir = (fg_ViewMatrixInverse[FG_VIEW_ID] * vec4(view_dir, 0.0)).xyz;
    vec3 car_dir = transpose(fs_in.car_to_view) * view_dir;
    return apply_exposure(textureLod(prefiltered_envmap_tex, dir, blur).rgb + ground_mirror(car_dir, 0.05 * blur, 1.0));
}

void main()
{
    v_uv = pane_uv(fs_in.car_pos);
    float uvFootprint = max(fwidth(v_uv.x), fwidth(v_uv.y));
    bool sidePane = pane_type == 1 || pane_type == 2;

    vec3 N = normalize(fs_in.vertex_normal);
    if (!gl_FrontFacing) N = -N;
    vec3 V = normalize(-fs_in.view_vector);
    vec3 upEye = normalize(fs_in.car_to_view[2]);

    vec2 ws_vel = vec2(ws_vel_u, ws_vel_v);
    vec2 ws_flow = vec2(ws_flow_u, ws_flow_v);
    vec2 side_vel = vec2(side_vel_u, side_vel_v);
    vec2 side_flow = vec2(side_flow_u, side_flow_v);
    vec2 rear_vel = vec2(rear_vel_u, rear_vel_v);
    vec2 rear_flow = vec2(rear_flow_u, rear_flow_v);
    vec2 roof_vel = vec2(roof_vel_u, roof_vel_v);
    vec2 roof_flow = vec2(roof_flow_u, roof_flow_v);

    vec3 front_wiper = wiperState(vec4(emissive_factor, 1.0));
    vec3 rear_wiper = wiperState(vec4(base_color_factor.rgb, 1.0));

    float airSpeed = length(vec2(air_fwd_mps, air_lat_mps));

    vec2 flowUV = ws_flow;
    vec2 velUV = ws_vel;
    float paneCatch = 1.0;

    if (pane_type == 0) {
        paneCatch = clamp(0.92 + 0.025 * max(air_fwd_mps, 0.0), 0.65, 1.65);
        velUV.x += 0.22 * v_uv.x * clamp(air_fwd_mps / 18.0, 0.0, 1.6);
    } else if (pane_type == 1) {
        flowUV = side_flow;
        velUV = side_vel;
        paneCatch = 0.68 * catch_side_l;
    } else if (pane_type == 2) {
        flowUV = side_flow;
        velUV = side_vel;
        paneCatch = 0.68 * catch_side_r;
    } else if (pane_type == 3 || pane_type == 4) {
        flowUV = rear_flow;
        velUV = rear_vel;
        float wakeShield = 1.0 - 0.45 * clamp(air_fwd_mps / 22.0, 0.0, 1.0);
        paneCatch = 0.58 * wakeShield;
    } else {
        flowUV = roof_flow;
        velUV = roof_vel;
        paneCatch = 1.18;
    }

    float incomingFlux = rain_rate * paneCatch
                       + ((pane_type == 3 || pane_type == 4) ? (rear_spray * 0.65) : 0.0);
    float unwipedWet = clamp(wetness * clamp(0.82 + 0.18 * paneCatch, 0.60, 1.25), 0.0, 1.0);
    float localWet = unwipedWet;

    float dtWipe = 999.0;
    float dtNear = 999.0;
    vec4 impactWipes = vec4(999.0, 0.0, 999.0, 0.0);
    float bladeSheen = 0.0;
    float arcRidge = 0.0;

    // Parked since startup: the unbroken film has no blade geometry to evaluate.
    if (pane_type == 0 && unwipedWet > 0.003 && (front_wiper.x >= 0.0 || front_wiper.z < 900.0)) {
        float edgeGrain = clamp(0.5 + 0.5 * snoise2D(v_uv * vec2(85.0, 31.0)), 0.0, 1.0);
        float wet1, wet2;
        vec4 w1, w2;
        if (rear_pivot_x > 4.5) {
            w1 = evalFrontArm(
                fs_in.car_pos,
                vec3(0.890, 0.021, 1.002),
                vec3(0.7071068, 0.0, -0.7071068),
                vec3(0.15291, 0.97634, 0.15291),
                vec3(0.69038, -0.21625, 0.69038),
                0.166, 0.631, 0.0965, 1.81514, front_wiper, unwipedWet, incomingFlux, edgeGrain, wet1
            );
            w2 = evalFrontArm(
                fs_in.car_pos,
                vec3(0.947, -0.527, 0.997),
                vec3(0.6097108, 0.0, -0.7926240),
                vec3(0.07019, 0.99607, 0.05399),
                vec3(0.78951, -0.08855, 0.60732),
                0.201, 0.667, 0.0865, 1.53589, front_wiper, unwipedWet, incomingFlux, edgeGrain, wet2
            );
        } else {
            // Follow the body-mounted arm axes and parked rubber endpoints.
            w1 = evalFrontArm(
                fs_in.car_pos,
                vec3(0.893500, -0.010000, 1.034600),
                vec3(0.677541, -0.006001, -0.735460),
                vec3(0.164836, 0.975768, 0.143893),
                vec3(0.716775, -0.218723, 0.662113),
                0.15894, 0.61049, 0.06868, 1.64061, front_wiper, unwipedWet, incomingFlux, edgeGrain, wet1
            );
            w2 = evalFrontArm(
                fs_in.car_pos,
                vec3(0.960079, -0.499689, 1.040148),
                vec3(0.644623, 0.089961, -0.759190),
                vec3(-0.016320, 0.994445, 0.103980),
                vec3(0.764327, -0.054638, 0.642510),
                0.11159, 0.58179, 0.05762, 1.60570, front_wiper, unwipedWet, incomingFlux, edgeGrain, wet2
            );
        }
        localWet = min(wet1, wet2);
        impactWipes = vec4(w1.w, w1.x, w2.w, w2.x);
        bladeSheen = max(w1.y, w2.y);

        // A later sweep from the other arm can pick up a ridge in the overlap.
        float w1RidgeKeep = 1.0 - w2.x * smoothstep(0.0, 0.04, w1.w - w2.w);
        float w2RidgeKeep = 1.0 - w1.x * smoothstep(0.0, 0.04, w2.w - w1.w);
        arcRidge = max(w1.z * w1RidgeKeep, w2.z * w2RidgeKeep);
    } else if (pane_type == 3 && unwipedWet > 0.003) {
        vec4 wr = evalRearArm(fs_in.car_pos, rear_pivot_x, rear_wiper);
        dtWipe = wr.x;
        bladeSheen = wr.y;
        arcRidge = wr.z;
        float br = rearSectorMask(fs_in.car_pos, rear_pivot_x);
        dtNear = (br > 0.01 || dtWipe < 900.0) ? wr.w : 999.0;
    }

    if (dtWipe < 900.0) {
        localWet = postWipeWetness(unwipedWet, incomingFlux, dtWipe);
    }
    localWet = clamp(localWet, 0.0, 1.0);

    float wipeEpoch = (dtWipe < 900.0) ? floor((sim_time - dtWipe) * 1.1) : 0.0;

    vec2 dropN2 = vec2(0.0);
    float dropH = 0.0;
    vec2 sheetN2 = vec2(0.0);
    float filmThick = 0.0;
    float floodState = 0.0;
    float clearChannel = 0.0;
    float mobileMask = 0.0;
    float windMobilize = smoothstep(4.5, 20.0, airSpeed);
    float filmSheen = 0.35 * bladeSheen * clamp(wetness * 1.4, 0.0, 1.0);

    if (unwipedWet > 0.003 || arcRidge > 0.003) {
        float driveForce = 0.40 + 0.60 * max(rain_rate, rear_spray * 0.5);
        float driveScaleMed = driveForce * 0.70 + 0.55 * windMobilize;
        float driveScaleBig = driveForce * 0.90 + 0.40 * windMobilize;

        vec4 mobBig = vec4(0.0);
        vec4 mobMed = vec4(0.0);
        vec3 dirAlong3D = vec3(0.0, 0.0, 1.0);
        vec3 dirAcross3D = vec3(0.0, 1.0, 0.0);
        vec2 sheetAlong = vec2(0.0, 1.0);
        vec2 sheetAcross = vec2(1.0, 0.0);
        float primaryFlow = flowUV.y;
        vec2 streamUV = v_uv;
        float signedLean = clamp(velUV.y * 0.9, -0.22, 0.25);

        if (sidePane) {
            float wWind = smoothstep(3.5, 9.5, abs(air_fwd_mps));
            float wGrav = 1.0 - smoothstep(4.5, 10.5, abs(air_fwd_mps));
            vec2 axAlongD = normalize(vec2(1.0, -0.27));
            primaryFlow = flowUV.x;

            if (wGrav > 0.01) {
                mobBig = mobileDropLayer(
                    v_uv, vec2(1.0, 0.0), vec2(0.0, 1.0), fs_in.car_pos, vec3(1.0, 0.0, 0.0), vec3(0.0, 0.0, 1.0),
                    flowUV.y, velUV.y, airSpeed, 62.0, unwipedWet, incomingFlux, dtNear,
                    vec2(0.16, 0.54), driveScaleBig, wGrav, uvFootprint, pane_type, rear_pivot_x, 1.3
                );
                mobMed = mobileDropLayer(
                    v_uv, vec2(1.0, 0.0), vec2(0.0, 1.0), fs_in.car_pos, vec3(1.0, 0.0, 0.0), vec3(0.0, 0.0, 1.0),
                    flowUV.y, velUV.y, airSpeed, 96.0, unwipedWet, incomingFlux, dtNear,
                    vec2(0.10, 0.42), driveScaleMed, wGrav, uvFootprint, pane_type, rear_pivot_x, 4.7
                );
            }
            if (wWind > 0.01) {
                vec2 qDiag = vec2(v_uv.y + 0.27 * v_uv.x, v_uv.x);
                vec2 axAcrossD = vec2(-axAlongD.y, axAlongD.x);
                vec4 dBig = mobileDropLayer(
                    qDiag, axAcrossD, axAlongD, fs_in.car_pos, vec3(0.0, 0.0, 1.0), vec3(1.0, 0.0, -0.27),
                    flowUV.x, velUV.x, airSpeed, 62.0, unwipedWet, incomingFlux, dtNear,
                    vec2(0.16, 0.54), driveScaleBig, wWind, uvFootprint, pane_type, rear_pivot_x, 7.9
                );
                vec4 dMed = mobileDropLayer(
                    qDiag, axAcrossD, axAlongD, fs_in.car_pos, vec3(0.0, 0.0, 1.0), vec3(1.0, 0.0, -0.27),
                    flowUV.x, velUV.x, airSpeed, 96.0, unwipedWet, incomingFlux, dtNear,
                    vec2(0.10, 0.42), driveScaleMed, wWind, uvFootprint, pane_type, rear_pivot_x, 11.3
                );
                mobBig = vec4(mergeDrops(mobBig.xyz, dBig.xyz), max(mobBig.w, dBig.w));
                mobMed = vec4(mergeDrops(mobMed.xyz, dMed.xyz), max(mobMed.w, dMed.w));
            }
        } else {
            vec2 axAlongS = vec2(0.0, 1.0);
            vec2 axAcrossS = vec2(1.0, 0.0);
            vec3 eU3 = vec3(0.0, 1.0, 0.0);
            vec3 eV3 = vec3(0.0, 0.0, 1.0);

            if (pane_type == 0) {
                float fan = 1.0 + 0.22 * clamp(v_uv.y, 0.0, 0.80);
                streamUV = vec2(v_uv.x / fan, v_uv.y);
                axAlongS = normalize(vec2(0.20 * v_uv.x, 1.0));
                axAcrossS = vec2(axAlongS.y, -axAlongS.x);
                eV3 = vec3(0.764, 0.0, 0.645);
            } else if (pane_type == 3 || pane_type == 4) {
                eV3 = vec3(-0.150, 0.0, 0.989);
            } else {
                eV3 = vec3(-0.990, 0.0, 0.140);
            }
            sheetAlong = axAlongS;
            sheetAcross = axAcrossS;
            primaryFlow = flowUV.y;
            dirAlong3D = normalize(eU3 * axAlongS.x + eV3 * axAlongS.y);
            dirAcross3D = normalize(eU3 * axAcrossS.x + eV3 * axAcrossS.y);

            vec2 runUV = streamUV;
            if (pane_type == 0) runUV.x -= flowUV.x;
            float runWet = (pane_type == 0) ? localWet : unwipedWet;
            float largeRuns = (pane_type == 0) ? (1.0 - windMobilize) * (1.0 - smoothstep(0.40, 0.74, localWet)) : 1.0;
            if (largeRuns > 0.005) {
                mobBig = mobileDropLayer(
                    runUV, axAcrossS, axAlongS, fs_in.car_pos, dirAcross3D, dirAlong3D,
                    flowUV.y, velUV.y, airSpeed, 28.0, runWet, incomingFlux, dtNear,
                    vec2(0.16, 0.54), driveScaleBig, largeRuns, uvFootprint, pane_type, rear_pivot_x, 1.3
                );
            }
            float runScale = (pane_type == 0) ? 80.0 : 44.0;
            mobMed = mobileDropLayer(
                runUV, axAcrossS, axAlongS, fs_in.car_pos, dirAcross3D, dirAlong3D,
                flowUV.y, velUV.y, airSpeed, runScale, runWet, incomingFlux, dtNear,
                vec2(0.10, 0.42), driveScaleMed, 1.0, uvFootprint, pane_type, rear_pivot_x, 4.7
            );
        }

        float rawWake = clamp(mobBig.w + mobMed.w * 0.70, 0.0, 1.0);

        floodState = sidePane ? 0.0 : smoothstep(0.24, 0.76, localWet);
        clearChannel = rawWake * (1.0 - 0.85 * floodState);

        vec3 staticDrops = vec3(0.0);
        if (sidePane) {
            float beadWet = localWet * (1.0 - 0.90 * rawWake);
            float speed = length(velUV);
            vec2 along = (speed > 0.01) ? velUV / speed : vec2(0.0, -1.0);
            float lean = clamp(speed * 1.2 + 0.45 * windMobilize, 0.12, 1.0);
            // Fine beads accumulate more slowly as water collects into larger drops.
            // Keep both spatial scales fixed so the bead centers stay pinned.
            float fineWet = 0.90 * beadWet / (1.0 + 0.75 * beadWet);
            vec3 medium = pinnedSideBeads(94.0, beadWet * (1.0 - 0.76 * windMobilize),
                                          2.1, along, lean, uvFootprint);
            vec3 fine = pinnedSideBeads(172.0, fineWet * (1.0 - 0.35 * windMobilize),
                                        8.4, along, lean * 0.35, uvFootprint);
            staticDrops = mergeDrops(fine, medium);
        } else {
            float staticFade = (1.0 - 0.88 * smoothstep(0.36, 0.76, localWet)) * (1.0 - 0.78 * windMobilize);
            float baseBeadWet = clamp(localWet + ((pane_type == 3 || pane_type == 4) ? rear_spray * 0.35 : 0.0), 0.0, 1.0)
                              * (1.0 - 0.88 * clearChannel);
            float covDrops = baseBeadWet * (1.0 - 0.65 * windMobilize);

            vec2 dropGrid = (pane_type == 0) ? vec2(54.0, 40.0) : vec2(50.0, 48.0);
            if (pane_type == 0) {
                // Wiping changes coverage. It must not reseed or reshape a bead as the blade passes.
                signedLean = 0.0;
                // Sparse drizzle can cover many individual beads before a sheet forms.
                covDrops = sqrt(baseBeadWet) * (1.0 - 0.55 * windMobilize);
                staticFade = (1.0 - smoothstep(0.48, 0.88, localWet)) * (1.0 - 0.92 * windMobilize);
            }
            if (staticFade > 0.002) {
                staticDrops = coalescedWetLayer(
                    v_uv, dropGrid, covDrops, floodState, sim_time, uvFootprint, sheetAlong, signedLean, 0.08, 2.1, wipeEpoch
                ) * staticFade;
            }
        }

        vec3 ripples = vec3(0.0);
        if (pane_type == 0) {
            // The cockpit sheet bends the scene lookup below.
            filmThick = floodState;
        } else if (!sidePane) {
            vec3 sheet = floodedWaterSheet(v_uv, sheetAcross, sheetAlong, primaryFlow, sim_time, floodState, rain_rate);
            ripples = rainImpactRipples(v_uv, sim_time, incomingFlux, floodState);
            sheetN2 = sheet.xy + ripples.xy * 0.55;
            filmThick = clamp(sheet.z + ripples.z * 0.35, 0.0, 1.0);
        }

        float mobWeight = mix(1.0, 0.68, floodState);
        vec3 mobileDrops = mergeDrops(mobMed.xyz * (1.0 - 0.35 * floodState), mobBig.xyz) * mobWeight;
        mobileMask = mobileDrops.z;

        vec3 drops = mergeDrops(staticDrops, mobileDrops);
        if (pane_type == 0) drops = mergeDrops(drops, windshieldImpact(v_uv, uvFootprint, impactWipes));
        if (ripples.z > 0.003) {
            drops = mergeDrops(drops, ripples * 0.75);
        }

        if (sidePane) {
            float rivAct = clamp(smoothstep(0.10, 0.42, localWet) * driveScaleMed, 0.0, 1.0);
            vec3 riv = sideRivulets(v_uv, air_fwd_mps, primaryFlow, pane_type, rivAct, uvFootprint);
            drops = mergeDrops(drops, riv);
        }

        dropN2 = drops.xy + sheetN2 * (0.35 * (1.0 - 0.50 * drops.z));
        dropH = drops.z;

        if (arcRidge > 0.003) {
            float ridgeStr = clamp(arcRidge * clamp(wetness * 1.35, 0.0, 1.0), 0.0, 1.0);
            vec2 rNorm = vec2(sin(v_uv.x * 90.0), cos(v_uv.y * 90.0)) * 0.32 + vec2(0.12, -0.28);
            vec3 ridgeDrop = vec3(rNorm * ridgeStr, ridgeStr * 0.60);
            vec3 mergedRidge = mergeDrops(vec3(dropN2, dropH), ridgeDrop);
            dropN2 = mergedRidge.xy;
            dropH = mergedRidge.z;
        }
    }

    vec3 T_up = upEye - N * dot(upEye, N);
    float upLen = length(T_up);
    T_up = (upLen > 0.001) ? (T_up / upLen) : vec3(0.0, 1.0, 0.0);
    vec3 T_right = normalize(cross(T_up, N)) * ((is_exterior == 1) ? -1.0 : 1.0);
    vec3 bend = T_right * dropN2.x + T_up * dropN2.y;
    vec3 N_wet = normalize(N + bend * 0.72);

    float ndotv = clamp(dot(N, V), 1e-3, 1.0);
    float drop = clamp(dropH * 1.25, 0.0, 1.0);
    float slope = clamp(length(dropN2), 0.0, 1.0);

    // What the pane mirrors. The cabin side faces the dark cabin.
    vec3 car_view = transpose(fs_in.car_to_view) * -V;
    vec3 car_n = transpose(fs_in.car_to_view) * N_wet;
    vec3 towards = normalize(reflect(car_view, car_n));
    float seen = car_visibility(fs_in.car_pos, towards);
    vec3 mirror = eval_lights_transparent(vec3(1.0), 1.0, mix(0.08, 0.10, drop), seen, vec3(0.0),
                                          fs_in.view_vector, N_wet, V, fs_in.ap_color,
                                          fg_ViewMatrixInverse[FG_VIEW_ID]);
    mirror += apply_exposure(ground_mirror(towards, 0.02, seen));
    float reflectance = pane_reflectance(clamp(mix(ndotv, abs(dot(N_wet, V)), drop), 0.02, 1.0));
    float transmittance = (1.0 - reflectance) * (1.0 - tint_alpha);
    vec3 color = mirror * reflectance;
    float alpha = 1.0 - transmittance;

    // A sheet of water smears the view
    float sheet = smoothstep(0.24, 0.80, localWet) * (1.0 - 0.85 * clearChannel);
    if (sheet > 0.003) {
        float veil = sheet * (pane_type == 0 && is_exterior == 0 ? 0.30 : 0.45);
        vec3 through = surroundings(normalize(-V - (T_right * sheetN2.x + T_up * sheetN2.y) * 0.12), 2.6);
        color = mix(color, color * 0.4 + through * transmittance, veil);
        alpha += (1.0 - alpha) * veil;
    }

    // Each drop is a strong lens: the sky shows at its lower rim
    if (drop > 0.003 || filmSheen > 0.003) {
        // From the seats the drops are close and seen against the light
        bool inside = is_exterior == 0;
        vec3 through = surroundings(normalize(-V - bend * (inside ? 1.9 : 1.15)), 1.0)
            * mix(1.0, inside ? 0.25 : 0.45, smoothstep(0.50, 0.95, slope));
        float cover = clamp(drop * (inside ? 0.30 + 0.80 * slope : 0.10 + 0.85 * slope) + 0.12 * filmSheen, 0.0, 0.94);
        color = mix(color, color + through * 0.94, cover);
        alpha += (1.0 - alpha) * cover;
    }

    forward_pack(vec4(color, clamp(alpha, 0.0, 1.0)), fs_in.flogz);
    gl_FragDepth = logdepth_encode(fs_in.flogz);
}
