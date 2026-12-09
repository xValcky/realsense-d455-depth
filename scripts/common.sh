# shellcheck shell=bash
# Общие функции для скриптов установки. Подключается через `source`.

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export REPO_ROOT

if [ -t 1 ]; then
  C_RED=$'\e[31m'; C_GRN=$'\e[32m'; C_YEL=$'\e[33m'; C_BLU=$'\e[34m'; C_RST=$'\e[0m'
else
  C_RED=""; C_GRN=""; C_YEL=""; C_BLU=""; C_RST=""
fi

info()  { echo "${C_BLU}[i]${C_RST} $*"; }
ok()    { echo "${C_GRN}[ok]${C_RST} $*"; }
warn()  { echo "${C_YEL}[!]${C_RST} $*" >&2; }
err()   { echo "${C_RED}[x]${C_RST} $*" >&2; }
die()   { err "$*"; exit 1; }
step()  { echo; echo "${C_BLU}==>${C_RST} $*"; }

have() { command -v "$1" >/dev/null 2>&1; }

# Есть ли у пользователя sudo без интерактивного ввода пароля / вообще
can_sudo() {
  [ "$(id -u)" -eq 0 ] && return 0
  have sudo || return 1
  sudo -n true 2>/dev/null && return 0
  # sudo есть, но спросит пароль — проверим, состоит ли пользователь в группах sudo/wheel/admin
  id -nG 2>/dev/null | grep -qwE 'sudo|wheel|admin'
}

SUDO=""
if [ "$(id -u)" -ne 0 ]; then SUDO="sudo"; fi

os_id()       { . /etc/os-release 2>/dev/null && echo "${ID:-unknown}"; }
os_like()     { . /etc/os-release 2>/dev/null && echo "${ID_LIKE:-}"; }
os_codename() { . /etc/os-release 2>/dev/null && echo "${VERSION_CODENAME:-${UBUNTU_CODENAME:-}}"; }
os_pretty()   { . /etc/os-release 2>/dev/null && echo "${PRETTY_NAME:-unknown}"; }
arch()        { uname -m; }

# Определить гипервизор. Пустая строка — железо (или контейнер).
detect_vm() {
  local v=""
  if have systemd-detect-virt; then
    v="$(systemd-detect-virt --vm 2>/dev/null || true)"
    [ "$v" = "none" ] && v=""
  fi
  if [ -z "$v" ]; then
    local dmi
    dmi="$(cat /sys/class/dmi/id/product_name /sys/class/dmi/id/sys_vendor 2>/dev/null | tr '\n' ' ')"
    case "$dmi" in
      *VirtualBox*|*innotek*) v="oracle" ;;
      *VMware*) v="vmware" ;;
      *QEMU*|*KVM*) v="kvm" ;;
      *"Virtual Machine"*|*Microsoft*) v="microsoft" ;;
    esac
  fi
  case "$v" in
    "") echo "" ;;
    oracle) echo "VirtualBox" ;;
    vmware) echo "VMware" ;;
    kvm|qemu) echo "KVM/QEMU" ;;
    microsoft) echo "Hyper-V" ;;
    *) echo "$v" ;;
  esac
}

# Скачать URL в файл: curl или wget (что найдётся)
download() {
  local url="$1" out="$2"
  if have curl; then curl -fL --retry 3 -o "$out" "$url"
  elif have wget; then wget -O "$out" "$url"
  else
    # последний шанс — python
    "${PYTHON:-python3}" - "$url" "$out" <<'PY'
import sys, urllib.request
urllib.request.urlretrieve(sys.argv[1], sys.argv[2])
PY
  fi
}

# Найти подходящий python3 (>=3.8). Учитывает переменную PYTHON.
find_python() {
  local cands=("${PYTHON:-}" python3 python3.12 python3.11 python3.10 python3.9 python3.8 python)
  local p
  for p in "${cands[@]}"; do
    [ -n "$p" ] || continue
    if have "$p" && "$p" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 8) else 1)' 2>/dev/null; then
      command -v "$p"; return 0
    fi
  done
  return 1
}

# Число параллельных задач сборки с учётом памяти (~1.5 ГБ на поток для librealsense)
build_jobs() {
  local cpus mem_kb by_mem
  cpus=$(nproc 2>/dev/null || echo 2)
  mem_kb=$(awk '/MemAvailable/ {print $2}' /proc/meminfo 2>/dev/null || echo 4000000)
  by_mem=$(( mem_kb / 1500000 ))
  [ "$by_mem" -lt 1 ] && by_mem=1
  [ "$by_mem" -lt "$cpus" ] && echo "$by_mem" || echo "$cpus"
}

# Вендор/продукт ID Intel RealSense D455
RS_VENDOR_ID="8086"
RS_D455_PID="0b5c"
