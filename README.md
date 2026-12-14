# Intel RealSense D455 на Linux: карта глубины на Python

Готовый набор для подключения камеры глубины **Intel RealSense D455** к компьютеру
под Linux и получения карты глубины, цветного изображения и облака точек.
В репозитории есть код, скрипты установки (с правами `sudo` и **без них**),
правила udev, диагностика и описание типичных проблем.

```
realsense-d455-depth/
├── realsense_depth/          # Python-пакет
│   ├── camera.py             #   D455Camera: потоки, фильтры, выравнивание, .bag
│   ├── processing.py         #   глубина -> метры, раскраска, облако точек, PLY (только numpy)
│   └── io_utils.py           #   сохранение кадров (npy, 16-bit PNG, json)
├── examples/
│   ├── minimal.py            #   минимальный код на «чистом» pyrealsense2
│   ├── list_devices.py       #   1. камера видна? прошивка, USB, режимы
│   ├── live_view.py          #   2. живое окно RGB + глубина / --headless по SSH
│   ├── capture.py            #   3. сохранить N кадров на диск
│   ├── pointcloud.py         #   4. облако точек в .ply
│   └── record_bag.py         #   5. запись .bag (отладка без камеры)
├── scripts/
│   ├── check_env.sh          # диагностика (ничего не меняет)
│   ├── install_nosudo.sh     # установка без sudo: .venv + pip
│   ├── install_sudo.sh       # установка с sudo: пакеты Intel + realsense-viewer
│   ├── install_udev_rules.sh # права на USB (единственный шаг, где нужен root)
│   ├── build_from_source.sh  # сборка librealsense в $HOME (ARM, нет колеса pip)
│   ├── make_offline_bundle.sh# колёса для устройства без интернета
│   └── enable_opencv_gui.sh  # включить окна OpenCV (если стоит headless-вариант)
├── udev/99-realsense-d4xx.rules
├── tests/test_processing.py  # тесты без камеры
└── docs/TROUBLESHOOTING.md   # ошибки и их решения
```

---

## 1. Что из чего состоит (и почему это важно)

| Компонент | Что это | Нужен ли root |
|---|---|---|
| **librealsense2** (Intel RealSense SDK 2.0) | C++-библиотека, которая общается с камерой | нет, если брать из pip или собирать в `$HOME` |
| **pyrealsense2** | Python-обёртка над librealsense. **Колесо из pip уже содержит librealsense внутри** | нет |
| **RealSense Viewer** (`realsense-viewer`) | та самая «отдельная программа» Intel: просмотр потоков, настройки, обновление прошивки, запись .bag | да через apt; без root — только сборкой из исходников при наличии dev-библиотек X11/OpenGL |
| **Правила udev** | дают обычному пользователю права на USB-устройство камеры | **да, один раз** |
| **librealsense2-dkms** | патч модулей ядра (метаданные кадров через V4L2) | да; для D455 обычно **не нужен** |
| numpy, OpenCV | обработка и показ кадров | нет |

Взаимосвязи, которые чаще всего ломают установку:

1. **Права на USB.** Камера видна в `lsusb`, но `pyrealsense2` возвращает 0 устройств →
   нет правил udev. Это единственное, что без root не обойти: попросите администратора
   один раз выполнить две команды (их печатает `./scripts/install_udev_rules.sh`).
2. **Версия Python ↔ колесо pyrealsense2.** Колёса публикуются не для всех версий Python
   и архитектур. На декабрь 2026 (pyrealsense2 2.59.2) готовые колёса есть:

   | Архитектура | Python | Примечание |
   |---|---|---|
   | x86_64 | 3.9 – 3.14 | 3.8 — только старая 2.55.1 |
   | aarch64 (Jetson, RPi 4/5 с 64-бит ОС) | 3.9 – 3.12 | для 3.13+ колёс нет |
   | armv7 (32-бит RPi OS) | — | только сборка из исходников |

   Если `pip` пишет `No matching distribution` — поставьте подходящий Python через
   `uv` (`--uv 3.12`, без root) или соберите из исходников.
3. **OpenCV ↔ системные libGL.** `opencv-python` требует `libGL.so.1`; на серверах её нет,
   а без root не поставить. Скрипт сам переключится на `opencv-python-headless`
   (всё работает, кроме окон `cv2.imshow`).
4. **`python3 -m venv` ↔ пакет `python3-venv`.** На Ubuntu без этого пакета venv не создаётся.
   Скрипт обходит это (`--without-pip` + `get-pip.py`, затем `virtualenv.pyz`, затем `uv`).
5. **apt-пакет librealsense и pip-колесо — независимы.** Их версии могут различаться,
   это нормально. Viewer из apt и Python из `.venv` прекрасно сосуществуют.
   Но не открывайте камеру одновременно из двух программ: устройство занимает один процесс.
6. **USB 3.** На USB 2 D455 работает только в урезанных режимах (640x480 @ 15 fps и ниже).
   Код автоматически переключается на них, но лучше использовать синий порт USB 3 и
   родной кабель.

---

## 2. Требования

* Камера Intel RealSense D455 и кабель **USB 3** (USB-C ↔ USB-A/C).
* Linux x86_64 (Ubuntu 20.04/22.04/24.04, Debian, Mint, Fedora, Arch …) или ARM64
  (Jetson, Raspberry Pi 4/5 — через сборку из исходников).
* Python 3.8+ (если системный не подходит — скрипт поставит свой через `uv`).
* Интернет для установки (или офлайн-пакет — раздел 4.4).

---

## 3. Быстрый старт

```bash
git clone <URL этого репозитория> realsense-d455-depth
cd realsense-d455-depth
chmod +x scripts/*.sh

./scripts/check_env.sh          # 0. диагностика — что уже есть, чего не хватает
```

Дальше выберите **один** путь:

| Ситуация | Команда |
|---|---|
| Есть `sudo`, Ubuntu | `./scripts/install_sudo.sh` |
| Нет `sudo` | `./scripts/install_nosudo.sh` + попросить админа про udev |
| Нет `sudo`, сервер без графики / SSH | `./scripts/install_nosudo.sh --headless` |
| Системный Python слишком новый/старый | `./scripts/install_nosudo.sh --uv 3.12` |
| Jetson / Raspberry Pi 64-бит, Python ≤ 3.12 | `./scripts/install_nosudo.sh` (колесо есть) |
| ARM с Python 3.13+ | `./scripts/install_nosudo.sh --uv 3.12` |
| 32-бит ARM / pip не нашёл колесо | `./scripts/install_nosudo.sh`, затем `./scripts/build_from_source.sh` |
| Устройство без интернета | раздел 4.4 |
| Linux в VirtualBox / VMware / KVM | сначала пробросить камеру — раздел 8, затем `install_udev_rules.sh` + `install_nosudo.sh` |

Проверка:

```bash
source env.sh                       # активирует .venv (создаётся установщиком)
python examples/list_devices.py     # должна появиться "Intel RealSense D455", USB 3.2
python examples/live_view.py        # окно: слева RGB, справа глубина; s — сохранить, q — выход
```

Если вместо окна `live_view.py` пишет «Окно OpenCV открыть нельзя» и работает в режиме
`--headless`, значит установлен OpenCV без поддержки окон (`opencv-python-headless`;
установщик ставит его сам, когда не хватает системных библиотек). Включить окна:

```bash
./scripts/enable_opencv_gui.sh      # поставит полный opencv-python и недостающие библиотеки (apt, если есть sudo)
```

---

## 4. Установка подробно

### 4.1. С правами sudo (Ubuntu) — `scripts/install_sudo.sh`

Скрипт делает следующее (можно повторить руками):

```bash
# 1) системные зависимости
sudo apt-get update
sudo apt-get install -y curl gnupg ca-certificates usbutils v4l-utils \
     python3 python3-venv python3-pip libgl1 libglib2.0-0

# 2) apt-репозиторий Intel RealSense
sudo mkdir -p /etc/apt/keyrings
curl -fsSL https://librealsense.intel.com/Debian/librealsense.pgp \
  | sudo tee /etc/apt/keyrings/librealsense.pgp >/dev/null
echo "deb [signed-by=/etc/apt/keyrings/librealsense.pgp] https://librealsense.intel.com/Debian/apt-repo $(lsb_release -cs) main" \
  | sudo tee /etc/apt/sources.list.d/librealsense.list
sudo apt-get update

# 3) SDK + RealSense Viewer + утилиты rs-* (+ правила udev как зависимость)
sudo apt-get install -y librealsense2-utils librealsense2-dev
# опционально: sudo apt-get install librealsense2-dkms   (см. ниже)

# 4) наши правила udev и Python-окружение
./scripts/install_udev_rules.sh
./scripts/install_nosudo.sh
```

После этого доступны:
* `realsense-viewer` — графическая программа Intel;
* `rs-enumerate-devices -s` — список камер;
* `rs-depth`, `rs-fw-update` и т.д.

**DKMS (`--dkms`).** Пакет `librealsense2-dkms` пересобирает модули ядра `uvcvideo`/`hid`
для передачи метаданных кадров. Для получения глубины он не обязателен, а на новых
ядрах (6.x, HWE) нередко не собирается. Ставьте только если он явно нужен.

Если для вашей версии Ubuntu в репозитории Intel пакетов нет (или это не Ubuntu),
скрипт ставит зависимости сборки и предлагает `./scripts/build_from_source.sh --with-viewer`.

> **Свежие релизы Ubuntu (например, 26.04).** Пакеты Intel обычно появляются с
> задержкой. Если `realsense-viewer` не нужен, проще и быстрее обойтись без apt-пути:
> `./scripts/install_udev_rules.sh && ./scripts/install_nosudo.sh` — колесо pyrealsense2
> из pip есть и для новых версий Python (на x86_64 вплоть до 3.14).

### 4.2. Без sudo — `scripts/install_nosudo.sh`

```bash
./scripts/install_nosudo.sh              # .venv + pyrealsense2 + numpy + opencv-python
./scripts/install_nosudo.sh --headless   # opencv-python-headless (без окон)
./scripts/install_nosudo.sh --uv 3.12    # свой Python 3.12 в $HOME через uv
./scripts/install_nosudo.sh --venv ~/rs-env --python /usr/bin/python3.10
```

Что происходит:
1. Проверяются ОС, архитектура, glibc (колёсам manylinux нужна ≥ 2.17).
2. Создаётся `.venv`. Если `python3 -m venv` не работает (нет `python3-venv`) —
   автоматически пробуются `venv --without-pip` + `get-pip.py`, `virtualenv.pyz`, `uv`.
   Всё ставится только в домашнюю папку / папку проекта.
3. Ставится `pyrealsense2` (внутри уже есть librealsense с бэкендом RSUSB — работает
   через libusb, без модулей ядра). При ошибке печатаются конкретные варианты решения.
4. Ставятся numpy и OpenCV; если `import cv2` падает из-за `libGL.so.1` — автоматическая
   замена на `opencv-python-headless`.
5. Создаётся `env.sh` для активации окружения.
6. Проверяется, видит ли Python камеру; если камера есть в `lsusb`, но не открывается —
   сообщение про udev.

**Права на USB без sudo.** Попросите администратора выполнить один раз:

```bash
sudo cp udev/99-realsense-d4xx.rules /etc/udev/rules.d/
sudo udevadm control --reload-rules && sudo udevadm trigger
```

После этого переподключите камеру. Альтернативы, если администратор недоступен, —
только запуск от root или в Docker с `--privileged` (что тоже требует прав).

### 4.3. Сборка из исходников без sudo — `scripts/build_from_source.sh`

Нужна, если pip не нашёл колесо (32-бит ARM; нет подходящего Python даже через uv;
старая glibc), нужна сборка с CUDA на Jetson или нужен `realsense-viewer` без прав root.

```bash
./scripts/install_nosudo.sh        # создаст .venv (ошибку pyrealsense2 здесь можно игнорировать)
./scripts/build_from_source.sh     # соберёт и положит pyrealsense2 в .venv
source ~/.local/librealsense/env.sh
rs-enumerate-devices -s
```

Параметры: `--version v2.59.2` (тег librealsense), `--prefix DIR`
(по умолчанию `~/.local/librealsense`), `--python PATH`, `--with-viewer`, `--cuda`
(Jetson), `--jobs N`.

Как скрипт обходит отсутствие root:
* **cmake** нет или старый → ставится `pip install --user cmake`;
* **libusb-1.0-dev** нет → libusb собирается из исходников в префикс (`--disable-udev`);
* бэкенд **RSUSB** (`FORCE_RSUSB_BACKEND=ON`) → не нужны патчи ядра и DKMS;
* статическая сборка (`BUILD_SHARED_LIBS=OFF`) → модулю Python не нужен `LD_LIBRARY_PATH`;
* число потоков сборки подбирается по свободной памяти (на 4 ГБ Jetson — 1–2 потока).

Нужны готовые: `git`, компилятор C++ (`g++`), `make` или `ninja`, `pkg-config`.
Если их нет и прав нет — их можно взять из conda без root:

```bash
# Miniforge ставится в $HOME без sudo: https://github.com/conda-forge/miniforge
conda create -n rsbuild -c conda-forge cxx-compiler make cmake pkg-config git libusb python=3.11
conda activate rsbuild
./scripts/build_from_source.sh --python "$(which python)"
```

`--with-viewer` дополнительно требует dev-пакетов X11/OpenGL/GTK (`libgl1-mesa-dev`,
`libxrandr-dev`, `libxinerama-dev`, `libxcursor-dev`, `libxi-dev`, `libgtk-3-dev`).
Без root их обычно нет — тогда пользуйтесь Viewer на другом компьютере (раздел 5),
а на целевом устройстве — Python-кодом.

### 4.4. Устройство без интернета

На машине с интернетом (версия Python должна совпадать с целевой — `python3 -V` на устройстве):

```bash
./scripts/make_offline_bundle.sh --py 3.10 --arch x86_64      # или --arch aarch64, --headless
```

Скопируйте папку репозитория вместе с `wheels/` на устройство и выполните:

```bash
./scripts/install_nosudo.sh --offline wheels
```

Если на устройстве не работает `python3 -m venv` (нет `python3-venv`), офлайн-обходы
недоступны — подготовьте окружение заранее или попросите установить `python3-venv`.

---

## 5. RealSense Viewer («отдельная программа» Intel)

Viewer полезен, чтобы убедиться, что камера исправна, подобрать настройки
(пресет, экспозиция, лазер), **обновить прошивку** и записать `.bag`.

* **Ubuntu (с sudo):** ставится `install_sudo.sh` → команда `realsense-viewer`.
* **Linux без sudo:** `./scripts/build_from_source.sh --with-viewer` (если есть dev-библиотеки).
* **Windows:** скачайте `Intel.RealSense.Viewer.exe` со страницы релизов
  <https://github.com/IntelRealSense/librealsense/releases> (раздел *Assets*), запустите —
  установка не требуется. Удобно для проверки камеры и обновления прошивки
  перед переносом на Linux-устройство.

**Прошивка.** `python examples/list_devices.py` показывает текущую и рекомендуемую
версии. Если Viewer предлагает обновить — обновите (камера должна быть на USB 3, не
отключайте её во время прошивки). Без GUI: `rs-fw-update -l` и `rs-fw-update -f файл.bin`.

---

## 6. Использование кода

### 6.1. Примеры

```bash
source env.sh
python examples/list_devices.py --profiles          # все режимы камеры
python examples/live_view.py                        # окно; мышь — расстояние до точки
python examples/live_view.py --headless --seconds 10  # по SSH: расстояние до центра в консоль
python examples/live_view.py --preset high_accuracy --max-dist 4
python examples/capture.py --count 20 --interval 0.5 --out captures/
python examples/pointcloud.py --out cloud.ply --stride 2 --max-dist 3
python examples/record_bag.py --seconds 10 --out rec.bag
python examples/live_view.py --bag rec.bag          # без камеры, из записи
```

Общие параметры: `--width/--height/--fps` (по умолчанию 848x480 @ 30 — оптимальный
режим глубины D455), `--no-color`, `--no-align`, `--no-filters`, `--serial`,
`--min-dist/--max-dist`, `--preset`.

### 6.2. В своём коде

```python
import sys; sys.path.insert(0, "/путь/к/realsense-d455-depth")   # или скопируйте пакет к себе
from realsense_depth.camera import D455Camera, StreamConfig, FilterConfig

with D455Camera(streams=StreamConfig(fps=30), filters=FilterConfig(max_distance_m=5)) as cam:
    b = cam.get_frames()
    depth_u16 = b.depth                       # np.uint16 (480, 848), 0 = нет данных
    depth_m = b.depth * b.depth_scale         # метры
    rgb = b.color                             # np.uint8 (480, 848, 3), BGR
    print(cam.distance_at(b, 424, 240))       # расстояние в центре, м
    print(cam.deproject(b, 424, 240))         # [X, Y, Z] в метрах
    print(b.intrinsics)                       # fx, fy, ppx, ppy — для своих расчётов
```

Важно знать о данных:
* **Глубина — `uint16`, 0 = «нет данных»** (тени, блики, слишком близко/далеко).
  Метры = значение × `depth_scale` (у D455 по умолчанию 0.001, т.е. миллиметры).
* **Рабочий диапазон D455:** примерно от 0.4 м (на 848x480) до 6+ м; погрешность растёт
  примерно квадратично с расстоянием (~2 % на 4 м).
* **Выравнивание (`align_to_color=True`)** — глубина пересчитывается в ракурс цветной
  камеры, пиксель (x, y) глубины соответствует пикселю (x, y) RGB. Без выравнивания
  глубина в координатах левого ИК-сенсора.
* **Фильтры** (порог → disparity → spatial → temporal → обратно) уменьшают шум;
  temporal-фильтр «накапливается» за несколько кадров. `--no-filters` — сырые данные.
* **Пресеты:** `high_accuracy` — меньше ложных точек, больше пропусков;
  `high_density` — плотнее, но шумнее.
* Сохранение: `.npy` и 16-битный `.png` хранят глубину без потерь; `*_depth_vis.png` —
  только картинка для просмотра, для расчётов не годится.

### 6.3. Тесты без камеры

```bash
python -m pytest tests/        # или: python tests/test_processing.py
```

---

## 7. Подключение на стороннем устройстве — чек-лист

1. Подключить камеру в **USB 3** (синий порт), без пассивных хабов; на Raspberry Pi —
   в синий порт, питание от штатного БП.
2. `lsusb | grep 8086` → строка `Intel Corp. RealSense D455` (ID `8086:0b5c`).
3. `./scripts/check_env.sh` → нет сообщений `[x]`.
4. Установка: `install_sudo.sh` **или** `install_nosudo.sh` (+ udev от администратора).
5. `source env.sh && python examples/list_devices.py` → камера, USB 3.x.
6. `python examples/live_view.py` (или `--headless`).

Если что-то пошло не так — [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md).

---

## 8. Виртуальная машина (VirtualBox, VMware, KVM)

Если Linux запущен в виртуальной машине, камера, воткнутая в компьютер, **принадлежит
хост-системе** (например, Windows) и в гостевой Linux сама не попадает: `lsusb` её
не показывает. `./scripts/check_env.sh` распознаёт ВМ и печатает подсказку для своего
гипервизора.

### 8.1. VirtualBox (хост — Windows/Linux/macOS)

1. **Выключите** ВМ полностью (не «сохранить состояние»).
2. VirtualBox → выбрать ВМ → **Настроить → USB**:
   * включить **USB-контроллер** и выбрать **USB 3.0 (xHCI)**. Если пункта нет или он
     неактивен — установите **VirtualBox Extension Pack** той же версии, что и VirtualBox
     (virtualbox.org → Downloads), затем перезапустите VirtualBox;
   * кнопка **«+» (добавить фильтр)** → выбрать *Intel(R) RealSense(TM) Depth Camera 455*.
     Если её нет в списке — добавить пустой фильтр и вписать **Vendor ID `8086`**,
     **Product ID `0b5c`** (остальные поля пустые).
3. На хосте закройте всё, что может держать камеру: RealSense Viewer, приложение
   «Камера», браузер с видеозвонком, OBS.
4. Запустите ВМ. Если камера не подключилась сама — в окне ВМ меню
   **Устройства → USB → Intel RealSense D455** (галочка).
5. Проверка в гостевом Linux:
   ```bash
   lsusb | grep 8086          # Intel Corp. RealSense D455
   ./scripts/check_env.sh     # раздел USB: «Скорость USB: 5000 Мбит/с»
   ```

**Почему важен именно фильтр, а не разовое подключение через меню.** При запуске
потоков и при аппаратном сбросе D455 отключается от USB и подключается заново (иногда
с другим Product ID). Без фильтра VirtualBox отдаёт переподключившееся устройство
обратно хосту, и в ВМ камера «пропадает». Если камеру иногда перехватывает хост —
добавьте второй фильтр с Vendor ID `8086` и пустым Product ID.

Пользователь гостевой ОС в группу `vboxusers` добавлять не нужно — эта группа нужна
только на **Linux-хосте** (там: `sudo usermod -aG vboxusers $USER` и перелогиниться).

### 8.2. VMware Workstation / Player

VM → Settings → **USB Controller → USB compatibility: USB 3.1**, включить
*Show all USB input devices*. После запуска: VM → Removable Devices →
Intel RealSense D455 → **Connect (Disconnect from host)**.

### 8.3. KVM/QEMU (virt-manager)

Add Hardware → **Controller: USB, модель `qemu-xhci`**, затем Add Hardware →
**USB Host Device → 8086:0b5c**. Для устойчивой работы лучше пробросить целиком
PCI-контроллер USB (VFIO), тогда переподключения камеры ВМ не замечает.

### 8.4. Ограничения ВМ

* Проброс USB 3 в ВМ медленнее и менее стабилен, чем «железо». Типичные симптомы —
  `Frame didn't arrive`, падение fps, камера пропадает при старте потока.
  Помогает: `--fps 15`, меньшее разрешение (`--width 640 --height 480`), `--no-color`.
* Если `check_env.sh` показывает 480 Мбит/с — в настройках ВМ выбран контроллер
  USB 1.1/2.0, либо камера на хосте подключена в порт USB 2.
* WSL2 — см. [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md#wsl2-windows) (`usbipd-win`).
* Для постоянной работы и измерений рекомендуется нативный Linux (установка на диск
  или live-USB): код и скрипты те же.
* Проверить, что камера исправна, можно прямо на хосте Windows через RealSense Viewer
  (раздел 5) — только закройте его перед подключением камеры к ВМ.

## 9. Полезные ссылки

* SDK librealsense: <https://github.com/IntelRealSense/librealsense>
* Установка на Linux (официально): `doc/distribution_linux.md` и `doc/installation.md` в репозитории SDK
* Python-примеры Intel: `wrappers/python/examples` в репозитории SDK
* Документация по фильтрам постобработки: `doc/post-processing-filters.md`
