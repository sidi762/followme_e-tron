#!/usr/bin/env python3
"""Write the finish of each livery into its alpha channel (see pbr-paint-common.glsl).

The colors stay as they are. Run it again after adding or changing a livery;
one that is missing here is solid gloss paint. Needs numpy and Pillow."""
import os
import numpy as np
from PIL import Image, ImageFilter

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '../../Models/Liveries/FollowmeEV/')
SOLID, METALLIC, MATTE, BARE = 255, 128, 64, 16
FINISH = {'Silver': METALLIC, 'gold': METALLIC, 'blue': METALLIC, 'dark blue': METALLIC, 'purple': METALLIC, 'gulf_blue': METALLIC,
          'lava_orange': METALLIC, 'Pink1206': METALLIC, 'marble-blue': METALLIC, 'red': METALLIC, 'Offroad_gold': METALLIC, 'Offroad_gulf_blue': METALLIC,
          'Offroad_lava_orange': METALLIC, 'Offroad_military': MATTE, 'military': MATTE, '07_Camouflage': MATTE}
# liveries whose dark grey lower body is unpainted plastic
CLADDING = {'Yellow(Default)': 72, 'Offroad_gold': None, 'Offroad_gulf_blue': None, 'Offroad_lava_orange': None, 'Offroad_military': None}

for name in sorted(f[:-4] for f in os.listdir(ROOT) if f.endswith('.png')):
    im = Image.open(ROOT + name + '.png'); rgb = np.asarray(im.convert('RGB')).astype(int)
    a = np.full(rgb.shape[:2], FINISH.get(name, SOLID), np.uint8)
    if name in CLADDING:
        grey = (np.ptp(rgb, axis=2) < 14) & (np.abs(rgb.mean(2) - 70) < 26)
        # specks inside the cladding belong to it, lone dark pixels elsewhere do not
        m = Image.fromarray((grey * 255).astype(np.uint8)).filter(ImageFilter.MedianFilter(7)); a[np.asarray(m) > 127] = BARE
    if a.min() == 255 and im.mode == 'RGB': continue
    if im.mode == 'RGBA' and np.array_equal(np.asarray(im)[..., 3], a): continue
    Image.fromarray(np.dstack([rgb.astype(np.uint8), a])).save(ROOT + name + '.png', optimize=True)
    print('%-20s' % name, 'solid' if a.max() == 255 else a.max(), 'bare plastic on %.0f %%' % (100 * (a == BARE).mean()) if (a == BARE).any() else '')
