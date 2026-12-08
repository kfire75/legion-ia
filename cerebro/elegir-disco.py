#!/usr/bin/env python3
"""Legion Go: elige el SSD interno (el NVMe más grande, ≥ 200 GB), nunca la USB del instalador.
Pone su ruta en el disco de la configuración de particiones de /autoinstall.yaml
(ESP 1 GB + Cerebro IA 150 GB; el resto queda libre para Bazzite).
Si algo falla, no cambia nada y queda /dev/nvme0n1, el SSD de la Legion Go."""
import json, subprocess, sys

ruta = sys.argv[1] if len(sys.argv) > 1 else "/autoinstall.yaml"


def bool_(v):
    return v in (True, 1, "1", "true", "True")


def disco_de(origen):
    if not origen:
        return ""
    r = subprocess.run(["lsblk", "-no", "PKNAME", origen], capture_output=True, text=True)
    return ("/dev/" + r.stdout.strip().splitlines()[0]) if r.stdout.strip() else origen


usb = disco_de(subprocess.run(["findmnt", "-no", "SOURCE", "/cdrom"], capture_output=True, text=True).stdout.strip())
datos = json.loads(subprocess.check_output(["lsblk", "-J", "-b", "-d", "-o", "NAME,PATH,SIZE,ROTA,RM,TRAN,TYPE,RO,MODEL"]))
candidatos = []
for d in datos.get("blockdevices", []):
    nombre = d.get("name", "")
    if d.get("type") != "disk" or nombre.startswith(("loop", "sr", "zram", "ram")):
        continue
    if bool_(d.get("rm")) or bool_(d.get("ro")) or (d.get("tran") or "") == "usb" or d.get("path") == usb:
        continue
    if int(d.get("size") or 0) < 200e9:
        continue
    candidatos.append(d)

if not candidatos:
    print("Sin candidatos claros; queda la regla por defecto del instalador")
    sys.exit(0)

# primero los no rotacionales (SSD/NVMe), luego el más grande
candidatos.sort(key=lambda d: (not bool_(d.get("rota")), int(d["size"])), reverse=True)
elegido = candidatos[0]
print("Disco elegido:", elegido["path"], elegido.get("model"), round(int(elegido["size"]) / 1e9), "GB")

try:
    import yaml
except ImportError:
    print("Sin python3-yaml; queda la regla por defecto")
    sys.exit(0)

with open(ruta) as f:
    conf = yaml.safe_load(f)
raiz = conf["autoinstall"] if isinstance(conf, dict) and "autoinstall" in conf else conf
for accion in raiz["storage"]["config"]:
    if accion.get("type") == "disk":
        accion["path"] = elegido["path"]
with open(ruta, "w") as f:
    yaml.safe_dump(conf, f, sort_keys=False, allow_unicode=True)
with open("/tmp/cerebro-disco-elegido", "w") as f:
    f.write(f"{elegido['path']} {elegido.get('model')} {int(elegido['size'])}\n")
