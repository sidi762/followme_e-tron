"""Reproduce the dry tyre calibration from KIT's 'Determination of tire properties - Data.zip'.

Run with the archive path as the only argument. Requires NumPy and SciPy.
"""
import argparse
from collections import defaultdict
from io import StringIO
from pathlib import Path
from zipfile import ZipFile

import numpy as np
from scipy.optimize import least_squares, minimize_scalar

from generate import LOAD_CURVES, TEST_LOADS_N, TYRE_PARAMS


def fit_combined(mode, index, rows):
    """Fit both force components to the 1 and 5 degree sweeps together.

    TYDEX W angles are the recorded angles, not the nominal file labels.
    Only the pure SIDE sweeps need the per-run zero correction below.
    """
    load = TEST_LOADS_N[index]
    k = np.abs(rows[:, 5]) * 0.0001
    t = np.tan(np.deg2rad(rows[:, 6] * 0.01))
    px = LOAD_CURVES[mode + "_peak_slip"][index]
    py = LOAD_CURVES["side_peak_slip"][index]
    mx = LOAD_CURVES[mode + "_peak_mu"][index]
    my = LOAD_CURVES["side_peak_mu"][index]
    cx = LOAD_CURVES[mode + "_shape"][index]
    cy = LOAD_CURVES["side_shape"][index]
    pure_x = np.sin(cx * np.arctan(np.tan(np.pi / (2*cx)) * k / px))
    pure_y = np.sin(cy * np.arctan(np.tan(np.pi / (2*cy)) * t / py))
    params = {name: value for name, value, _ in TYRE_PARAMS}
    sigma = np.hypot(k, t)
    onset = params["slide_start"] * sigma / np.hypot(k/px, t/py)
    slide = np.clip((sigma - onset) / (1 - onset), 0, 1)
    sliding = slide * params["slide_ratio"] * LOAD_CURVES["brake_peak_mu"][index] / sigma

    def errors(coefficients):
        a, b, c, d, g = coefficients
        x = pure_x / np.sqrt(1 + t*t * (a*a + g*g/(1 + (57.296*t)**2) + b*b/(1 + (k*c)**2)))
        y = pure_y / np.sqrt(1 + (k*d)**2)
        scale = (1 - slide) / np.maximum(1, np.hypot(x, y))
        return np.r_[mx*x*scale + sliding*k - abs(rows[:, 1])/load,
                     my*y*scale + sliding*t + rows[:, 0]/load]

    # Keep attenuation non-negative and the rate and large-angle term
    # bounded where two angle sweeps alone poorly constrain the asymptote.
    fit = least_squares(errors, [7, 11, 15, 10, 18], bounds=([2, 0, 1, 1, 0], [30, 50, 60, 50, 65]))
    rms = np.sqrt(np.mean(fit.fun.reshape(2, -1)**2, axis=1))
    print(f"COMB {mode:5s} {load:4d} N  {fit.x.round(5)}  RMS(Fx,Fy)/Fz={rms.round(4)}")
    stored = [LOAD_CURVES[f"{mode}_{key}"][index] for key in "abcdg"]
    np.testing.assert_allclose(stored, fit.x, atol=0.0001, rtol=0)


def verify_combined(combined):
    """Replay the same samples through the generated wheel channel, including the solver."""
    from sim import TyreRig

    rig = TyreRig()
    errors = []
    for (_, load), sweeps in combined.items():
        for row in np.vstack(sweeps):
            # Positive TYDEX W slip angle produces negative Fy.
            point = rig.measure(load, row[5] * 0.0001, -row[6] * 0.01)
            errors.append(((point["fx_n"] - row[1]) / load, (point["fy_n"] - row[0]) / load))
    rms = np.sqrt(np.mean(np.square(errors), axis=0))
    print(f"JSBSim COMB {len(errors)} points, RMS(Fx,Fy)/Fz={rms.round(5)}")
    assert len(errors) == 330 and np.all(rms < 0.04)


def fit_archive(archive, verify=False):
    samples = defaultdict(list)
    peaks = defaultdict(list)
    combined = defaultdict(list)
    radii = []
    for path in archive.namelist():
        if "/TDX W/" not in path or "_0G_" not in path:
            continue
        name = Path(path).name
        if name.startswith("KIT_SIDE_") and name.endswith(".TDX"):
            mode = "side"
        elif name.startswith(("KIT_LONG_", "KIT_COMB_")) and name.endswith((".TDB", ".TDA")):
            mode = "brake" if name.endswith(".TDB") else "drive"
        else:
            continue
        header, body = archive.read(path).decode("latin1").split("**MEASURDATA")
        values = np.loadtxt(StringIO(body.split("**END")[0]))
        load = int(values[0, 2])
        if name.startswith("KIT_COMB_"):
            keep = values[:, 5] <= 0 if mode == "brake" else values[:, 5] >= 0
            combined[mode, load].append(values[keep])
            continue
        if mode == "side":
            force = values[:, 0]
            angle = values[:, 6] * 0.01  # hundredths of a degree
            # Centre each sweep on its own interpolated zero-force angle.
            i, = np.flatnonzero(np.diff(np.signbit(force)))
            zero = angle[i] - force[i] * (angle[i + 1] - angle[i]) / (force[i + 1] - force[i])
            slip = -np.tan(np.deg2rad(angle - zero))
            keep = slip != 0
        else:
            force = values[:, 1]
            slip = values[:, 5] * 0.0001  # hundredths of a percent to ratio
            keep = slip < 0 if mode == "brake" else slip > 0
            if load == 4000:
                radius_line = next(line for line in header.splitlines() if line.startswith("KROLRAD"))
                radii.append(float(radius_line.split()[-1]))
        slip_abs = np.abs(slip[keep])
        mu = np.sign(slip[keep]) * force[keep] / values[keep, 2]
        peak = np.argmax(mu)
        peaks[mode, load].append((mu[peak], slip_abs[peak]))
        samples[mode, load].append(np.column_stack((slip_abs, mu)))

    for mode in ("drive", "brake", "side"):
        for j, load in enumerate(TEST_LOADS_N):
            assert len(peaks[mode, load]) == 2
            peak_mu, peak_slip = np.mean(peaks[mode, load], axis=0)
            slip, mu = np.concatenate(samples[mode, load]).T

            def mean_square_error(c):
                b = np.tan(np.pi / (2 * c))
                prediction = peak_mu * np.sin(c * np.arctan(b * slip / peak_slip))
                return np.mean((prediction - mu)**2)

            fit = minimize_scalar(mean_square_error, bounds=(1.01, 1.99), method="bounded",
                                  options={"xatol": 1e-10})
            print(f"{mode:5s} {load:4d} N   mu={peak_mu:.6f}   slip={peak_slip:.6f}"
                  f"   C={fit.x:.6f}   RMS(F/Fz)={np.sqrt(fit.fun):.4f}")
            stored = [LOAD_CURVES[f"{mode}_{key}"][j] for key in ("peak_mu", "peak_slip", "shape")]
            np.testing.assert_allclose(stored, [peak_mu, peak_slip, fit.x], atol=0.00001, rtol=0)
    assert len(radii) == 4
    print(f"4000 N rolling radius: {np.mean(radii):.5f} m")
    radius = next(value for name, value, _ in TYRE_PARAMS if name == "radius_m")
    np.testing.assert_allclose(radius, np.mean(radii), rtol=0, atol=1e-8)
    for j, load in enumerate(TEST_LOADS_N):
        for mode in ("brake", "drive"):
            assert len(combined[mode, load]) == 2
            fit_combined(mode, j, np.vstack(combined[mode, load]))
        maximum = max(np.max(np.abs(a[:, 6])) for mode in ("brake", "drive") for a in combined[mode, load])
        np.testing.assert_allclose(LOAD_CURVES["comb_angle_deg"][j], maximum * 0.01)
    if verify:
        verify_combined(combined)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("zip_path", type=Path)
    parser.add_argument("--verify-jsbsim", action="store_true", help="also replay combined slip in JSBSim")
    args = parser.parse_args()
    with ZipFile(args.zip_path) as source:
        fit_archive(source, args.verify_jsbsim)
