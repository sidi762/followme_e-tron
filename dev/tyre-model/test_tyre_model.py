"""Headless checks of the tyre and driveline model.

    pip install -r dev/tyre-model/requirements.txt
    python3 -m pytest dev/tyre-model

Each test drives the generated FDM in standalone JSBSim (flat ground, no
FlightGear) and checks behaviour, not exact numbers: the bounds are wide enough
that retuning a tyre parameter should not break them, and tight enough that a
broken equation will.
"""
import math
import xml.etree.ElementTree as ET

import pytest

import generate
import mass
from sim import (FT, KMH, LBF, SPLIT_ICE, WHEELS, Car, TyreRig, characteristic_speed, corner, full_throttle, late_slip,
                 launch, load, mean, moved, sine_with_dwell, sine_with_dwell_series, slowly_increasing_steer, stop)

REAR_DRIVE = {"driveline/par/front_torque_share": 0.0}
FRONT_DRIVE = {"driveline/par/front_torque_share": 1.0}
# For the tests of what the tyres themselves do when a wheel locks or spins.
NO_ABS = {"abs/par/enabled": 0.0}
NO_TC = {"tc/par/enabled": 0.0}
NO_ESC = {"esc/par/enabled": 0.0}


def test_generated_files_are_current():
    assert generate.stale_outputs() == [], "run dev/tyre-model/generate.py"


def test_standard_fdm_still_loads():
    car = Car("stock", settle=5.0)
    assert abs(car.fdm["velocities/u-fps"]) < 0.01
    assert car.fdm["inertia/mass-slugs"] * 14.5939 == pytest.approx(1575, rel=0.01)


@pytest.mark.parametrize("kind", ["stock", "tyre"])
def test_armrest_travel_matches_the_recorded_latch(kind):
    car = Car(kind, settle=0.2)
    command = "/controls/interior/armrest_cover_pos"
    position = "animation/armrest-lid-pos"
    assert car.fdm["animation/armrest-seconds"] > 1.12  # silent at startup
    car.fdm[command] = 1
    car.run(0.32)
    assert 0.23 < car.fdm[position] < 0.28  # already moving through the first click
    car.run(0.11)
    midway = car.fdm[position]
    assert 0.52 < midway < 0.59  # last click of the release cluster
    car.fdm[command] = 0
    car.step()
    assert car.fdm[position] == pytest.approx(midway)
    car.run(0.42)
    assert car.fdm[position] == 0
    car.fdm[command] = 1
    car.run(0.75)
    assert car.fdm[position] == 1
    car.fdm[command] = 0
    car.run(0.35)
    assert car.fdm[position] > 0.12
    car.run(0.075)
    assert car.fdm[position] == 0  # closed on the 0.41 s impact, before its tail


@pytest.mark.parametrize("kind", ["stock", "tyre"])
def test_wipers_park_after_power_returns_and_wait_between_sweeps(kind):
    car = Car(kind, settle=0.2)
    fdm = car.fdm
    front = "/controls/wiper/frontwiper/"
    rear = "/controls/wiper/rearwiper/"
    power = "/systems/electrical/e-tron/aux-bus-powered"
    fdm[front + "switch"] = 1
    fdm[front + "pause-sec"] = 2
    car.run(0.70)
    assert fdm["animation/wiper_pos"] > 0.99
    assert fdm["animation/rear_wiper_pos"] == 0
    car.run(1.0)
    assert fdm["animation/wiper_pos"] == 0
    fdm[rear + "switch"] = 1
    car.run(0.4)
    assert fdm["animation/wiper_pos"] == 0
    rear_position = fdm["animation/rear_wiper_pos"]
    assert 0.4 < rear_position < 0.6
    fdm[power] = 0
    fdm[rear + "switch"] = 0
    car.run(1.0)
    assert fdm["animation/rear_wiper_pos"] == rear_position
    fdm[power] = 1
    car.run(1.4)
    assert fdm["animation/rear_wiper_pos"] == 0
    car.run(0.6)
    assert fdm["animation/wiper_pos"] > 0.5
    fdm[front + "pause-sec"] = 0
    fdm[front + "sweeps-per-sec"] = 1
    fdm[front + "switch"] = 0
    car.run(1.4)
    assert fdm["animation/wiper_pos"] == 0
    fdm[front + "switch"] = 1
    car.run(0.50)
    assert fdm["animation/wiper_pos"] > 0.99


def test_parked_car_sits_still_with_the_right_wheel_loads():
    car = Car("tyre", settle=5.0)
    fdm = car.fdm
    assert abs(fdm["velocities/u-fps"]) < 0.003 and abs(fdm["velocities/v-fps"]) < 0.003
    loads = [fdm["tyre/%s/load_n" % w] for w in WHEELS]
    assert sum(loads) == pytest.approx(fdm["inertia/weight-lbs"] * 4.4482216, rel=0.02)
    # mass.py puts the CG near the middle of the wheelbase: battery between the axles
    _, cg, _ = mass.with_occupants()
    front_x, rear_x = 0.675, 3.155
    expected = (rear_x - cg[0]) / (rear_x - front_x)
    assert 0.45 < expected < 0.55
    assert (loads[0] + loads[1]) / sum(loads) == pytest.approx(expected, abs=0.02)


def test_retuning_springs_changes_actual_support_and_tyre_load_together():
    car = Car("tyre", settle=4.0)
    fdm = car.fdm
    old_travel = fdm["gear/unit[0]/compression-ft"]
    old_loads = [fdm[f"tyre/{w}/load_n"] for w in WHEELS]
    for w in WHEELS:
        fdm[f"suspension/{w}/spring-lbf-per-ft"] *= 1.1
    fdm.run()
    for i, w in enumerate(WHEELS):
        tyre_load = fdm[f"tyre/{w}/load_n"]
        gear = fdm.get_ground_reactions().get_gear_unit(i)
        assert tyre_load == pytest.approx(old_loads[i] * 1.1, rel=0.001)
        assert tyre_load == pytest.approx(-gear.get_body_z_force() * LBF, rel=0.001)
    car.run(4.0)
    assert fdm["gear/unit[0]/compression-ft"] == pytest.approx(old_travel / 1.1, rel=0.002)


@pytest.mark.parametrize("model", ["followme_e-tron", "followme_e-tron-tyre"])
def test_sidewalls_follow_each_wheel_without_dragging_on_upright_landing(model):
    contacts = ET.parse(generate.REPO / (model + ".xml")).findall("ground_reactions/contact")
    by_name = {c.get("name"): i for i, c in enumerate(contacts)}
    corners = []
    for w in WHEELS:
        wheel = by_name[w.upper()]
        side = by_name["TyreSide_" + w.upper()]
        unloaded_z_in = float(contacts[side].findtext("location/z")) / 0.0254
        corners.append((f"gear/unit[{wheel}]", f"contact/unit[{side}]", unloaded_z_in))

    fdm = load(generate.REPO, model)
    fdm["ic/h-agl-ft"] = 0.55 / FT
    fdm["ic/vn-fps"] = 15.0 / FT
    fdm["ic/vd-fps"] = 5.0 / FT
    assert fdm.run_ic()
    if model == "followme_e-tron-tyre":
        for w in WHEELS:
            fdm[f"tyre/{w}/omega_rad_sec"] = 15.0 / fdm["tyre/par/radius_m"]

    peak_travel = 0.0
    for _ in range(120):
        fdm.run()
        for gear, side, unloaded_z_in in corners:
            travel = fdm[gear + "/compression-ft"]
            peak_travel = max(peak_travel, travel)
            assert fdm[side + "/z-position"] == pytest.approx(unloaded_z_in + 12.0 * travel)
            assert fdm[side + "/WOW"] == 0
    assert peak_travel * FT > 0.17  # the former fixed sidewalls would penetrate the road


@pytest.mark.parametrize("roll", [-90.0, 90.0])
def test_sidewall_still_supports_tyre_variant_on_its_side(roll):
    fdm = load(generate.REPO, "followme_e-tron-tyre")
    fdm["ic/phi-deg"] = roll
    fdm["ic/h-agl-ft"] = 0.94 / FT
    assert fdm.run_ic()
    for _ in range(1200):
        fdm.run()
    assert fdm["attitude/phi-deg"] == pytest.approx(roll, abs=5.0)


def test_occupants_add_their_weight_where_they_sit():
    car = Car("tyre", settle=1.0)
    fdm = car.fdm

    def weight_kg():
        return fdm["inertia/weight-lbs"] / 2.2046226

    def cg_m():
        return [fdm["inertia/cg-%s-in" % axis] * 0.0254 for axis in "xyz"]

    alone = weight_kg()
    assert alone == pytest.approx(mass.KERB_KG + 60.0, abs=0.1)
    assert cg_m()[1] < -0.005                       # the driver sits on the left
    fdm["/systems/occupants/driver-kg"] = 90.0
    car.run(0.1)
    assert weight_kg() == pytest.approx(alone + 30.0, abs=0.1)
    fdm["/systems/occupants/driver-kg"] = 60.0
    before = cg_m()
    fdm["/systems/codriver-enable"] = 1.0           # rear right seat
    car.run(0.1)
    assert weight_kg() == pytest.approx(alone + 60.0, abs=0.1)
    after = cg_m()
    assert after[0] > before[0] + 0.01 and after[1] > before[1] + 0.01
    car.run(2.0)
    loads = [fdm["tyre/%s/load_n" % w] for w in WHEELS]
    assert sum(loads) == pytest.approx(fdm["inertia/weight-lbs"] * 4.4482216, rel=0.02)
    assert loads[3] > loads[2]                      # rear right carries the co-driver


def test_launch_on_a_dry_road_is_quick_and_only_the_front_slips():
    controlled, _ = launch("tyre")
    assert 3.0 < controlled["time"] < 3.8
    assert controlled["max_slip"] < 1.5
    result, rows = launch("tyre", params=NO_TC)
    # The open 50:50 centre differential gives the front axle half the torque
    # while the start moves weight rearward, so the front tyres slip past their
    # peak, lose grip there and spin up. A rear bias would hook up here but let
    # the rear spin first on a slippery road, which with nothing to catch it
    # turns the car round. Traction control stops both (tests further down).
    assert max(max(r["slip_ratio_bl"], r["slip_ratio_br"]) for r in rows) < 0.1
    assert controlled["time"] < result["time"] < 4.6
    assert all(max(r["slip_ratio_" + w] for r in rows) > 1.0 for w in ("fl", "fr"))
    assert max(abs(r["yaw_rate"]) for r in rows) < 0.1


def test_launch_on_a_slippery_road_spins_the_wheels_and_is_slow():
    dry, _ = launch("tyre", params=NO_TC)
    slippery, _ = launch("tyre", surface=0.3, params=NO_TC)
    assert slippery["reached"]
    assert slippery["time"] > 2.5 * dry["time"]
    assert slippery["peak_g"] < 0.4
    assert slippery["max_slip"] > 1.0
    # the standard FDM does not notice the surface at all
    assert launch("stock", surface=0.3)[0]["time"] == pytest.approx(launch("stock")[0]["time"], rel=0.01)


def test_smoke_follows_the_sliding_axle():
    car = Car("tyre", params=dict(REAR_DRIVE, **NO_TC))
    car.run(1, throttle=1, brake=1, rear_brake=0)
    for wheel in ("fl", "fr"):
        assert car.fdm[f"tyre/{wheel}/smoke_norm"] == 0
    for wheel in ("bl", "br"):
        assert car.fdm[f"tyre/{wheel}/smoke_norm"] > 0.5

    car = Car("tyre", speed=20, settle=0.6, params=NO_ABS)
    car.run(0.25)
    assert all(car.fdm[f"tyre/{wheel}/smoke_norm"] == 0 for wheel in WHEELS)
    car.run(0.6, brake=1, rear_brake=0)
    for wheel in ("fl", "fr"):
        assert car.fdm[f"tyre/{wheel}/omega_rad_sec"] == pytest.approx(0, abs=1e-5)
        assert car.fdm[f"tyre/{wheel}/smoke_norm"] > 0.5
    for wheel in ("bl", "br"):
        assert car.fdm[f"tyre/{wheel}/smoke_norm"] == 0


def test_side_slip_smokes_but_an_airborne_spinning_wheel_does_not():
    car = Car("tyre", speed=27, settle=0.4)
    car.run(0.4, steer=0.8)
    assert car.fdm["tyre/fl/smoke_norm"] > 0.5
    assert car.fdm["tyre/fl/fy_n"] * car.fdm["tyre/fl/vy_wheel_mps"] < -30000

    car.fdm["ic/h-agl-ft"] = 100
    assert car.fdm.run_ic()
    car.run(0.3, throttle=1)
    for wheel in WHEELS:
        assert abs(car.fdm[f"tyre/{wheel}/omega_rad_sec"]) > 10
        assert car.fdm[f"tyre/{wheel}/load_n"] == 0
        assert car.fdm[f"tyre/{wheel}/smoke_norm"] == 0


def test_motor_off_means_no_drive_and_a_park_lock():
    car = Car("tyre", params={"driveline/in/motor_on": 0.0})
    assert moved(car.run(3.0, throttle=1.0)) < 0.01
    car.push(forward=0.2)                       # no brakes, 20 % slope
    assert moved(car.run(30.0)) < 0.01


def test_switching_the_motor_off_at_speed_does_not_lock_the_wheels():
    car = Car("tyre", speed=20.0)
    car.fdm["driveline/in/motor_on"] = 0.0
    rows = car.run(2.0)
    assert rows[-1]["u"] > 18.0
    assert min(r["slip_ratio_" + w] for r in rows for w in WHEELS) > -0.05


def test_reverse():
    car = Car("tyre", params={"driveline/in/direction": -1.0})
    rows = car.run(3.0, throttle=0.3)
    assert -9.0 < rows[-1]["u"] < -5.0


def test_coasting_slows_the_car_like_the_standard_fdm():
    def coast_decel(kind):
        car = Car(kind, speed=60 * KMH)
        rows = car.run(3.0)
        return -mean(rows[60:], "ax_g")

    assert coast_decel("tyre") == pytest.approx(coast_decel("stock"), abs=0.01)


def test_coast_regen_brakes_with_no_more_than_the_battery_takes():
    def coasting(limit_w):
        car = Car("tyre", speed=100 * KMH, params={"driveline/in/regen_limit_w": limit_w})
        car.run(1.0)
        fdm = car.fdm
        return fdm["driveline/motor_torque_nm"], fdm["driveline/motor_torque_nm"] * fdm["driveline/motor_rad_sec"]

    assert coasting(220000.0)[0] == pytest.approx(-24.0)
    assert coasting(5000.0)[1] == pytest.approx(-5000.0, rel=0.01)
    assert coasting(0.0)[0] == 0.0


def regen(level, **more):
    return dict({"driveline/in/regen_level": float(level)}, **more)


@pytest.mark.parametrize("level, decel_g", [(0, 0.02), (1, 0.065), (2, 0.105), (3, 0.15)])
def test_recuperation_levels(level, decel_g):
    car = Car("tyre", speed=80 * KMH, params=regen(level))
    assert -mean(car.run(2.0)[120:], "ax_g") == pytest.approx(decel_g, abs=0.007)


def test_the_first_part_of_the_pedal_eases_the_recuperation():
    def ax(level, throttle):
        return Car("tyre", speed=80 * KMH, params=regen(level), settle=1.0).run(1.0, throttle=throttle)[-1]["ax_g"]

    high = [ax(3, throttle / 100) for throttle in range(0, 21, 2)]
    assert all(0.0 < b - a < 0.04 for a, b in zip(high, high[1:]))
    assert high[2] < -0.08                                                  # 4 % pedal still slows the car
    assert ax(3, 0.16) == pytest.approx(ax(0, 0.16), abs=0.001)             # and 16 % drives it as ever


def coast_with_lamp(car, down_to=0.5, seconds=60):
    """Coast; returns the speed at which the stop lamp was on in each frame, and how often it switched."""
    lit, switched, last = [], 0, car.fdm["brakes/stop_lamp"]
    for _ in range(int(seconds / car.dt)):
        car.step()
        lamp, u = car.fdm["brakes/stop_lamp"], car.fdm["velocities/u-fps"] * FT
        if lamp:
            lit.append(u)
        switched += lamp != last
        last = lamp
        if u < down_to:
            break
    return lit, switched


@pytest.mark.parametrize("heavy", [False, True])
def test_stop_lamps_light_while_the_motor_brakes_hard(heavy):
    load = {"/systems/occupants/driver-kg": 90.0, "/systems/codriver-enable": 1.0} if heavy else {}
    lit, switched = coast_with_lamp(Car("tyre", speed=100 * KMH, params=regen(3, **load)))
    assert lit[0] > 95 * KMH and lit[-1] < 8 * KMH
    assert switched == 2                                                    # on once, off once
    for level in (0, 1, 2):
        car = Car("tyre", speed=100 * KMH, params=regen(level, **load))
        assert coast_with_lamp(car, seconds=5) == ([], 0)


def test_stop_lamps_ignore_slopes_and_a_full_battery():
    car = Car("tyre", speed=60 * KMH, params=regen(1), settle=1.0)
    car.push(forward=-0.15)                                                 # uphill: slows at 0.2 g
    assert coast_with_lamp(car, seconds=2) == ([], 0)
    car = Car("tyre", speed=100 * KMH, params=regen(3, **{"driveline/in/regen_limit_w": 3000.0}))
    assert coast_with_lamp(car, seconds=5) == ([], 0)


def test_the_parking_brake_lights_the_stop_lamps_while_driving_only():
    car = Car("tyre", speed=60 * KMH, params=regen(0), settle=0.5)
    car.fdm["/controls/gear/brake-parking"] = 1.0
    car.run(0.5)
    assert car.fdm["brakes/stop_lamp"] == 1.0
    car.run(6.0)
    assert car.fdm["brakes/stop_lamp"] == 0.0


def test_recuperation_never_locks_the_wheels_or_stops_the_car_on_ice():
    car = Car("tyre", speed=40 * KMH, surface=0.1, params=regen(3))
    rows = car.run(4.0)
    assert min(r["slip_ratio_" + w] for r in rows for w in WHEELS) > -0.2
    # GB 21670-2025: releasing the pedal alone must not brake the car to a stop
    car = Car("tyre", speed=20 * KMH, params=regen(3))
    car.push(forward=0.03)                                                  # a slope that just rolls the car
    assert car.run(20.0)[-1]["u"] > 0.3


def test_threshold_braking_beats_locked_wheels():
    friction_only = dict(NO_ABS, **regen(0))
    locked, _ = stop("tyre", pedal=1.0, params=friction_only)
    # Pedals found by search: each axle just short of locking.
    threshold, _ = stop("tyre", pedal=0.80, rear_pedal=0.90, params=friction_only)
    # The front wheels lock first; sliding, they brake less and the rear keeps rolling.
    assert locked["front_locked"]
    assert not threshold["front_locked"] and not threshold["rear_locked"]
    assert 35.0 < threshold["dist"] < 40.0
    assert locked["dist"] > 1.1 * threshold["dist"]


def test_locked_front_wheels_cannot_steer():
    locked, _ = stop("tyre", pedal=1.0, steer=0.15, params=NO_ABS)
    rolling, _ = stop("tyre", pedal=0.6, steer=0.15, params=NO_ABS)
    assert locked["yaw_dps"] < 2.0
    assert rolling["yaw_dps"] > 8.0


def test_a_locked_tyre_slides_at_three_quarters_of_its_peak_against_its_sliding():
    # NHTSA DOT HS 809 747 fig. 4.7: a production tyre on dry asphalt keeps
    # 680 of its 910 lb peak (75 %) fully locked.
    _, rows = stop("tyre", pedal=1.0, steer=0.1, params=NO_ABS)
    locked = [r for r in rows if r["slip_ratio_fl"] < -0.999 and r["u"] > 5.0]
    assert len(locked) > 100
    for r in locked:
        force = math.hypot(r["fx_n_fl"], r["fy_n_fl"])
        assert force == pytest.approx(0.75 * r["mu_x_fl"] * r["load_n_fl"], rel=0.01)
        assert math.atan2(r["fy_n_fl"], r["fx_n_fl"]) == pytest.approx(
            math.atan2(r["slip_tan_fl"], r["slip_ratio_fl"]), abs=1e-3)


def test_forces_stay_inside_each_tyres_friction_ellipse():
    _, rows = stop("tyre", pedal=0.9, steer=0.3)
    _, more = launch("tyre", surface=0.5, params=REAR_DRIVE)
    for row in rows + more:
        for w in WHEELS:
            normal = row["load_n_" + w]
            assert math.hypot(row["fx_n_" + w] / row["mu_x_" + w],
                              row["fy_n_" + w] / row["mu_y_" + w]) <= normal * 1.0001 + 1.0


@pytest.mark.parametrize("steer", [-3/45, 3/45])
def test_rolled_car_does_not_lift_itself_with_tyre_friction(steer):
    car = Car("tyre", speed=120 * KMH)
    for i in range(180):
        car.step(steer=steer * min(1, (i + 1) / 48))
    f = car.fdm
    phi, theta = f["attitude/phi-rad"], f["attitude/theta-rad"]
    fx, fy, fz = [f[f"forces/fb{axis}-external-lbs"] * LBF for axis in "xyz"]
    upward = fx * math.sin(theta) - math.cos(theta) * (fy * math.sin(phi) + fz * math.cos(phi))
    assert abs(math.degrees(phi)) > 2.0 and abs(fy) > 14000
    assert abs(upward) < 15.0
    assert sum(f[f"tyre/{w}/load_n"] for w in WHEELS) == pytest.approx(f["inertia/weight-lbs"] * LBF, rel=0.015)


@pytest.mark.parametrize("airborne", [None, "br", "fl"])
def test_banked_plane_reconstructed_from_grounded_struts(airborne):
    car = Car("tyre", speed=15)
    f = car.fdm
    # Synthetic bank and grade in body axes, independent of vehicle attitude.
    wheels = generate.read_vehicle(generate.read_text(generate.STOCK_FDM)[0])[2]
    for w in wheels:
        compression = -w.z + 0.10 + 0.02 * (w.x - 2.0) - 0.06 * w.y
        f[f"gear/unit[{w.unit}]/compression-ft"] = 0 if w.name == airborne else compression / FT
    car.step(steer=0.1)
    assert f["tyre/road/slope_x"] == pytest.approx(0.02)
    assert f["tyre/road/slope_y"] == pytest.approx(0.06)
    for w in WHEELS:
        def value(key):
            return f[f"tyre/{w}/{key}"]
        fx, fy, fz = [value(f"f{axis}_body_lbs") for axis in "xyz"]
        assert fz == pytest.approx(0.02*fx + 0.06*fy, abs=1e-8)
        body_power = LBF * (fx*value("vx_mps") + fy*value("vy_mps") + fz*value("vz_mps"))
        wheel_power = value("fx_n")*value("vx_wheel_mps") + value("fy_n")*value("vy_wheel_mps")
        assert body_power == pytest.approx(wheel_power, rel=1e-6, abs=1e-7)


@pytest.mark.parametrize("hz", [60, 120, 240])
def test_wheel_and_chassis_use_the_same_contact_force(hz):
    car = Car("tyre", speed=100 * KMH, dt=1/hz)
    f = car.fdm
    inertia, radius = f["tyre/par/wheel_inertia_kgm2"], f["tyre/par/radius_m"]
    for i in range(3*hz):
        previous = [f[f"tyre/{w}/omega_rad_sec"] for w in WHEELS]
        braking = i >= hz//2
        car.step(throttle=0 if braking else 1, brake_front=float(braking), brake_rear=float(braking))
        for w, old in zip(WHEELS, previous):
            def value(key):
                return f[f"tyre/{w}/{key}"]
            omega = value("omega_rad_sec")
            required = value("drive_torque_nm") - radius * value("fx_n") - inertia * (omega - old) / car.dt
            if abs(omega) < 1e-6:
                assert abs(required) <= value("brake_torque_nm") + 1e-6
            else:
                assert required == pytest.approx(math.copysign(value("brake_torque_nm"), omega), abs=1e-6)
            assert value("solved_slip") * value("slip_sign") == pytest.approx(value("slip_ratio"), abs=1e-4)
            assert value("fx_n") * value("slip_ratio") >= -1e-6


def test_pure_side_peak_and_slide_start_are_independent_of_longitudinal_branch():
    rig = TyreRig()
    for i, load in enumerate(generate.TEST_LOADS_N):
        peak = generate.LOAD_CURVES["side_peak_slip"][i]
        for k in (-1e-6, 1e-6):
            row = rig.measure(load, k, math.degrees(math.atan(peak)))
            assert row["load_n"] == pytest.approx(load, abs=0.1)
            assert row["fy_n"] == pytest.approx(load * generate.LOAD_CURVES["side_peak_mu"][i], rel=1e-4)
            assert rig.measure(load, k, math.degrees(math.atan(1.49 * peak)))["slide"] == 0
            assert rig.measure(load, k, math.degrees(math.atan(1.51 * peak)))["slide"] > 0


def test_kit_combined_slip_at_high_load():
    # KIT TYDEX W, runs 23/24 (source and attribution in README). Compare
    # components separately. The ellipse alone cannot catch an incorrect split.
    rig = TyreRig()
    for slip, fx, fy in [(-0.10, -4260, 3758), (0.10, 4185, 3387)]:
        for side in (-1, 1):
            row = rig.measure(6000, slip, side * 5.18)
            assert row["fx_n"] == pytest.approx(fx, rel=0.04)
            assert row["fy_n"] == pytest.approx(side * fy, rel=0.04)
            assert row["fx_n"]**2 / row["mu_x"]**2 + row["fy_n"]**2 / row["mu_y"]**2 <= 6000**2 + 1


def test_each_wheel_uses_its_own_surface_for_grip_and_rolling_resistance():
    car = Car("tyre")
    fdm = car.fdm
    # Seed the held samples as FlightGear's contact callback does on mixed ground.
    # Standalone JSBSim refreshes them from uniform ground after the system runs.
    materials = [(0.525, 5.0), (0.75, 1.0), (0.7, 5.0), (1.0, 1.0)]
    for unit, (grip, rolling) in enumerate(materials):
        fdm[f"gear/unit[{unit}]/static-friction-factor"] = grip
        fdm[f"gear/unit[{unit}]/rolling_friction-factor"] = rolling
    car.step()
    for w, (grip, rolling) in zip(WHEELS, materials):
        prefix = f"tyre/{w}/"
        assert fdm[prefix + "mu_y"] == pytest.approx(grip * fdm[prefix + "side_peak_mu"])
        assert fdm[prefix + "jsb_static_mu"] == pytest.approx(fdm[prefix + "stick"] * fdm[prefix + "side_peak_mu"])
        expected_drag = fdm["tyre/par/rolling_resistance"] * rolling * fdm[prefix + "load_n"] * fdm["tyre/par/radius_m"]
        assert fdm[prefix + "brake_torque_nm"] == pytest.approx(expected_drag)


def test_cornering_has_a_grip_limit_and_understeers_towards_it():
    gentle, _ = corner("tyre", 30, 0.05, params=NO_ESC)
    assert gentle["radius"] == pytest.approx(gentle["geometric_radius"], rel=0.05)
    brisk, _ = corner("tyre", 90, 0.05, params=NO_ESC)
    assert brisk["radius"] > 1.15 * brisk["geometric_radius"]
    assert brisk["front_slip_deg"] > brisk["rear_slip_deg"]
    limit, _ = corner("tyre", 60, 0.2, params=NO_ESC)
    assert 0.85 < limit["lat_g"] < 1.02
    assert limit["noise_g"] < 0.01
    too_much_lock, _ = corner("tyre", 90, 0.4, params=NO_ESC)
    assert too_much_lock["lat_g"] < limit["lat_g"]      # over-slipped front tyres lose grip


def power_in_a_bend(params):
    """Full throttle from a steady 40 km/h bend; the largest body sideslip in deg."""
    car = Car("tyre", speed=40 * KMH, params=params)
    car.run(4.0, steer=0.2, cruise=40 * KMH)
    rows = car.run(3.0, steer=0.2, throttle=1.0)
    return max(abs(math.degrees(math.atan2(r["v"], max(r["u"], 0.1)))) for r in rows)


def test_drive_layout_decides_what_full_throttle_does_in_a_corner():
    assert power_in_a_bend(dict(REAR_DRIVE, **NO_TC, **NO_ESC)) > 45.0     # power oversteer: it spins
    assert power_in_a_bend(dict(FRONT_DRIVE, **NO_TC, **NO_ESC)) < 10.0    # it pushes wide instead


@pytest.mark.parametrize("forward,right", [(0.10, 0.0), (0.0, 0.10), (0.30, 0.0), (0.0, 0.30), (-0.2, 0.2)])
def test_parked_on_the_brakes_holds_on_a_slope(forward, right):
    car = Car("tyre")
    car.push(forward, right)
    assert moved(car.run(30.0, brake=1.0)) < 0.01


def test_released_on_a_slope_it_rolls_downhill_but_not_sideways():
    car = Car("tyre", params={"driveline/in/regen_level": 0.0})
    car.push(forward=0.10)
    freewheeling = car.run(5.0)[-1]["u"]
    assert 3.8 < freewheeling < 4.4                # (0.10 - rolling resistance) g for 5 s
    car = Car("tyre")
    car.push(forward=0.10)
    assert 2.0 < car.run(5.0)[-1]["u"] < freewheeling - 0.5    # coast regen holds it back
    car = Car("tyre")
    car.push(right=0.10)
    assert moved(car.run(30.0)) < 0.01


def test_hill_start_does_not_roll_back():
    car = Car("tyre")
    car.push(forward=-0.15)
    assert moved(car.run(5.0, brake=1.0)) < 0.01
    rows = car.run(3.0, throttle=0.5)
    assert min(r["u"] for r in rows) > -0.05
    assert rows[-1]["u"] > 5.0


def test_braking_to_rest_ends_at_rest():
    car = Car("tyre", speed=10.0)
    rows = car.run(6.0, brake=0.5)
    assert max(abs(r["u"]) for r in rows[-120:]) < 0.002


def brake_torques(fdm, key):
    return [fdm[f"tyre/{w}/{key}"] for w in WHEELS]


def test_each_wheel_has_its_own_brake_request():
    car = Car("tyre", speed=20.0, settle=0.5)
    fdm = car.fdm
    front_nm, rear_nm = fdm["driveline/par/brake_front_nm"], fdm["driveline/par/brake_rear_nm"]
    car.run(0.1, brake=0.4, rear_brake=0.0)
    assert brake_torques(fdm, "brake_request_nm") == pytest.approx([0.4 * front_nm, 0.4 * front_nm, 0.0, 0.0])
    car.run(0.1, brake=0.0, rear_brake=0.7)
    assert brake_torques(fdm, "brake_request_nm") == pytest.approx([0.0, 0.0, 0.7 * rear_nm, 0.7 * rear_nm])
    # automatic braking (AEB, cruise control) reaches all four wheels like the pedal
    fdm["/systems/BrakeController/automatic-norm"] = 0.5
    car.run(0.1)
    assert brake_torques(fdm, "service_brake_nm") == pytest.approx(
        [0.5 * front_nm, 0.5 * front_nm, 0.5 * rear_nm, 0.5 * rear_nm])


def test_the_handbrake_lever_locks_only_the_rear_wheels():
    car = Car("tyre", speed=50 * KMH, settle=0.5)
    fdm = car.fdm
    fdm["/systems/BrakeController/handbrake-norm"] = 1.0
    rows = car.run(1.0)
    assert brake_torques(fdm, "service_brake_nm") == [0.0] * 4    # past the hydraulics
    assert min(r["slip_ratio_bl"] for r in rows[-30:]) < -0.9
    assert min(r["slip_ratio_br"] for r in rows[-30:]) < -0.9
    assert min(r["slip_ratio_fl"] for r in rows) > -0.05
    assert rows[-1]["u"] < rows[0]["u"] - 2.0
    # held through a corner it swings the tail out
    car = Car("tyre", speed=50 * KMH, settle=0.5)
    car.run(1.5, steer=0.1, cruise=50 * KMH)
    yaw_before = abs(car.fdm["velocities/r-rad_sec"])
    car.fdm["/systems/BrakeController/handbrake-norm"] = 1.0
    rows = car.run(1.0, steer=0.1)
    assert max(abs(r["yaw_rate"]) for r in rows) > 1.5 * yaw_before


@pytest.mark.parametrize("forward", [0.2, -0.2])
def test_the_parking_brake_holds_on_a_slope_by_the_rear_wheels(forward):
    car = Car("tyre")
    car.fdm["/controls/gear/brake-parking"] = 1.0
    car.run(0.5)
    car.push(forward=forward)
    assert moved(car.run(30.0)) < 0.01
    fdm = car.fdm
    assert brake_torques(fdm, "service_brake_nm") == [0.0] * 4
    assert fdm["brakes/mechanical_rear_nm"] == pytest.approx(fdm["driveline/par/parking_nm"])


def test_the_parking_brake_switched_on_while_driving_brakes_all_four_wheels():
    car = Car("tyre", speed=60 * KMH, settle=0.5)
    fdm = car.fdm
    fdm["/controls/gear/brake-parking"] = 1.0
    rows = car.run(1.0)
    norm = fdm["driveline/par/epb_dynamic_norm"]
    assert brake_torques(fdm, "brake_request_nm") == pytest.approx([
        norm * fdm["driveline/par/brake_front_nm"]] * 2 + [norm * fdm["driveline/par/brake_rear_nm"]] * 2)
    assert fdm["brakes/mechanical_rear_nm"] == 0.0
    assert 0.4 < -mean(rows[30:], "ax_g") < 0.8
    assert max(abs(r["yaw_rate"]) for r in rows) < 0.02             # no rear lock, no spin
    car.run(5.0)
    assert abs(fdm["velocities/u-fps"]) < 0.01
    assert fdm["brakes/mechanical_rear_nm"] == pytest.approx(fdm["driveline/par/parking_nm"])
    assert fdm["brakes/service_front"] == 0.0                        # at rest the clamp takes over


def test_auto_hold_holds_on_a_slope_with_the_service_brakes():
    car = Car("tyre")
    car.fdm["/systems/BrakeController/hold-norm"] = 1.0
    car.push(forward=0.2)
    assert moved(car.run(30.0)) < 0.01
    assert min(brake_torques(car.fdm, "service_brake_nm")) > 0.0


@pytest.mark.parametrize("surface", [1.0, 0.6, 0.3])
def test_abs_keeps_the_wheels_rolling_and_stops_shorter(surface):
    locked, _ = stop("tyre", pedal=1.0, surface=surface, params=NO_ABS)
    with_abs, rows = stop("tyre", pedal=1.0, surface=surface)
    assert locked["front_locked"]
    assert not with_abs["front_locked"] and not with_abs["rear_locked"]
    # NHTSA measured 10 to 17 % shorter than careful braking without ABS on dry
    # concrete and wet asphalt (SAE 1999-01-1287, table 2); locking is worse still.
    assert with_abs["dist"] < locked["dist"] / 1.12
    if surface == 1.0:
        # Compare with a split that keeps both axles rolling.
        threshold, _ = stop("tyre", pedal=0.80, rear_pedal=0.90, params=NO_ABS)
        assert with_abs["dist"] < threshold["dist"] + 0.5


def test_abs_lets_the_car_steer_while_braking_hard():
    locked, _ = stop("tyre", pedal=1.0, steer=0.15, params=NO_ABS)
    with_abs, _ = stop("tyre", pedal=1.0, steer=0.15)
    assert with_abs["yaw_dps"] > 10.0
    assert with_abs["yaw_dps"] > 3.0 * locked["yaw_dps"]


def test_abs_stays_out_of_ordinary_braking():
    plain, _ = stop("tyre", pedal=0.4, params=NO_ABS)
    car = Car("tyre", speed=100 * KMH)
    rows, active = [], 0.0
    while not rows or abs(rows[-1]["u"]) >= 0.2:
        car.step(brake_front=0.4, brake_rear=0.4)
        rows.append(car.sample())
        active = max(active, car.fdm["abs/active"])
    assert active == 0.0
    assert moved(rows) == pytest.approx(plain["dist"], abs=0.01)


def test_abs_releases_coast_regen_and_leaves_the_handbrake_alone():
    car = Car("tyre", speed=60 * KMH, surface=0.3)
    car.run(0.5, brake=1.0)
    assert car.fdm["abs/active"] == 1.0
    assert car.fdm["driveline/motor_torque_nm"] == 0.0
    # it stays off until the brakes are released, and then builds up as after lifting off
    car.run(0.5, brake=0.05)
    assert car.fdm["abs/active"] == 0.0 and car.fdm["driveline/motor_torque_nm"] == 0.0
    car.run(0.05)
    assert -12.0 < car.fdm["driveline/motor_torque_nm"] < 0.0
    car.run(0.5)
    assert car.fdm["driveline/motor_torque_nm"] == pytest.approx(-24.0)
    # the lever bypasses the hydraulics: ABS does not stop it locking the rear wheels
    car = Car("tyre", speed=60 * KMH, settle=0.5)
    car.fdm["/systems/BrakeController/handbrake-norm"] = 1.0
    car.run(0.5)
    assert car.fdm["tyre/bl/slip_ratio"] < -0.9


@pytest.mark.parametrize("surface, pedals", [(1.0, range(0, 85, 5)), (0.6, range(0, 55, 5))])
def test_braking_never_takes_the_recuperation_away(surface, pedals):
    """UN R13-H 5.2.18.3: the brake pedal must not reduce the braking that releasing the accelerator gives."""
    last = 0.0
    for pedal in pedals:
        car = Car("tyre", speed=90 * KMH, surface=surface, params=regen(3), settle=0.7)
        decel = -mean(car.run(1.2, brake=pedal / 100)[72:], "ax_g")
        assert decel > last + 0.01, pedal
        last = decel
        if car.fdm["driveline/regen_off"] == 0.0:
            assert car.fdm["driveline/motor_torque_nm"] == pytest.approx(-70.0)


def test_the_hydraulics_take_over_what_abs_takes_from_the_motor():
    """UN R13-H 5.2.18.5 and 5.2.10: at least 75 % of it within 1 s."""
    car = Car("tyre", speed=80 * KMH, params=regen(3), settle=0.7)
    fdm = car.fdm
    front_nm, rear_nm = fdm["driveline/par/brake_front_nm"], fdm["driveline/par/brake_rear_nm"]
    before = -mean(car.run(0.5, brake=0.3)[30:], "ax_g")
    assert brake_torques(fdm, "service_brake_nm") == pytest.approx([0.3 * front_nm] * 2 + [0.3 * rear_nm] * 2)
    fdm["ground/static-friction-factor"] = 0.3                              # a patch of ice starts ABS
    car.run(0.3, brake=0.3)
    assert fdm["driveline/motor_torque_nm"] == 0.0
    fdm["ground/static-friction-factor"] = 1.0
    rows = car.run(1.0, brake=0.3)
    wheel_nm = 70.0 * fdm["driveline/par/gear"] / 4.0
    assert fdm["driveline/motor_torque_nm"] == 0.0
    assert brake_torques(fdm, "service_brake_nm") == pytest.approx(
        [0.3 * front_nm + wheel_nm] * 2 + [0.3 * rear_nm + wheel_nm] * 2)
    assert -mean(rows[90:], "ax_g") == pytest.approx(before, abs=0.01)


@pytest.mark.parametrize("surface", [0.3, 0.1])
def test_lifting_off_on_a_slippery_road(surface):
    """UN R13-H Annex 3, 1.2.9 to 1.2.10: at up to 120 km/h no wheel locks and the car stays stable."""
    car = Car("tyre", speed=120 * KMH, surface=surface, params=regen(3))
    car.run(1.0, throttle=0.3)
    heading = car.fdm["attitude/psi-deg"]
    rows = car.run(5.0)
    assert min(r["slip_ratio_" + w] for r in rows for w in WHEELS) > -0.1
    # The rule allows 120 deg of steering in the first 2 s. Nobody steers here, and the driver sits
    # on one side.
    assert abs((car.fdm["attitude/psi-deg"] - heading + 180.0) % 360.0 - 180.0) < 5.0
    assert max(abs(r["v"] / r["u"]) for r in rows) < math.tan(math.radians(3.0))


def split_grip_stop(params, steer_against_yaw):
    """Full braking from 80 km/h with the left wheels on asphalt and the right on ice.

    With steer_against_yaw, a driver holds the heading after 0.3 s, turning
    the wheel at most 18 deg/s and 6.75 deg at the road wheels.
    """
    grip = (1.0, 0.3, 1.0, 0.3)
    car = Car("tyre", speed=80 * KMH, params=params)
    fdm = car.fdm
    start, heading, steer, rows = fdm.get_sim_time(), 0.0, 0.0, []
    while fdm.get_sim_time() - start < 10.0 and fdm["velocities/u-fps"] * 0.3048 > 0.3:
        for unit, g in enumerate(grip):   # standalone JSBSim has one surface; seed each wheel's
            fdm[f"gear/unit[{unit}]/static-friction-factor"] = g
        if steer_against_yaw and fdm.get_sim_time() - start > 0.3:
            want = max(-0.15, min(0.15, -(1.5 * heading + 0.25 * fdm["velocities/r-rad_sec"])))
            steer += max(-0.4 * car.dt, min(0.4 * car.dt, want - steer))
        car.step(brake_front=1.0, brake_rear=1.0, steer=steer)
        row = car.sample()
        heading += row["yaw_rate"] * car.dt
        row["heading_deg"] = math.degrees(heading)
        row.update(("brake_" + w, fdm[f"tyre/{w}/service_brake_nm"]) for w in WHEELS)
        rows.append(row)
    return rows


def test_abs_on_split_grip_brakes_each_front_wheel_for_its_own_grip_and_stays_steerable():
    rows = split_grip_stop(NO_ESC, steer_against_yaw=True)
    middle = rows[len(rows) // 3]
    assert middle["brake_fl"] > 1.5 * middle["brake_fr"]         # asphalt side brakes harder
    assert middle["brake_bl"] == middle["brake_br"]             # rear pair: select low
    assert max(abs(r["heading_deg"]) for r in rows) < 10.0
    assert all(r["slip_ratio_" + w] > -0.9 for r in rows if r["u"] > 3.0 for w in WHEELS)
    # without ABS the locked wheels cannot steer and the car turns round
    locked = split_grip_stop(dict(NO_ABS, **NO_ESC), steer_against_yaw=True)
    assert max(abs(r["heading_deg"]) for r in locked) > 45.0


def test_abs_lets_split_grip_yaw_build_up_gradually():
    def heading_after_one_second(params):
        rows = split_grip_stop(params, steer_against_yaw=False)
        return abs(min(rows, key=lambda r: abs(r["t"] - rows[0]["t"] - 1.0))["heading_deg"])

    assert heading_after_one_second(NO_ESC) < 0.9 * heading_after_one_second(
        dict(NO_ESC, **{"abs/par/yaw_delay_start": 1.0}))


@pytest.mark.parametrize("params", [{}, REAR_DRIVE, FRONT_DRIVE])
def test_pulling_away_at_full_steering_lock(params):
    car = Car("tyre", params=params)
    car.run(2.0, brake=1.0, steer=0.9)
    rows = car.run(12.0, throttle=0.06, steer=0.9)
    assert rows[-1]["u"] > 0.3
    assert 2.8 < abs(rows[-1]["u"] / rows[-1]["yaw_rate"]) < 3.7     # geometric radius is 2.9 m


@pytest.mark.parametrize("hz", [60, 240])
def test_results_do_not_depend_on_the_fdm_rate(hz):
    dt = 1.0 / hz
    for wheel_inertia in (2.1, 0.9):
        params = {"tyre/par/wheel_inertia_kgm2": wheel_inertia}
        for run, key in ((lambda **kw: launch("tyre", surface=0.6, **kw), "time"),
                         (lambda **kw: stop("tyre", pedal=1.0, **kw), "dist"),
                         (lambda **kw: corner("tyre", 60, 0.2, **kw), "lat_g")):
            reference = run(params=params)[0][key]
            assert run(dt=dt, params=params)[0][key] == pytest.approx(reference, rel=0.08)


# --------------------------------------------------------------------------
# Traction control (Docs/ESC/tc-esc-engineering-manual.md, section 6)
# --------------------------------------------------------------------------
MU0 = dict((name, value) for name, value, _ in generate.TYRE_PARAMS)["mu0"]


@pytest.mark.parametrize("surface", [1.0, 0.3])
def test_traction_control_launches_faster_and_keeps_the_wheels_near_their_peak(surface):
    off = full_throttle(params=NO_TC, surface=surface)
    on = full_throttle(surface=surface)
    assert on[-1]["t"] <= 1.01 * off[-1]["t"]
    assert late_slip(on) < 1.5                        # the tyres start sliding past 1.5
    if surface < 1.0:
        assert late_slip(off) > 50.0                  # without TC the wheels spin freely
        friction_limit = 100 * KMH / (surface * MU0 * 9.80665)
        assert on[-1]["t"] < 1.15 * friction_limit
        assert on[-1]["t"] < 0.85 * off[-1]["t"]


@pytest.mark.parametrize("params", [{"driveline/par/front_torque_share": 0.3}, REAR_DRIVE])
def test_traction_control_keeps_a_rear_biased_car_straight_on_ice(params):
    off = full_throttle(params=dict(params, **NO_TC), surface=0.3, until_kmh=60, seconds=15)
    on = full_throttle(params=params, surface=0.3, until_kmh=60, seconds=15)
    assert max(abs(r["heading_deg"]) for r in off) > 90.0     # the spinning rear wheels turn it round
    assert on[-1]["u"] >= 60 * KMH
    assert max(abs(r["heading_deg"]) for r in on) < 15.0


def test_traction_control_stops_power_oversteer():
    assert power_in_a_bend(REAR_DRIVE) < 10.0


def test_differential_locks_brake_the_spinning_wheels_on_split_grip():
    off = full_throttle(params=NO_TC, grip=SPLIT_ICE, until_kmh=60, hold_heading=True)
    on = full_throttle(grip=SPLIT_ICE, until_kmh=60, hold_heading=True)
    # Without the locks the wheels on ice spin up until the motor reaches its
    # speed limit, which then cuts the torque of all four.
    assert late_slip(off, ("fr", "br")) > 50.0
    assert on[-1]["t"] < 0.4 * off[-1]["t"]
    assert late_slip(on, ("fr", "br")) < 1.6
    assert max(r["stab_brake_nm_fr"] for r in on) <= 1120.0
    assert min(r["drive_nm"] for r in on if 0.05 < r["t"] < 1.5) > 50.0
    middle = on[len(on) // 2]
    assert middle["stab_brake_nm_fr"] > 100.0 and middle["stab_brake_nm_br"] > 100.0
    assert middle["stab_brake_nm_fl"] == 0.0 and middle["stab_brake_nm_bl"] == 0.0
    # The drive force on the asphalt side pulls the car round; a driver holds it
    # (left alone it turns about 30 deg by 60 km/h, which stability control
    # is to take on).
    assert max(abs(r["heading_deg"]) for r in on) < 5.0


def test_differential_locks_engage_only_at_low_speed_and_never_against_the_brake_pedal():
    # ESC shares the brake output and can correct split-grip yaw above the lock cutout.
    # not above 40 km/h: the motor alone takes the spinning wheels
    rows = full_throttle(car=Car("tyre", speed=50 * KMH, params=NO_ESC), grip=SPLIT_ICE, seconds=2.0)
    assert max(r["stab_brake_nm_" + w] for r in rows for w in WHEELS) == 0.0
    assert any(r["tc_active"] for r in rows)
    # engaged below 40 km/h, they cut out at 80 km/h
    rows = full_throttle(params=NO_ESC, grip=SPLIT_ICE, until_kmh=90)
    assert max(r["stab_brake_nm_" + w] for r in rows if r["u"] < 70 * KMH for w in WHEELS) > 500.0
    assert max(r["stab_brake_nm_" + w] for r in rows if r["u"] > 80.5 * KMH for w in WHEELS) == 0.0
    # pressing the brake pedal releases them at once (VW SSP 374)
    car = Car("tyre", params=NO_ESC)
    full_throttle(car=car, grip=SPLIT_ICE, seconds=1.0)
    assert max(car.fdm[f"tyre/{w}/stab_brake_nm"] for w in WHEELS) > 100.0
    for _ in range(3):
        car.step(throttle=1.0, brake_front=0.1, brake_rear=0.1)
    assert max(car.fdm[f"tyre/{w}/stab_brake_nm"] for w in WHEELS) == 0.0


def test_hot_brake_discs_fade_the_differential_locks_out():
    def launch_with_discs_at(temp_c):
        car = Car("tyre")
        rows = []
        for _ in range(int(2.0 / car.dt)):
            for unit, g in enumerate(SPLIT_ICE):
                car.fdm[f"gear/unit[{unit}]/static-friction-factor"] = g
            for w in WHEELS:
                car.fdm[f"tyre/{w}/disc_temp_c"] = max(temp_c, car.fdm[f"tyre/{w}/disc_temp_c"])
            car.step(throttle=1.0)
            rows.append(car.sample())
        return rows

    cold, hot = launch_with_discs_at(20.0), launch_with_discs_at(600.0)
    assert max(r["stab_brake_nm_fr"] for r in cold) > 500.0
    assert max(r["stab_brake_nm_" + w] for r in hot for w in WHEELS) == 0.0
    assert hot[-1]["u"] < 0.5 * cold[-1]["u"]          # the motor alone has to hold the ice side back


def test_drag_torque_control_keeps_coast_regen_from_locking_the_driven_wheels():
    def worst_braking_slip(params):
        car = Car("tyre", speed=40 * KMH, surface=0.1, params=dict(params, **{"driveline/par/coast_low_nm": 300.0}))
        car.run(0.5)
        worst = 0.0
        for _ in range(int(2.5 / car.dt)):
            car.step()
            worst = max(worst, max(car.fdm[f"tyre/{w}/tc_brake_slip"] for w in WHEELS))
        return worst

    assert worst_braking_slip(NO_TC) > 3.0
    assert worst_braking_slip({}) < 0.7


def test_traction_control_works_in_reverse():
    off = full_throttle(params=NO_TC, surface=0.3, until_kmh=20, direction=-1.0)
    on = full_throttle(surface=0.3, until_kmh=20, direction=-1.0)
    assert on[-1]["u"] <= -20 * KMH
    assert on[-1]["t"] < off[-1]["t"]
    assert late_slip(on) < 1.5


def test_traction_control_stays_out_of_moderate_driving():
    car = Car("tyre")
    rows = car.run(6.0, throttle=0.3)
    _, bend = corner("tyre", 60, 0.1)
    assert not any(r["tc_active"] for r in rows + bend)


@pytest.mark.parametrize("hz", [60, 240])
def test_traction_control_does_not_depend_on_the_fdm_rate(hz):
    for kw in (dict(surface=0.3), dict(grip=SPLIT_ICE, until_kmh=60)):
        reference = full_throttle(**kw)[-1]["t"]
        assert full_throttle(dt=1.0 / hz, **kw)[-1]["t"] == pytest.approx(reference, rel=0.08)


# --------------------------------------------------------------------------
# Stability control (Docs/ESC/tc-esc-engineering-manual.md, section 7)
# --------------------------------------------------------------------------
def fmvss_126_a():
    """A, the steering wheel angle for 0.3 g at 80 km/h: mean of both directions (S7.6)."""
    return round(sum(abs(slowly_increasing_steer(sign)) for sign in (1.0, -1.0)) / 2.0, 1)


def fmvss_126_failures(params):
    """Sine with dwell runs of both series that miss S5.2.1 to S5.2.3."""
    a = fmvss_126_a()
    failures = []
    for sign in (1.0, -1.0):
        for amplitude, run in sine_with_dwell_series(a, sign, params=params):
            if not run["stable"] or (amplitude >= 5.0 * a and run["lateral_1_07"] < 1.83):
                failures.append((sign, amplitude, run["yaw_1_0"], run["yaw_1_75"], run["lateral_1_07"]))
    return failures


def test_stability_control_passes_the_fmvss_126_sine_with_dwell():
    assert 15.0 < fmvss_126_a() < 25.0
    # without ESC the car turns round from 5A on
    assert len(fmvss_126_failures(NO_ESC)) > 10
    assert fmvss_126_failures({}) == []


def test_stability_control_stays_out_of_the_linear_range_and_straight_driving():
    # Bosch: up to 4 m/s^2 of lateral acceleration a car responds linearly
    for kmh in (40, 80, 120):
        u = kmh * KMH
        for ay in (2.0, 4.0):
            _, rows = corner("tyre", kmh, (2.48 / u ** 2) * ay / math.radians(45.0))
            assert not any(r["esc_active"] for r in rows)
    assert not any(r["esc_active"] for r in sine_with_dwell(2.0 * fmvss_126_a())["rows"])
    assert not any(r["esc_active"] for r in full_throttle())
    assert not any(r["esc_active"] for r in stop("tyre", pedal=1.0)[1])


def test_stability_control_slows_an_understeering_car_and_tightens_its_line():
    def steady(params):
        car = Car("tyre", speed=90 * KMH, params=params)
        tail = car.run(6.0, steer=0.4, cruise=90 * KMH)[-120:]
        speed = math.hypot(mean(tail, "u"), mean(tail, "v"))
        return speed, speed ** 2 / (mean(tail, "ny", abs) * 9.80665)

    off, on = steady(NO_ESC), steady({})
    assert on[0] < off[0] - 10 * KMH         # slower
    assert on[1] < 0.8 * off[1]              # tighter path


def test_stability_control_stops_power_oversteer_without_traction_control():
    assert power_in_a_bend(dict(REAR_DRIVE, **NO_TC)) < 15.0       # over 45 deg without ESC


def test_stability_control_holds_split_grip_yaw_without_a_driver():
    # braking: the asphalt side's pressure is let off while the car turns too much
    off = split_grip_stop(NO_ESC, steer_against_yaw=False)
    on = split_grip_stop({}, steer_against_yaw=False)
    assert max(abs(r["heading_deg"]) for r in off) > 90.0
    assert max(abs(r["heading_deg"]) for r in on) < 45.0
    held_off = split_grip_stop(NO_ESC, steer_against_yaw=True)
    held_on = split_grip_stop({}, steer_against_yaw=True)
    assert moved(held_on) < 1.03 * moved(held_off)       # with a driver it costs no stopping distance
    # accelerating: the motor torque cut takes some of the pull out (a driver holds it all)
    off = full_throttle(params=NO_ESC, grip=SPLIT_ICE, until_kmh=60)
    on = full_throttle(grip=SPLIT_ICE, until_kmh=60)
    assert max(abs(r["heading_deg"]) for r in off) > 25.0
    assert max(abs(r["heading_deg"]) for r in on) < 0.85 * max(abs(r["heading_deg"]) for r in off)
    assert on[-1]["t"] < 1.5 * off[-1]["t"]


def test_stability_control_is_off_below_20_kmh_and_in_reverse():
    car = Car("tyre", speed=15 * KMH)
    rows = car.run(3.0, steer=0.6, cruise=15 * KMH)
    assert not any(r["esc_active"] for r in rows)
    car = Car("tyre", params={"driveline/in/direction": -1.0})
    car.run(4.0, throttle=1.0)
    assert car.fdm["velocities/u-fps"] * 0.3048 < -20 * KMH
    rows = car.run(2.0, throttle=1.0, steer=0.3)
    assert not any(r["esc_active"] for r in rows)


@pytest.mark.parametrize("hz", [60, 240])
def test_stability_control_does_not_depend_on_the_fdm_rate(hz):
    a = fmvss_126_a()
    for amplitude in (5.0 * a, 270.0):
        run = sine_with_dwell(amplitude, dt=1.0 / hz)
        assert run["stable"]
        assert run["lateral_1_07"] == pytest.approx(sine_with_dwell(amplitude)["lateral_1_07"], rel=0.08)


def test_stability_control_reference_uses_this_cars_characteristic_speed():
    gradient, v_char = characteristic_speed(80.0)
    assert 0.0 < gradient < 1.0                               # nearly neutral, slightly understeering
    parameter = dict((n, v) for n, v, _ in generate.ESC_PARAMS)["v_char_mps"]
    assert parameter == pytest.approx(v_char, rel=0.1)


# --------------------------------------------------------------------------
# 2D Pedal Map & Drive Modes
# --------------------------------------------------------------------------
def test_drive_modes_limit_power_and_shape_full_throttle_launch():
    perf, _ = launch("tyre", params={"driveline/in/drive_mode": 1.0})
    comfort, _ = launch("tyre", params={"driveline/in/drive_mode": 0.65})
    eco, _ = launch("tyre", params={"driveline/in/drive_mode": 0.4})
    assert perf["reached"] and comfort["reached"] and eco["reached"]
    assert perf["time"] < comfort["time"] < eco["time"]

    # High-speed full throttle must respect each mode's power cap (375 / 210 / 112.5 kW)
    for mode, expected_kw in ((1.0, 375.0), (0.65, 210.0), (0.4, 112.5)):
        car = Car("tyre", speed=120 * KMH, settle=0.5, params={"driveline/in/drive_mode": mode})
        car.run(0.8, throttle=1.0)
        shaft_kw = car.fdm["driveline/drive_torque_nm"] * car.fdm["driveline/motor_rad_sec"] / 1000.0
        assert shaft_kw == pytest.approx(expected_kw, rel=0.05)


def test_pedal_map_rolls_off_with_speed_at_partial_throttle():
    low_speed = Car("tyre", speed=10 * KMH, settle=0.5, params={"driveline/in/drive_mode": 0.65})
    high_speed = Car("tyre", speed=120 * KMH, settle=0.5, params={"driveline/in/drive_mode": 0.65})
    low_speed.run(0.6, throttle=0.3)
    high_speed.run(0.6, throttle=0.3)
    assert low_speed.fdm["driveline/request_torque_nm"] > high_speed.fdm["driveline/request_torque_nm"] * 1.3


def test_tip_in_rate_limiter_ramps_smoothly_for_keyboard_taps():
    # A brief 0.1 s full-throttle tap in Low Power ramps gently instead of snapping to 184 N m
    car = Car("tyre", speed=5 * KMH, settle=0.5, params={"driveline/in/drive_mode": 0.4})
    car.run(0.1, throttle=1.0)
    assert 35.0 < car.fdm["driveline/request_torque_nm"] < 70.0
    car.run(0.5, throttle=1.0)
    assert car.fdm["driveline/request_torque_nm"] == pytest.approx(184.0, rel=0.05)
