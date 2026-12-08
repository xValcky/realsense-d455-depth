#!/usr/bin/env python3
"""Шаг 4. Снять кадр и сохранить облако точек в PLY (MeshLab / CloudCompare / Open3D).

    python examples/pointcloud.py --out cloud.ply --stride 2 --max-dist 4
"""

import argparse

import _common  # noqa: F401
from _common import add_camera_args, make_camera

from realsense_depth import depth_to_pointcloud, save_ply  # noqa: E402


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    add_camera_args(p)
    p.add_argument("--out", default="cloud.ply")
    p.add_argument("--stride", type=int, default=1, help="брать каждый N-й пиксель (меньше точек)")
    p.add_argument("--frames", type=int, default=10,
                   help="сколько кадров прогнать перед снимком (стабилизация temporal-фильтра)")
    args = p.parse_args()

    with make_camera(args) as cam:
        for _ in range(max(args.frames, 1)):
            b = cam.get_frames()

    points, colors = depth_to_pointcloud(
        b.depth, b.intrinsics, b.depth_scale,
        color=b.color if b.aligned_to_color else None,
        stride=args.stride, max_m=args.max_dist,
    )
    save_ply(args.out, points, colors)
    print(f"Сохранено {len(points)} точек в {args.out}")


if __name__ == "__main__":
    main()
