#!/usr/bin/env python3
"""Шаг 5. Записать поток камеры в .bag, чтобы потом отлаживать код без камеры.

    python examples/record_bag.py --seconds 10 --out recording.bag
    python examples/live_view.py --bag recording.bag      # воспроизведение
    python examples/capture.py   --bag recording.bag --count 20

.bag также открывается в RealSense Viewer (File -> Load Recorded Sequence).
Запись идёт «сырая» (до фильтров), ~100-200 МБ за 10 с при 848x480@30 с RGB.
"""

import argparse
import time

import _common  # noqa: F401
from _common import add_camera_args, make_camera


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    add_camera_args(p)
    p.add_argument("--seconds", type=float, default=10.0)
    p.add_argument("--out", default="recording.bag")
    args = p.parse_args()
    if args.bag:
        p.error("--bag и запись одновременно не поддерживаются")

    with make_camera(args, record_to=args.out) as cam:
        t0 = time.time()
        n = 0
        while time.time() - t0 < args.seconds:
            cam.get_frames()
            n += 1
        print(f"Записано {n} кадров за {args.seconds:.0f} с в {args.out}")


if __name__ == "__main__":
    main()
