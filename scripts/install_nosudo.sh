#!/usr/bin/env bash
# Установка БЕЗ sudo: виртуальное окружение Python + pyrealsense2 из PyPI.
#
# Колесо pyrealsense2 из pip уже содержит librealsense (бэкенд RSUSB/libusb),
# поэтому системные пакеты, патчи ядра и DKMS НЕ нужны. Единственное, что
# требует root, — правила udev для доступа к USB (см. install_udev_rules.sh).
#
# Использование:
#   ./scripts/install_nosudo.sh                   # .venv + полный OpenCV (с окнами)
#   ./scripts/install_nosudo.sh --headless        # OpenCV без GUI (сервер, SSH, нет libGL)
#   ./scripts/install_nosudo.sh --uv 3.12         # свой Python 3.12 через uv (если системный не подходит)
#   ./scripts/install_nosudo.sh --offline wheels/ # установка из заранее скачанных колёс
#   ./scripts/install_nosudo.sh --venv ~/rs-env --python /usr/bin/python3.10
set -euo pipefail
source "$(dirname "$0")/common.sh"

VENV="$REPO_ROOT/.venv"
HEADLESS=0
UV_PY=""
OFFLINE=""
TMPD="$(mktemp -d)"
trap 'rm -rf "$TMPD"' EXIT

usage() { sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 0; }
while [ $# -gt 0 ]; do
  case "$1" in
    --venv) VENV="$(realpath -m "$2")"; shift 2 ;;
    --python) PYTHON="$2"; shift 2 ;;
    --headless) HEADLESS=1; shift ;;
    --uv)
      if [[ "${2:-}" =~ ^[0-9] ]]; then UV_PY="$2"; shift 2; else UV_PY="3.12"; shift; fi ;;
    --offline) OFFLINE="$(realpath "$2")"; shift 2 ;;
    -h|--help) usage ;;
    *) die "Неизвестный параметр: $1 (см. --help)" ;;
  esac
done

REQ="$REPO_ROOT/requirements.txt"
[ "$HEADLESS" -eq 1 ] && REQ="$REPO_ROOT/requirements-headless.txt"

# ---------------------------------------------------------------- платформа
step "Платформа"
info "ОС: $(os_pretty), архитектура: $(arch), ядро: $(uname -r)"
if have ldd; then
  GLIBC="$(ldd --version 2>/dev/null | head -1 | grep -oE '[0-9]+\.[0-9]+$' || true)"
  info "glibc: ${GLIBC:-не определена}"
  if [ -n "${GLIBC:-}" ] && [ "$(printf '%s\n' "$GLIBC" 2.17 | sort -V | head -1)" != "2.17" ]; then
    warn "glibc < 2.17: колёса manylinux не подойдут — используйте ./scripts/build_from_source.sh"
  fi
fi
case "$(arch)" in
  x86_64) ;;
  aarch64|arm64) info "ARM64: колёса pyrealsense2 есть для Python 3.9-3.12. Для 3.13+ используйте --uv 3.12." ;;
  *) warn "Архитектура $(arch): готовых колёс pyrealsense2 скорее всего нет — нужна сборка из исходников." ;;
esac

# ---------------------------------------------------------------- окружение
ensure_uv() {
  if have uv; then return 0; fi
  export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$PATH"
  if have uv; then return 0; fi
  info "Устанавливаю uv в ~/.local/bin (без sudo)"
  if download https://astral.sh/uv/install.sh "$TMPD/uv-install.sh"; then
    sh "$TMPD/uv-install.sh" >/dev/null
  fi
  export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$PATH"
  if ! have uv; then
    PY="$(find_python)" && "$PY" -m pip install --user uv >/dev/null 2>&1 || true
  fi
  have uv || die "Не удалось установить uv. Установите вручную: https://docs.astral.sh/uv/"
}

create_venv_stdlib() {
  local py="$1"
  if "$py" -m venv "$VENV" 2>"$TMPD/venv.err"; then return 0; fi
  warn "python -m venv не сработал: $(tail -1 "$TMPD/venv.err")"
  warn "(на Debian/Ubuntu не хватает пакета python3-venv, а без sudo его не поставить — обходим)"
  rm -rf "$VENV"

  info "Вариант 2: venv без pip + get-pip.py"
  if "$py" -m venv --without-pip "$VENV" 2>/dev/null \
     && download https://bootstrap.pypa.io/get-pip.py "$TMPD/get-pip.py" \
     && "$VENV/bin/python" "$TMPD/get-pip.py" -q; then
    return 0
  fi
  rm -rf "$VENV"

  info "Вариант 3: virtualenv.pyz (не требует установки)"
  if download https://bootstrap.pypa.io/virtualenv.pyz "$TMPD/virtualenv.pyz" \
     && "$py" "$TMPD/virtualenv.pyz" -q "$VENV"; then
    return 0
  fi
  rm -rf "$VENV"
  return 1
}

step "Виртуальное окружение: $VENV"
if [ -x "$VENV/bin/python" ]; then
  ok "Окружение уже существует — переиспользую (удалите папку для чистой установки)"
elif [ -n "$UV_PY" ]; then
  ensure_uv
  info "uv создаёт окружение с Python $UV_PY (скачает интерпретатор при необходимости)"
  uv venv --seed --python "$UV_PY" "$VENV"
else
  PY="$(find_python)" || die "Python >= 3.8 не найден. Запустите с --uv 3.12 — uv скачает Python в домашнюю папку."
  info "Python: $PY ($("$PY" -V 2>&1))"
  create_venv_stdlib "$PY" || {
    warn "Стандартные способы не сработали, пробую uv"
    UV_PY="$("$PY" -c 'import sys;print(f"{sys.version_info[0]}.{sys.version_info[1]}")')"
    ensure_uv
    uv venv --seed --python "$UV_PY" "$VENV"
  }
fi
VPY="$VENV/bin/python"
"$VPY" -m pip --version >/dev/null 2>&1 || die "В окружении нет pip: $VENV"
PYVER="$("$VPY" -c 'import sys;print(f"{sys.version_info[0]}.{sys.version_info[1]}")')"
ok "Python в окружении: $PYVER"

PIP_ARGS=(--disable-pip-version-check)
if [ -n "$OFFLINE" ]; then
  PIP_ARGS+=(--no-index --find-links "$OFFLINE")
  info "Офлайн-установка из $OFFLINE"
else
  "$VPY" -m pip install "${PIP_ARGS[@]}" -q --upgrade pip wheel || warn "Не удалось обновить pip (продолжаю)"
fi

# ---------------------------------------------------------------- pyrealsense2
step "Установка pyrealsense2"
if ! "$VPY" -m pip install "${PIP_ARGS[@]}" "$(grep -E '^pyrealsense2' "$REQ")"; then
  err "pip не смог установить pyrealsense2 для Python $PYVER / $(arch)."
  cat >&2 <<EOF
Возможные причины и решения:
  * Нет колеса для вашей версии Python (часто для самых новых версий).
      -> rm -rf "$VENV" && ./scripts/install_nosudo.sh --uv 3.12
  * Архитектура ARM (Jetson, Raspberry Pi) или старая glibc.
      -> ./scripts/build_from_source.sh --python "$VPY"
  * Нет интернета / прокси.
      -> export HTTPS_PROXY=http://proxy:port  или офлайн-пакет: ./scripts/make_offline_bundle.sh
EOF
  exit 1
fi
ok "pyrealsense2 $("$VPY" -c 'import pyrealsense2 as rs; print(getattr(rs, "__version__", "?"))')"

# ---------------------------------------------------------------- остальное
step "Установка numpy и OpenCV ($(basename "$REQ"))"
# opencv-python и opencv-python-headless пишут в одну папку cv2 и ломают друг друга —
# перед установкой убираем «другой» вариант
if [ "$HEADLESS" -eq 1 ]; then
  "$VPY" -m pip uninstall -y -q opencv-python opencv-contrib-python 2>/dev/null || true
else
  "$VPY" -m pip uninstall -y -q opencv-python-headless opencv-contrib-python-headless 2>/dev/null || true
fi
"$VPY" -m pip install "${PIP_ARGS[@]}" -r "$REQ"

step "Проверка импорта OpenCV"
if ! "$VPY" -c 'import cv2' 2>"$TMPD/cv2.err"; then
  warn "import cv2 упал: $(tail -1 "$TMPD/cv2.err")"
  if grep -qE 'lib[A-Za-z0-9_+.-]+\.so' "$TMPD/cv2.err"; then
    warn "Не хватает системной библиотеки: $(grep -oE 'lib[A-Za-z0-9_+.-]+\.so(\.[0-9]+)*' "$TMPD/cv2.err" | sort -u | tr '\n' ' ')"
    warn "Переключаюсь на opencv-python-headless (без окон, но запись/обработка работают)."
    warn "Чтобы вернуть окна (поставит недостающее через apt при наличии sudo): ./scripts/enable_opencv_gui.sh"
    "$VPY" -m pip uninstall -y -q opencv-python opencv-contrib-python || true
    "$VPY" -m pip install "${PIP_ARGS[@]}" --force-reinstall --no-deps "$(grep -E '^opencv-python-headless' "$REPO_ROOT/requirements-headless.txt")"
    "$VPY" -c 'import cv2' && ok "OpenCV headless работает (используйте --headless в live_view.py)"
  else
    die "OpenCV не импортируется — см. docs/TROUBLESHOOTING.md"
  fi
else
  ok "OpenCV $("$VPY" -c 'import cv2; print(cv2.__version__)')"
fi

# ---------------------------------------------------------------- env.sh
cat >"$REPO_ROOT/env.sh" <<EOF
# Автоматически создано install_nosudo.sh. Использование:  source env.sh
source "$VENV/bin/activate"
if [ -d "\$HOME/.local/librealsense/lib" ]; then
  export LD_LIBRARY_PATH="\$HOME/.local/librealsense/lib:\${LD_LIBRARY_PATH:-}"
  export PATH="\$HOME/.local/librealsense/bin:\$PATH"
fi
EOF
ok "Создан env.sh  (source env.sh — активировать окружение)"

# ---------------------------------------------------------------- камера
step "Проверка камеры"
N_DEV="$("$VPY" -c 'import pyrealsense2 as rs; print(len(rs.context().query_devices()))' 2>/dev/null || echo 0)"
if [ "$N_DEV" -gt 0 ]; then
  ok "Найдено устройств RealSense: $N_DEV"
  "$VPY" "$REPO_ROOT/examples/list_devices.py" || true
else
  if have lsusb && lsusb -d "${RS_VENDOR_ID}:" 2>/dev/null | grep -qiE '0b5c|0b07|0b3a|0ad3|0b5b'; then
    warn "Камера видна в lsusb, но pyrealsense2 её не открывает — почти наверняка нет прав (udev)."
    warn "Выполните: ./scripts/install_udev_rules.sh  (или попросите администратора)"
  else
    warn "Камера не обнаружена (не подключена или нет lsusb). Подключите к USB 3 и запустите ./scripts/check_env.sh"
  fi
fi

echo
ok "Установка завершена."
cat <<EOF
Дальше:
  source env.sh
  python examples/list_devices.py
  python examples/live_view.py        # или --headless по SSH
EOF
