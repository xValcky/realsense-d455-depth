#!/usr/bin/env python3
"""Шаг 3. Сохранить N кадров (глубина + RGB + метаданные) на диск. Работает без дисплея.

    python examples/capture.py --count 10 --interval 0.5 --out captures/

Для каждого кадра создаются: *_depth.npy (uint16), *_depth.png (16 бит),
*_depth_vis.png, *_color.png, *_meta.json (depth_scale и intrinsics).
Загрузка обратно:
    import numpy as np, json
    depth = np.load("frame_00000_depth.npy")
    scale = json.load(open("frame_00000_meta.json"))["depth_scale"]
    meters = depth * scale
"""

import argparse
import time

import _common  # noqa: F401
from _common import add_camera_args, make_camera

from realsense_depth import depth_stats  # noqa: E402
from realsense_depth.io_utils import save_capture  # noqa: E402


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    add_camera_args(p)
    p.add_argument("--count", type=int, default=5, help="сколько кадров сохранить")
    p.add_argument("--interval", type=float, default=0.0, help="пауза между кадрами, с")
    p.add_argument("--out", default="captures", help="папка для сохранения")
    args = p.parse_args()

    with make_camera(args) as cam:
        for i in range(args.count):
            b = cam.get_frames()
            meta = save_capture(args.out, b, index=i)
            st = depth_stats(b.depth, b.depth_scale)
            print(f"[{i + 1}/{args.count}] {b.depth.shape[1]}x{b.depth.shape[0]}, "
                  f"валидно {st['valid_ratio'] * 100:.1f}%, медиана {st['median_m'] or 0:.2f} м -> "
                  f"{', '.join(meta['files'].values())}")
            if args.interval > 0 and i + 1 < args.count:
                time.sleep(args.interval)
    print(f"Готово. Файлы в {args.out}/")


if __name__ == "__main__":
    main()
