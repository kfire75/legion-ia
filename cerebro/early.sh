#!/bin/bash
# Cerebro IA (Legion Go) — antes de tocar los discos (corre dentro del instalador).
# 1) Si el equipo YA tiene Cerebro IA, no reinstala: arranca desde su disco
#    (para reinstalar a propósito: en el menú de la USB elegir «REINSTALAR»).
# 2) Según la USB (/cdrom/cerebro/MODO):
#    completa → avisa «ESTA USB BORRA TODO» con 30 s para apagar y cancelar; elige el SSD (elegir-disco.py).
#    solo-ia  → planear-espacio.py: solo usa espacio libre (o achica Bazzite si sobra dentro), nunca borra nada.
exec >>/tmp/cerebro-early.log 2>&1
set -x
MODO=$(cat /cdrom/cerebro/MODO 2>/dev/null || echo completa)

aviso() { for t in /dev/tty1 /dev/console; do printf '%b' "$1" > "$t" 2>/dev/null; done; }
pantalla() { # limpia la TV y muestra un texto grande y claro
  for t in /dev/tty1 /dev/console; do { printf '\033[2J\033[H\n\n'; sed 's/^/   /' "$1"; printf '\n'; } > "$t" 2>/dev/null; done
}
apagar() { sync; sleep "${1:-0}"; poweroff -f; }

# --- ¿ya tiene Cerebro IA?
if ! grep -q 'cerebro.forzar=1' /proc/cmdline; then
  mkdir -p /tmp/cerebro-chk
  for part in $(lsblk -rno PATH,FSTYPE | awk '$2=="ext4"{print $1}'); do
    mount -o ro "$part" /tmp/cerebro-chk 2>/dev/null || continue
    if [ -f /tmp/cerebro-chk/etc/cerebro/instalado ]; then
      nombre=$(cat /tmp/cerebro-chk/etc/hostname 2>/dev/null)
      umount /tmp/cerebro-chk
      entrada=$(efibootmgr 2>/dev/null | grep -iE ' (rEFInd|ubuntu)' | head -1 | grep -oE 'Boot[0-9A-Fa-f]{4}' | cut -c5-)
      [ -n "$entrada" ] && efibootmgr -n "$entrada"
      aviso "\n\n   ======================================================\n   ESTA LEGION YA TIENE CEREBRO IA (${nombre}).\n   No se reinstala. QUITA LA USB.\n   Arranca desde su disco en 20 segundos...\n   ======================================================\n\n"
      sleep 20
      reboot -f
    fi
    umount /tmp/cerebro-chk 2>/dev/null
  done
fi

if [ "$MODO" = completa ]; then
  for s in $(seq 30 -1 1); do
    aviso "\033[2J\033[H\n\n   ======================================================\n   ESTA USB BORRA TODO EL DISCO DE LA LEGION\n   (instala Cerebro IA + Bazzite TV con el menú de inicio).\n\n   Para CANCELAR: mantén pulsado el botón de encendido\n   hasta que se apague.\n\n   Empieza en ${s} segundos...\n   ======================================================\n"
    sleep 1
  done
  python3 /cdrom/cerebro/elegir-disco.py /autoinstall.yaml || true
  exit 0
fi

# --- solo-ia: nunca borra nada
for intento in 1 2; do
  python3 /cdrom/cerebro/planear-espacio.py /autoinstall.yaml 2>&1 | tee -a /dev/console
  r=${PIPESTATUS[0]}
  case $r in
    0)
      { echo "CEREBRO IA: instalo junto a lo que ya tienes (no se borra nada)"; echo; cat /tmp/cerebro-mensaje.txt; } > /tmp/cerebro-tv.txt
      pantalla /tmp/cerebro-tv.txt
      grep -q BitLocker /tmp/cerebro-mensaje.txt && sleep 30 || sleep 10
      exit 0 ;;
    4)
      [ "$intento" = 1 ] || break
      for s in $(seq 30 -1 1); do
        { cat /tmp/cerebro-mensaje.txt; echo; echo "Tus juegos y datos no se tocan."
          echo "Para CANCELAR: mantén pulsado el botón de encendido hasta que se apague."; echo
          echo "Empieza en ${s} segundos..."; } > /tmp/cerebro-tv.txt
        pantalla /tmp/cerebro-tv.txt
        sleep 1
      done
      aviso "\n   Achicando Bazzite con cuidado (comprobando antes y después)... puede tardar unos minutos.\n"
      if ! { bash /cdrom/cerebro/achicar-btrfs.sh 2>&1 | tee -a /tmp/cerebro-achicar.log /dev/console; [ "${PIPESTATUS[0]}" = 0 ]; }; then
        { echo "NO PUDE HACER SITIO SIN RIESGO. Paré antes de tocar nada más."; echo
          echo "Bazzite sigue como estaba (la comprobación lo exige)."
          echo "Deja más espacio libre en Bazzite (borra juegos) y vuelve a arrancar la USB."
          echo; tail -4 /tmp/cerebro-achicar.log; echo; echo "La Legion se apaga en 3 minutos."; } > /tmp/cerebro-tv.txt
        pantalla /tmp/cerebro-tv.txt
        apagar 180
      fi
      continue ;;
    *)
      { cat /tmp/cerebro-mensaje.txt; echo; echo "La Legion se apaga en 3 minutos. Quita la USB cuando se apague."; } > /tmp/cerebro-tv.txt
      pantalla /tmp/cerebro-tv.txt
      apagar 180 ;;
  esac
done
{ echo "No pude preparar el espacio (ver /tmp/cerebro-early.log). No se tocó nada más."; echo "La Legion se apaga en 3 minutos."; } > /tmp/cerebro-tv.txt
pantalla /tmp/cerebro-tv.txt
apagar 180
