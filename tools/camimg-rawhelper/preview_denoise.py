#!/usr/bin/env python3
"""Render the denoise pipeline's float32 camera-RGB output to a viewable PNG.

Usage:
    python3 preview_denoise.py <denoised.f32> <meta.json> <out.png> [crop]

The pipeline writes linear camera RGB in the sensor's own orientation. White balance,
camera->XYZ and XYZ->sRGB are applied here only to make the result inspectable; they are
not part of the denoise algorithm and are deliberately kept out of the Core ML pipeline.
"""
import json
import sys
from pathlib import Path

import numpy as np
from PIL import Image

XYZ_TO_SRGB = np.array([
    [3.2404542, -1.5371385, -0.4985314],
    [-0.9692660, 1.8760108, 0.0415560],
    [0.0556434, -0.2040259, 1.0572252],
])


def main() -> None:
    src, meta_path, dst = (Path(p) for p in sys.argv[1:4])
    crop = int(sys.argv[4]) if len(sys.argv) > 4 else 0
    meta = json.loads(meta_path.read_text())
    w, h = meta["width"], meta["height"]
    rgb = np.fromfile(src, dtype="<f4").reshape(h, w, 3).astype(np.float64)

    # The camera matrix from the helper is DNG-sense: camera from XYZ.
    c2x = np.array(meta["calibration"]["camera_from_xyz"], dtype=np.float64).reshape(3, 3)
    x2c = np.linalg.inv(c2x)
    # The pipeline's gain match already returns the camera RGB to the source's
    # relative white balance. Applying cam_mul again makes the preview magenta;
    # keep the extra white balance opt-in via the --wb argument.
    use_wb = "--wb" in sys.argv[3:]
    mul = np.array(meta["levels"]["cam_mul"][:3], dtype=np.float64)
    mul = mul / mul[1]

    if crop:
        rgb = rgb[:crop, :crop]

    wb = rgb * mul if use_wb else rgb
    xyz = wb @ x2c.T
    srgb = xyz @ XYZ_TO_SRGB.T
    srgb = np.clip(srgb, 0, 1)
    # Filmic-ish display transform: a plain 1/2.2 gamma clips most highlights.
    out = np.where(srgb <= 0.0031308, srgb * 12.92,
                   1.055 * np.power(srgb, 1 / 2.4) - 0.055)
    Image.fromarray((np.clip(out, 0, 1) * 255).astype(np.uint8), "RGB").save(dst)
    print(f"{dst}: {out.shape[1]}x{out.shape[0]}")


if __name__ == "__main__":
    main()
