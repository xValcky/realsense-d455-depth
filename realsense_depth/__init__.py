"""Работа с Intel RealSense D455: получение карты глубины, цветного кадра и облака точек.

Модули:
    camera      — класс D455Camera (требует pyrealsense2);
    processing  — обработка массивов глубины (только numpy, камера не нужна);
    io_utils    — сохранение кадров на диск.

`camera` не импортируется здесь автоматически, чтобы processing/io_utils
работали даже там, где pyrealsense2 не установлен (например, при анализе
сохранённых данных на другом компьютере).
"""

__version__ = "1.0.0"

from .processing import (  # noqa: F401
    colorize_depth,
    depth_stats,
    depth_to_meters,
    depth_to_pointcloud,
    save_ply,
)
