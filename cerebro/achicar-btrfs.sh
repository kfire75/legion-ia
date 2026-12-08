#!/bin/bash
# USB B: achica el btrfs de Bazzite (la última partición del disco) para dejar sitio a Cerebro IA.
# Solo lo llama early.sh cuando planear-espacio.py lo decidió (/tmp/cerebro-achicar.json) y tras la cuenta atrás.
# Orden seguro: comprobar → achicar el sistema de archivos → comprobar → achicar la partición (siempre MÁS grande
# que el sistema de archivos) → comprobar. Si cualquier comprobación falla, para y no toca la partición.
set -uo pipefail
J=/tmp/cerebro-achicar.json
dato() { python3 -c "import json,sys;print(json.load(open('$J'))[sys.argv[1]])" "$1"; }
DISCO=$(dato disco); PART=$(dato particion); NUM=$(dato numero); QUITAR=$(dato quitar_bytes); SS=$(dato sector)
M=/tmp/cerebro-achicar
echo "== achicar $PART en $QUITAR bytes ($(date))"

comprobar() {
  echo "-- btrfs check --readonly $PART ($1)"
  btrfs check --readonly "$PART" >/tmp/cerebro-btrfs-check-$1.log 2>&1
  local r=$?; tail -5 /tmp/cerebro-btrfs-check-$1.log
  [ $r -eq 0 ] || { echo "btrfs check ($1) FALLÓ: no sigo"; return 1; }
}

sfdisk --dump "$DISCO" > /tmp/cerebro-tabla-antes-de-achicar.sfdisk || exit 1
umount "$PART" 2>/dev/null
comprobar antes || exit 1

mkdir -p "$M"
mount -t btrfs -o rw "$PART" "$M" || { echo "no pude montar $PART"; exit 1; }
DEV=$(btrfs filesystem show --raw "$M" | awk '/devid/{print $2; exit}')
TAM=$(btrfs filesystem show --raw "$M" | awk '/devid/{print $4; exit}')
NUEVO=$(( (TAM - QUITAR) / 1048576 * 1048576 ))
echo "-- btrfs: devid $DEV, $TAM -> $NUEVO bytes"
if ! btrfs filesystem resize "$DEV:$NUEVO" "$M"; then
  echo "btrfs no pudo achicarse (¿poco espacio libre real?). La partición NO se toca."
  umount "$M"; exit 1
fi
sync
FINAL=$(btrfs filesystem show --raw "$M" | awk '/devid/{print $4; exit}')
umount "$M" || exit 1
comprobar despues-fs || exit 1
[ "$FINAL" -le "$NUEVO" ] || { echo "tamaño final inesperado ($FINAL > $NUEVO): no toco la partición"; exit 1; }

# la partición queda con 64 MiB de holgura sobre el sistema de archivos (nunca más pequeña que él)
SECTORES=$(( (FINAL + 64 * 1048576) / SS ))
SECTORES=$(( (SECTORES + 2047) / 2048 * 2048 ))
echo "-- partición $NUM: ${SECTORES} sectores"
echo ",${SECTORES}" | sfdisk --no-reread --no-tell-kernel -N "$NUM" "$DISCO" || { echo "sfdisk falló"; exit 1; }
partx -u "$DISCO" 2>/dev/null || blockdev --rereadpt "$DISCO" 2>/dev/null || true
udevadm settle 2>/dev/null
sleep 2
comprobar despues || exit 1
mount -o ro -t btrfs "$PART" "$M" && { ls "$M" | head; umount "$M"; } || { echo "no monta tras achicar"; exit 1; }
sfdisk --dump "$DISCO" > /tmp/cerebro-tabla-despues-de-achicar.sfdisk
echo "== listo ($(date))"
exit 0
