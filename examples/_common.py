"""Общие аргументы командной строки для примеров."""

import argparse
import logging
import os
import sys
from pathlib import Path

# Позволяет запускать примеры из любой папки без `pip install -e .`
ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

logging.basicConfig(level=logging.INFO, format="%(levelname)s: %(message)s")


def add_camera_args(p: argparse.ArgumentParser) -> argparse.ArgumentParser:
    g = p.add_argument_group("камера")
    g.add_argument("--width", type=int, default=848, help="ширина кадра (по умолчанию 848)")
    g.add_argument("--height", type=int, default=480, help="высота кадра (по умолчанию 480)")
    g.add_argument("--fps", type=int, default=30, choices=[5, 6, 15, 30, 60, 90])
    g.add_argument("--serial", help="серийный номер камеры, если их несколько")
    g.add_argument("--no-color", action="store_true", help="только глубина, без RGB")
    g.add_argument("--no-align", action="store_true", help="не выравнивать глубину по RGB")
    g.add_argument("--no-filters", action="store_true", help="отключить пост-фильтры глубины")
    g.add_argument("--preset", default="default",
                   help="default | high_accuracy | high_density | medium_density | hand")
    g.add_argument("--min-dist", type=float, default=0.3, help="мин. расстояние, м")
    g.add_argument("--max-dist", type=float, default=8.0, help="макс. расстояние, м")
    g.add_argument("--bag", help="проиграть запись .bag вместо живой камеры")
    return p


def make_camera(args, record_to=None):
    from realsense_depth.camera import D455Camera, FilterConfig, StreamConfig

    streams = StreamConfig(
        depth_width=args.width, depth_height=args.height,
        color_width=args.width, color_height=args.height,
        fps=args.fps, enable_color=not args.no_color,
    )
    filters = FilterConfig(enabled=not args.no_filters,
                           min_distance_m=args.min_dist, max_distance_m=args.max_dist)
    return D455Camera(streams=streams, filters=filters, align_to_color=not args.no_align,
                      serial=args.serial, preset=args.preset, bag_file=args.bag,
                      record_to=record_to)


def has_display() -> bool:
    """Есть ли графический дисплей (X11/Wayland). По SSH без -X его нет."""
    return bool(os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY"))
