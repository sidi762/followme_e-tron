#version 120

// Follow Me e-tron Multi-Layer Rainy Glass & Real-Time Wiper Shader
// Target: FlightGear 2020.3 / 2024.1 (ALS & Compositor, OpenGL 2.1 / GLSL 120)

uniform int pane_type;        // 0:windshield, 1:side_l, 2:side_r, 3:rear_l(wiper), 4:rear_r, 5:sunroof
uniform int is_exterior;      // 0:cabin inward shell, 1:exterior outward shell
uniform float tint_alpha;     // Base dry glass opacity (0.06 clear .. 0.56 Limo privacy tint)
uniform float rear_pivot_x;   // 3.774257 (EV) or 5.293658 (Limo)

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

uniform float front_wiper_phase;
uniform float front_wiper_rate;
uniform float front_wiper_gap;
uniform float front_wiper_pos;

uniform float rear_wiper_phase;
uniform float rear_wiper_rate;
uniform float rear_wiper_gap;
uniform float rear_wiper_pos;
uniform float daylight;

varying vec2 v_uv;
varying vec3 v_posFG;
varying vec3 v_eyePos;
varying vec3 v_eyeNormal;
varying vec3 v_worldUpEye;
varying vec3 v_sunDirEye;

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

// Analytic closed-form elapsed time (seconds) since the wiper blade last crossed u_theta in [0, 1]
float timeSinceWipe(float uTheta, vec4 wState)
{
    float phase = wState.x;
    float rate = max(wState.y, 0.10);
    float gap = wState.z;
    float c = clamp(1.0 - 2.0 * clamp(uTheta, 0.0, 1.0), -1.0, 1.0);
    float phiU = acos(c) / TWO_PI; // in [0.0, 0.5]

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

// Evaluate one front wiper arm in 3D FG model coordinates (matching the full
// offset-chord 3D rubber blade from inner tip rMin to outer tip rMax):
// returns vec4(dt_since_wipe, blade_flash_sheen, arc_ridge_bead, raw_dt)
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
    vec4 wState
)
{
    vec3 d = posFG - center;
    vec3 dPerp = d - axisUnit * dot(d, axisUnit);
    float r = length(dPerp);
    float ang = atan(dot(dPerp, e1), dot(dPerp, e0));

    // Exact dog-leg angle of straight rubber blade offset by chordOffset from pivot shaft
    float rClamped = clamp(r, rMin, rMax);
    float bladeOffset = asin(clamp(chordOffset / max(rClamped, 0.12), -0.95, 0.95))
                      - asin(clamp(chordOffset / rMax, -0.95, 0.95));
    float uTheta = (ang - bladeOffset) / maxAngleRad;

    float rMask = smoothstep(rMin - 0.004, rMin + 0.004, r)
                * (1.0 - smoothstep(rMax - 0.004, rMax + 0.003, r));
    float aMask = smoothstep(-0.018, 0.003, uTheta)
                * (1.0 - smoothstep(0.997, 1.015, uTheta));
    float sector = rMask * aMask;

    float rawDt = timeSinceWipe(uTheta, wState);
    float dt = mix(999.0, rawDt, sector);

    float activeSweep = (wState.x >= 0.0) ? 1.0 : 0.0;
    float groove = 0.60 + 0.40 * sin(r * 920.0 + uTheta * 18.0);
    float sheen = sector * activeSweep * (1.0 - smoothstep(0.0, 0.06, rawDt)) * groove;

    // Pushed water-ridge bead line along outer arc tip & turnaround stop line
    float recent = 1.0 - smoothstep(4.0, 16.0, rawDt);
    float outerSweepRamp = smoothstep(0.02, 0.09, uTheta);
    float outerBand = exp(-pow((r - rMax) / 0.0032, 2.0)) * aMask * outerSweepRamp;
    float stopBand = exp(-pow((uTheta - 1.004) / 0.010, 2.0)) * rMask;
    float hb = hash21(floor(vec2(r * 260.0, ang * 115.0)));
    float beadMod = step(0.48, hb) * (0.45 + 0.55 * hb);
    float ridge = clamp(outerBand + stopBand, 0.0, 1.0) * recent * beadMod;

    return vec4(dt, sheen, ridge, rawDt);
}

// Evaluate rear barn-door wiper (with dog-leg offset blade geometry)
vec3 evalRearArm(vec3 posFG, float pivotX, vec4 wState)
{
    vec3 center = vec3(pivotX, -0.077783, 0.985567);
    vec3 axisUnit = vec3(0.99012, -0.03941, 0.13455);
    vec3 e0 = vec3(-0.13008, 0.09982, 0.98647);
    vec3 e1 = vec3(-0.05230, -0.99423, 0.09370);

    vec3 d = posFG - center;
    vec3 dPerp = d - axisUnit * dot(d, axisUnit);
    float r = length(dPerp);
    float angDeg = degrees(atan(dot(dPerp, e1), dot(dPerp, e0)));

    float rMin = 0.150;
    float rMax = 0.464;
    float tInner = clamp((0.463 - r) / (0.463 - 0.154), 0.0, 1.0);
    float dogLegDeg = -42.4 * pow(tInner, 2.42);

    // Motor sweeps 77 deg (parked, u=0) -> 7 deg (turnaround, u=1)
    float uTheta = (77.0 + dogLegDeg - angDeg) / 70.0;

    float rMask = smoothstep(rMin - 0.004, rMin + 0.005, r)
                * (1.0 - smoothstep(rMax - 0.004, rMax + 0.003, r));
    float aMask = smoothstep(-0.018, 0.004, uTheta)
                * (1.0 - smoothstep(0.996, 1.016, uTheta));
    float sector = rMask * aMask;

    float rawDt = timeSinceWipe(uTheta, wState);
    float dt = mix(999.0, rawDt, sector);

    float activeSweep = (wState.x >= 0.0) ? 1.0 : 0.0;
    float groove = 0.60 + 0.40 * sin(r * 860.0 + uTheta * 15.0);
    float sheen = sector * activeSweep * (1.0 - smoothstep(0.0, 0.06, rawDt)) * groove;

    float recent = 1.0 - smoothstep(5.0, 18.0, rawDt);
    float outerBand = exp(-pow((r - rMax) / 0.0034, 2.0)) * aMask * smoothstep(0.02, 0.09, uTheta);
    float stopBand = exp(-pow((uTheta - 1.005) / 0.012, 2.0)) * rMask;
    float hb = hash21(floor(vec2(r * 240.0, angDeg * 2.1)));
    float beadMod = step(0.48, hb) * (0.45 + 0.55 * hb);
    float ridge = clamp(outerBand + stopBand, 0.0, 1.0) * recent * beadMod;

    return vec3(dt, sheen, ridge);
}

// Unified spherical-cap water meniscus optical profile (~64 deg contact angle)
// shared identically across all droplet sizes (0.9 mm pinned beads to 5.4 mm
// running drops and their wake daughter beads) so every drop has the exact same
// crisp contact rim, refractive interior, and specular glint.
vec3 evalWaterMeniscus(
    vec2 pLocal,
    float rBase,
    vec2 shapeHarmonic,
    vec2 axAcross,
    vec2 axAlong,
    float scale,
    float uvFootprint
)
{
    if (rBase <= 0.0005) return vec3(0.0);

    float rawLen = length(pLocal);
    vec2 dir = (rawLen > 0.0001) ? (pLocal / rawLen) : vec2(1.0, 0.0);
    // Double-angle harmonic perturbation gives a natural non-circular wetting contour
    float c2 = dir.x * dir.x - dir.y * dir.y;
    float s2 = 2.0 * dir.x * dir.y;
    float contour = 1.0 + 0.075 * (c2 * shapeHarmonic.x + s2 * shapeHarmonic.y);

    float rEff = rBase * contour;
    float u = rawLen / max(rEff, 0.0001);
    float pxW = clamp((uvFootprint * scale) / max(rEff, 0.025), 0.07, 0.42);
    float aa = 1.0 - smoothstep(1.0 - pxW, 1.0 + pxW * 0.55, u);
    if (aa <= 0.001) return vec3(0.0);

    float sinContact = 0.90;
    float cosContact = 0.4359;
    float uClamped = min(u, 1.0);
    float zCap = sqrt(max(1.0 - uClamped * uClamped * sinContact * sinContact, 0.19));
    float dome = (zCap - cosContact) / (1.0 - cosContact);

    vec2 nLocal = (pLocal / max(rEff, 0.0001)) * sinContact;
    vec2 n2d = (axAcross * nLocal.x + axAlong * nLocal.y) * aa;
    float mask = aa * clamp(0.30 + 0.70 * dome, 0.0, 1.0);
    return vec3(n2d, mask);
}

// Smooth liquid coalescence union of two droplet layers at identical optical weight
vec3 mergeDrops(vec3 a, vec3 b)
{
    float wB = smoothstep(a.z - 0.10, a.z + 0.10, b.z) * step(0.001, b.z);
    return vec3(mix(a.xy, b.xy, wB), max(a.z, b.z));
}

// Sessile droplets pinned to the glass surface (never scrolled as a rigid sheet).
// Larger beads lean subtly under gravity/airflow hysteresis and quiver in boundary-layer wind.
vec3 pinnedBeadLayer(
    vec2 uvGlass,
    float scale,
    float coverage,
    float timeSec,
    float uvFootprint,
    vec2 shearDir,
    float shearLean,
    float windQuiver,
    float seed,
    float epoch
)
{
    if (coverage <= 0.025) return vec3(0.0);

    vec2 p = uvGlass * scale + vec2(seed * 13.7, seed * 29.1);
    vec2 id = floor(p);
    vec2 gv = fract(p) - 0.5;

    vec2 r0 = hash22(id + vec2(seed * 0.37, seed * 0.71));
    float lifeT = timeSec * (0.024 + 0.036 * r0.y) + r0.x * 7.13;
    float cycle = floor(lifeT);
    float life = fract(lifeT);
    vec2 key = id + vec2(cycle * 17.31 + epoch * 5.77, cycle * 3.91 - epoch * 11.13);

    vec2 rnd = hash22(key);
    float thresh = 0.030 + rnd.x * 0.88;
    float appear = smoothstep(thresh, thresh + 0.13, coverage);
    if (appear <= 0.001) return vec3(0.0);

    float popIn = smoothstep(0.0, 0.05, life) * (1.0 - smoothstep(0.93, 1.0, life));

    vec2 perpS = vec2(-shearDir.y, shearDir.x);
    float trem = sin(timeSec * (11.0 + 8.0 * r0.x) + r0.y * 6.283);
    vec2 quiver = perpS * (0.020 * windQuiver * trem) + shearDir * (0.012 * windQuiver * cos(timeSec * 9.0 + r0.x * 5.1));

    vec2 jitter = (hash22(key + vec2(4.7, 9.2)) - 0.5) * 0.46 + quiver;
    vec2 delta = gv - jitter;

    // Contact-angle hysteresis: advancing edge along shearDir is slightly steeper, trailing edge slightly stretched
    float dAlong = dot(delta, shearDir);
    float dAcross = dot(delta, perpS);
    float asym = (dAlong < 0.0) ? (1.0 + 0.24 * shearLean) : (1.0 - 0.08 * shearLean);
    vec2 pLocal = vec2(dAcross, dAlong / asym);

    float radius = (0.105 + 0.085 * rnd.y) * sqrt(appear) * popIn;
    vec2 harm = normalize(hash22(key + vec2(11.3, 2.9)) - 0.5 + vec2(0.001));
    return evalWaterMeniscus(pLocal, radius, harm, perpS, shearDir, scale, uvFootprint);
}

// Mobile raindrops moving along pane streamlines (`q.x` across lanes, `q.y` along lanes)
// at independent per-lane velocities, carving clean wake paths through pinned beads
// and shedding static Rayleigh-Plateau daughter beads behind their tails.
vec4 mobileDropLayer(
    vec2 q,
    vec2 axAcross,
    vec2 axAlong,
    float flowAlong,
    float velAlong,
    float airSpeed,
    float scale,
    float activity,
    float uvFootprint,
    float epoch,
    float seed
)
{
    if (activity <= 0.01) return vec4(0.0);

    float lx = q.x * scale + seed * 7.3;
    float lane = floor(lx);
    float lf = fract(lx) - 0.5;
    vec2 lr = hash22(vec2(lane, seed * 3.1 + 0.37));

    float windBoost = smoothstep(4.5, 23.0, airSpeed);
    float runFrac = activity * clamp(0.16 + 0.62 * abs(velAlong) + 0.34 * windBoost, 0.0, 0.86);
    float laneOn = smoothstep(1.0 - runFrac, 1.0 - runFrac + 0.10, lr.x);
    if (laneOn <= 0.001) return vec4(0.0);

    // Independent per-lane speed + stick-slip gait when parked/slow -> smooth streaming at speed
    float speedMul = 0.55 + 1.15 * lr.y;
    float stepLen = 1.45 / scale;
    float sg = flowAlong * speedMul / stepLen + lr.x * 13.7;
    float stickSlip = (floor(sg) + smoothstep(0.42, 1.0, fract(sg))) * stepLen;
    float smoothRun = sg * stepLen;
    float travel = mix(stickSlip, smoothRun, smoothstep(5.5, 16.5, airSpeed));

    float cellAspect = 4.2;
    float cellLen = cellAspect / scale;
    float ay = (q.y - travel) / cellLen + lr.y * 3.7;
    float cell = floor(ay);
    vec2 cr = hash22(vec2(lane * 1.37 + cell * 0.71 + seed, cell * 1.13 + epoch * 3.3));
    if (cr.x < 0.30) return vec4(0.0);

    float y = (fract(ay) - 0.5) * cellAspect - (cr.y - 0.5) * 1.15;
    float wig = 0.11 * sin(q.y * scale * 0.62 + lr.x * 20.0) + (cr.x - 0.65) * 0.22;
    float x = lf - wig;

    // Continuous shear sign avoids 180-deg flip at the ~52 km/h windshield hover point
    float sgn = clamp(velAlong * 7.5, -1.0, 1.0);
    float fore = y * sgn;
    float stretch = 1.0 + (0.28 + 0.34 * windBoost) * abs(sgn);
    float yHead = y / mix(1.0, stretch, smoothstep(0.06, -0.26, fore));

    float R = (0.112 + 0.058 * cr.y) * (0.78 + 0.22 * laneOn);
    vec2 harm = normalize(cr - 0.5 + vec2(0.001));
    vec3 headDrop = evalWaterMeniscus(vec2(x, yHead), R, harm, axAcross, axAlong, scale, uvFootprint);

    // Cleared wake path & static pinched-off daughter beads behind the moving drop
    float behind = -fore;
    float motionMag = smoothstep(0.04, 0.25, abs(velAlong) + 0.15 * windBoost);
    float trailLen = (1.55 + 0.95 * windBoost) * motionMag;
    float inTrail = smoothstep(trailLen, R * 0.95, behind)
                  * smoothstep(R * 0.75, R * 1.15, behind)
                  * motionMag;
    float wakeBand = 1.0 - smoothstep(R * 0.45, R * 0.98, abs(x));
    float clearWake = clamp(inTrail * wakeBand + headDrop.z, 0.0, 1.0) * laneOn;

    // Static Rayleigh-Plateau daughter beads left pinned on glass inside the freshly cleared wake
    vec3 wakeBead = vec3(0.0);
    if (inTrail > 0.04 && abs(x) < R * 1.05) {
        float slotCoord = q.y * scale * 1.15 + lane * 3.17 + seed * 1.9;
        float bSlot = floor(slotCoord);
        vec2 br = hash22(vec2(bSlot, lane * 1.91 + epoch * 2.7));
        if (br.x > 0.46) {
            float by = (fract(slotCoord) - 0.5) / 1.15;
            float bx = x - (br.y - 0.5) * R * 0.42;
            float rBead = R * (0.32 + 0.22 * br.y) * sqrt(inTrail);
            vec2 bHarm = normalize(br - 0.5 + vec2(0.001));
            wakeBead = evalWaterMeniscus(vec2(bx, by), rBead, bHarm, axAcross, axAlong, scale, uvFootprint);
        }
    }

    vec3 combined = mergeDrops(wakeBead, headDrop) * laneOn;
    return vec4(combined, clearWake);
}

// High-speed thin aerodynamic rivulet threads along windshield & side-window streamlines
vec3 highSpeedRivulets(vec2 uv, float airFwd, float flowPrimary, int pType, float activeWet, float uvFootprint)
{
    float fastMask = smoothstep(13.0, 27.0, abs(airFwd)) * activeWet;
    if (fastMask <= 0.005) return vec3(0.0);

    float sAcross = uv.x;
    float sAlong = uv.y - flowPrimary * 1.30;
    vec2 acrossDir = vec2(1.0, 0.0);

    if (pType == 0) {
        float splay = 1.0 + 0.24 * clamp(uv.y, 0.0, 0.80);
        sAcross = uv.x / splay;
        sAlong = uv.y - flowPrimary * 1.28;
        acrossDir = normalize(vec2(1.0, -0.22 * uv.x));
    } else if (pType == 1 || pType == 2) {
        sAcross = uv.y + 0.27 * uv.x;
        sAlong = uv.x - flowPrimary * 1.22;
        acrossDir = normalize(vec2(0.27, 1.0));
    } else {
        return vec3(0.0);
    }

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
    float dome = sqrt(max(1.0 - min(u, 1.0) * min(u, 1.0) * 0.80, 0.15));
    return vec3(acrossDir * (nx * aa), aa * dome * 0.85);
}

void main()
{
    // Uniform-control-flow screen pixel footprint in metric UV units (meters/pixel)
    float uvFootprint = max(fwidth(v_uv.x), fwidth(v_uv.y));

    vec3 N = normalize(v_eyeNormal);
    if (!gl_FrontFacing) N = -N;
    vec3 V = normalize(-v_eyePos);
    vec3 upEye = normalize(v_worldUpEye);

    vec3 L = v_sunDirEye;
    if (length(gl_LightSource[0].position.xyz) > 0.001) {
        L = normalize(gl_LightSource[0].position.xyz);
    }

    vec2 ws_vel = vec2(ws_vel_u, ws_vel_v);
    vec2 ws_flow = vec2(ws_flow_u, ws_flow_v);
    vec2 side_vel = vec2(side_vel_u, side_vel_v);
    vec2 side_flow = vec2(side_flow_u, side_flow_v);
    vec2 rear_vel = vec2(rear_vel_u, rear_vel_v);
    vec2 rear_flow = vec2(rear_flow_u, rear_flow_v);
    vec2 roof_vel = vec2(roof_vel_u, roof_vel_v);
    vec2 roof_flow = vec2(roof_flow_u, roof_flow_v);

    vec4 front_wiper = vec4(front_wiper_phase, front_wiper_rate, front_wiper_gap, front_wiper_pos);
    vec4 rear_wiper = vec4(rear_wiper_phase, rear_wiper_rate, rear_wiper_gap, rear_wiper_pos);

    float airSpeed = length(vec2(air_fwd_mps, air_lat_mps));

    // Select pane-specific flow vectors & rain catch factor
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

    // Wiper clearing evaluation (full 48 cm front dual-arm on pane 0, rear single-arm on pane 3)
    float dtWipe = 999.0;
    float bladeSheen = 0.0;
    float arcRidge = 0.0;

    if (pane_type == 0) {
        vec4 w1 = evalFrontArm(
            v_posFG,
            vec3(0.890, 0.021, 1.002),
            vec3(0.7071068, 0.0, -0.7071068),
            vec3(0.15291, 0.97634, 0.15291),
            vec3(0.69038, -0.21625, 0.69038),
            0.166, 0.631, 0.0965, 1.81514, front_wiper
        );
        vec4 w2 = evalFrontArm(
            v_posFG,
            vec3(0.947, -0.527, 0.997),
            vec3(0.6097108, 0.0, -0.7926240),
            vec3(0.07019, 0.99607, 0.05399),
            vec3(0.78951, -0.08855, 0.60732),
            0.201, 0.667, 0.0865, 1.53589, front_wiper
        );
        dtWipe = min(w1.x, w2.x);
        bladeSheen = max(w1.y, w2.y);

        // Symmetric mutual clearing of overlapping front wiper water ridges:
        // 1) Right wiper (w1) ridge survives only while w1 deposited it more recently than left wiper (w2) wiped it.
        // 2) Left wiper (w2) outer-arc ridge inside w1's sector is wiped clean whenever w1 sweeps over it (w1.x < w2.w),
        //    and only forms where water actually accumulated for >0.28 s since w1's last wipe (so w2 does not leave
        //    a ghost water line on freshly dried glass 0.15 s after w1 wiped it on the downstroke). Outside w1's
        //    sector (w1.x == 999), w2RidgeKeep == 1.0 so w2's upper unwiped boundary keeps its full water line.
        float w1RidgeKeep = smoothstep(0.0, 0.025, w2.x - w1.w);
        float w2RidgeKeep = smoothstep(0.0, 0.025, w1.x - w2.w)
                          * smoothstep(0.28, 1.45, w1.x - w2.w);
        arcRidge = max(w1.z * w1RidgeKeep, w2.z * w2RidgeKeep);
    } else if (pane_type == 3) {
        vec3 wr = evalRearArm(v_posFG, rear_pivot_x, rear_wiper);
        dtWipe = wr.x;
        bladeSheen = wr.y;
        arcRidge = wr.z;
    }

    float incomingFlux = rain_rate * paneCatch
                       + ((pane_type == 3 || pane_type == 4) ? (rear_spray * 0.65) : 0.0);
    float localWet = wetness * clamp(0.75 + 0.25 * paneCatch, 0.5, 1.25);
    if (dtWipe < 900.0) {
        float recovered = 1.0 - exp(-0.28 * incomingFlux * max(dtWipe, 0.0));
        localWet = min(localWet, recovered);
    }
    localWet = clamp(localWet, 0.0, 1.0);

    // Coarse epoch bucket changes between sweeps without slicing an active stroke
    float wipeEpoch = (dtWipe < 900.0) ? floor((sim_time - dtWipe) * 1.1) : 0.0;

    vec2 dropN2 = vec2(0.0);
    float dropH = 0.0;
    float filmSheen = 0.35 * bladeSheen * clamp(wetness * 1.4, 0.0, 1.0);

    if (localWet > 0.003 || arcRidge > 0.003) {
        float windMobilize = smoothstep(4.0, 22.0, airSpeed);
        float windQuiver = smoothstep(3.5, 18.0, airSpeed);
        vec2 shearDir = (length(velUV) > 0.01) ? normalize(velUV) : vec2(0.0, -1.0);
        float shearLean = clamp(length(velUV) * 1.2 + 0.45 * windMobilize, 0.12, 1.0);

        // Medium (2.2-3.5 mm) & large (3.7-5.5 mm) mobile drops require realistic moisture
        // buildup before depinning, and mobilize progressively faster as airspeed increases
        float coalesceMed = smoothstep(0.10, 0.42, localWet);
        float coalesceBig = smoothstep(0.18, 0.58, localWet);
        float driveForce = 0.38 + 0.62 * max(rain_rate, rear_spray * 0.5);
        float actMed = clamp(coalesceMed * (driveForce * 0.65 + 0.65 * windMobilize), 0.0, 1.0);
        float actBig = clamp(coalesceBig * (driveForce + 0.35 * windMobilize), 0.0, 1.0);

        vec4 mobBig = vec4(0.0);
        vec4 mobMed = vec4(0.0);

        if (pane_type == 1 || pane_type == 2) {
            // Side windows: vertical gravity lanes when parked/slow -> rearward-downward (-15 deg) wind lanes when driving
            float wWind = smoothstep(3.5, 9.5, abs(air_fwd_mps));
            float wGrav = 1.0 - smoothstep(4.5, 10.5, abs(air_fwd_mps));

            if (wGrav > 0.01) {
                vec4 gBig = mobileDropLayer(v_uv, vec2(1.0, 0.0), vec2(0.0, 1.0), flowUV.y, velUV.y, airSpeed, 62.0, actBig * wGrav, uvFootprint, wipeEpoch, 1.3);
                vec4 gMed = mobileDropLayer(v_uv, vec2(1.0, 0.0), vec2(0.0, 1.0), flowUV.y, velUV.y, airSpeed, 96.0, actMed * wGrav, uvFootprint, wipeEpoch, 4.7);
                mobBig = gBig;
                mobMed = gMed;
            }
            if (wWind > 0.01) {
                vec2 qDiag = vec2(v_uv.y + 0.27 * v_uv.x, v_uv.x);
                vec2 axAlongD = normalize(vec2(1.0, -0.27));
                vec2 axAcrossD = vec2(-axAlongD.y, axAlongD.x);
                vec4 dBig = mobileDropLayer(qDiag, axAcrossD, axAlongD, flowUV.x, velUV.x, airSpeed, 62.0, actBig * wWind, uvFootprint, wipeEpoch, 7.9);
                vec4 dMed = mobileDropLayer(qDiag, axAcrossD, axAlongD, flowUV.x, velUV.x, airSpeed, 96.0, actMed * wWind, uvFootprint, wipeEpoch, 11.3);
                mobBig = vec4(mergeDrops(mobBig.xyz, dBig.xyz), max(mobBig.w, dBig.w));
                mobMed = vec4(mergeDrops(mobMed.xyz, dMed.xyz), max(mobMed.w, dMed.w));
            }
        } else {
            // Windshield (slight A-pillar fan), rear windows, and sunroof: coherent longitudinal streamlines
            vec2 qStream = v_uv;
            vec2 axAlongS = vec2(0.0, 1.0);
            vec2 axAcrossS = vec2(1.0, 0.0);
            if (pane_type == 0) {
                float fan = 1.0 + 0.22 * clamp(v_uv.y, 0.0, 0.80);
                qStream = vec2(v_uv.x / fan, v_uv.y);
                axAlongS = normalize(vec2(0.20 * v_uv.x, 1.0));
                axAcrossS = vec2(axAlongS.y, -axAlongS.x);
            }
            mobBig = mobileDropLayer(qStream, axAcrossS, axAlongS, flowUV.y, velUV.y, airSpeed, 62.0, actBig, uvFootprint, wipeEpoch, 1.3);
            mobMed = mobileDropLayer(qStream, axAcrossS, axAlongS, flowUV.y, velUV.y, airSpeed, 96.0, actMed, uvFootprint, wipeEpoch, 4.7);
        }

        float clearWake = clamp(mobBig.w + mobMed.w * 0.85, 0.0, 1.0);

        // Continuous pinned droplet spectrum anchored to glass (0.9-1.6 mm fine + 1.8-3.0 mm medium beads).
        // Medium pinned beads depin and convert into mobile lane drops as airspeed rises.
        float basePinned = localWet * (1.0 - 0.90 * clearWake);
        float covPinnedMed = basePinned * (1.0 - 0.76 * windMobilize);
        float covPinnedFine = basePinned * 0.90 * (1.0 - 0.35 * windMobilize);

        vec3 pinMed = pinnedBeadLayer(v_uv, 112.0, covPinnedMed, sim_time, uvFootprint, shearDir, shearLean, windQuiver, 2.1, wipeEpoch);
        vec3 pinFine = pinnedBeadLayer(v_uv, 215.0, covPinnedFine, sim_time, uvFootprint, shearDir, shearLean * 0.35, windQuiver * 0.45, 8.4, wipeEpoch);

        vec3 drops = mergeDrops(pinFine, pinMed);
        drops = mergeDrops(drops, mobMed.xyz);
        drops = mergeDrops(drops, mobBig.xyz);

        if ((pane_type == 3 || pane_type == 4) && rear_spray > 0.02) {
            float sprayCov = min(localWet, rear_spray) * (1.0 - 0.80 * clearWake);
            vec3 sprayBeads = pinnedBeadLayer(v_uv, 280.0, sprayCov, sim_time * 1.8, uvFootprint, shearDir, 0.15, windQuiver * 0.4, 15.2, wipeEpoch);
            drops = mergeDrops(drops, sprayBeads);
        }

        float primaryFlow = (pane_type == 1 || pane_type == 2) ? flowUV.x : flowUV.y;
        vec3 riv = highSpeedRivulets(v_uv, air_fwd_mps, primaryFlow, pane_type, actMed, uvFootprint);
        drops = mergeDrops(drops, riv);

        dropN2 = drops.xy;
        dropH = drops.z;

        if (arcRidge > 0.003) {
            float ridgeStr = clamp(arcRidge * clamp(wetness * 1.35, 0.0, 1.0), 0.0, 1.0);
            vec2 rNorm = vec2(sin(v_uv.x * 380.0), cos(v_uv.y * 380.0)) * 0.55 + vec2(0.18, -0.42);
            vec3 ridgeDrop = vec3(rNorm * ridgeStr, ridgeStr * 0.72);
            vec3 mergedRidge = mergeDrops(vec3(dropN2, dropH), ridgeDrop);
            dropN2 = mergedRidge.xy;
            dropH = mergedRidge.z;
        }
    }

    vec3 T_up = upEye - N * dot(upEye, N);
    float upLen = length(T_up);
    T_up = (upLen > 0.001) ? (T_up / upLen) : vec3(0.0, 1.0, 0.0);
    vec3 T_right = normalize(cross(T_up, N)) * ((is_exterior == 1) ? -1.0 : 1.0);

    vec3 N_drop = normalize(N + T_right * (dropN2.x * 0.68) + T_up * (dropN2.y * 0.68));

    float ndotv = clamp(dot(N, V), 0.0, 1.0);
    float fresnel = 0.04 + 0.96 * pow(1.0 - ndotv, 4.2);
    if (is_exterior == 0) {
        fresnel *= 0.38;
    }

    vec3 sceneAmb = clamp(gl_LightSource[0].ambient.rgb + gl_LightSource[0].diffuse.rgb * 0.55, vec3(0.04), vec3(1.15));
    float lum = max(dot(sceneAmb, vec3(0.299, 0.587, 0.114)), daylight * 0.85);
    vec3 skyTint = mix(vec3(0.05, 0.07, 0.11), vec3(0.62, 0.76, 0.92), clamp(lum, 0.0, 1.0));
    vec3 groundTint = mix(vec3(0.015, 0.018, 0.025), vec3(0.16, 0.18, 0.20), clamp(lum, 0.0, 1.0));
    vec3 sunColor = max(gl_LightSource[0].diffuse.rgb, vec3(daylight * 0.95, daylight * 0.90, daylight * 0.82));

    vec3 reflDir = reflect(-V, N);
    float reflUp = clamp(dot(reflDir, upEye) * 0.5 + 0.5, 0.0, 1.0);
    vec3 envGlass = mix(groundTint, skyTint, smoothstep(0.32, 0.78, reflUp));

    vec3 baseTint = (tint_alpha > 0.30) ? vec3(0.03, 0.035, 0.04) : vec3(0.10, 0.17, 0.18);
    vec3 glassColor = mix(baseTint, envGlass, clamp(fresnel * 1.4, 0.0, 0.88));
    float baseAlpha = clamp(tint_alpha + fresnel * (is_exterior == 1 ? 0.52 : 0.14), 0.04, 0.90);

    float dropMask = clamp(dropH * 1.15, 0.0, 1.0);
    if (dropMask > 0.002 || filmSheen > 0.002) {
        vec3 refrDir = refract(-V, N_drop, 0.75);
        float refrUp = clamp(dot(refrDir, upEye) * 0.5 + 0.5 - dropN2.y * 0.45, 0.0, 1.0);
        vec3 dropRefrColor = mix(groundTint * 0.52, skyTint * 1.24, smoothstep(0.20, 0.76, refrUp));

        vec3 H = normalize(L + V);
        float specDrop = pow(max(dot(N_drop, H), 0.0), 112.0) * (0.40 + 1.90 * dropMask);
        float rimStrength = clamp(length(dropN2), 0.0, 1.0);
        float rimFresnel = pow(1.0 - clamp(dot(N_drop, V), 0.0, 1.0), 3.0);

        float forwardSun = pow(max(dot(-V, L), 0.0), 5.0);
        vec3 mieGlow = sunColor * forwardSun * (0.38 * dropMask + 0.26 * filmSheen);

        vec3 liquidColor = dropRefrColor
                         + skyTint * (0.28 * rimFresnel)
                         + sunColor * specDrop
                         + mieGlow
                         + mix(skyTint, sunColor, 0.4) * (filmSheen * (0.14 + 0.20 * forwardSun));

        // Crystal-clear droplet interior (low alpha where rimStrength ~ 0) with crisp refractive contact rim
        float liquidAlpha = clamp(
            dropMask * (0.12 + 0.52 * rimStrength) + specDrop * 0.55 + filmSheen * 0.11,
            0.0,
            0.88
        );

        glassColor = mix(glassColor, liquidColor, clamp(liquidAlpha / max(baseAlpha + liquidAlpha, 0.01), 0.0, 0.94));
        baseAlpha = clamp(baseAlpha + liquidAlpha * (1.0 - baseAlpha * 0.65), 0.04, 0.94);
    }

    gl_FragColor = vec4(glassColor, baseAlpha);
}
