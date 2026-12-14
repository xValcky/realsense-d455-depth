#!/usr/bin/env bash
# Включить окна OpenCV (cv2.imshow) для examples/live_view.py.
#
# Типичная ситуация: установлен opencv-python-headless (вариант без окон) —
# install_nosudo.sh ставит его сам, если полному OpenCV не хватило системных
# библиотек. Тогда live_view.py работает только в режиме --headless.
#
#   ./scripts/enable_opencv_gui.sh            # в .venv проекта
#   ./scripts/enable_opencv_gui.sh --python ~/rs-env/bin/python
#
# Что делает:
#   1. удаляет все варианты OpenCV и ставит полный opencv-python;
#   2. если `import cv2` падает — находит недостающие .so и ставит их через apt
#      (если есть sudo; иначе печатает команду для администратора);
#   3. проверяет, что окно действительно открывается (Qt/xcb), и при ошибке
#      доустанавливает библиотеки xcb; под Wayland при необходимости включает
#      QT_QPA_PLATFORM=xcb (XWayland) и записывает это в env.sh.
set -euo pipefail
source "$(dirname "$0")/common.sh"

VPY="$REPO_ROOT/.venv/bin/python"
while [ $# -gt 0 ]; do
  case "$1" in
    --python) VPY="$2"; shift 2 ;;
    -h|--help) sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "Неизвестный параметр: $1" ;;
  esac
done
[ -x "$VPY" ] || die "Python окружения не найден: $VPY (сначала ./scripts/install_nosudo.sh)"
TMPD="$(mktemp -d)"; trap 'rm -rf "$TMPD"' EXIT
PIP=("$VPY" -m pip --disable-pip-version-check)

# Пакеты Ubuntu/Debian для библиотек, которых обычно не хватает opencv-python (Qt/xcb)
lib_to_pkg() {
  case "$1" in
    libGL.so*|libGLX*) echo libgl1 ;;
    libEGL*) echo libegl1 ;;
    libgthread-2.0*|libglib-2.0*|libgobject-2.0*) echo libglib2.0-0 ;;
    libSM.so*) echo libsm6 ;;
    libICE.so*) echo libice6 ;;
    libX11.so*) echo libx11-6 ;;
    libXext.so*) echo libxext6 ;;
    libXrender.so*) echo libxrender1 ;;
    libfontconfig*) echo libfontconfig1 ;;
    libfreetype*) echo libfreetype6 ;;
    libdbus-1*) echo libdbus-1-3 ;;
    libxkbcommon-x11*) echo libxkbcommon-x11-0 ;;
    libxkbcommon.so*) echo libxkbcommon0 ;;
    libxcb-cursor*) echo libxcb-cursor0 ;;
    libxcb-icccm*) echo libxcb-icccm4 ;;
    libxcb-image*) echo libxcb-image0 ;;
    libxcb-keysyms*) echo libxcb-keysyms1 ;;
    libxcb-render-util*) echo libxcb-render-util0 ;;
    libxcb-xinerama*) echo libxcb-xinerama0 ;;
    libxcb-xkb*) echo libxcb-xkb1 ;;
    libxcb-randr*) echo libxcb-randr0 ;;
    libxcb-shape*) echo libxcb-shape0 ;;
    libxcb-shm*) echo libxcb-shm0 ;;
    libxcb.so*) echo libxcb1 ;;
    *) echo "" ;;
  esac
}
XCB_PKGS=(libxcb-cursor0 libxcb-icccm4 libxcb-image0 libxcb-keysyms1 libxcb-randr0
          libxcb-render-util0 libxcb-shape0 libxcb-xinerama0 libxcb-xkb1 libxkbcommon-x11-0
          libgl1 libglib2.0-0 libsm6 libice6 libxext6 libxrender1 libfontconfig1 libdbus-1-3)

# Поставить пакеты apt, пропуская неизвестные этой версии дистрибутива
apt_install() {
  local want=() p
  for p in "$@"; do
    [ -n "$p" ] || continue
    if apt-cache show "$p" >/dev/null 2>&1; then want+=("$p"); else warn "Пакета $p нет в этой ОС — пропускаю"; fi
  done
  [ "${#want[@]}" -gt 0 ] || return 1
  if can_sudo && have apt-get; then
    info "Устанавливаю: ${want[*]}"
    $SUDO apt-get install -y --no-install-recommends "${want[@]}"
  else
    warn "Нет sudo. Попросите администратора выполнить:"
    echo "  sudo apt-get install -y ${want[*]}"
    return 2
  fi
}

opencv_req() { grep -E '^opencv-python([<>=! ]|$)' "$REPO_ROOT/requirements.txt" || echo opencv-python; }

# ---------------------------------------------------------------- 1. пакет
step "Текущий OpenCV"
"${PIP[@]}" list 2>/dev/null | grep -iE '^opencv' || info "OpenCV не установлен"

step "Ставлю полный opencv-python (с окнами)"
"${PIP[@]}" uninstall -y -q opencv-python-headless opencv-contrib-python-headless opencv-contrib-python opencv-python 2>/dev/null || true
"${PIP[@]}" install -q --force-reinstall --no-deps "$(opencv_req)"
"${PIP[@]}" install -q "$(opencv_req)"   # зависимости (numpy), если их нет
ok "$("${PIP[@]}" list 2>/dev/null | grep -iE '^opencv-python ')"

# ---------------------------------------------------------------- 2. import
step "Проверка import cv2"
if ! "$VPY" -c 'import cv2' 2>"$TMPD/imp.err"; then
  warn "$(tail -1 "$TMPD/imp.err")"
  mapfile -t LIBS < <(grep -oE 'lib[A-Za-z0-9_+.-]+\.so(\.[0-9]+)*' "$TMPD/imp.err" | sort -u)
  PKGS=(); for l in "${LIBS[@]}"; do PKGS+=("$(lib_to_pkg "$l")"); done
  info "Не хватает: ${LIBS[*]:-неизвестно}"
  if ! apt_install "${PKGS[@]}" libgl1 libglib2.0-0; then
    warn "Возвращаю opencv-python-headless, чтобы остальной код продолжал работать."
    "${PIP[@]}" uninstall -y -q opencv-python || true
    "${PIP[@]}" install -q --force-reinstall --no-deps "$(grep -E '^opencv-python-headless' "$REPO_ROOT/requirements-headless.txt")"
    exit 2
  fi
  "$VPY" -c 'import cv2' || die "import cv2 всё ещё падает — пришлите вывод: $VPY -c 'import cv2'"
fi
ok "import cv2 работает: $("$VPY" -c 'import cv2; print(cv2.__version__)')"

# ---------------------------------------------------------------- 3. окно
step "Проверка окна"
if [ -z "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then
  warn "Нет графического дисплея (DISPLAY/WAYLAND_DISPLAY не заданы)."
  warn "Запустите скрипт в терминале на рабочем столе (не по SSH), либо подключайтесь через ssh -X."
  exit 0
fi

probe() {
  timeout 20 "$VPY" -c '
import cv2, numpy as np
cv2.namedWindow("probe", cv2.WINDOW_AUTOSIZE)
cv2.imshow("probe", np.zeros((10, 10, 3), np.uint8))
cv2.waitKey(1)
cv2.destroyAllWindows()' >"$TMPD/gui.out" 2>&1
}

if probe; then
  ok "Окно OpenCV открывается"
else
  warn "Окно не открылось: $(grep -iE 'error|could not|cannot' "$TMPD/gui.out" | tail -2 | tr '\n' ' ')"
  FIXED=0
  if [ -n "${DISPLAY:-}" ] && grep -qiE 'wayland|platform plugin' "$TMPD/gui.out"; then
    info "Пробую QT_QPA_PLATFORM=xcb (XWayland)"
    if QT_QPA_PLATFORM=xcb probe; then FIXED=1; fi
  fi
  if [ "$FIXED" -eq 0 ] && grep -qiE 'xcb|platform plugin|lib[A-Za-z0-9_+-]+\.so' "$TMPD/gui.out"; then
    mapfile -t LIBS < <(grep -oE 'lib[A-Za-z0-9_+.-]+\.so(\.[0-9]+)*' "$TMPD/gui.out" | sort -u)
    PKGS=(); for l in "${LIBS[@]}"; do PKGS+=("$(lib_to_pkg "$l")"); done
    apt_install "${PKGS[@]}" "${XCB_PKGS[@]}" || exit 2
    if probe; then FIXED=2
    elif [ -n "${DISPLAY:-}" ] && QT_QPA_PLATFORM=xcb probe; then FIXED=1; fi
  fi
  case "$FIXED" in
    1)
      ok "Окно работает с QT_QPA_PLATFORM=xcb — добавляю в env.sh"
      if [ -f "$REPO_ROOT/env.sh" ] && ! grep -q QT_QPA_PLATFORM "$REPO_ROOT/env.sh"; then
        echo 'export QT_QPA_PLATFORM=xcb  # окна OpenCV под Wayland через XWayland' >>"$REPO_ROOT/env.sh"
      fi
      warn "Выполните заново: source env.sh" ;;
    2) ok "Окно OpenCV открывается" ;;
    *)
      err "Окно так и не открылось. Полный вывод проверки:"
      cat "$TMPD/gui.out" >&2
      err "Пришлите этот вывод; пока используйте: python examples/live_view.py --headless"
      exit 1 ;;
  esac
fi

echo
ok "Готово:  source env.sh && python examples/live_view.py"
