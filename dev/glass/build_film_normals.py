"""Bake mean film slope (RG) and its spread across a small pupil (BA)."""
from pathlib import Path

import numpy as np
from PIL import Image


SIZE = 512
TILE_M = 0.72
TEXEL_M = TILE_M / SIZE


def smooth_noise(rng, width, length):
    """Periodic noise with correlation lengths in metres."""
    f = np.fft.fftfreq(SIZE, TEXEL_M)
    falloff = (width * f[None, :])**2 + (length * f[:, None])**2
    spectrum = np.fft.fft2(rng.normal(size=(SIZE, SIZE)))
    field = np.fft.ifft2(spectrum * np.exp(-2 * np.pi**2 * falloff)).real
    return (field - field.mean()) / field.std()


def film_height(rng):
    y, x = np.mgrid[:SIZE, :SIZE] / SIZE
    pockets = np.clip(0.60 + 0.33 * smooth_noise(rng, 0.019, 0.035), 0.1, 1.4)
    height = pockets * (0.00014 * smooth_noise(rng, 0.0030, 0.0070)
                        + 0.00012 * smooth_noise(rng, 0.0012, 0.0018))

    # Local runs join the sheet between impacts. Their ends taper out, so a
    # long straight edge in the scene only bends where it crosses moving water.
    for _ in range(150):
        cx, cy = rng.random(2)
        dy = ((y - cy + 0.5) % 1.0 - 0.5) * TILE_M
        cx += rng.uniform(0.002, 0.012) * np.sin(4 * np.pi * y + rng.uniform(0, 2*np.pi))
        dx = ((x - cx + 0.5) % 1.0 - 0.5) * TILE_M
        width = rng.uniform(0.0015, 0.0045)
        length = rng.uniform(0.014, 0.060)
        height += rng.uniform(0.00025, 0.00080) * np.exp(-0.5 * ((dx/width)**2 + (dy/length)**2))
    return height


def pupil_average(field):
    # The camera is focused on the road. Rays arriving across its pupil pass
    # through slightly different parts of the near water surface.
    total = np.zeros_like(field)
    weight_sum = 0.0
    for y in range(-2, 3):
        for x in range(-2, 3):
            weight = max(0.0, 1.0 - (x*x + y*y) / 5.0)
            if weight:
                total += weight * np.roll(field, (y, x), axis=(0, 1))
                weight_sum += weight
    return total / weight_sum


def main():
    height = film_height(np.random.default_rng(412))
    sx = (np.roll(height, -1, 1) - np.roll(height, 1, 1)) / (2 * TEXEL_M)
    sy = (np.roll(height, -1, 0) - np.roll(height, 1, 0)) / (2 * TEXEL_M)
    mx, my = pupil_average(sx), pupil_average(sy)
    xx = pupil_average(sx*sx) - mx*mx
    yy = pupil_average(sy*sy) - my*my
    xy = pupil_average(sx*sy) - mx*my
    # Principal spread of the transmitted rays. The runtime needs only one
    # filtered lookup for both the mean direction and the two flanking rays.
    angle = 0.5 * np.arctan2(2*xy, xx - yy)
    spread = np.sqrt(np.maximum(0.0, 0.5 * (xx + yy + np.hypot(xx - yy, 2*xy))))
    moments = np.stack((mx, my, spread*np.cos(angle), spread*np.sin(angle)), axis=-1)
    packed = np.rint(255 * np.clip(0.5 + 0.5 * moments / 0.16, 0, 1)).astype('uint8')
    output = Path(__file__).resolve().parents[2] / 'Models/Effects/glass/film-slopes.png'
    Image.fromarray(packed[::-1]).save(output)


if __name__ == '__main__':
    main()
