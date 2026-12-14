#!/usr/bin/env python3
"""Шаг 2. Живой просмотр: RGB + раскрашенная карта глубины.

    python examples/live_view.py                 # окно OpenCV
    python examples/live_view.py --headless      # без окна (SSH): печать расстояний в консоль
    python examples/live_view.py --bag rec.bag   # проиграть запись

В окне:  наведите мышь — расстояние до точки;  s — сохранить кадр в captures/;
         q или Esc — выход.
"""

import argparse
import time

import _common
from _common import add_camera_args, has_display, make_camera, opencv_gui_status

from realsense_depth import colorize_depth, depth_stats  # noqa: E402
from realsense_depth.io_utils import save_capture  # noqa: E402


def run_headless(cam, seconds):
    t0 = time.time()
    last = 0.0
    n = 0
    while seconds <= 0 or time.time() - t0 < seconds:
        b = cam.get_frames()
        n += 1
        if time.time() - last >= 1.0:
            h, w = b.depth.shape
            center = cam.distance_at(b, w // 2, h // 2)
            st = depth_stats(b.depth, b.depth_scale)
            fps = n / (time.time() - t0)
            print(f"кадр {b.frame_number:6d} | {fps:5.1f} fps | центр: {center:5.3f} м | "
                  f"валидно {st['valid_ratio']*100:4.1f}% | медиана {st['median_m'] or 0:5.2f} м")
            last = time.time()


def run_window(cam, args):
    import cv2
    import numpy as np

    mouse = {"x": -1, "y": -1}
    # Только ASCII: бэкенд Qt (opencv-python на Linux) не находит окна с кириллицей
    # в названии -> "NULL window handler" в setMouseCallback/getWindowProperty.
    win = "RealSense D455 (q - quit, s - save)"

    def on_mouse(event, x, y, flags, param):
        mouse["x"], mouse["y"] = x, y

    cv2.namedWindow(win, cv2.WINDOW_AUTOSIZE)
    mouse_ok = False       # Qt создаёт окно асинхронно: колбэк мыши подключаем после первых кадров
    mouse_tries = 0
    seen_visible = False   # закрытие окна крестиком отслеживаем только после его появления
    saved = 0
    t_prev = time.time()
    while True:
        b = cam.get_frames()
        vis = colorize_depth(b.depth, b.depth_scale, args.min_dist, args.max_dist)
        h, w = b.depth.shape
        panels = [vis]
        if b.color is not None and b.color.shape[:2] == (h, w):
            panels.insert(0, b.color)
        frame = np.hstack(panels)

        # Мышь может быть над любой панелью — пересчитываем в координаты глубины
        mx = mouse["x"] % w if mouse["x"] >= 0 else w // 2
        my = min(max(mouse["y"], 0), h - 1) if mouse["y"] >= 0 else h // 2
        dist = cam.distance_at(b, mx, my)
        for k in range(len(panels)):
            cv2.drawMarker(frame, (mx + k * w, my), (255, 255, 255), cv2.MARKER_CROSS, 16, 2)
        now = time.time()
        fps = 1.0 / max(now - t_prev, 1e-6)
        t_prev = now
        # cv2.putText не умеет кириллицу — подписи на кадре латиницей
        text = f"({mx},{my}) {dist:.3f} m   {fps:.0f} fps" if dist > 0 else f"({mx},{my}) no depth"
        cv2.putText(frame, text, (10, 25), cv2.FONT_HERSHEY_SIMPLEX, 0.7, (0, 0, 0), 4)
        cv2.putText(frame, text, (10, 25), cv2.FONT_HERSHEY_SIMPLEX, 0.7, (255, 255, 255), 2)
        cv2.imshow(win, frame)

        key = cv2.waitKey(1) & 0xFF

        if not mouse_ok and mouse_tries < 60:
            mouse_tries += 1
            try:
                cv2.setMouseCallback(win, on_mouse)
                mouse_ok = True
            except cv2.error:
                if mouse_tries == 60:
                    print("Не удалось подключить мышь к окну — показываю расстояние в центре кадра.")

        if key in (ord("q"), 27):
            break
        if key == ord("s"):
            meta = save_capture(args.out, b, index=None)
            saved += 1
            print(f"Сохранено в {args.out}: {meta['files']}")
        try:
            visible = cv2.getWindowProperty(win, cv2.WND_PROP_VISIBLE)
        except cv2.error:
            visible = None
        if visible is not None and visible >= 1:
            seen_visible = True
        elif seen_visible and visible is not None and visible < 1:
            break  # окно закрыли крестиком
    cv2.destroyAllWindows()


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    add_camera_args(p)
    p.add_argument("--headless", action="store_true", help="без окна, вывод в консоль")
    p.add_argument("--seconds", type=float, default=0, help="время работы в headless (0 = бесконечно)")
    p.add_argument("--out", default="captures", help="папка для сохранения по клавише s")
    args = p.parse_args()

    headless = args.headless
    if not headless and not has_display():
        print("Нет графического дисплея (DISPLAY не задан) — включаю режим --headless.")
        headless = True
    if not headless:
        ok, reason = opencv_gui_status()
        if not ok:
            print(f"Окно OpenCV открыть нельзя: {reason}\n"
                  "  Чтобы включить окна:  ./scripts/enable_opencv_gui.sh\n"
                  "  Сейчас работаю в режиме --headless (вывод в консоль).\n")
            headless = True

    with make_camera(args) as cam:
        try:
            if headless:
                run_headless(cam, args.seconds)
            else:
                run_window(cam, args)
        except KeyboardInterrupt:
            pass


if __name__ == "__main__":
    main()
