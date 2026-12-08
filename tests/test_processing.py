"""Тесты обработки глубины — камера и pyrealsense2 не нужны.

    python -m pytest tests/      или      python tests/test_processing.py
"""

import sys
import tempfile
from pathlib import Path
from types import SimpleNamespace

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from realsense_depth import colorize_depth, depth_stats, depth_to_meters, depth_to_pointcloud, save_ply  # noqa: E402
from realsense_depth.io_utils import save_capture  # noqa: E402

INTR = {"fx": 420.0, "fy": 420.0, "ppx": 424.0, "ppy": 240.0}


def synthetic_depth(h=480, w=848, value_mm=2000):
    d = np.full((h, w), value_mm, dtype=np.uint16)
    d[:10, :] = 0  # «дыры»
    return d


def test_depth_to_meters():
    d = synthetic_depth()
    m = depth_to_meters(d, 0.001)
    assert m.dtype == np.float32
    assert abs(m[100, 100] - 2.0) < 1e-6
    assert m[0, 0] == 0


def test_stats():
    st = depth_stats(synthetic_depth(), 0.001)
    assert abs(st["median_m"] - 2.0) < 1e-6
    assert 0.97 < st["valid_ratio"] < 0.99
    empty = depth_stats(np.zeros((4, 4), np.uint16), 0.001)
    assert empty["valid_ratio"] == 0 and empty["median_m"] is None


def test_colorize():
    img = colorize_depth(synthetic_depth(), 0.001)
    assert img.shape == (480, 848, 3) and img.dtype == np.uint8
    assert (img[0, 0] == 0).all()  # нет данных -> чёрный
    assert img[200, 200].any()


def test_pointcloud_geometry():
    d = synthetic_depth()
    pts, cols = depth_to_pointcloud(d, INTR, 0.001)
    assert cols is None
    assert pts.shape == (int((d > 0).sum()), 3)
    assert np.allclose(pts[:, 2], 2.0)
    # Пиксель в главной точке лежит на оптической оси
    idx = np.argmin(np.abs(pts[:, 0]) + np.abs(pts[:, 1]))
    assert abs(pts[idx, 0]) < 1e-3 and abs(pts[idx, 1]) < 1e-3
    # Правый край: X = (u - cx) * Z / fx
    assert abs(pts[:, 0].max() - (847 - 424) * 2.0 / 420.0) < 1e-4


def test_pointcloud_color_stride_and_ply():
    d = synthetic_depth()
    color = np.zeros((480, 848, 3), np.uint8)
    color[..., 2] = 255  # красный в BGR
    pts, cols = depth_to_pointcloud(d, INTR, 0.001, color=color, stride=4, max_m=1.5)
    assert len(pts) == 0  # всё дальше 1.5 м
    pts, cols = depth_to_pointcloud(d, INTR, 0.001, color=color, stride=4)
    assert (cols[:, 0] == 255).all() and (cols[:, 2] == 0).all()  # стал RGB
    with tempfile.TemporaryDirectory() as tmp:
        p = save_ply(Path(tmp) / "c.ply", pts, cols)
        raw = p.read_bytes()
        header_end = raw.index(b"end_header\n") + len(b"end_header\n")
        assert f"element vertex {len(pts)}".encode() in raw[:header_end]
        assert len(raw) - header_end == len(pts) * 15  # 3*float32 + 3*uint8


def test_save_capture():
    b = SimpleNamespace(
        depth=synthetic_depth(), color=np.zeros((480, 848, 3), np.uint8), depth_scale=0.001,
        timestamp_ms=1.0, frame_number=7, aligned_to_color=True, intrinsics=INTR,
    )
    with tempfile.TemporaryDirectory() as tmp:
        meta = save_capture(tmp, b, index=3)
        loaded = np.load(Path(tmp) / meta["files"]["depth_npy"])
        assert (loaded == b.depth).all()
        assert (Path(tmp) / "frame_00003_meta.json").exists()


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_") and callable(fn):
            fn()
            print("ok", name)
    print("Все тесты пройдены")
