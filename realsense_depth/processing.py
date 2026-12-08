"""Обработка карты глубины. Зависит только от numpy (OpenCV — опционально).

Карта глубины RealSense — массив uint16 (H, W). Значение 0 означает
«нет данных». Чтобы получить метры, значение умножается на depth_scale
(для D455 по умолчанию 0.001, т.е. 1 единица = 1 мм).
"""

from __future__ import annotations

from pathlib import Path
from typing import Mapping, Optional, Tuple

import numpy as np

try:  # OpenCV не обязателен для этого модуля
    import cv2  # type: ignore
except Exception:  # ImportError или ошибка загрузки libGL и т.п.
    cv2 = None


def depth_to_meters(depth: np.ndarray, depth_scale: float) -> np.ndarray:
    """uint16 карта глубины -> float32 в метрах (0 = нет данных)."""
    return depth.astype(np.float32) * np.float32(depth_scale)


def depth_stats(depth: np.ndarray, depth_scale: float) -> dict:
    """Простая статистика по валидным пикселям (в метрах)."""
    valid = depth > 0
    n_valid = int(valid.sum())
    result = {
        "valid_ratio": n_valid / depth.size if depth.size else 0.0,
        "min_m": None,
        "max_m": None,
        "mean_m": None,
        "median_m": None,
    }
    if n_valid:
        m = depth[valid].astype(np.float32) * depth_scale
        result.update(
            min_m=float(m.min()),
            max_m=float(m.max()),
            mean_m=float(m.mean()),
            median_m=float(np.median(m)),
        )
    return result


def _numpy_colormap(norm: np.ndarray) -> np.ndarray:
    """Простая палитра «синий -> зелёный -> красный» без OpenCV. norm в [0,1]."""
    r = np.clip(1.5 - np.abs(4.0 * norm - 3.0), 0, 1)
    g = np.clip(1.5 - np.abs(4.0 * norm - 2.0), 0, 1)
    b = np.clip(1.5 - np.abs(4.0 * norm - 1.0), 0, 1)
    # Порядок BGR, как в OpenCV
    return (np.stack([b, g, r], axis=-1) * 255).astype(np.uint8)


def colorize_depth(
    depth: np.ndarray,
    depth_scale: float = 0.001,
    min_m: float = 0.3,
    max_m: float = 6.0,
    near_is_warm: bool = True,
) -> np.ndarray:
    """Раскрасить карту глубины для отображения. Возвращает BGR uint8 (H, W, 3).

    Пиксели без данных (0) закрашиваются чёрным.
    """
    meters = depth_to_meters(depth, depth_scale)
    norm = np.clip((meters - min_m) / max(max_m - min_m, 1e-6), 0.0, 1.0)
    if near_is_warm:
        norm = 1.0 - norm
    if cv2 is not None:
        img = cv2.applyColorMap((norm * 255).astype(np.uint8), cv2.COLORMAP_JET)
    else:
        img = _numpy_colormap(norm)
    img[depth == 0] = 0
    return img


def depth_to_pointcloud(
    depth: np.ndarray,
    intrinsics: Mapping[str, float],
    depth_scale: float,
    color: Optional[np.ndarray] = None,
    stride: int = 1,
    max_m: Optional[float] = None,
) -> Tuple[np.ndarray, Optional[np.ndarray]]:
    """Перевести карту глубины в облако точек (модель pinhole).

    intrinsics: словарь с ключами fx, fy, ppx, ppy (см. D455Camera.intrinsics).
    Если глубина выровнена по цвету (align), передавайте intrinsics цветного потока
    (D455Camera делает это автоматически).

    Возвращает (points[N,3] float32 в метрах, colors[N,3] uint8 RGB или None).
    Система координат RealSense: X вправо, Y вниз, Z вперёд от камеры.
    """
    if stride < 1:
        raise ValueError("stride должен быть >= 1")
    d = depth[::stride, ::stride]
    h, w = d.shape
    v, u = np.mgrid[0:h, 0:w]
    u = u * stride
    v = v * stride

    z = d.astype(np.float32) * np.float32(depth_scale)
    mask = z > 0
    if max_m is not None:
        mask &= z <= max_m

    fx, fy = float(intrinsics["fx"]), float(intrinsics["fy"])
    cx, cy = float(intrinsics["ppx"]), float(intrinsics["ppy"])

    zm = z[mask]
    x = (u[mask] - cx) * zm / fx
    y = (v[mask] - cy) * zm / fy
    points = np.stack([x, y, zm], axis=-1).astype(np.float32)

    colors = None
    if color is not None:
        c = color[::stride, ::stride]
        if c.shape[:2] != (h, w):
            raise ValueError(
                "Размер цветного кадра не совпадает с картой глубины. "
                "Включите выравнивание (align_to_color=True)."
            )
        colors = c[mask][:, ::-1].copy()  # BGR -> RGB
    return points, colors


def save_ply(path, points: np.ndarray, colors: Optional[np.ndarray] = None) -> Path:
    """Сохранить облако точек в бинарный PLY (открывается в MeshLab, CloudCompare, Open3D)."""
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    n = len(points)
    header = [
        "ply",
        "format binary_little_endian 1.0",
        f"element vertex {n}",
        "property float x",
        "property float y",
        "property float z",
    ]
    fields = [("x", "<f4"), ("y", "<f4"), ("z", "<f4")]
    if colors is not None:
        header += ["property uchar red", "property uchar green", "property uchar blue"]
        fields += [("r", "u1"), ("g", "u1"), ("b", "u1")]
    header.append("end_header")

    data = np.empty(n, dtype=fields)
    data["x"], data["y"], data["z"] = points[:, 0], points[:, 1], points[:, 2]
    if colors is not None:
        data["r"], data["g"], data["b"] = colors[:, 0], colors[:, 1], colors[:, 2]

    with open(path, "wb") as f:
        f.write(("\n".join(header) + "\n").encode("ascii"))
        f.write(data.tobytes())
    return path
