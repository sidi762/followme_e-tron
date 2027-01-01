# Tyre and driveline model (prototype)

An experimental variant of the Follow Me EV, `followme_e-tron-tyre`, whose wheels have their own
speed. They can spin and lock, grip is shared between cornering, braking and accelerating, and the
motor drives the car through the tyres instead of pushing the body.

It is a test bed for a tyre simulation that should later carry over to faster cars. It is plain
JSBSim XML: no C++ changes, and stock FlightGear loads it.

## Trying it

Start FlightGear with `--aircraft=followme_e-tron-tyre`, or pick "Follow Me e-tron (tyre model
prototype)" among the variants of the Follow Me EV in the launcher. Everything except the flight
model is the standard EV.

The scalar tuning parameters can be changed while driving, in the property browser under
`/fdm/jsbsim/tyre/par` and `/fdm/jsbsim/driveline/par`. For example
`driveline/par/front_torque_share` = 0 makes the car rear wheel drive.

## What differs from the standard FDM

| | Standard FDM | Tyre model |
|---|---|---|
| Drive | four equal body forces, whatever the grip | motor torque on the wheels, limited by the tyres |
| Drive update | by a Nasal timer: 10 Hz, or once per frame below 10 fps | every FDM frame (120 Hz) |
| Wheel speed | not a state: wheels cannot spin or lock | one state per wheel |
| Braking | pedal times 1.7 g on a dry road; wheels never lock | brake torque per wheel; ABS keeps the wheels from locking |
| Traction control | none needed: wheels cannot spin | motor torque and wheel brakes keep the driven wheels near their peak slip |
| Stability control | none | yaw rate and sideslip held with single wheel brakes and the motor torque; passes FMVSS 126 |
| Cornering grip | fixed 1.0 g cap, same at any load | peaks, then falls; less per kg on a loaded tyre |
| Combined | braking and cornering limits are independent | one friction ellipse per tyre |
| Surface | affects braking and cornering, not acceleration | affects everything |
| Mass | 1575 kg, 67% on the front wheels, yaw inertia 16,200 kg·m² | 1575 kg from components plus a 60 kg driver: 52% front, yaw inertia 1,830 kg·m² |

`report.py` prints current numbers for both. On flat dry ground at 120 Hz the standard FDM
reaches 100 km/h in 3.8 s and the tyre model in 3.6 s (4.3 s without traction control). The nominal
100 km/h stop takes about 23 m for the standard FDM. In JSBSim 1.3.3 the tyre model takes 39.9 m
at 80% pedal and 36.5 m at full pedal with ABS. Without ABS full pedal locks the front wheels and
takes 43.5 m. A split of 80% front and 90% rear keeps both axles rolling and takes 38.7 m.
The stop starts after settling at cruise, around 99.4 km/h. Switching straight from full power to
the brake in FlightGear also includes throttle sampling and motor torque rundown. For corners the
report shows the actual mean speed alongside the target, since the car can slow down in the turn.

The standard FDM is slower off the line because `engine.nas` works out each update's torque from
the previous update's rpm, which lags while the rpm climbs. That also makes its acceleration depend
on the frame rate: at about 4 fps it took 4 s to reach 89 km/h.

## Files

| File | |
|---|---|
| `followme_e-tron-tyre-set.xml` | the variant; includes the standard `-set.xml`, changes only `<aero>` |
| `followme_e-tron-tyre.xml` | **generated** FDM: the standard one with wheel friction off and tyre forces in `<external_reactions>` |
| `Systems/tyre-model.xml` | **generated** JSBSim system: the model itself |
| `dev/tyre-model/generate.py` | the equations and parameters, and the generator for the two files above |
| `dev/tyre-model/fit_reference.py` | reproduces the force-curve fits from the published test archive |
| `dev/tyre-model/mass.py` | mass, CG and inertia built up from components |
| `dev/tyre-model/fit_body_shell.py` | measures the body shell in the 3D model for `mass.py` |
| `dev/tyre-model/jsbexpr.py` | turns `a * max(b, c)` into JSBSim `<function>` XML |
| `dev/tyre-model/sim.py` | runs either FDM headless in JSBSim |
| `dev/tyre-model/test_tyre_model.py` | behaviour checks |
| `dev/tyre-model/report.py` | standard FDM against tyre model, as a table |
| `dev/tyre-model/manual_figures.py` | draws the figures of `Docs/ESC/tc-esc-engineering-manual.md` |
| `dev/tyre-model/manual_pdf.py` | prints that manual to PDF with a headless Chrome |
| `dev/tyre-model/fg/` | a scripted drive in a real, headless FlightGear |

To change the model, edit `generate.py` (or the standard FDM, which the wheel positions, mass and
strut constants are read from) and regenerate:

```bash
python3 dev/tyre-model/generate.py
```

## Tyre measurements

The dry force reference is KIT's anonymised **205/55 R17 91H summer tyre** on a 6.5-inch rim,
tested at 2.4 bar on dry AC11 asphalt. KIT publishes three vertical loads, repeated traction,
braking and cornering sweeps, and separate combined-slip tests. The fits use TYDEX W data
with nominal zero camber. The commercial model and performance class are undisclosed.
The original measurements are by Philipp Bühler and colleagues (2025), licensed CC BY-NC-SA 4.0.
[KIT dataset and licence](https://doi.org/10.35097/p0rr2jc5wmf0drf8)

| Load per tyre | Drive peak, μ at slip | Brake peak, μ at slip magnitude | Lateral peak, μ at slip angle |
|---|---|---|---|
| 1,250 N | 1.153 at 18.0% | 1.141 at 20.5% | 1.137 at 10.4° |
| 4,000 N | 1.094 at 14.5% | 1.094 at 14.0% | 1.015 at 9.6° |
| 6,000 N | 1.050 at 8.5% | 1.073 at 10.5% | 0.960 at 10.4° |

Each peak and its slip are the mean of the two repeat peaks. Each lateral sweep is centred
on its interpolated zero-force angle before folding left and right turns together. With
normalised slip `s = slip / peak_slip` (using the tangent for angles), the fitted pure force
magnitude is `Fz * μ * sin(C * atan(tan(π / (2*C)) * abs(s)))`. A least-squares fit
sets C independently for each direction and load. RMS errors in force divided by load range
from 0.016 to 0.038 on the fitting samples. JSBSim interpolates the parameters between test
loads and holds their endpoint values outside that range.

### Combined slip

The 12 KIT COMB sweeps supply 330 points from the braking side of each TDB and the driving
side of each TDA, including zero slip. Use the measured angles at nominal 1° and 5°. For each
load and direction, fit five coefficients jointly to the two force components divided by Fz.
With `k = abs(slip_ratio)` and `t = abs(tan(angle))`, multiply each pure force by its weight.

```
Gx = 1 / sqrt(1 + t² × (a² + g² / (1 + (57.296 t)²) + b² / (1 + (c k)²)))
Gy = 1 / sqrt(1 + (d k)²)
```

The g term models the initial reduction around one degree. Only Gx holds t at the last
observed angle for the load (6.06°, 5.56°, 5.18°). Both forces keep their signs. Scale them
together if their normalised vector would exceed the friction ellipse. The same samples replayed
in the generated JSBSim model give RMS errors of 0.0261 Fz longitudinally and 0.0318 Fz laterally.
This measures fit quality on the calibration set. Behaviour at larger combined angles is an estimate.

### Sliding

Beyond the peak the sweeps stop short of full lock, and the fitted curves would keep about 94% of
their peak grip there. A measured production tyre keeps far less. NHTSA's traction trailer ran a
Toyota Corolla tyre on dry asphalt at 40 km/h with a 1,035 lb load: 910 lb peak at 15% slip, 725 lb
at 82%, 680 lb fully locked, so 0.80 and 0.75 of the peak (DOT HS 809 747, 2005, figure 4.7). The
same tyre at 64 km/h slid at 0.67 of its peak on wet concrete and 0.45 on wet Jennite (table 4.14).
The blend starts at `slide_start` (1.5) times the distance to the peak-slip ellipse in the
current slip direction. That distance is `hypot(k,t) / hypot(k/k_peak,t/t_peak)` using the
unclamped t. In pure cornering the onset therefore depends only on the lateral peak.
At `hypot(k,t) = 1` the tread slides fully. The force then opposes the sliding velocity with
magnitude `slide_ratio × brake_peak_mu × grip_scale × surface × Fz`, independent of heading.

The mean reported kinematic rolling radius in the four 4,000 N longitudinal runs is
0.31205 m. The rolling resistance uses a separate measured reference, 8.7 kg/t for a
225/40 R18 Michelin Pilot Sport 4 S. In that tyre's dry ABS test, 100 to 5 km/h took
33.74 m. This is a whole-vehicle benchmark. The wheel-plus-reflected-motor inertia of
2.1 kg·m² remains a vehicle estimate. [Tyre Reviews test and conditions](https://www.tyrereviews.com/Tyre-Tests/best-performance-summer-tyres-for-2025.htm)

To audit the fit, unpack the KIT download and pass its inner ZIP to the script in a Python
environment with NumPy and SciPy. It checks the shipped coefficients against the data.

```bash
python3 dev/tyre-model/fit_reference.py "/path/to/Determination of tire properties - Data.zip" --verify-jsbsim
```

Omit `--verify-jsbsim` to check the fits without the JSBSim package. With the flag,
`sim.TyreRig` holds a settled chassis fixed and adjusts incoming wheel momentum to reach
each measured slip through the normal wheel solver.

## Mass and occupants

The standard FDM puts its 1575 kg 0.82 m behind the front axle, 67% on the front wheels, and gives
it moments of inertia several times those of a car this size. The variant keeps the 1575 kg but
builds the CG and inertia up from components in `mass.py`, each placed where the 3D model puts it:

- a 545 kg battery for the 90 kWh in `Nasal/electrical.nas`, under the floor between the arches
- one drive unit on the front axle (motor, inverter, reduction gear, centre differential), a
  propeller shaft and a rear differential, matching the single-motor driveline
- 40 kg unsprung per corner, the front and rear compartments, seats, instrument panel and trim
- the body shell, which takes the remaining 329 kg spread over the exterior mesh by area

| | Mass | Front axle share | CG height | Ixx / Iyy / Izz |
|---|---|---|---|---|
| Standard FDM | 1575 kg | 67% | about 0.37 m | 7,587 / 7,232 / 16,195 kg·m² |
| Tyre variant with the default driver | 1635 kg | 52% | about 0.46 m | 515 / 1,756 / 1,830 kg·m² |

The component masses are estimates for a car of this kind, not measurements. The battery sits
almost exactly at the CG, so the split hardly depends on them; its weight mostly moves the CG
height. `python3 dev/tyre-model/mass.py` prints the table. The products of inertia are small and
left out.

Two JSBSim point masses carry the occupants: the driver behind the steering wheel, and the
co-driver on the rear right seat, where `Models/followmeEV.xml` shows the co-driver model. Their
weights are FlightGear properties outside the FDM, so they survive a reposition:
`/systems/occupants/driver-kg` (60 kg, or 50/60/75/90 kg under Vehicle Settings) and
`/systems/occupants/codriver-kg` (60 kg), which counts while "Enable co-driver model" is ticked.
The FDM applies them on every frame, and the tyre model takes the wheel positions from the live CG.

The rear brakes follow the CG. `rear_brake_nm()` in `generate.py` sizes them so that, on equal grip,
the front axle reaches its limit first at any deceleration up to 1.15 g. With the CG near the
middle that is 836 N·m per rear wheel instead of 580.

The centre differential stays at 50:50. With the weight further back, a full-throttle start on dry
asphalt slips the front tyres past their peak, where they lose grip and spin up. A rear bias
hooks up on dry but spins the rear first on a slippery road, and with the lower yaw inertia the
car then turns round. Traction control deals with both (see below).

To audit the body shell against the 3D model (needs NumPy):

```bash
python3 dev/tyre-model/fit_body_shell.py
```

## ABS

The `ABS` channel sits between the `Brakes` channel and the wheels. Like a real controller it
works one frame behind: it reads the slip each tyre channel computed in the previous frame and
sets each wheel's hydraulic torque for this one. It controls only the service brakes; the
handbrake lever and the parking clamp bypass it.

- **What it watches.** Each wheel's braking slip divided by the tyre's measured peak braking slip
  at its present load (`abs_slip`, 20.5% / 14% / 10.5% at 1,250 / 4,000 / 6,000 N). A real
  controller estimates the car's speed from the wheels and an accelerometer; this one takes the
  true speed of each contact patch.
- **What it can do.** Each wheel's valves release, hold or rebuild pressure, and never give more
  than the request. Past the peak (`dump_slip`) and still slipping more, it releases, falling
  exponentially at `dump_rate`. Once the wheel recovers, it holds. Below `rebuild_slip` it builds
  back up in a slow ramp (`build_rate`). One cycle on dry asphalt takes about a third of a second.
- **Front and rear.** The front wheels are controlled one by one. The rear pair follows whichever
  rear wheel needs less ("select low"), so on split grip the rear axle adds no yaw. While one front
  wheel is under ABS, the other may brake only a little harder at first (`yaw_delay_start`), and
  that margin grows at `yaw_delay_rate`. So split grip turns the car gradually and the driver has
  time to steer against it.
- **When.** It engages when a wheel first needs releasing and lets go when the request goes, when
  the pressure is back up to the request, or below `min_speed_mps` (9 km/h), where it lets the
  wheels lock as real systems do. Ordinary braking never reaches it.
- **The motor.** Braking adds to the recuperation and never takes it away (UN R13-H 5.2.18.3). ABS
  controls it too (5.2.18.5): once it works the motor stops braking, as in most production cars (US
  9156358 B2), and the hydraulics take its torque over on the same wheels (Audi A3 e-tron,
  self-study programme 970253). No source was found for when it comes back; here that is when the
  brakes are released.

Its parameters are under `/fdm/jsbsim/abs/par`; `abs/par/enabled` = 0 switches it off.

| Full pedal from 100 km/h | Without ABS | With ABS |
|---|---|---|
| Dry | 42.7 m, front wheels locked | 36.5 m, rolling (14% shorter) |
| Grip x0.6 | 75.8 m | 60.4 m (20% shorter) |
| Grip x0.3 | 150.1 m | 119.9 m (20% shorter) |
| Dry, 6.75° of steering | turns at 0.9°/s | turns at 21.7°/s |

For comparison, NHTSA measured nine production cars stopping 10 to 13% shorter with ABS than
with a test driver's best braking without it on dry concrete, and 11 to 17% on wet asphalt (SAE
1999-01-1287, table 2); locking the wheels is worse than that best braking. On split grip (80 km/h,
left wheels on asphalt, right on ice) a driver holding the heading keeps it within 4° with ABS.
Without ABS the locked wheels cannot steer and the car turns more than 90°, as each of NHTSA's cars
yawed out of its lane on split grip with ABS disabled.

## Traction control

`Docs/ESC/tc-esc-engineering-manual.md` is the full design of traction and stability control:
sources, equations, parameters, tests and results. In short, traction control follows the one Bosch
describes for a car with one engine, an open centre differential and two open axle differentials,
which is this car's layout. It runs in the `Traction and stability control` channel, before the
driveline, one frame behind the wheels like ABS. Each controller regulates one thing:

- **Motor torque**, a PID-like controller on the torque-weighted drive slip of the driven wheels
  (each wheel's drive slip over its tyre's peak drive slip at its load), with a low-pass filtered
  derivative term on the measured propshaft slip rate. It aims at `target_slip` (0.85) of the peak,
  less in a bend so that the tyres keep lateral grip, and no wheel the brakes leave alone may pass
  `wheel_limit` (1.4; the tyre starts sliding at 1.5). Its integral state is the torque limit itself,
  so it starts from the torque being driven and does not wind up. An electric motor follows within
  milliseconds, so the limit acts in the same frame.
- **Differential locks**, on the brakes. A wheel that slips more than its axle partner is braked
  (transversal lock), and so are both wheels of an axle that slips more than the other axle
  (longitudinal lock). Once the slip difference passes `lock_deadband` (0.5), the lock brings the
  faster wheel back towards its peak (`lock_target`, 1.0) and holds on down to `lock_release` (0.1).
  The open differentials then pass the torque to the wheels with grip. The locks engage below
  40 km/h and cut out above 80 km/h, let go when the driver touches the brake pedal, and fade out
  between 450 and 550 °C of brake disc temperature, which the model now computes for each disc. A
  lock never brakes harder than the drive torque the driver's pedal asks for at that wheel, nor
  harder than the full-pedal brake torque; past the brake limit the motor takes over smoothly.
- **Drag torque control**: when coast regen makes a driven wheel brake-slip past `drag_slip` (0.35)
  of its peak, it is scaled down quickly and comes back slowly, keeping lateral grip available. It
  works with the brakes released only (Audi SSP 475, p. 28). The threshold and rates are estimates.

The brakes do the part where wheels slip differently, the motor the part they share. A lock's
request (`stab_brake_nm`) is added to the driver's in front of ABS, built up by the hydraulic pump
in `pump_time_s` (0.15 s for the full-pedal torque) and released at once. ABS treats a wheel with
such a request on its own: the rear pair leaves select-low and the front yaw delay does not hold it
back.

| Full throttle | Without TC | With TC |
|---|---|---|
| 0-100 km/h, dry | 4.33 s, front right wheel to 32.2 times its peak slip | 3.57 s, at most 1.48 |
| 0-100 km/h, grip x0.3 | 11.94 s, every wheel spinning near the motor speed limit | 9.14 s (grip alone allows 8.6 s), at most 1.45 |
| 0-60 km/h, grip x0.3, 30:70 | spins round | 5.48 s, heading within 2.5° |
| 0-60 km/h, right wheels on ice | 16.80 s, spinning wheels drive the motor to its speed limit | 4.09 s, wheels on ice at most 1.4 |
| Full throttle in a 40 km/h bend, rear drive | spins (sideslip over 45°) | sideslip under 5° |

On split grip the drive force on the asphalt side pulls the car towards the ice side: without stability
control, left alone, it turns about 30° by 60 km/h. A driver holding the heading keeps it within 2.2°.
Its parameters are under `/fdm/jsbsim/tc/par`; `tc/par/enabled` = 0 switches traction control off.

## Stability control

Stability control (ESC) runs in the same channel after traction control. Its thresholds and torque
levels come from the controller models ika fitted to driving tests of a BMW 330xi (four-wheel drive,
nearly 50:50) for CITA. Its outputs grow smoothly with the error and with the road's friction, as
Bosch describes ESP, instead of ika's fixed steps:

- **Reference yaw rate** from a single-track model with this car's own characteristic speed,
  `v_char_mps` (82 m/s, measured at 80 km/h: the car is nearly neutral), limited to the friction's
  `mu g / v`, and lagged by 0.1 s so that it is in phase with the car.
- **Oversteer** (turning more than the reference): the outer front wheel is braked, from nothing
  at 0.07 rad/s of yaw rate error to 2000 N·m at 0.15. While the driver brakes, the inner wheels,
  whose braking turns the car further, keep only part of the driver's pressure (down to 20 %).
- **Understeer**: the inner rear wheel is braked, up to 600 N·m at 0.10 rad/s.
- All brake torques are scaled by the road's friction, so on ice ESC does not drive a wheel deep
  into ABS.
- **Motor torque**: from 0.07 rad/s of error it is cut further the larger the error, down to a
  quarter at 0.15, on top of what traction control allows. Once the error eases it holds 0.3 s, then
  comes back within 0.3 s (ika holds 2 s, which makes the car feel dead coming out of a quick bend).
  For this cut alone, understeer is measured against a reference that may reach 1.5 times
  `mu g / v`, so driving on with the wheel turned past the grip takes the torque off. Braking the
  inner rear wheel against that wider reference spins the car in the sine with dwell, so the brake
  uses the friction-limited one.
- **Sideslip limitation**: from 10° of body sideslip the front wheel on the side the car slides
  towards is braked (half at 10°, 600 N·m at 12°). It takes over from yaw control, whose brakes are
  scaled by 0.6 each time it does, until the steering is back in the centre.

ESC works above 20 km/h going forwards (FMVSS 126 lets it rest below that and in reverse), and while
ABS or traction control works. Its brake requests go the same way as the differential locks': the
pump, then ABS.

| | Without ESC | With ESC |
|---|---|---|
| FMVSS 126 sine with dwell, 80 km/h, A = 19.7° of steering wheel, 1.5A to 270° both ways (52 runs) | 32 runs fail, 2 without a second yaw peak | all pass, sideslip at most 8.2°, lateral move at least 3.10 m (1.83 m needed) |
| 90 km/h target, excessive steering on dry, sixth second | path radius 67 m at 87 km/h | 51 m at 77 km/h |
| Grip x0.3, full throttle for 3 s in a 30 km/h bend | path radius 45 m, 41 km/h | 42 m, 39 km/h |
| Split grip braking from 80 km/h, nobody steering | turns 118° | turns 26° |
| Split grip, full throttle to 60 km/h, nobody steering | turns 30° in 4.2 s | turns 25° in 5.2 s |
| Rear drive, full throttle in a 40 km/h bend, traction control off | spins | sideslip 6.7° |

It does not act in steady bends up to 8 m/s² of lateral acceleration, in sine with dwell runs up to
2A, or in straight full-throttle starts and full stops. With a driver holding the heading on split
grip it does not act at all. The handbrake lever locks the rear wheels past the hydraulics, so ESC
cannot stop a handbrake turn. Its parameters are under `/fdm/jsbsim/esc/par`; `esc/par/enabled` = 0
switches it off.

## How it works

JSBSim keeps doing the suspension: the four `BOGEY` contacts still carry the car. Their friction
coefficients are zero and they are in no brake group, so JSBSim adds no force in the road plane.
`Systems/tyre-model.xml` supplies those forces instead, every FDM frame, per wheel:

1. **Load** comes from the corresponding BOGEY's `strut-force-lbs`, converted to newtons and
   divided by the cosine between the normal and the strut axis, as in JSBSim's BOGEY support.
   Tune each corner's `suspension/<wheel>/spring-lbf-per-ft` and `damping-lbf-per-fps`
   in the standard FDM and regenerate. The stock suspension and tyre variant use those same values.
   Each tyre sidewall follows its wheel's compression for the next ground-contact pass.
2. **Contact patch velocity** includes body translation, rotation about the current CG and
   strut travel rate. The intersection of the steered wheel plane with the estimated road
   gives the rolling direction. Its perpendicular in the road gives the lateral direction.
   Project velocity onto this orthonormal pair, then use the same pair to apply the force.
3. **Slip**: slip ratio from wheel speed against road speed, slip angle from the sideways speed.
4. **Force** uses fitted drive, brake and lateral curves with the combined-slip weights above.
   Each wheel reads the last contact sample from its own
   `gear/unit[n]/static-friction-factor` and `rolling_friction-factor`. These include
   FlightGear's material and weather effects. The native lateral solver applies its own surface
   multiplier during the standstill handoff, so it receives the dry lateral coefficient.
5. **Wheel speed** from motor torque, brake torque and the tyre's own reaction.
6. Three body-axis `<external_reactions>` components apply the tangential force at each patch.

The driveline is a motor with a torque limit and a power limit, a single gear, and open
differentials (equal torque to each wheel of an axle, `front_torque_share` between the axles).

Each wheel has its own brake. The `Brakes` channel combines the braking intents, which arrive
separately (see Properties), into a service brake demand per axle and a mechanical torque on the
rear wheels:

- **Service brakes**, hydraulic, all four wheels: the pedal of that axle, automatic braking (AEB
  and cruise control) and Auto Hold, whichever asks for most. Each wheel turns the demand into
  `brake_request_nm`, and the ABS channel passes on as much of it as the wheel can take as
  `service_brake_nm` (see ABS above). Traction control adds its requests there, and stability
  control will too.
- **Handbrake lever** (held with `b`): the rear wheels only, mechanically, past the hydraulics.
  `handbrake_nm` locks them while driving. Held on a straight at speed, the locked rear wheels let
  the car swing round.
- **Electric parking brake** (`B`): at a standstill it clamps the rear wheels with `parking_nm`.
  Switched on above `epb_dynamic_mps` it brakes all four wheels hydraulically at
  `epb_dynamic_norm` instead, as real ones do, and clamps once the car has stopped.

The park lock (motor off) and rolling resistance add to each wheel's total `brake_torque_nm`.

Three things are less obvious:

- **The wheel speed update is implicit.** First evaluate the torque at zero wheel speed to
  test for lock and select the sign of Coulomb braking. For a rolling wheel solve
  `s + dt R² |Fx(s)| / (I v_ref) = |free_slip|` for slip magnitude using seven bounded secant
  iterations. The initial guess uses the small-slip slope. The final longitudinal force both
  accelerates the chassis and supplies the wheel reaction torque `-R Fx`.
- **Low speed is softened.** The speed denominator has a floor of 3 m/s. A second numerical
  floor bounds the nominal change in slip over one step at unit friction. It uses
  `dt R² max(Fz_nominal / 0.55, Fz) / I`. At the default inertia and nominal load it only
  matters below 120 Hz. At 60 Hz the resulting 5.6 m/s floor softens low-speed response.
- **Standstill is handed back to JSBSim.** A slip-based tyre makes no force without slip, so a
  parked car creeps. A wheel that is not turning and nearly stationary over the ground gets
  JSBSim's static friction switched back on (`stick` = 1), through the writable
  `gear/unit[n]/static_friction_coeff` and `rolling_friction_coeff`. As soon as it turns, the
  tyre model has it again.

## Properties

Under `/fdm/jsbsim/` in FlightGear.

Inputs, written by `Nasal/engine.nas`:

| Property | |
|---|---|
| `driveline/in/throttle_norm` | accelerator pedal, 0 to 1 |
| `driveline/in/direction` | 1 forward, -1 reverse |
| `driveline/in/motor_on` | 0: no drive, no coast regen, and a park lock below walking pace |
| `driveline/in/regen_limit_w` | shaft power the motor may brake with, from what the battery can take |
| `driveline/in/regen_level` | recuperation with the pedal released: 0 off, 1 low, 2 medium, 3 high |

Steering needs nothing new: the model reads `fcs/steer-pos-deg`, which FlightGear fills from the
rudder.

The brakes and the occupants are read from FlightGear properties outside `/fdm/jsbsim/`. The brakes
skip FlightGear's own brake commands for JSBSim, which fold the parking brake into both axles.
`Nasal/systems/brakes.nas` publishes the automatic intents.

| Property | |
|---|---|
| `/controls/gear/brake-left` | front axle pedal, 0 to 1 (joystick axis, or both with the S key) |
| `/controls/gear/brake-right` | rear axle pedal |
| `/systems/BrakeController/automatic-norm` | AEB and cruise control braking |
| `/systems/BrakeController/hold-norm` | Auto Hold at a standstill |
| `/systems/BrakeController/handbrake-norm` | 1 while the handbrake lever is held |
| `/controls/gear/brake-parking` | electric parking brake, after its half-second actuator |
| `/systems/occupants/driver-kg` | driver weight, 60 kg by default |
| `/systems/occupants/codriver-kg` | co-driver weight on the rear right seat, 60 kg by default |
| `/systems/codriver-enable` | 1 while "Enable co-driver model" is ticked; the co-driver counts only then |

Outputs worth knowing, per wheel `fl`, `fr`, `bl`, `br`:

| Property | |
|---|---|
| `tyre/<wheel>/omega_rad_sec` | signed wheel speed, sent to the exterior spin animation |
| `tyre/<wheel>/slip_power_w` | contact-patch sliding power, longitudinal and lateral combined |
| `tyre/<wheel>/smoke_norm` | visual smoke intensity after the grip peak, scaled from 3 to 33 kW of sliding power per wheel |
| `tyre/<wheel>/slip_ratio` | -1 is a locked wheel, 0 free rolling, above 0 driving |
| `tyre/<wheel>/slip_tan` | tangent of the slip angle |
| `tyre/<wheel>/load_n`, `fx_n`, `fy_n` | load and tyre force, in the wheel's axes |
| `tyre/<wheel>/mu_x`, `mu_y` | longitudinal and lateral peak coefficients after load and surface scaling |
| `tyre/<wheel>/locked`, `stick` | wheel not turning; wheel handed to JSBSim's static friction |
| `tyre/<wheel>/squeal` | 0 to 1, how far past the grip peak the tyre is sliding |
| `tyre/<wheel>/brake_request_nm`, `service_brake_nm` | hydraulic brake torque asked for and applied |
| `tyre/<wheel>/brake_torque_nm` | all of it: service, mechanical, park lock, rolling resistance |
| `brakes/service_front`, `service_rear` | service brake demand per axle, 0 to 1 |
| `brakes/mechanical_rear_nm` | handbrake lever or parking clamp on each rear wheel |
| `brakes/motor_decel_mps2`, `brakes/stop_lamp` | how hard the motor alone slows the car, and whether the stop lamps have to light without the pedal |
| `abs/active`, `tyre/<wheel>/abs_active` | ABS working on any wheel, on this wheel |
| `tyre/<wheel>/abs_mode` | -1 releasing, 0 holding, 1 rebuilding |
| `tyre/<wheel>/abs_slip` | braking slip over the tyre's peak braking slip at its load |
| `driveline/motor_rad_sec`, `driveline/motor_torque_nm` | motor speed and torque |
| `driveline/request_torque_nm`, `drive_torque_nm` | drive torque the pedal asks for, and what traction control lets through |
| `tc/active` | traction control is limiting the motor or braking a wheel |
| `tc/motor_cap_nm` | traction control's motor torque limit (a very large number while it does not limit) |
| `tyre/<wheel>/tc_slip` | drive slip over the tyre's peak drive slip at its load |
| `tyre/<wheel>/stab_brake_nm` | traction control's brake request on this wheel, as the pump has built it up |
| `tyre/<wheel>/disc_temp_c` | brake disc temperature |
| `esc/active` | stability control is braking, letting off pressure or cutting the motor torque |
| `esc/ref`, `esc/oversteer`, `esc/understeer` | reference yaw rate and the errors against it, rad/s |
| `esc/beta_deg`, `esc/torque_factor` | body sideslip, and the share of the requested motor torque ESC allows |
| `esc/brake_<wheel>`, `esc/keep_<wheel>` | ESC's brake torque on each wheel, and the share of the driver's pressure each keeps |

Parameters are listed with a comment each at the top of `Systems/tyre-model.xml`.

## Nasal

`Nasal/engine.nas` looks for `driveline/in/throttle_norm` when it loads. If it is there, the
engine passes pedal, direction and gear ratio to the FDM and reads the motor speed back, instead
of writing forces. The battery load is `driveline/motor_torque_nm` times the motor speed: the
torque after traction control, and below zero while the motor brakes the car, which charges the
battery with 90 % of that power. `Nasal/power-supply.nas` publishes how much the high-voltage bus
takes at the moment as `/systems/electrical/e-tron/regen-limit-w`: 220 kW, less above 98 % charge,
plus what the car uses itself. The engine hands it to the FDM as `driveline/in/regen_limit_w`, so
a full battery also means less drag. Anything else that brakes with the motor has to stay below
this limit too; the energy is then booked without further work in Nasal.

How much the car slows with the pedal released is chosen in the Vehicle window (In the Car, Driving)
and kept in `/controls/regen-level`:

| Level | motor torque | deceleration at 80 km/h | stop lamps |
|---|---|---|---|
| Off | 0 | 0.02 g, air and tyres only | off |
| Low (default) | 24 N m | 0.07 g, as the standard FDM | off |
| Medium | 45 N m | 0.11 g | off |
| High | 70 N m | 0.15 g | on |

The first part of the pedal travel takes the torque back in proportion, up to 5 % pedal in Low and
15 % in High, so the pedal alone regulates the speed. The torque fades out below 12 km/h: the last
bit to a standstill needs the brake pedal, as GB 21670-2025 asks for the default state of a car. It
also asks for a permanent sign in any other state: the indicator beside the drive mode on the digital
instrument cluster, after NIO's, always shows the level by the number of its three arrows that are
green. Cabins with round gauges have none.

The stop lamps follow the same standard and UN R13-H: always on when the service brakes work, by the
pedal, automatically or by the parking brake switch while driving, and on when recuperation slows
the car by more than 1.3 m/s². Below that they may light, and they must stay off when only drag,
tyres or a slope slow the car. The FDM therefore looks at the motor's share alone: on above 1.0
m/s², which with drag and tyres makes 1.3 at up to 100 km/h, and off below 0.7, so that they do not
flicker. `Nasal/systems/brakes.nas` combines both in `/systems/BrakeController/stop-lamps`, which
the lamps of all variants read as 0 or 1.

`Nasal/steering.nas` skips turning the old drive forces when they do not exist.
With the standard or the limo FDM neither property exists and both scripts behave as before: only
rolling friction slows those cars when coasting, so there is nothing to recover.

The pedal still reaches the FDM on the engine's 0.1 s timer, so it is up to 0.1 s late (one frame
at low frame rates). What the FDM does with it is no longer tied to that timer.

FlightGear resets the FDM's properties when it repositions the car, so the engine sends its whole
state on every update, and anything tuned by hand in the property browser is back at its default
after a reposition.

## Hazard lights and sounds

Braking hard above 50 km/h gives the emergency stop signal of UN Regulations 13-H (5.2.23) and 48
(6.23): all direction indicators flash at 4 Hz, from 6 m/s² until the deceleration has fallen below
2.5 m/s², or while ABS works in full cycles. With ABS switched off only the deceleration counts. When
that braking has brought the car to rest, the hazard lights come on at their usual rate, as
Regulation 48 allows after the signal (6.6.7.2). The hazard button switches them off; otherwise they
stay on until the car drives off above 10 km/h, which is an estimate, as are the 0.5 s for which ABS
must have worked. Hazard lights the driver or another system switched on are left alone and
take the place of the signal. It is `EmergencyStopSignal` in
`Nasal/systems/brakes.nas` and serves both FDMs: the standard one has no ABS, so there only the
deceleration counts. It replaces the old double blink after 0.6 s at full pedal.

`Sounds/followme-sound.xml` has two sets of sounds for this model, silent with the standard FDM:

- Each tyre squeals (`tires-screech-asphalt.wav`) from its `tyre/<wheel>/squeal`, so only past the
  grip peak: wheelspin, a locked wheel, a slide, or briefly while ABS catches a wheel. Unlike the
  standard model's drifting sound it does not depend on the "drifting sound" option.
- While ABS works, the hydraulic unit buzzes in the cabin (`Sounds/abs.wav`). No recording was at
  hand, so `dev/sounds/make_abs_sound.py` synthesises it from the pump motor, its pistons, the
  valves and the pedal thump; replace the file with a recording to do better.

## Tests

```bash
pip install -r dev/tyre-model/requirements.txt
python3 -m pytest dev/tyre-model      # a few seconds
python3 dev/tyre-model/report.py
```

The tests run the generated FDM in standalone JSBSim on flat ground: wheel loads and occupant
weights, launch on dry and slippery surfaces, threshold braking against locked wheels, steering
with locked wheels, a locked tyre's sliding friction, the friction ellipse, mixed surfaces, the
cornering limit and understeer, power oversteer by drive layout, holding and releasing on slopes,
pulling away at full lock, each wheel's brake request, ABS on dry, wet and icy roads, while
steering and on split grip, the handbrake lever, the parking brake at rest and while moving, Auto
Hold, traction control on dry, slippery and split grip, with a rear bias, in a bend, in reverse and
in moderate driving, the differential locks' speed range, brake pedal and disc temperature rules,
drag torque control, stability control in the whole FMVSS 126 sine with dwell series, in the linear
range and straight driving, with understeer, power oversteer and split grip, below 20 km/h and in
reverse, and that results do not depend on the FDM rate (60 to 240 Hz). The tests of what the tyres
and ABS themselves do switch traction and stability control off, as the locked-wheel tests switch
ABS off. `sim.py` carries the FMVSS 126 slowly increasing steer and sine with dwell manoeuvres. They do not start FlightGear
and do not run any Nasal.

For that there is a scripted drive in a real FlightGear, rendered in software under Xvfb:

```bash
dev/tyre-model/fg/run.sh                                        # tyre model: start, accelerate, brake, turn, reverse
dev/tyre-model/fg/run.sh followme_e-tron                        # the same drive on the standard FDM
dev/tyre-model/fg/run.sh followme_e-tron-tyre reposition.nas    # reposition while moving
```

It prints what the car did and fails on a Nasal error. It has been run on FlightGear 2020.3.18
(Ubuntu 24.04 package) only. The occupant weights, the driver weight buttons and each braking
intent (S key, handbrake lever, parking brake at rest and moving, Auto Hold), ABS on a full
stop from 98 km/h (37.5 m, no wheel locked) and the emergency stop hazard lights (also with the
standard FDM) have also been
checked in FlightGear 2024.1.8 on macOS, including after a reposition. Nobody has driven the tyre
model by hand yet.

## Limits

- Wet running uses FlightGear's surface multiplier on the dry curves. The prototype has no
  measured wet slip curves, relaxation length, camber, temperature or wear model.
- JSBSim exposes strut travel to the XML system but no per-contact normal. The model averages
  front-to-rear and left-to-right contact slopes over grounded pairs. Three contacts define
  one plane. A missing gradient falls back to local level. A single plane cannot represent
  the individual faces of a kerb, and ground velocity relative to a moving platform is unavailable.
  Wheel loads and contact heights come from the previous ground pass.
- Sliding friction does not yet depend on speed or water. Real tyres grip more as they slow down,
  sliding ones too, and slide at a smaller share of their peak on wet roads (0.45 to 0.67 of it in
  NHTSA's tests). Loose gravel would favour a locked, ploughing wheel; NHTSA's cars stopped 27%
  shorter there with ABS disabled.
- Traction control, like ABS, takes the true speed of each contact patch, and the tyre's peak slip
  does not change with the surface, so it knows the best slip better than a real one would.
- On split grip with full throttle and nobody steering, stability control can only hold the pull
  by cutting the motor torque and braking the asphalt front wheel, and it takes out only a little
  (25° instead of 32°). Bosch's ESP narrows the slip difference traction control allows instead,
  but in this model, where every wheel has a fixed share of the torque, that would not take drive
  force off the asphalt side.
- With full throttle on ice in a bend the car still runs a little wide: holding the line would need
  a deeper torque cut than ika's quarter.
- The motor rotor's inertia is shared out to the four wheels, so an open differential lets the
  wheel with grip keep its share of the torque until the motor reaches its speed limit. With a real,
  shared rotor that wheel loses torque as soon as the other spins up.
- The brake disc temperature only decides when the differential locks fade out; the brakes
  themselves do not fade.
- Recuperation is a fixed motor torque per level. Low is set so that lifting off slows the car as the
  standard FDM does, High after the 0.15 g quoted for the Audi e-tron; Medium lies between them.
  The brake pedal does not use the motor yet.
- On every reposition FlightGear 2020.3 prints "Property ... is already defined" once per
  parameter. JSBSim says that about any declared property that survives an FDM rebuild.

Not done yet:

- "Magic bush tyres" (`reduceRollingFriction`) has no effect; the equivalent is
  `tyre/par/rolling_resistance`.
- Traction and stability control have dashboard lamps: the skidding car (`esc_sign`) flashes while
  either works and for half a second after, and ESC OFF (`escoff_sign`) stays lit while either is
  switched off; both light in the ignition self-test (`Nasal/SmartInstruments.nas`,
  `dev/instruments/esc-lamps.nas` checks them in FlightGear). They are switched by the temporary
  menu and dialog entries, which set the FDM parameters and so revert after a reposition. The
  `/controls/esc/mode` switch and the pump sound of step 4 of
  `Docs/ESC/tc-esc-engineering-manual.md` are not done.
- Stability control, too, takes true values: the body sideslip and the road's friction, which a
  real one estimates. Its thresholds come from another car (ika's BMW 330xi) and were checked here
  against FMVSS 126, not fitted to this car's own driving tests. `brakesABS` in `Nasal/systems/brakes.nas` is not used.
- Outside ABS the hydraulic brakes apply the request at once; there is no pressure build-up time.
- ABS has no warning lamp or pedal feel, and its sound is synthesised.
- The limo keeps the standard model.
