"""Сохранение кадров на диск."""

from __future__ import annotations

import json
import time
from pathlib import Path
from typing import Optional

import numpy as np

from .processing import colorize_depth

try:
    import cv2  # type: ignore
except Exception:
    cv2 = None


def save_capture(out_dir, bundle, index: Optional[int] = None, save_preview: bool = True) -> dict:
    """Сохранить один FrameBundle (см. camera.py).

    Создаёт файлы:
        <name>_depth.npy        — сырая глубина uint16 (всегда, без потерь);
        <name>_depth.png        — та же глубина 16-bit PNG (если есть OpenCV);
        <name>_depth_vis.png    — раскрашенная глубина для просмотра;
        <name>_color.png        — цветной кадр (если включён);
        <name>_meta.json        — depth_scale, intrinsics, timestamp.
    Глубина в метрах = значение * depth_scale.
    """
    out = Path(out_dir)
    out.mkdir(parents=True, exist_ok=True)
    name = f"frame_{index:05d}" if index is not None else time.strftime("frame_%Y%m%d_%H%M%S")

    files = {}
    p = out / f"{name}_depth.npy"
    np.save(p, bundle.depth)
    files["depth_npy"] = p.name

    if cv2 is not None:
        p = out / f"{name}_depth.png"
        cv2.imwrite(str(p), bundle.depth)  # uint16 -> 16-bit PNG
        files["depth_png16"] = p.name
        if save_preview:
            p = out / f"{name}_depth_vis.png"
            cv2.imwrite(str(p), colorize_depth(bundle.depth, bundle.depth_scale))
            files["depth_vis"] = p.name
        if bundle.color is not None:
            p = out / f"{name}_color.png"
            cv2.imwrite(str(p), bundle.color)
            files["color_png"] = p.name
    elif bundle.color is not None:
        p = out / f"{name}_color.npy"
        np.save(p, bundle.color)
        files["color_npy"] = p.name

    meta = {
        "depth_scale": bundle.depth_scale,
        "timestamp_ms": bundle.timestamp_ms,
        "frame_number": bundle.frame_number,
        "aligned_to_color": bundle.aligned_to_color,
        "intrinsics": bundle.intrinsics,
        "depth_shape": list(bundle.depth.shape),
        "files": files,
    }
    with open(out / f"{name}_meta.json", "w", encoding="utf-8") as f:
        json.dump(meta, f, ensure_ascii=False, indent=2)
    return meta
