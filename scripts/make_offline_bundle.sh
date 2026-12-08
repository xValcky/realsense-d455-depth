#!/usr/bin/env bash
# Подготовить колёса Python для устройства БЕЗ интернета.
# Запускается на любой машине с интернетом и pip (Linux; на Windows — через Git Bash/WSL).
#
#   ./scripts/make_offline_bundle.sh --py 3.10 --arch x86_64 [--headless] [--out wheels]
#
# Затем скопируйте папку репозитория (вместе с wheels/) на целевое устройство и выполните:
#   ./scripts/install_nosudo.sh --offline wheels
# Версия Python (--py) должна совпадать с python3 на целевом устройстве: python3 -V
set -euo pipefail
source "$(dirname "$0")/common.sh"

PYV=""; ARCH="x86_64"; OUT="$REPO_ROOT/wheels"; REQ="$REPO_ROOT/requirements.txt"
while [ $# -gt 0 ]; do
  case "$1" in
    --py) PYV="$2"; shift 2 ;;
    --arch) ARCH="$2"; shift 2 ;;
    --out) OUT="$2"; shift 2 ;;
    --headless) REQ="$REPO_ROOT/requirements-headless.txt"; shift ;;
    -h|--help) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "Неизвестный параметр: $1" ;;
  esac
done
[ -n "$PYV" ] || die "Укажите версию Python целевого устройства: --py 3.10"

PY="$(find_python)" || die "Нужен python3 с pip"
mkdir -p "$OUT"
PLATS=()
for p in manylinux2014 manylinux_2_17 manylinux_2_28 manylinux_2_31 manylinux_2_34 manylinux1; do
  PLATS+=(--platform "${p}_${ARCH}")
done

info "Скачиваю колёса для Python $PYV / $ARCH в $OUT"
"$PY" -m pip download --only-binary=:all: --python-version "$PYV" "${PLATS[@]}" \
  -d "$OUT" -r "$REQ" pip wheel
ok "Готово: $(ls "$OUT" | wc -l) файлов. Скопируйте репозиторий вместе с $(basename "$OUT")/ на устройство."
