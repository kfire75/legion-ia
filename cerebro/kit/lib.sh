#!/bin/bash
# Funciones comunes del kit del nodo GPU del Cerebro.
CEREBRO=/opt/cerebro
ETC=/etc/cerebro
VAR=/var/lib/cerebro
LOGDIR=/var/log/cerebro
mkdir -p "$ETC" "$VAR/fases" "$LOGDIR"
# shellcheck disable=SC1091
[ -f "$ETC/nodo.conf" ] && . "$ETC/nodo.conf"
export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a NEEDRESTART_SUSPEND=1
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

log() { echo "$(date '+%F %T') $*" | tee -a "$LOGDIR/fases.log" >&2; }

# Estado de la instalación para la pantalla y la página :4010
estado() { # fase detalle
  python3 - "$1" "$2" <<'PY'
import json, sys, time, pathlib
p = pathlib.Path("/var/lib/cerebro/fase.json")
d = json.loads(p.read_text()) if p.exists() else {}
d.update({"fase": sys.argv[1], "detalle": sys.argv[2], "desde": time.strftime("%Y-%m-%d %H:%M:%S")})
tmp = p.with_suffix(".tmp"); tmp.write_text(json.dumps(d, ensure_ascii=False)); tmp.replace(p)
PY
}

hecha() { [ -f "$VAR/fases/$1.ok" ]; }
marcar() { date '+%F %T' > "$VAR/fases/$1.ok"; rm -f "$VAR/fases/$1.error"; }

reintentar() { # veces comando...
  local n=$1; shift; local i
  for i in $(seq 1 "$n"); do
    "$@" && return 0
    log "reintento $i/$n: $*"; sleep $((i * 15))
  done
  return 1
}

apt_al_dia() { reintentar 5 apt-get -o DPkg::Lock::Timeout=900 update -q; }
apt_instalar() { reintentar 5 apt-get -o DPkg::Lock::Timeout=900 install -y -q "$@"; }

hay_nvidia() { lspci -nn 2>/dev/null | grep -iE 'vga|3d controller|display' | grep -qi nvidia; }
nvidia_ok() { command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi -L >/dev/null 2>&1; }

# VRAM de la GPU más grande en GB (0 si no hay GPU NVIDIA funcionando)
vram_max() {
  nvidia_ok || { echo 0; return; }
  nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits | sort -n | tail -1 | awk '{printf "%d", $1/1024}'
}
nivel_gpu() { # grande | mediano | pequeno
  local v; v=$(vram_max)
  if [ "$v" -ge 20 ]; then echo grande; elif [ "$v" -ge 12 ]; then echo mediano; else echo pequeno; fi
}
ram_gb() { awk '/MemTotal/{printf "%d", $2/1048576}' /proc/meminfo; }
disco_libre_gb() { df -BG --output=avail / | tail -1 | tr -dc 0-9; }
