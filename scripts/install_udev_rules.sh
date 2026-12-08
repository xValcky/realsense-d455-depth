#!/usr/bin/env bash
# Установить правила udev, чтобы камера работала без sudo.
# Это ЕДИНСТВЕННЫЙ шаг, которому принципиально нужен root (один раз).
# Если sudo нет — скрипт выведет готовую инструкцию для администратора.
set -euo pipefail
source "$(dirname "$0")/common.sh"

RULES_SRC="$REPO_ROOT/udev/99-realsense-d4xx.rules"
RULES_DST="/etc/udev/rules.d/99-realsense-d4xx.rules"

if [ -f "$RULES_DST" ] && cmp -s "$RULES_SRC" "$RULES_DST"; then
  ok "Правила уже установлены: $RULES_DST"; exit 0
fi
for f in /etc/udev/rules.d/99-realsense-libusb.rules /lib/udev/rules.d/60-librealsense2-udev-rules.rules \
         /usr/lib/udev/rules.d/60-librealsense2-udev-rules.rules; do
  if [ -f "$f" ]; then ok "Найдены официальные правила Intel: $f — дополнительные не обязательны."; fi
done

if ! can_sudo; then
  warn "Нет прав sudo. Попросите администратора выполнить (один раз):"
  cat <<EOF

  sudo cp $RULES_SRC $RULES_DST
  sudo udevadm control --reload-rules && sudo udevadm trigger

  (файл правил лежит в репозитории: udev/99-realsense-d4xx.rules)

Пока правил нет, камера будет видна в lsusb, но pyrealsense2 вернёт 0 устройств
или ошибку доступа (Permission denied / failed to open usb interface).
EOF
  exit 2
fi

step "Копирую правила в $RULES_DST"
$SUDO install -m 0644 "$RULES_SRC" "$RULES_DST"
if have udevadm; then
  $SUDO udevadm control --reload-rules
  $SUDO udevadm trigger
else
  warn "udevadm не найден (контейнер?). Правила применятся после перезагрузки/перезапуска udev."
fi
ok "Готово. Отключите и снова подключите камеру."
