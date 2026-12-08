#!/bin/bash
# Publica una versión nueva de Cerebro IA para que las Legion se actualicen solas por internet.
# Uso: publicar-actualizacion.sh <versión, p. ej. 1.5.1> [estable|pruebas] ["notas para la portada"]
#   1. Empaqueta cerebro/kit (bin, portada, systemd, conf…) + VERSION (+ «migrar» si existe en cerebro/migrar)
#   2. Escribe manifiesto.json (versión, canal, sha256, desde_minima) y lo firma con minisign
#      (clave privada ~/.config/legion-ia/minisign.key: nunca sale de la Mac; la pública va en la ISO)
#   3. Lo sube como Release de GitHub (kfire75/legion-ia; «pruebas» = prerelease) con gh.
#      Con ESPEJO=/ruta además copia los archivos a <ruta>/<canal>/ (espejo del Cerebro).
# El paquete NO lleva secretos (ni Wi-Fi, ni llaves, ni contraseña): solo programas.
set -euo pipefail
V="$1"; CANAL="${2:-estable}"; NOTAS="${3:-}"
REPO="${REPO:-kfire75/legion-ia}"; KEY="$HOME/.config/legion-ia/minisign.key"
KIT="$(cd "$(dirname "$0")" && pwd)"
[[ "$V" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "versión tipo 1.5.1"; exit 1; }
[ -f "$KEY" ] || { echo "falta $KEY"; exit 1; }
command -v minisign >/dev/null && command -v zstd >/dev/null || { echo "brew install minisign zstd"; exit 1; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
mkdir "$W/p"
cp -a "$KIT/cerebro/kit/." "$W/p/"
sed -i '' "1s/^[^ ]*/$V/" "$W/p/VERSION"
[ -f "$KIT/cerebro/migrar" ] && cp "$KIT/cerebro/migrar" "$W/p/migrar"
find "$W/p" \( -name .DS_Store -o -name __pycache__ -o -name '._*' \) -prune -exec rm -rf {} +
grep -rlE 'tskey-|BEGIN (OPENSSH|RSA) PRIVATE' "$W/p" && { echo "¡el paquete tiene algo que parece un secreto!"; exit 1; }
P="legion-ia-$V.tar.zst"
COPYFILE_DISABLE=1 tar -C "$W/p" --uid 0 --gid 0 -cf - . | zstd -q -19 -o "$W/$P"
SHA=$(shasum -a 256 "$W/$P" | cut -d' ' -f1)
python3 - "$V" "$CANAL" "$P" "$SHA" "$NOTAS" > "$W/manifiesto.json" <<'PY'
import json, sys, time
v, canal, p, sha, notas = sys.argv[1:6]
print(json.dumps({"version": v, "canal": canal, "paquete": p, "sha256": sha, "desde_minima": "1.5.0",
                  "notas": notas, "fecha": time.strftime("%Y-%m-%d")}, ensure_ascii=False, indent=1))
PY
minisign -S -l -s "$KEY" -m "$W/manifiesto.json" -t "legion-ia $V $CANAL" >/dev/null
minisign -Vm "$W/manifiesto.json" -p "$HOME/.config/legion-ia/minisign.pub" >/dev/null
cat "$W/manifiesto.json"
if [ -n "${ESPEJO:-}" ]; then mkdir -p "$ESPEJO/$CANAL"; cp "$W/$P" "$W/manifiesto.json" "$W/manifiesto.json.minisig" "$ESPEJO/$CANAL/"; echo "espejo: $ESPEJO/$CANAL"; fi
if [ "${SIN_GITHUB:-0}" = 1 ]; then cp "$W/$P" "$W/manifiesto.json" "$W/manifiesto.json.minisig" "${SALIDA:-.}/"; exit 0; fi
PRE=(); [ "$CANAL" = pruebas ] && PRE=(--prerelease)
gh release create "v$V" "$W/$P" "$W/manifiesto.json" "$W/manifiesto.json.minisig" -R "$REPO" \
  --title "Cerebro IA $V" --notes "${NOTAS:-Cerebro IA $V}" ${PRE[@]+"${PRE[@]}"}
