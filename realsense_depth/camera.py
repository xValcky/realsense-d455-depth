"""Обёртка над pyrealsense2 для Intel RealSense D455.

Пример:
    from realsense_depth.camera import D455Camera

    with D455Camera() as cam:
        bundle = cam.get_frames()
        print(bundle.depth.shape, bundle.depth_scale)
        print("Расстояние в центре, м:", cam.distance_at(bundle, 424, 240))
"""

from __future__ import annotations

import logging
import time
from dataclasses import dataclass, field
from typing import List, Optional

import numpy as np

try:
    import pyrealsense2 as rs  # type: ignore
except ImportError as exc:  # pragma: no cover - зависит от окружения
    raise ImportError(
        "Модуль pyrealsense2 не найден.\n"
        "  1) Активируйте окружение:  source .venv/bin/activate\n"
        "  2) или установите:         ./scripts/install_nosudo.sh\n"
        "  3) для ARM/без колеса:     ./scripts/build_from_source.sh\n"
        "Подробнее — README.md, раздел «Установка»."
    ) from exc

log = logging.getLogger(__name__)

D455_PRODUCT_ID = "0B5C"

# Пресеты D400 (rs.rs400_visual_preset). high_accuracy — меньше шума, больше «дыр»;
# high_density — больше заполненных пикселей, больше шума.
PRESETS = {
    "default": "default",
    "high_accuracy": "high_accuracy",
    "high_density": "high_density",
    "medium_density": "medium_density",
    "hand": "hand",
}


class CameraNotFoundError(RuntimeError):
    pass


@dataclass
class StreamConfig:
    # 848x480 — оптимальное разрешение глубины для D455 (лучшая точность/шум).
    depth_width: int = 848
    depth_height: int = 480
    color_width: int = 848
    color_height: int = 480
    fps: int = 30
    enable_color: bool = True
    enable_infrared: bool = False


# Профиль для USB 2.x: D455 на USB2 поддерживает только урезанные режимы.
USB2_FALLBACK = StreamConfig(640, 480, 640, 480, 15)


@dataclass
class FilterConfig:
    """Пост-обработка глубины (рекомендованный Intel порядок фильтров)."""

    enabled: bool = True
    decimation: int = 1  # >1 уменьшает разрешение глубины в N раз (быстрее, меньше шума)
    min_distance_m: float = 0.3  # D455: минимальная рабочая дистанция ~0.4 м (на 848x480)
    max_distance_m: float = 8.0
    spatial: bool = True
    temporal: bool = True
    hole_filling: bool = False  # заполняет «дыры» соседними значениями (искажает края)


@dataclass
class FrameBundle:
    depth: np.ndarray  # uint16 (H, W); метры = depth * depth_scale
    color: Optional[np.ndarray]  # uint8 (H, W, 3) BGR или None
    infrared: Optional[np.ndarray]  # uint8 (H, W) или None
    depth_scale: float
    timestamp_ms: float
    frame_number: int
    aligned_to_color: bool
    intrinsics: dict  # intrinsics потока, к которому относится depth
    depth_frame: object = field(repr=False, default=None)  # исходный rs.depth_frame


def list_devices() -> List[dict]:
    """Список подключённых RealSense-устройств (без запуска потоков)."""
    ctx = rs.context()
    result = []
    for dev in ctx.query_devices():
        info = {}
        for key in (
            "name",
            "serial_number",
            "firmware_version",
            "recommended_firmware_version",
            "usb_type_descriptor",
            "product_id",
            "physical_port",
        ):
            ci = getattr(rs.camera_info, key, None)
            if ci is not None and dev.supports(ci):
                info[key] = dev.get_info(ci)
        result.append(info)
    return result


def hardware_reset(serial: Optional[str] = None, wait_s: float = 5.0) -> None:
    """Аппаратный сброс камеры (помогает при 'Frame didn't arrive' / зависаниях)."""
    ctx = rs.context()
    for dev in ctx.query_devices():
        if serial is None or dev.get_info(rs.camera_info.serial_number) == serial:
            log.warning("Аппаратный сброс %s", dev.get_info(rs.camera_info.name))
            dev.hardware_reset()
    time.sleep(wait_s)


def intrinsics_to_dict(intr) -> dict:
    return {
        "width": intr.width,
        "height": intr.height,
        "fx": intr.fx,
        "fy": intr.fy,
        "ppx": intr.ppx,
        "ppy": intr.ppy,
        "model": str(intr.model),
        "coeffs": list(intr.coeffs),
    }


class D455Camera:
    """Камера D455: запуск потоков, фильтрация, выравнивание глубины по цвету.

    Параметры:
        streams        — разрешение/частота (StreamConfig);
        filters        — пост-обработка (FilterConfig);
        align_to_color — привести глубину к ракурсу/разрешению цветной камеры
                         (пиксель (x, y) глубины соответствует пикселю (x, y) цвета);
        serial         — серийный номер, если камер несколько;
        preset         — визуальный пресет: default/high_accuracy/high_density/...;
        bag_file       — проигрывать запись .bag вместо живой камеры;
        record_to      — параллельно записывать поток в .bag;
        warmup_frames  — сколько кадров пропустить после старта (автоэкспозиция).
    """

    def __init__(
        self,
        streams: Optional[StreamConfig] = None,
        filters: Optional[FilterConfig] = None,
        align_to_color: bool = True,
        serial: Optional[str] = None,
        preset: Optional[str] = "default",
        bag_file: Optional[str] = None,
        record_to: Optional[str] = None,
        warmup_frames: int = 30,
        usb2_fallback: bool = True,
    ):
        self.streams = streams or StreamConfig()
        self.filter_cfg = filters or FilterConfig()
        self.align_to_color = align_to_color and self.streams.enable_color
        self.serial = serial
        self.preset = preset
        self.bag_file = bag_file
        self.record_to = record_to
        self.warmup_frames = warmup_frames
        self.usb2_fallback = usb2_fallback

        self.pipeline = None
        self.profile = None
        self.depth_scale = 0.001
        self.device_info: dict = {}
        self._align = None
        self._filters: list = []

    # ------------------------------------------------------------------ запуск
    def _build_config(self, s: StreamConfig):
        cfg = rs.config()
        if self.bag_file:
            cfg.enable_device_from_file(self.bag_file, repeat_playback=False)
            # Для .bag берём все записанные потоки как есть
            return cfg
        if self.serial:
            cfg.enable_device(self.serial)
        cfg.enable_stream(rs.stream.depth, s.depth_width, s.depth_height, rs.format.z16, s.fps)
        if s.enable_color:
            cfg.enable_stream(rs.stream.color, s.color_width, s.color_height, rs.format.bgr8, s.fps)
        if s.enable_infrared:
            cfg.enable_stream(rs.stream.infrared, 1, s.depth_width, s.depth_height, rs.format.y8, s.fps)
        if self.record_to:
            cfg.enable_record_to_file(self.record_to)
        return cfg

    def _check_device_present(self) -> None:
        if self.bag_file:
            return
        devices = list_devices()
        if not devices:
            raise CameraNotFoundError(
                "RealSense-камера не найдена. Проверьте:\n"
                "  * кабель USB 3 (синий порт), камера видна в `lsusb | grep 8086`;\n"
                "  * правила udev (./scripts/install_udev_rules.sh) — без них нет прав на USB;\n"
                "  * запустите ./scripts/check_env.sh для полной диагностики."
            )
        if self.serial and not any(d.get("serial_number") == self.serial for d in devices):
            raise CameraNotFoundError(f"Камера с серийным номером {self.serial} не найдена: {devices}")
        dev = devices[0] if not self.serial else next(d for d in devices if d.get("serial_number") == self.serial)
        self.device_info = dev
        usb = dev.get("usb_type_descriptor", "")
        if usb.startswith("2"):
            log.warning(
                "Камера подключена по USB %s. Для полных режимов нужен USB 3 "
                "(синий порт, кабель USB 3, без пассивных хабов).", usb
            )
        pid = dev.get("product_id", "").upper()
        if pid and pid != D455_PRODUCT_ID:
            log.info("Подключена не D455 (%s, PID %s) — код всё равно должен работать.", dev.get("name"), pid)

    def start(self) -> "D455Camera":
        self._check_device_present()
        self.pipeline = rs.pipeline()
        try:
            self.profile = self.pipeline.start(self._build_config(self.streams))
        except RuntimeError as exc:
            if self.bag_file or not self.usb2_fallback:
                raise
            log.warning("Не удалось запустить %s (%s). Пробую профиль для USB2: %s",
                        self.streams, exc, USB2_FALLBACK)
            fb = StreamConfig(**{**USB2_FALLBACK.__dict__,
                                 "enable_color": self.streams.enable_color,
                                 "enable_infrared": self.streams.enable_infrared})
            self.pipeline = rs.pipeline()
            self.profile = self.pipeline.start(self._build_config(fb))
            self.streams = fb

        device = self.profile.get_device()
        if self.bag_file:
            device.as_playback().set_real_time(False)  # не терять кадры при медленной обработке
        depth_sensor = device.first_depth_sensor()
        self.depth_scale = float(depth_sensor.get_depth_scale())

        if not self.bag_file:
            self._apply_preset(depth_sensor)
            if depth_sensor.supports(rs.option.emitter_enabled):
                depth_sensor.set_option(rs.option.emitter_enabled, 1)  # ИК-проектор: лучше на однотонных поверхностях

        has_color = any(sp.stream_type() == rs.stream.color for sp in self.profile.get_streams())
        self.align_to_color = self.align_to_color and has_color
        self._align = rs.align(rs.stream.color) if self.align_to_color else None
        self._filters = self._make_filters()

        for _ in range(self.warmup_frames if not self.bag_file else 0):
            self.pipeline.wait_for_frames(10000)
        log.info("Камера запущена: %s, depth_scale=%.6f", self.device_info.get("name", self.bag_file), self.depth_scale)
        return self

    def _apply_preset(self, sensor) -> None:
        if not self.preset or not sensor.supports(rs.option.visual_preset):
            return
        name = PRESETS.get(self.preset)
        value = getattr(rs.rs400_visual_preset, name, None) if name else None
        if value is None:
            log.warning("Неизвестный пресет %r, доступны: %s", self.preset, list(PRESETS))
            return
        try:
            sensor.set_option(rs.option.visual_preset, int(value))
        except RuntimeError as exc:
            log.warning("Не удалось применить пресет %s: %s", self.preset, exc)

    def _make_filters(self) -> list:
        fc = self.filter_cfg
        if not fc.enabled:
            return []
        f = []
        if fc.decimation > 1:
            dec = rs.decimation_filter()
            dec.set_option(rs.option.filter_magnitude, fc.decimation)
            f.append(dec)
        f.append(rs.threshold_filter(fc.min_distance_m, fc.max_distance_m))
        if fc.spatial or fc.temporal:
            f.append(rs.disparity_transform(True))
            if fc.spatial:
                f.append(rs.spatial_filter())
            if fc.temporal:
                f.append(rs.temporal_filter())
            f.append(rs.disparity_transform(False))
        if fc.hole_filling:
            f.append(rs.hole_filling_filter())
        return f

    # ------------------------------------------------------------- получение
    def get_frames(self, timeout_ms: int = 5000, retries: int = 3) -> FrameBundle:
        if self.pipeline is None:
            raise RuntimeError("Камера не запущена: вызовите start() или используйте `with D455Camera() as cam`.")
        last_exc = None
        for attempt in range(retries):
            try:
                frames = self.pipeline.wait_for_frames(timeout_ms)
                break
            except RuntimeError as exc:  # "Frame didn't arrive within N"
                last_exc = exc
                log.warning("Кадр не получен (попытка %d/%d): %s", attempt + 1, retries, exc)
        else:
            raise RuntimeError(
                f"Камера не отдаёт кадры: {last_exc}. Попробуйте переподключить кабель, "
                "порт USB 3 или realsense_depth.camera.hardware_reset()."
            )

        for flt in self._filters:
            frames = flt.process(frames).as_frameset()
        if self._align is not None:
            frames = self._align.process(frames)

        depth_frame = frames.get_depth_frame()
        if not depth_frame:
            raise RuntimeError("В наборе кадров нет глубины")
        color_frame = frames.get_color_frame() if self.streams.enable_color else None
        # ИК-кадр не выравнивается: он всегда в координатах левого сенсора глубины
        ir_frame = frames.get_infrared_frame(1) if self.streams.enable_infrared else None

        intr = depth_frame.profile.as_video_stream_profile().get_intrinsics()
        return FrameBundle(
            depth=np.array(depth_frame.get_data(), dtype=np.uint16, copy=True),
            color=np.array(color_frame.get_data(), copy=True) if color_frame else None,
            infrared=np.array(ir_frame.get_data(), copy=True) if ir_frame else None,
            depth_scale=self.depth_scale,
            timestamp_ms=depth_frame.get_timestamp(),
            frame_number=depth_frame.get_frame_number(),
            aligned_to_color=self._align is not None,
            intrinsics=intrinsics_to_dict(intr),
            depth_frame=depth_frame,
        )

    def get_depth_meters(self, timeout_ms: int = 5000) -> np.ndarray:
        """Только карта глубины в метрах (float32, 0 = нет данных)."""
        b = self.get_frames(timeout_ms)
        return b.depth.astype(np.float32) * self.depth_scale

    # ------------------------------------------------------------- геометрия
    @staticmethod
    def distance_at(bundle: FrameBundle, x: int, y: int) -> float:
        """Расстояние (м) до точки в пикселе (x, y). 0 — нет данных."""
        h, w = bundle.depth.shape
        if not (0 <= x < w and 0 <= y < h):
            raise ValueError(f"Пиксель ({x}, {y}) вне кадра {w}x{h}")
        return float(bundle.depth[y, x]) * bundle.depth_scale

    @staticmethod
    def deproject(bundle: FrameBundle, x: int, y: int) -> List[float]:
        """3D-точка [X, Y, Z] в метрах (система координат камеры) для пикселя (x, y)."""
        z = D455Camera.distance_at(bundle, x, y)
        intr = bundle.depth_frame.profile.as_video_stream_profile().get_intrinsics()
        return list(rs.rs2_deproject_pixel_to_point(intr, [float(x), float(y)], z))

    # ------------------------------------------------------------ остановка
    def stop(self) -> None:
        if self.pipeline is not None:
            try:
                self.pipeline.stop()
            except RuntimeError:
                pass
            self.pipeline = None

    def __enter__(self) -> "D455Camera":
        return self.start()

    def __exit__(self, *exc) -> None:
        self.stop()
