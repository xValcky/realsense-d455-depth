#!/usr/bin/env bash
# Установка С sudo (Ubuntu/Debian): официальный пакет Intel librealsense2 из apt,
# RealSense Viewer (realsense-viewer), утилиты rs-*, правила udev и Python-окружение.
#
#   ./scripts/install_sudo.sh            # пакеты Intel + udev + .venv
#   ./scripts/install_sudo.sh --dkms     # + модуль ядра librealsense2-dkms (обычно НЕ нужен, см. README)
#   ./scripts/install_sudo.sh --no-python
#   ./scripts/install_sudo.sh --deps-only  # только системные зависимости для build_from_source.sh
#
# Репозиторий Intel поддерживает Ubuntu LTS (focal 20.04, jammy 22.04; для новых
# релизов наличие пакетов проверяется). Для других дистрибутивов (Debian,
# Raspberry Pi OS, Jetson) скрипт ставит зависимости и предлагает сборку из исходников.
set -euo pipefail
source "$(dirname "$0")/common.sh"

DKMS=0; PYTHON_ENV=1; DEPS_ONLY=0
while [ $# -gt 0 ]; do
  case "$1" in
    --dkms) DKMS=1 ;;
    --no-python) PYTHON_ENV=0 ;;
    --deps-only) DEPS_ONLY=1 ;;
    -h|--help) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "Неизвестный параметр: $1" ;;
  esac
  shift
done

can_sudo || die "Нет прав sudo. Используйте ./scripts/install_nosudo.sh (см. README, «Установка без sudo»)."
have apt-get || die "Скрипт рассчитан на apt (Ubuntu/Debian). Для других ОС: ./scripts/build_from_source.sh"

ID="$(os_id)"; CODENAME="$(os_codename)"
info "ОС: $(os_pretty) ($CODENAME), $(arch)"

step "Базовые зависимости"
$SUDO apt-get update
$SUDO apt-get install -y --no-install-recommends \
  ca-certificates curl gnupg lsb-release usbutils v4l-utils \
  python3 python3-venv python3-pip \
  libgl1 libglib2.0-0          # нужны для opencv-python (import cv2)

install_build_deps() {
  step "Зависимости для сборки librealsense из исходников"
  $SUDO apt-get install -y --no-install-recommends \
    git cmake build-essential pkg-config libusb-1.0-0-dev libudev-dev libssl-dev \
    python3-dev \
    libgtk-3-dev libglfw3-dev libgl1-mesa-dev libglu1-mesa-dev \
    libxrandr-dev libxinerama-dev libxcursor-dev libxi-dev
}

if [ "$DEPS_ONLY" -eq 1 ]; then
  install_build_deps
  ok "Зависимости установлены. Дальше: ./scripts/build_from_source.sh --with-viewer"
  exit 0
fi

APT_OK=0
if [ "$ID" = "ubuntu" ] && [[ "$(arch)" =~ ^(x86_64|aarch64)$ ]]; then
  step "Подключаю apt-репозиторий Intel RealSense"
  $SUDO mkdir -p /etc/apt/keyrings
  curl -fsSL https://librealsense.intel.com/Debian/librealsense.pgp | $SUDO tee /etc/apt/keyrings/librealsense.pgp >/dev/null
  echo "deb [signed-by=/etc/apt/keyrings/librealsense.pgp] https://librealsense.intel.com/Debian/apt-repo $CODENAME main" \
    | $SUDO tee /etc/apt/sources.list.d/librealsense.list >/dev/null
  if $SUDO apt-get update && apt-cache show librealsense2-utils >/dev/null 2>&1; then
    APT_OK=1
  else
    warn "Для $CODENAME в репозитории Intel нет пакетов. Убираю источник."
    $SUDO rm -f /etc/apt/sources.list.d/librealsense.list
    $SUDO apt-get update || true
  fi
fi

if [ "$APT_OK" -eq 1 ]; then
  step "Устанавливаю librealsense2 (utils = realsense-viewer + rs-* утилиты, dev = заголовки C++)"
  PKGS=(librealsense2-utils librealsense2-dev)
  if [ "$DKMS" -eq 1 ]; then
    PKGS=(librealsense2-dkms "${PKGS[@]}")
    warn "DKMS собирает модуль под текущее ядро. На новых ядрах (6.x, HWE) сборка может упасть —"
    warn "тогда удалите пакет: sudo apt-get purge librealsense2-dkms. D455 работает и без него."
  fi
  $SUDO apt-get install -y "${PKGS[@]}"
  ok "Установлено: $(dpkg-query -W -f='${Version}' librealsense2-utils 2>/dev/null)"
  # Пакет librealsense2-udev-rules ставится как зависимость — свои правила тоже кладём (не помешают)
else
  warn "Готовых пакетов Intel для этой системы нет — ставлю зависимости для сборки из исходников."
  install_build_deps
  warn "Дальше выполните: ./scripts/build_from_source.sh --with-viewer"
fi

step "Правила udev"
"$REPO_ROOT/scripts/install_udev_rules.sh" || true

step "Группы пользователя"
ME="${SUDO_USER:-${USER:-$(id -un)}}"
for g in plugdev video; do
  if getent group "$g" >/dev/null && ! id -nG "$ME" | grep -qw "$g"; then
    $SUDO usermod -aG "$g" "$ME" && info "Добавлен в группу $g (вступит в силу после перелогина)"
  fi
done

if [ "$PYTHON_ENV" -eq 1 ]; then
  step "Python-окружение"
  "$REPO_ROOT/scripts/install_nosudo.sh"
fi

echo
ok "Готово. Переподключите камеру. Проверка:"
echo "  rs-enumerate-devices -s      # утилита из librealsense2-utils"
echo "  realsense-viewer             # графическая программа Intel"
echo "  source env.sh && python examples/live_view.py"
