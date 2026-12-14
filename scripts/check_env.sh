#!/usr/bin/env bash
# Диагностика: почему камера не работает. Ничего не меняет в системе, sudo не нужен.
#   ./scripts/check_env.sh
# Результат удобно приложить к вопросу/issue:  ./scripts/check_env.sh > diag.txt 2>&1
set -uo pipefail
source "$(dirname "$0")/common.sh"

PROBLEMS=0
problem() { err "$*"; PROBLEMS=$((PROBLEMS + 1)); }

vm_passthrough_hint() {
  case "$1" in
    VirtualBox) cat <<'EOF'
    Это VirtualBox: камеру нужно пробросить с хоста (подробно — README, раздел «Виртуальная машина»):
      1. Выключите ВМ -> Настроить -> USB -> включить контроллер USB 3.0 (xHCI)
         (нет пункта USB 3.0 — установите VirtualBox Extension Pack той же версии).
      2. Там же «+» -> добавить фильтр Intel RealSense D455 (Vendor 8086, Product 0b5c).
      3. Закройте на хосте программы, использующие камеру (Viewer, «Камера», браузер).
      4. Запустите ВМ; при необходимости: меню «Устройства -> USB -> Intel RealSense D455».
EOF
    ;;
    VMware) cat <<'EOF'
    Это VMware: VM -> Settings -> USB Controller -> USB 3.1; затем VM -> Removable Devices ->
      Intel RealSense D455 -> Connect. Включите «Automatically connect new USB devices».
EOF
    ;;
    KVM/QEMU) cat <<'EOF'
    Это KVM/QEMU: добавьте контроллер qemu-xhci и USB-устройство 8086:0b5c
      (virt-manager: Add Hardware -> USB Host Device). Устройство переподключается при старте —
      пробрасывайте целиком USB-контроллер (PCI passthrough) или используйте правило по vendor/product.
EOF
    ;;
    *) echo "    Пробросьте USB-устройство 8086:0b5c в настройках гипервизора ($1) через контроллер USB 3." ;;
  esac
}

vm_usb3_hint() {
  echo "    В ВМ ($1) это обычно значит, что выбран контроллер USB 1.1/2.0 — включите USB 3.0 (xHCI) в настройках ВМ."
}

step "Система"
info "ОС: $(os_pretty) | ядро $(uname -r) | $(arch)"
have ldd && info "glibc: $(ldd --version 2>/dev/null | head -1)"
info "Пользователь: $(id -un), группы: $(id -nG)"
if can_sudo; then info "sudo: есть"; else warn "sudo: нет (используйте install_nosudo.sh)"; fi
[ -f /.dockerenv ] && warn "Запуск внутри Docker: нужен --privileged -v /dev:/dev (или --device) и правила udev на ХОСТЕ"
grep -qi microsoft /proc/version 2>/dev/null && warn "WSL: USB-камеру нужно пробросить через usbipd-win; надёжнее нативный Linux"

# Виртуальная машина: камеру нужно явно пробросить из хост-системы
VM="$(detect_vm)"
if [ -n "$VM" ]; then
  warn "Работа в виртуальной машине: $VM. USB-камера сама в гостевую ОС не попадает — её нужно пробросить."
  [ "$VM" = "VirtualBox" ] && have VBoxControl && info "Версия гостевых дополнений: $(VBoxControl -V 2>/dev/null)"
fi

step "USB"
if have lsusb; then
  LINE="$(lsusb -d "${RS_VENDOR_ID}:" 2>/dev/null | grep -iE '0b5c|0b07|0b3a|0ad3|0b5b|0adb' || true)"
  if [ -n "$LINE" ]; then
    ok "Камера в lsusb: $LINE"
    BUS="$(echo "$LINE" | awk '{print $2}')"; DEV="$(echo "$LINE" | awk '{print $4}' | tr -d ':')"
    NODE="/dev/bus/usb/$BUS/$DEV"
    if [ -e "$NODE" ]; then
      info "Узел: $(ls -l "$NODE")"
      if [ -r "$NODE" ] && [ -w "$NODE" ]; then ok "Права на чтение/запись USB-узла есть"
      else problem "Нет прав на $NODE -> нужны правила udev: ./scripts/install_udev_rules.sh"; fi
    fi
    echo "$LINE" | grep -qi 0adb && problem "Камера в режиме восстановления (0adb) — перепрошейте в RealSense Viewer или rs-fw-update"
    # Скорость: 5000M = USB 3, 480M = USB 2
    SPEED_FILE="$(grep -l -i "^${RS_D455_PID}$" /sys/bus/usb/devices/*/idProduct 2>/dev/null | head -1)"
    if [ -n "$SPEED_FILE" ]; then
      SPEED="$(cat "$(dirname "$SPEED_FILE")/speed" 2>/dev/null || echo '?')"
      if [ "$SPEED" = "480" ] || [ "$SPEED" = "12" ]; then
        problem "Камера на USB 2 (${SPEED} Мбит/с). Нужен синий порт USB 3 и кабель USB 3 (лучше родной)."
        [ -n "$VM" ] && vm_usb3_hint "$VM"
      else ok "Скорость USB: ${SPEED} Мбит/с"; fi
    fi
  else
    problem "Камера не видна в lsusb. Проверьте кабель (именно USB 3 C-to-A/C), другой порт, питание хаба."
    [ -n "$VM" ] && vm_passthrough_hint "$VM"
  fi
else
  warn "lsusb не установлен (пакет usbutils). Проверяю /sys напрямую"
  if grep -qil "^${RS_VENDOR_ID}$" /sys/bus/usb/devices/*/idVendor 2>/dev/null; then ok "Устройство Intel есть в /sys/bus/usb"
  else problem "Устройство Intel не найдено в /sys/bus/usb"; fi
fi

step "Правила udev"
FOUND_RULES=0
for f in /etc/udev/rules.d/*realsense* /lib/udev/rules.d/*realsense* /usr/lib/udev/rules.d/*realsense*; do
  [ -e "$f" ] && { ok "$f"; FOUND_RULES=1; }
done
[ "$FOUND_RULES" -eq 0 ] && warn "Правила RealSense не найдены (без них доступ к камере только от root)"

step "Ядро / V4L2"
if lsmod 2>/dev/null | grep -q '^uvcvideo'; then info "uvcvideo загружен"; else info "uvcvideo не загружен (для pip-версии не обязателен)"; fi
ls /dev/video* >/dev/null 2>&1 && info "Узлы V4L2: $(ls /dev/video* | tr '\n' ' ')"
dpkg -l 2>/dev/null | grep -E '^ii\s+librealsense2' | awk '{print "  apt: "$2" "$3}'

step "Python"
PY="$REPO_ROOT/.venv/bin/python"
[ -x "$PY" ] || PY="$(find_python || true)"
if [ -z "$PY" ]; then
  problem "Python 3.8+ не найден"
else
  info "Интерпретатор: $PY ($("$PY" -V 2>&1))"
  [ -x "$REPO_ROOT/.venv/bin/python" ] || warn "Окружение .venv не создано — ./scripts/install_nosudo.sh"
  "$PY" - <<'PY'
import importlib, sys
for name in ("numpy", "cv2", "pyrealsense2"):
    try:
        m = importlib.import_module(name)
        print(f"  [ok] {name} {getattr(m, '__version__', '')}  ({getattr(m, '__file__', '')})")
    except Exception as e:  # noqa: BLE001
        print(f"  [x]  {name}: {e}")
try:
    from importlib import metadata
    cv_pkgs = sorted(d.metadata["Name"] for d in metadata.distributions()
                     if (d.metadata["Name"] or "").lower().startswith("opencv"))
    if cv_pkgs:
        print(f"  Пакеты OpenCV: {', '.join(cv_pkgs)}")
    if len(cv_pkgs) > 1:
        print("  [x]  Установлено несколько вариантов OpenCV — они конфликтуют. ./scripts/enable_opencv_gui.sh")
    elif any("headless" in p.lower() for p in cv_pkgs):
        print("  [!]  OpenCV без окон (headless): live_view.py только с --headless. Окна: ./scripts/enable_opencv_gui.sh")
except Exception:  # noqa: BLE001
    pass
try:
    import pyrealsense2 as rs
    devs = rs.context().query_devices()
    print(f"  Устройств RealSense видно из Python: {len(devs)}")
    for d in devs:
        g = lambda k: d.get_info(k) if d.supports(k) else "?"
        print(f"    - {g(rs.camera_info.name)}  S/N {g(rs.camera_info.serial_number)}  "
              f"FW {g(rs.camera_info.firmware_version)}  USB {g(rs.camera_info.usb_type_descriptor)}")
except Exception as e:  # noqa: BLE001
    print(f"  Ошибка при опросе устройств: {e}")
PY
fi

step "Графика"
if [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then ok "Дисплей: ${DISPLAY:-}${WAYLAND_DISPLAY:-}"
else warn "Нет DISPLAY — окна не откроются; используйте --headless или ssh -X"; fi
if [ -n "${PY:-}" ] && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] && "$PY" -c 'import cv2' 2>/dev/null; then
  GUI_OUT="$(timeout 20 "$PY" -c 'import cv2; cv2.namedWindow("probe"); cv2.waitKey(1); cv2.destroyAllWindows()' 2>&1)"
  if [ $? -eq 0 ]; then ok "Окна OpenCV открываются (live_view.py покажет картинку)"
  else
    warn "Окна OpenCV НЕ открываются: $(echo "$GUI_OUT" | grep -iE 'error|could not|cannot' | tail -1)"
    warn "  Исправить: ./scripts/enable_opencv_gui.sh   (до этого: live_view.py --headless)"
  fi
fi
have realsense-viewer && ok "realsense-viewer: $(command -v realsense-viewer)" || info "realsense-viewer не установлен (необязателен)"
have rs-enumerate-devices && info "rs-enumerate-devices: $(command -v rs-enumerate-devices)"

echo
if [ "$PROBLEMS" -eq 0 ]; then ok "Явных проблем не найдено."
else err "Найдено проблем: $PROBLEMS — см. сообщения [x] выше и docs/TROUBLESHOOTING.md"; fi
