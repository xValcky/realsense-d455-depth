#!/usr/bin/env bash
# Сборка librealsense из исходников В ДОМАШНЮЮ ПАПКУ (без sudo).
# Нужна, когда pip не находит колесо pyrealsense2 (ARM: Jetson, Raspberry Pi;
# редкие версии Python; старая glibc) или нужен realsense-viewer без прав root.
#
#   ./scripts/build_from_source.sh                         # библиотека + rs-утилиты + pyrealsense2 в .venv
#   ./scripts/build_from_source.sh --with-viewer           # + realsense-viewer (нужны dev-пакеты X11/OpenGL)
#   ./scripts/build_from_source.sh --version v2.59.2 --prefix ~/opt/librealsense
#   ./scripts/build_from_source.sh --python ~/rs-env/bin/python --cuda   # Jetson с CUDA
#
# Что делает:
#   1. проверяет git, cmake, компилятор C++, pkg-config, libusb;
#      cmake без sudo ставится через pip, libusb — собирается в префикс;
#   2. собирает librealsense с бэкендом RSUSB (не нужны патчи ядра и DKMS),
#      статически (BUILD_SHARED_LIBS=OFF) — меньше проблем с LD_LIBRARY_PATH;
#   3. копирует модуль pyrealsense2 в site-packages выбранного Python.
# Единственное, что по-прежнему требует root, — правила udev (install_udev_rules.sh).
set -euo pipefail
source "$(dirname "$0")/common.sh"

LIBRS_VERSION="${LIBRS_VERSION:-v2.59.2}"
PREFIX="$HOME/.local/librealsense"
SRC_DIR="$HOME/.cache/librealsense-src"
PY_BIN=""
WITH_VIEWER=0
CUDA=0
JOBS="$(build_jobs)"
LIBUSB_VERSION="1.0.27"

while [ $# -gt 0 ]; do
  case "$1" in
    --version) LIBRS_VERSION="$2"; shift 2 ;;
    --prefix) PREFIX="$(realpath -m "$2")"; shift 2 ;;
    --python) PY_BIN="$2"; shift 2 ;;
    --with-viewer) WITH_VIEWER=1; shift ;;
    --cuda) CUDA=1; shift ;;
    --jobs) JOBS="$2"; shift 2 ;;
    -h|--help) sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "Неизвестный параметр: $1" ;;
  esac
done

if [ -z "$PY_BIN" ]; then
  if [ -x "$REPO_ROOT/.venv/bin/python" ]; then PY_BIN="$REPO_ROOT/.venv/bin/python"
  else PY_BIN="$(find_python)" || die "Python не найден. Сначала: ./scripts/install_nosudo.sh (создаст .venv; ошибку pyrealsense2 там можно игнорировать)"
  fi
fi
info "Версия librealsense: $LIBRS_VERSION  |  префикс: $PREFIX  |  Python: $PY_BIN  |  потоков: $JOBS"

mkdir -p "$PREFIX" "$(dirname "$SRC_DIR")"
export PATH="$PREFIX/bin:$HOME/.local/bin:$PATH"
export PKG_CONFIG_PATH="$PREFIX/lib/pkgconfig:$PREFIX/lib64/pkgconfig:${PKG_CONFIG_PATH:-}"

# ---------------------------------------------------------------- инструменты
step "Проверка инструментов сборки"
have git || die "Нет git. Без sudo: conda install -c conda-forge git  или попросите администратора."
CXX_BIN="${CXX:-}"
if [ -z "$CXX_BIN" ]; then for c in g++ c++ clang++; do have "$c" && CXX_BIN="$c" && break; done; fi
[ -n "$CXX_BIN" ] || die "Нет компилятора C++. Без sudo: conda install -c conda-forge cxx-compiler make"
have make || have ninja || die "Нет make/ninja. Без sudo: conda install -c conda-forge make  (или pip install ninja)"
ok "Компилятор: $CXX_BIN ($("$CXX_BIN" -dumpversion))"

cmake_ok() {
  have cmake || return 1
  local v; v="$(cmake --version | head -1 | grep -oE '[0-9]+\.[0-9]+' | head -1)"
  [ "$(printf '%s\n' "$v" 3.16 | sort -V | head -1)" = "3.16" ]
}
if ! cmake_ok; then
  info "cmake отсутствует или старый — ставлю через pip (в ~/.local/bin)"
  "$PY_BIN" -m pip install --user -q cmake 2>/dev/null || "$PY_BIN" -m pip install -q cmake
  hash -r
  # cmake мог встать в bin виртуального окружения
  export PATH="$(dirname "$PY_BIN"):$PATH"
  cmake_ok || die "Не удалось получить cmake >= 3.16"
fi
ok "$(cmake --version | head -1)"

if ! have pkg-config; then
  warn "Нет pkg-config: cmake librealsense может не найти libusb."
  warn "Без sudo: conda install -c conda-forge pkg-config  (или попросите установить pkg-config)."
fi

# ---------------------------------------------------------------- libusb
libusb_found() {
  if have pkg-config && pkg-config --exists libusb-1.0; then return 0; fi
  [ -f /usr/include/libusb-1.0/libusb.h ] || [ -f "$PREFIX/include/libusb-1.0/libusb.h" ]
}
if libusb_found; then
  ok "libusb-1.0 найден"
else
  step "libusb-1.0 (заголовки) не найден — собираю $LIBUSB_VERSION в $PREFIX"
  tmp="$(mktemp -d)"
  download "https://github.com/libusb/libusb/releases/download/v${LIBUSB_VERSION}/libusb-${LIBUSB_VERSION}.tar.bz2" "$tmp/libusb.tar.bz2"
  tar -xjf "$tmp/libusb.tar.bz2" -C "$tmp"
  ( cd "$tmp/libusb-${LIBUSB_VERSION}" \
    && ./configure --prefix="$PREFIX" --disable-udev --enable-shared --enable-static >/dev/null \
    && make -j"$JOBS" >/dev/null && make install >/dev/null )
  rm -rf "$tmp"
  libusb_found || die "Сборка libusb не удалась"
  ok "libusb установлен в $PREFIX"
fi

# ---------------------------------------------------------------- исходники
step "Исходники librealsense $LIBRS_VERSION"
if [ -d "$SRC_DIR/.git" ]; then
  git -C "$SRC_DIR" fetch --depth 1 origin "refs/tags/$LIBRS_VERSION:refs/tags/$LIBRS_VERSION" 2>/dev/null || true
  git -C "$SRC_DIR" checkout -q "$LIBRS_VERSION"
else
  git clone --depth 1 --branch "$LIBRS_VERSION" https://github.com/IntelRealSense/librealsense.git "$SRC_DIR"
fi

# ---------------------------------------------------------------- сборка
BUILD_DIR="$SRC_DIR/build-rsusb"
mkdir -p "$BUILD_DIR"
CMAKE_ARGS=(
  -S "$SRC_DIR" -B "$BUILD_DIR"
  -DCMAKE_BUILD_TYPE=Release
  -DCMAKE_INSTALL_PREFIX="$PREFIX"
  -DCMAKE_PREFIX_PATH="$PREFIX"
  -DCMAKE_INSTALL_RPATH="$PREFIX/lib"
  -DCMAKE_POSITION_INDEPENDENT_CODE=ON
  -DBUILD_SHARED_LIBS=OFF
  -DFORCE_RSUSB_BACKEND=ON
  -DBUILD_PYTHON_BINDINGS=ON
  -DPYTHON_EXECUTABLE="$PY_BIN"
  -DPython_EXECUTABLE="$PY_BIN"
  -DPython3_EXECUTABLE="$PY_BIN"
  -DBUILD_EXAMPLES=ON
  -DBUILD_TOOLS=ON
  -DBUILD_GRAPHICAL_EXAMPLES="$([ "$WITH_VIEWER" -eq 1 ] && echo ON || echo OFF)"
  -DBUILD_UNIT_TESTS=OFF
  -DCHECK_FOR_UPDATES=OFF
  -DBUILD_WITH_CUDA="$([ "$CUDA" -eq 1 ] && echo ON || echo OFF)"
)
have ninja && CMAKE_ARGS+=(-G Ninja)

step "cmake configure (скачает pybind11 — нужен интернет)"
if ! cmake "${CMAKE_ARGS[@]}"; then
  err "cmake configure упал."
  if [ "$WITH_VIEWER" -eq 1 ]; then
    err "Для --with-viewer нужны dev-пакеты X11/OpenGL (libgl1-mesa-dev, libxrandr-dev, libxinerama-dev,"
    err "libxcursor-dev, libxi-dev, libgtk-3-dev). Без sudo их не поставить — соберите без --with-viewer"
    err "и используйте RealSense Viewer на другом компьютере (Windows/Ubuntu с sudo)."
  fi
  exit 1
fi

step "Сборка (-j$JOBS). Это 10-60 минут; на Jetson/RPi при нехватке памяти уменьшите --jobs"
cmake --build "$BUILD_DIR" -j"$JOBS"
cmake --install "$BUILD_DIR" >/dev/null || warn "cmake --install завершился с ошибкой (продолжаю — модуль Python копируется отдельно)"

# ---------------------------------------------------------------- python
step "Установка модуля pyrealsense2 в $PY_BIN"
SITE="$("$PY_BIN" -c 'import sysconfig; print(sysconfig.get_paths()["platlib"])')"
mapfile -t MODS < <(find "$BUILD_DIR" -name 'pyrealsense2*.so' -o -name 'pybackend2*.so' | grep -v '/CMakeFiles/')
[ "${#MODS[@]}" -gt 0 ] || die "Собранный модуль pyrealsense2*.so не найден в $BUILD_DIR"
if [ -w "$SITE" ]; then
  DEST="$SITE"
else
  DEST="$("$PY_BIN" -c 'import site; print(site.getusersitepackages())')"
  mkdir -p "$DEST"
  warn "$SITE недоступен на запись — кладу в пользовательский $DEST"
fi
"$PY_BIN" -m pip uninstall -y -q pyrealsense2 2>/dev/null || true
for m in "${MODS[@]}"; do cp -f "$m" "$DEST/"; info "  $(basename "$m") -> $DEST"; done

export LD_LIBRARY_PATH="$PREFIX/lib:${LD_LIBRARY_PATH:-}"
"$PY_BIN" -c 'import pyrealsense2 as rs; print("pyrealsense2 импортируется, устройств:", len(rs.context().query_devices()))' \
  || die "Модуль скопирован, но не импортируется. См. docs/TROUBLESHOOTING.md"

cat >"$PREFIX/env.sh" <<EOF
# source $PREFIX/env.sh — утилиты rs-* и realsense-viewer из сборки
export PATH="$PREFIX/bin:\$PATH"
export LD_LIBRARY_PATH="$PREFIX/lib:\${LD_LIBRARY_PATH:-}"
EOF

echo
ok "librealsense $LIBRS_VERSION собран и установлен в $PREFIX"
echo "  source $PREFIX/env.sh"
echo "  rs-enumerate-devices -s"
[ "$WITH_VIEWER" -eq 1 ] && echo "  realsense-viewer"
echo "  python examples/list_devices.py"
warn "Не забудьте правила udev: ./scripts/install_udev_rules.sh (нужен root один раз)"
