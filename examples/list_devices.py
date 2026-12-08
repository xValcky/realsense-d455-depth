#!/usr/bin/env python3
"""Шаг 1. Проверить, что камера видна из Python, и вывести её параметры.

    python examples/list_devices.py            # кратко
    python examples/list_devices.py --profiles # + все поддерживаемые режимы глубины
"""

import argparse

import _common  # noqa: F401  (настраивает sys.path)

import pyrealsense2 as rs  # noqa: E402


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--profiles", action="store_true", help="показать режимы потоков")
    args = p.parse_args()

    print(f"pyrealsense2: {getattr(rs, '__version__', 'неизвестно')}")
    ctx = rs.context()
    devices = ctx.query_devices()
    if len(devices) == 0:
        print("\nКамеры не найдены. Запустите ./scripts/check_env.sh для диагностики.")
        raise SystemExit(1)

    for i, dev in enumerate(devices):
        def info(key):
            ci = getattr(rs.camera_info, key, None)
            return dev.get_info(ci) if ci is not None and dev.supports(ci) else "—"

        print(f"\n=== Устройство {i}: {info('name')} ===")
        print(f"  Серийный номер      : {info('serial_number')}")
        print(f"  Прошивка            : {info('firmware_version')}")
        print(f"  Рекоменд. прошивка  : {info('recommended_firmware_version')}")
        print(f"  USB                 : {info('usb_type_descriptor')}")
        print(f"  Product ID          : {info('product_id')}")
        print(f"  Порт                : {info('physical_port')}")

        usb = info("usb_type_descriptor")
        if usb.startswith("2"):
            print("  ВНИМАНИЕ: USB 2.x — доступны не все режимы. Нужен порт/кабель USB 3.")

        for s in dev.query_sensors():
            print(f"  Сенсор: {s.get_info(rs.camera_info.name)}")
            if args.profiles:
                seen = set()
                for prof in s.get_stream_profiles():
                    if prof.is_video_stream_profile():
                        v = prof.as_video_stream_profile()
                        key = (str(prof.stream_type()), str(prof.format()), v.width(), v.height(), prof.fps())
                    else:
                        key = (str(prof.stream_type()), str(prof.format()), 0, 0, prof.fps())
                    if key not in seen:
                        seen.add(key)
                for st, fmt, w, h, fps in sorted(seen):
                    size = f"{w}x{h}" if w else ""
                    print(f"      {st:<22} {fmt:<16} {size:<10} {fps} fps")


if __name__ == "__main__":
    main()
