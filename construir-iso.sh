#!/bin/bash
# Construye en la Mac la ISO «Cerebro IA» para la Legion Go a partir del Ubuntu Server 24.04 oficial.
# Basado en el construir-iso.sh del nodo de agentes del Cerebro (mini PC Ryzen).
#
# Uso: MODO=completa|solo-ia construir-iso.sh <ubuntu-24.04.x-live-server-amd64.iso> [iso-de-salida] [carpeta-debs]
#   MODO=completa  → «Legion-Completa.iso»: BORRA el SSD; Cerebro IA 150 GB + Bazzite TV con el resto + menú rEFInd.
#   MODO=solo-ia   → «Cerebro-IA-DualBoot.iso»: no borra nada; Cerebro IA en el espacio libre (o achicando Bazzite).
#   USB LIGERA (≈4,3 GB, cabe en una USB de 8 GB): los modelos, SDXL, Wikipedia y Bazzite se bajan por Wi-Fi en el
#   primer arranque (reanudable y verificado). Para meterlos igualmente en la USB: MODELOS=<carpeta ollama> KIWIX=<carpeta *.zim>.
#   carpeta-debs: paquetes para el primer arranque sin internet (bajar-debs.py); por defecto ~/Downloads/cerebro-ia/debs
#   Opcional en la carpeta LEGION GO: tailscale-key.txt (con ella la Legion entra sola a Tailscale;
#   sin ella, la TV muestra un QR para aprobarla). La Wi-Fi NO va en la ISO: se elige desde el celular.
#   En el kit: autoinstall.yaml, cerebro/ (scripts), llaves/ssh.pub, CONSOLA.txt (contraseña de consola).
#   Genera (si no existe) WIFI-PROPIA.txt: la clave de la Wi-Fi «Legion-IA» que la Legion crea cuando no hay internet.
# La ISO lleva la contraseña de consola y la clave de la Wi-Fi propia: guárdala solo en la Mac, nunca en GitHub.
set -euo pipefail
MODO="${MODO:-solo-ia}"
case "$MODO" in completa) DEF=Legion-Completa.iso ;; solo-ia) DEF=Cerebro-IA-DualBoot.iso ;; *) echo "MODO=completa|solo-ia"; exit 1 ;; esac
ISO="$1"; OUT="${2:-$HOME/Downloads/cerebro-ia/$DEF}"; DEBS="${3:-$HOME/Downloads/cerebro-ia/debs}"
MODELOS="${MODELOS:-}"; KIWIX="${KIWIX:-}"
KIT="$(cd "$(dirname "$0")" && pwd)"
LEGION="$(cd "$KIT/../../.." && pwd)"
command -v xorriso >/dev/null || { echo "Falta xorriso (brew install xorriso)"; exit 1; }
ls "$DEBS"/network-manager_*.deb >/dev/null 2>&1 || { echo "Faltan los paquetes: python3 bajar-debs.py <iso> $DEBS"; exit 1; }
if [ -n "$MODELOS" ]; then [ -d "$MODELOS/manifests" ] && [ -d "$MODELOS/blobs" ] || { echo "$MODELOS no parece una carpeta de modelos de Ollama"; exit 1; }; fi
echo "USB: $MODO → $OUT"
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT

# contraseña de consola (solo con teclado y pantalla; SSH entra solo con llave)
CLAVE=$(sed -n 's/^Contraseña: //p' "$KIT/CONSOLA.txt")
[ -n "$CLAVE" ] || { echo "CONSOLA.txt sin contraseña"; exit 1; }
HASH=$(openssl passwd -6 "$CLAVE")

# clave de la Wi-Fi propia «Legion-IA» (se ve en la TV; WPA2 pide 8 o más caracteres)
if [ ! -s "$KIT/WIFI-PROPIA.txt" ]; then
  python3 -c "import secrets;a='abcdefghjkmnpqrstuvwxyz23456789';print(''.join(secrets.choice(a) for _ in range(10)))" > "$KIT/WIFI-PROPIA.txt"
fi

# autoinstall con contraseña y llaves SSH
python3 - "$KIT/autoinstall.yaml" "$KIT/llaves/ssh.pub" "$HASH" "$W/autoinstall.yaml" "$MODO" <<'PY'
import sys, yaml
plantilla, llaves, h, salida, modo = sys.argv[1:6]
ks = [l.strip() for l in open(llaves) if l.strip() and not l.startswith("#")]
t = open(plantilla).read().replace("__HASH_CONSOLA__", h)
t = t.replace("__LLAVES_SSH__", "\n".join(f'      - "{k}"' for k in ks) if ks else "      []")
d = yaml.safe_load(t)
a = d["autoinstall"]
assert a["identity"]["username"] == "cerebro"
assert [x for x in a["storage"]["config"] if x.get("id") == "raiz"][0]["size"] == "150G"
if modo == "completa":
    # la tercera partición, vacía, para Bazzite TV (se despliega en el primer arranque con bootc)
    a["storage"]["config"][5:5] = [
        {"type": "partition", "id": "bazzite", "device": "disco", "number": 3, "size": -1, "wipe": "superblock"},
        {"type": "format", "id": "bazzite-fmt", "volume": "bazzite", "fstype": "btrfs", "label": "bazzite"}]
else:
    # solo-ia: el storage real lo escribe planear-espacio.py en early.sh. Si no llegara a hacerlo,
    # este apunta a un disco que no existe: la instalación falla sin tocar nada (y early.sh apaga antes).
    a["storage"] = {"swap": {"size": 0}, "config": [
        {"type": "disk", "id": "disco", "path": "/dev/no-existe-cerebro", "ptable": "gpt", "preserve": True}]}
cabecera = "".join(l for l in t.splitlines(True) if l.startswith("#"))
open(salida, "w").write(cabecera + yaml.safe_dump(d, sort_keys=False, allow_unicode=True))
print("autoinstall:", modo, [x.get("id") for x in a["storage"]["config"]])
print(f"autoinstall: {len(ks)} llaves SSH")
PY

# kit que va dentro de la ISO
mkdir -p "$W/cerebro/llaves"
cp -a "$KIT/cerebro/." "$W/cerebro/"
echo "$MODO" > "$W/cerebro/MODO"
if [ "$MODO" = solo-ia ]; then
  # la segunda Legion: nombre propio hasta que su dueño diga el suyo en el celular
  sed -i '' 's/^NOMBRE=.*/NOMBRE="legion-ia-2"/; s/^WIFI_PROPIA=.*/WIFI_PROPIA="Legion-IA-2"/' "$W/cerebro/kit/conf/nodo.conf"
fi
grep -E '^(NOMBRE|WIFI_PROPIA)=' "$W/cerebro/kit/conf/nodo.conf"
cp "$KIT/WIFI-PROPIA.txt" "$W/cerebro/llaves/wifi-propia"
cp "$KIT/llaves/actualizar.pub" "$W/cerebro/llaves/actualizar.pub"   # clave PÚBLICA de las actualizaciones (la privada: ~/.config/legion-ia)
if [ -s "$LEGION/tailscale-key.txt" ]; then
  tr -d ' \r\n' < "$LEGION/tailscale-key.txt" > "$W/cerebro/llaves/tailscale-authkey"
  echo "tailscale: con llave (entra sola)"
else
  echo "tailscale: sin llave (la TV mostrará un QR para aprobar la Legion)"
fi
find "$W/cerebro" -name __pycache__ -prune -exec rm -rf {} +
find "$W/cerebro" -name '.DS_Store' -delete
chmod -R u+rwX,go+rX "$W/cerebro"; chmod 600 "$W/cerebro/llaves/"*
chmod 755 "$W/cerebro"/*.sh "$W/cerebro"/*.py "$W/cerebro/kit/bin"/* "$W/cerebro/kit/lib.sh"
for f in "$W/cerebro"/*.sh "$W/cerebro/kit/bin"/*; do
  if head -1 "$f" | grep -qE 'python|uv run'; then python3 -c "import ast,sys;ast.parse(open(sys.argv[1]).read())" "$f"; else bash -n "$f"; fi
done

# menú de la USB: instala solo a los 10 segundos (la Legion no tiene teclado)
if [ "$MODO" = completa ]; then
  T1="LEGION COMPLETA: Cerebro IA + Bazzite TV (BORRA TODO el SSD)"
  T2="LEGION COMPLETA: REINSTALAR aunque ya este instalado (BORRA TODO)"
else
  T1="CEREBRO IA junto a tu sistema (no borra nada; usa espacio libre)"
  T2="CEREBRO IA: reinstalar solo su propia particion"
fi
cat > "$W/grub.cfg" <<EOF
set timeout=10
set default=0
loadfont unicode
set menu_color_normal=white/black
set menu_color_highlight=black/light-gray

menuentry "$T1" {
	set gfxpayload=keep
	linux	/casper/hwe-vmlinuz autoinstall video=eDP-1:d ---
	initrd	/casper/hwe-initrd
}
menuentry "$T2" {
	set gfxpayload=keep
	linux	/casper/hwe-vmlinuz autoinstall cerebro.forzar=1 video=eDP-1:d ---
	initrd	/casper/hwe-initrd
}
grub_platform
if [ "\$grub_platform" = "efi" ]; then
menuentry 'Arrancar desde el disco de la Legion (no instalar)' {
	exit 1
}
menuentry 'Configuracion del BIOS / UEFI' {
	fwsetup
}
fi
EOF

# extras opcionales dentro de la USB (por defecto no: se bajan en el primer arranque)
EXTRA=()
if [ -n "$MODELOS" ]; then EXTRA+=(-map "$MODELOS" /cerebro/modelos); echo "modelos en la USB: $(du -sh "$MODELOS" | cut -f1)"; fi
if [ -n "$KIWIX" ]; then
  for z in "$KIWIX"/*.zim; do if [ -s "$z" ]; then EXTRA+=(-map "$z" "/cerebro/kiwix/$(basename "$z")"); echo "en la USB: $(basename "$z")"; fi; done
fi
rm -f "$OUT"
echo "construyendo $OUT…"
xorriso -indev "$ISO" -outdev "$OUT" \
  -compliance iso_9660_level=3 \
  -map "$W/autoinstall.yaml" /autoinstall.yaml \
  -map "$W/cerebro" /cerebro \
  -map "$DEBS" /cerebro/debs \
  ${EXTRA[@]+"${EXTRA[@]}"} \
  -map "$W/grub.cfg" /boot/grub/grub.cfg \
  -boot_image any replay \
  2>&1 | grep -vE '^xorriso : UPDATE' | tail -5
ls -la "$OUT"
shasum -a 256 "$OUT" | tee "$OUT.sha256"
