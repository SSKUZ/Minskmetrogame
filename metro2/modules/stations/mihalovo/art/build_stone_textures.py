"""Reproducible seamless stone albedo maps; no tile joints or architectural imagery.
Offline asset preparation only. Requires numpy and Pillow; runtime has no Python dependency.
Colours are photo-based estimates, not measured material samples.
"""
from pathlib import Path
import numpy as np
from PIL import Image

SIZE = 256
# filename, seed, sRGB base, grain contrast
STONES = [
    ('granite_light.png', 10638, (196, 191, 173), 5.0),
    ('granite_dark.png', 10634, (69, 71, 64), 5.0),
    ('wall_granite_clean.png', 10630, (57, 59, 52), 5.5),
    ('wall_marble_clean.png', 10628, (214, 208, 190), 2.8),
    ('stair_granite_clean.png', 10636, (183, 180, 164), 4.5),
]

def smooth_periodic(values, sigma):
    freq = np.fft.fftfreq(SIZE)
    power = freq[:, None] ** 2 + freq[None, :] ** 2
    return np.fft.ifft2(np.fft.fft2(values) * np.exp(-2 * np.pi**2 * sigma**2 * power)).real

def make_stone(seed, base, contrast):
    rng = np.random.default_rng(seed)
    raw = rng.standard_normal((SIZE, SIZE))
    grain = smooth_periodic(raw, 0.65)
    grain /= grain.std()
    aggregate = smooth_periodic(rng.standard_normal((SIZE, SIZE)), 2.0)
    aggregate /= aggregate.std()
    quartz = np.maximum(aggregate - 1.2, 0) * 4.0
    mica = np.maximum(-grain - 1.65, 0) * 5.5
    broad = smooth_periodic(rng.standard_normal((SIZE, SIZE)), 10)
    broad /= broad.std()
    luminance = grain * contrast + aggregate * contrast * 0.35 + quartz - mica + broad * 1.2
    image = np.array(base)[None, None, :] + luminance[:, :, None]
    image += rng.standard_normal((SIZE, SIZE, 3)) * 0.7
    return Image.fromarray(np.uint8(np.clip(image, 0, 255)), 'RGB')

if __name__ == '__main__':
    for filename, seed, base, contrast in STONES:
        make_stone(seed, base, contrast).save(Path(__file__).parent / filename, optimize=True)
