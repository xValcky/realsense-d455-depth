#!/usr/bin/env python3
"""Минимальный пример на «чистом» pyrealsense2 — без пакета realsense_depth.

Удобно скопировать в свой проект как отправную точку.
    python examples/minimal.py
"""

import numpy as np
import pyrealsense2 as rs

pipeline = rs.pipeline()
config = rs.config()
config.enable_stream(rs.stream.depth, 848, 480, rs.format.z16, 30)

profile = pipeline.start(config)
depth_scale = profile.get_device().first_depth_sensor().get_depth_scale()
print("depth_scale =", depth_scale, "м на единицу")

try:
    for _ in range(30):  # даём автоэкспозиции стабилизироваться
        pipeline.wait_for_frames()

    for i in range(10):
        frames = pipeline.wait_for_frames()
        depth_frame = frames.get_depth_frame()
        depth = np.asanyarray(depth_frame.get_data())      # uint16 (480, 848)
        depth_m = depth.astype(np.float32) * depth_scale    # метры
        h, w = depth.shape
        print(f"кадр {i}: центр = {depth_frame.get_distance(w // 2, h // 2):.3f} м, "
              f"валидных пикселей {np.count_nonzero(depth) / depth.size * 100:.1f}%")
finally:
    pipeline.stop()
