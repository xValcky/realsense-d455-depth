# Решение проблем

Сначала всегда: `./scripts/check_env.sh` — он находит большинство проблем ниже.

## Камера не находится

| Симптом | Причина | Решение |
|---|---|---|
| `lsusb` не показывает `8086:0b5c`, Linux в VirtualBox/VMware/KVM | камера осталась у хост-системы | пробросить USB в ВМ — README, раздел 8 |
| `lsusb` не показывает `8086:0b5c` | кабель/порт/питание | другой кабель (USB 3, лучше родной), другой порт, без пассивного хаба |
| `lsusb` показывает, но `list_devices.py` → 0 устройств | нет прав на USB | `./scripts/install_udev_rules.sh` (root один раз), переподключить камеру |
| `failed to set power state`, `Permission denied`, `failed to open usb interface` | нет прав / камера занята | udev-правила; закрыть другие программы (Viewer, второй скрипт) |
| `Device or resource busy` | камеру держит другой процесс | `fuser -v /dev/video*`, закрыть realsense-viewer / другие скрипты |
| ID `8086:0adb` | камера в режиме восстановления | перепрошить: RealSense Viewer или `rs-fw-update` |
| Работает только от `sudo python ...` | нет udev-правил | см. выше; не используйте sudo для pip |

## USB 2 вместо USB 3

`list_devices.py` показывает `USB 2.1`, `check_env.sh` — 480 Мбит/с.

* Используйте синий порт USB 3 и кабель USB 3 (многие USB-C кабели — только USB 2).
* Попробуйте перевернуть разъём USB-C (бывает, что одна сторона контактирует хуже).
* Код автоматически переключится на 640x480 @ 15 fps, но качество будет хуже.
* В виртуальной машине: в настройках ВМ выбран контроллер USB 1.1/2.0 — включите
  USB 3.0 (xHCI); в VirtualBox для этого нужен Extension Pack (README, раздел 8).

## Виртуальная машина: камера пропадает / отваливается

* В VirtualBox подключение через меню «Устройства → USB» действует только до первого
  переподключения камеры, а D455 переподключается при старте потоков и сбросе.
  Нужен **постоянный USB-фильтр** (Vendor `8086`, Product `0b5c`; при проблемах —
  второй фильтр только с Vendor `8086`).
* Хост перехватил камеру: закройте на хосте RealSense Viewer, «Камеру», браузер.
* `Frame didn't arrive` в ВМ — нехватка пропускной способности виртуального USB:
  `--fps 15`, `--width 640 --height 480`, `--no-color`.
* Если ничего не помогает — запуск на нативном Linux (live-USB для проверки).

## `Frame didn't arrive within 5000` / зависания

* Нехватка пропускной способности USB: уменьшите `--fps 15` или `--width 640 --height 480`,
  отключите цвет `--no-color`.
* Аппаратный сброс из Python:
  ```python
  from realsense_depth.camera import hardware_reset; hardware_reset()
  ```
* Обновите прошивку до рекомендованной (`list_devices.py` показывает версию).
* На Raspberry Pi / Jetson: включите режим максимальной производительности, используйте
  внешнее питание хаба.
* Отключите автоприостановку USB:
  `echo -1 | sudo tee /sys/module/usbcore/parameters/autosuspend` (нужен root).

## pip: `No matching distribution found for pyrealsense2`

* Ваша версия Python новее/старее тех, для которых есть колёса →
  `rm -rf .venv && ./scripts/install_nosudo.sh --uv 3.12`.
* ARM (Jetson, Raspberry Pi), armv7, старая glibc → `./scripts/build_from_source.sh`.
* Проверка: `python -c "import platform,sys;print(platform.machine(),sys.version)"`.

## `import pyrealsense2` работает, но `rs.pipeline` не найден

В текущей папке лежит папка/файл с именем `pyrealsense2`, перекрывающий модуль,
или установлены одновременно две версии. Проверьте `python -c "import pyrealsense2;print(pyrealsense2.__file__)"`.
Для старых колёс иногда требуется `from pyrealsense2 import pyrealsense2 as rs`.

## OpenCV

| Ошибка | Решение |
|---|---|
| `ImportError: libGL.so.1: cannot open shared object file` | без root: `pip uninstall opencv-python && pip install opencv-python-headless`, запуск с `--headless`; с root: `sudo apt install libgl1` |
| `libgthread-2.0.so.0` | с root: `sudo apt install libglib2.0-0`; без root — headless-вариант |
| `qt.qpa.plugin: Could not load the Qt platform plugin "xcb"` | нет DISPLAY или библиотек xcb: `ssh -X`, или `--headless`; с root: `sudo apt install libxcb-xinerama0 libxkbcommon-x11-0` |
| `The function is not implemented. Rebuild the library with Windows, GTK+ 2.x or Cocoa support` | установлен headless-вариант — `./scripts/enable_opencv_gui.sh` (или пока `--headless`) |
| `live_view.py` пишет «Окно OpenCV открыть нельзя» и уходит в `--headless` | то же или нет библиотек Qt/xcb — `./scripts/enable_opencv_gui.sh` |
| Под Wayland окно не появляется | `export QT_QPA_PLATFORM=xcb` (окно через XWayland); `enable_opencv_gui.sh` добавляет это в `env.sh` сам |
| Установлены оба `opencv-python` и `opencv-python-headless` | они перезаписывают одну папку `cv2` — `./scripts/enable_opencv_gui.sh` удалит оба и поставит один |

## venv / pip без root

* `The virtual environment was not created successfully because ensurepip is not available`
  — нет `python3-venv`; `install_nosudo.sh` обходит это автоматически.
* `externally-managed-environment` (Ubuntu 23.04+, Debian 12+) при `pip install --user` —
  не ставьте в систему, используйте `.venv` (как делают скрипты).
* Нет интернета / прокси: `export HTTPS_PROXY=http://host:port` перед установкой, либо
  офлайн-пакет (`make_offline_bundle.sh`).

## Сборка из исходников

| Ошибка | Решение |
|---|---|
| `Could NOT find usb` / `libusb-1.0 not found` | нужен `pkg-config`; скрипт собирает libusb в префикс, проверьте `PKG_CONFIG_PATH` |
| `c++: fatal error: Killed signal terminated program cc1plus` | не хватило памяти → `--jobs 1`, добавить swap-файл |
| Ошибка скачивания pybind11 при cmake | нужен интернет на этапе configure (или прокси) |
| `undefined symbol` при `import pyrealsense2` | модуль собран под другой Python → `--python` должен указывать на тот же интерпретатор |
| `error while loading shared libraries: libusb-1.0.so.0` | `source ~/.local/librealsense/env.sh` (добавляет `LD_LIBRARY_PATH`) |
| Ошибки GLFW/X11 с `--with-viewer` | нужны dev-пакеты X11/OpenGL (root) — соберите без viewer |

## Пакеты Intel apt (с sudo)

* `librealsense2-dkms` не собирается (`Bad return status for module build`) →
  `sudo apt purge librealsense2-dkms`; D455 работает без него.
* Ключ репозитория устарел (`NO_PUBKEY`) → повторите шаг с `librealsense.pgp` из README.
* Для новой версии Ubuntu пакетов нет → `./scripts/install_sudo.sh --deps-only`,
  затем `./scripts/build_from_source.sh --with-viewer`.

## Docker

```bash
docker run --rm -it --privileged -v /dev:/dev -v "$PWD":/work -w /work python:3.11 bash
# внутри: ./scripts/install_nosudo.sh --headless
```
Правила udev должны быть установлены **на хосте**. Запуск Docker сам по себе требует
прав (группа docker).

## WSL2 (Windows)

Камеру нужно пробросить через `usbipd-win` (`usbipd attach --wsl --busid X-Y`); пропускная
способность USB/IP часто недостаточна для 30 fps. Для работы лучше нативный Linux,
а на Windows — RealSense Viewer и `pip install pyrealsense2` прямо в Windows-Python.

## Качество глубины

* Много «дыр» (чёрных пикселей): глянцевые/прозрачные/очень тёмные поверхности,
  прямое солнце, слишком близко (< 0.4 м). Попробуйте `--preset high_density`,
  включённый лазер (по умолчанию включён), `FilterConfig(hole_filling=True)`.
* Шум на дальних расстояниях — физика стереокамеры: ошибка растёт ~ квадратично с
  расстоянием. Используйте temporal-фильтр и усреднение нескольких кадров.
* Края объектов «размазаны» — следствие spatial/hole-filling фильтров;
  отключите их, если важны точные границы.
