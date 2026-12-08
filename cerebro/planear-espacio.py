#!/usr/bin/env python3
"""USB B «Solo Cerebro IA»: instala Cerebro IA AL LADO del sistema que ya tiene la Legion, sin borrar nada.

Corre dentro del instalador (early.sh), antes de tocar los discos:
  1. Elige el SSD interno y guarda su tabla de particiones (sfdisk --json) en /tmp/cerebro-particiones-antes.json
     (late.sh la copia a /var/log/cerebro del sistema nuevo).
  2. Detecta lo que hay: Windows (NTFS / BitLocker), Bazzite o SteamOS (btrfs), Linux cifrado (LUKS), Cerebro IA previo.
  3. Busca un hueco SIN PARTICIONAR de al menos 81 GB (ESP propia 1 GB + Cerebro IA 80-150 GB).
  4. Si no hay hueco y el último trozo del disco es el btrfs de Bazzite (sin cifrar) con espacio libre de sobra
     dentro, propone achicarlo (lo hace early.sh, tras la cuenta atrás en la TV): salida 4 + /tmp/cerebro-achicar.json.
  5. Si hay hueco, reescribe el «storage» de /autoinstall.yaml: TODAS las particiones existentes con preserve: true
     y su posición, tipo, UUID y nombre exactos (curtin borra las que no estén en la lista); solo crea las 2 nuevas.

Salidas: 0 = plan listo · 2 = no hay espacio (mensaje en /tmp/cerebro-mensaje.txt) · 3 = error (no se instala)
         4 = hay que achicar Bazzite primero (early.sh lo hace y vuelve a llamar a este script).
Uso: planear-espacio.py /autoinstall.yaml [--simular tabla.json lsblk.json]   (--simular: pruebas en la Mac)
"""
import json
import os
import subprocess
import sys

GiB = 1024 ** 3
MiB = 1024 ** 2
ESP = 1 * GiB
MINIMO = 80 * GiB             # Cerebro IA: mínimo
IDEAL = 150 * GiB             # Cerebro IA: lo que ocupa si hay sitio
MARGEN_BTRFS = 20 * GiB       # al achicar Bazzite le dejamos al menos esto libre por dentro
NOMBRE_ESP = "CEREBRO-ESP"    # etiqueta FAT (máx. 11) y nombre GPT de nuestra ESP
NOMBRE_RAIZ = "cerebro-ia"

T_ESP = "c12a7328-f81f-11d2-ba4b-00a0c93ec93b"
T_BASICO_MS = "ebd0a0a2-b9e5-4433-87c0-68b6b72699c7"
T_LINUX = "0fc63daf-8483-4772-8e79-3d69d8477de4"

TMP = os.environ.get("CEREBRO_TMP", "/tmp")


def gb(b):
    return f"{b / 1e9:.0f} GB"


def escribir(nombre, texto):
    with open(os.path.join(TMP, nombre), "w") as f:
        f.write(texto)


def salir(codigo, mensaje, plan=None):
    escribir("cerebro-mensaje.txt", mensaje.rstrip() + "\n")
    escribir("cerebro-plan.json", json.dumps({"codigo": codigo, "mensaje": mensaje, **(plan or {})},
                                             indent=1, ensure_ascii=False))
    print(mensaje)
    sys.exit(codigo)


def run(*a):
    return subprocess.run(a, capture_output=True, text=True)


def bool_(v):
    return v in (True, 1, "1", "true", "True")


def elegir_disco():
    """El SSD/NVMe interno más grande (≥ 200 GB), nunca la USB del instalador."""
    origen = run("findmnt", "-no", "SOURCE", "/cdrom").stdout.strip()
    usb = ""
    if origen:
        pk = run("lsblk", "-no", "PKNAME", origen).stdout.strip().splitlines()
        usb = "/dev/" + pk[0] if pk else origen
    datos = json.loads(run("lsblk", "-J", "-b", "-d", "-o", "NAME,PATH,SIZE,ROTA,RM,TRAN,TYPE,RO,MODEL").stdout)
    cand = []
    for d in datos.get("blockdevices", []):
        if d.get("type") != "disk" or d.get("name", "").startswith(("loop", "sr", "zram", "ram")):
            continue
        if bool_(d.get("rm")) or bool_(d.get("ro")) or (d.get("tran") or "") == "usb" or d.get("path") == usb:
            continue
        if int(d.get("size") or 0) < 200e9:
            continue
        cand.append(d)
    if not cand:
        return None
    cand.sort(key=lambda d: (not bool_(d.get("rota")), int(d["size"])), reverse=True)
    return cand[0]["path"]


def leer(disco, simular):
    if simular:
        return json.load(open(simular[0])), json.load(open(simular[1]))
    r = run("sfdisk", "--json", disco)
    if r.returncode != 0:
        # disco sin tabla de particiones: está vacío (o no se puede leer) -> no es asunto de la USB B
        return None, None
    tabla = json.loads(r.stdout)
    blk = json.loads(run("lsblk", "-J", "-b", "-o", "PATH,FSTYPE,LABEL,PARTTYPE,PARTLABEL,SIZE", disco).stdout)
    return tabla, blk


def montado_tiene(part, ruta, fstype=None):
    """¿La partición contiene ese archivo? (se monta solo lectura un momento)"""
    d = "/tmp/cerebro-mira"
    os.makedirs(d, exist_ok=True)
    args = ["mount", "-o", "ro"] + (["-t", fstype] if fstype else []) + [part, d]
    if run(*args).returncode != 0:
        return False
    try:
        return os.path.exists(os.path.join(d, ruta.lstrip("/")))
    finally:
        run("umount", d)


def libre_btrfs(part):
    """Bytes libres dentro del btrfs (estimación de btrfs-progs) y tamaño del sistema de archivos."""
    d = "/tmp/cerebro-mira"
    os.makedirs(d, exist_ok=True)
    if run("mount", "-o", "ro", "-t", "btrfs", part, d).returncode != 0:
        return None, None
    try:
        out = run("btrfs", "filesystem", "usage", "-b", d).stdout
        libre = tam = None
        for l in out.splitlines():
            l = l.strip()
            if l.startswith("Free (estimated):"):
                libre = int(l.split(":")[1].split()[0])
            elif l.startswith("Device size:"):
                tam = int(l.split(":")[1].split()[0])
        return libre, tam
    finally:
        run("umount", d)


def main():
    args = sys.argv[1:]
    ruta = args[0] if args and not args[0].startswith("--") else "/autoinstall.yaml"
    simular = args[args.index("--simular") + 1:args.index("--simular") + 3] if "--simular" in args else None
    forzar = "cerebro.forzar=1" in (open("/proc/cmdline").read() if os.path.exists("/proc/cmdline") else "")

    disco = "/dev/nvme0n1" if simular else elegir_disco()
    if not disco:
        salir(3, "No encuentro el disco interno de la Legion (SSD de 200 GB o más).\nNo se tocó nada.")
    tabla, blk = leer(disco, simular)
    if tabla is None:
        salir(3, f"El disco {disco} no tiene tabla de particiones (está vacío o no se puede leer).\n"
                 "Esta USB solo agrega Cerebro IA a un sistema que ya existe: usa la USB «Legion completa».\n"
                 "No se tocó nada.")
    escribir("cerebro-particiones-antes.json", json.dumps(tabla, indent=1))
    pt = tabla["partitiontable"]
    if pt.get("label") != "gpt":
        salir(3, f"El disco usa una tabla {pt.get('label')!r} (no GPT). Esta USB solo trabaja con GPT.\nNo se tocó nada.")
    ss = int(pt.get("sectorsize", 512))
    primero, ultimo = int(pt["firstlba"]), int(pt["lastlba"])
    partes = sorted(pt.get("partitions", []), key=lambda p: int(p["start"]))
    info = {}
    def recorrer(lista):
        for b in lista or []:
            info[b.get("path")] = b
            recorrer(b.get("children"))
    recorrer(blk.get("blockdevices"))
    if not simular:
        # lsblk depende de udev; blkid lee la firma del disco directamente
        for p in partes:
            b = info.setdefault(p["node"], {"path": p["node"]})
            for campo, clave in (("fstype", "TYPE"), ("label", "LABEL")):
                if not b.get(campo):
                    b[campo] = run("blkid", "-p", "-o", "value", "-s", clave, p["node"]).stdout.strip() or None
    print("particiones:", json.dumps([{k: info.get(p["node"], {}).get(k) for k in ("path", "fstype", "label")}
                                      for p in partes]))

    # --- qué hay en el disco
    sistemas, bitlocker, luks, previo, esp_previa = [], False, False, None, None
    for p in partes:
        b = info.get(p["node"], {})
        fs = (b.get("fstype") or "").lower()
        tipo = p.get("type", "").lower()
        if fs == "bitlocker":
            bitlocker = True
        if fs in ("ntfs", "bitlocker") or tipo == T_BASICO_MS:
            sistemas.append("Windows")
        if fs == "btrfs":
            sistemas.append("Bazzite / Linux (btrfs)")
        if fs == "crypto_luks":
            luks = True
            sistemas.append("Linux cifrado (LUKS)")
        if fs == "ext4" and ((b.get("label") or "") == NOMBRE_RAIZ or
                             (not simular and montado_tiene(p["node"], "/etc/cerebro/instalado", "ext4"))):
            previo = p
        if fs == "vfat" and (b.get("label") or "").upper() == NOMBRE_ESP:
            esp_previa = p
    sistemas = sorted(set(sistemas)) or ["(sin sistema reconocido)"]

    # --- huecos sin particionar, alineados a 1 MiB
    al = MiB // ss
    huecos, pos = [], primero
    for p in partes + [{"start": ultimo + 1, "size": 0}]:
        ini = -(-pos // al) * al
        fin = (int(p["start"]) // al) * al
        if fin > ini:
            huecos.append((ini, fin - ini))
        pos = max(pos, int(p["start"]) + int(p["size"]))
    mayor = max(huecos, key=lambda h: h[1], default=(0, 0))
    mayor_b = mayor[1] * ss

    usados = set()
    for p in partes:
        n = ""
        for c in reversed(p["node"]):
            if not c.isdigit():
                break
            n = c + n
        usados.add(int(n))

    def libres(k):
        out, n = [], 1
        while len(out) < k:
            if n not in usados:
                out.append(n)
            n += 1
        return out

    plan = {"disco": disco, "sistemas": sistemas, "bitlocker": bitlocker, "luks": luks,
            "hueco_mayor_bytes": mayor_b, "sector": ss}
    aviso = ""
    if bitlocker:
        aviso = ("AVISO: Windows tiene BitLocker. La primera vez que arranques Windows desde el menú nuevo\n"
                 "puede pedirte la clave de recuperación de BitLocker (está en account.microsoft.com/devices/recoverykey).")
    plan["aviso"] = aviso

    viejas = []
    for p in partes:
        n = int(p["node"][len(p["node"].rstrip("0123456789")):])
        a = {"type": "partition", "id": f"vieja{n}", "device": "disco", "number": n,
             "offset": int(p["start"]) * ss, "size": int(p["size"]) * ss, "preserve": True,
             "partition_type": p["type"].upper() if len(p.get("type", "")) == 36 else p.get("type")}
        if p.get("uuid"):
            a["uuid"] = p["uuid"]
        if p.get("name"):
            a["partition_name"] = p["name"]
        if p.get("type", "").lower() == T_ESP:
            a["flag"] = "boot"
        viejas.append(a)

    config = [{"type": "disk", "id": "disco", "path": disco, "ptable": "gpt", "preserve": True, "grub_device": False}]

    if forzar and previo:
        # Reinstalar encima de un Cerebro IA anterior: SOLO su propia partición (y su ESP propia, si la tiene)
        n = int(previo["node"][len(previo["node"].rstrip("0123456789")):])
        for a in viejas:
            config.append(a)
        config += [{"type": "format", "id": "raiz-fmt", "volume": f"vieja{n}", "fstype": "ext4", "label": NOMBRE_RAIZ},
                   {"type": "mount", "id": "m-raiz", "device": "raiz-fmt", "path": "/"}]
        if esp_previa:
            m = int(esp_previa["node"][len(esp_previa["node"].rstrip("0123456789")):])
            for a in config:
                if a.get("id") == f"vieja{m}":
                    a["grub_device"] = True
            config += [{"type": "format", "id": "esp-fmt", "volume": f"vieja{m}", "fstype": "fat32", "label": NOMBRE_ESP},
                       {"type": "mount", "id": "m-esp", "device": "esp-fmt", "path": "/boot/efi"}]
        else:
            salir(3, "Encontré un Cerebro IA anterior pero no su ESP propia (CEREBRO-ESP).\n"
                     "Para no tocar la ESP de otro sistema, no reinstalo. No se tocó nada.", plan)
        plan.update(modo="reinstalar", particion=previo["node"])
        guardar(ruta, config)
        salir(0, f"Reinstalo Cerebro IA solo en su partición {previo['node']}. Lo demás queda igual.\n" + aviso, plan)

    if mayor_b >= ESP + MINIMO:
        ini = mayor[0] * ss
        raiz = min(IDEAL, ((mayor_b - ESP - 16 * MiB) // MiB) * MiB)
        n_esp, n_raiz = libres(2)
        config += viejas
        config += [
            {"type": "partition", "id": "esp", "device": "disco", "number": n_esp, "offset": ini, "size": ESP,
             "flag": "boot", "grub_device": True, "partition_name": NOMBRE_ESP, "wipe": "superblock"},
            {"type": "format", "id": "esp-fmt", "volume": "esp", "fstype": "fat32", "label": NOMBRE_ESP},
            {"type": "partition", "id": "raiz", "device": "disco", "number": n_raiz, "offset": ini + ESP, "size": raiz,
             "partition_name": NOMBRE_RAIZ, "wipe": "superblock"},
            {"type": "format", "id": "raiz-fmt", "volume": "raiz", "fstype": "ext4", "label": NOMBRE_RAIZ},
            {"type": "mount", "id": "m-raiz", "device": "raiz-fmt", "path": "/"},
            {"type": "mount", "id": "m-esp", "device": "esp-fmt", "path": "/boot/efi"},
        ]
        plan.update(modo="hueco", esp_numero=n_esp, raiz_numero=n_raiz, offset=ini, raiz_bytes=raiz)
        guardar(ruta, config)
        salir(0, f"Disco {disco}: {', '.join(sistemas)}.\nUso {gb(ESP + raiz)} del espacio libre "
                 f"({gb(mayor_b)}). Las particiones que ya existen quedan idénticas.\n" + aviso, plan)

    # --- no hay hueco suficiente
    falta = ESP + MINIMO - mayor_b
    ultima = partes[-1] if partes else None
    tras_ultima = (ultimo + 1 - (int(ultima["start"]) + int(ultima["size"]))) * ss if ultima else 0
    fs_ultima = (info.get(ultima["node"], {}).get("fstype") or "").lower() if ultima else ""
    if ultima and fs_ultima == "btrfs" and not luks:
        dentro, tam_fs = (None, None) if simular else libre_btrfs(ultima["node"])
        if simular:
            dentro = int(os.environ.get("SIMULAR_LIBRE_BTRFS", "0"))
        plan.update(btrfs=ultima["node"], btrfs_libre=dentro)
        # cuánto hay que quitarle: lo que falta para 1 GB + 150 GB (o al menos 81 GB) contando lo que ya sobra al final
        for objetivo in (ESP + IDEAL, ESP + MINIMO):
            quitar = objetivo + 64 * MiB - tras_ultima
            if dentro is not None and dentro >= quitar + MARGEN_BTRFS:
                plan.update(modo="achicar", quitar_bytes=quitar)
                escribir("cerebro-achicar.json", json.dumps({
                    "disco": disco, "particion": ultima["node"], "numero": int(ultima["node"][len(ultima["node"].rstrip("0123456789")):]),
                    "quitar_bytes": quitar, "libre_dentro": dentro, "sector": ss}))
                salir(4, f"Disco {disco}: {', '.join(sistemas)}. No hay espacio libre sin usar.\n"
                         f"Bazzite ocupa todo el disco pero tiene {gb(dentro)} libres por dentro.\n"
                         f"Voy a ACHICAR Bazzite {gb(quitar)} (sin borrar nada de dentro) para hacer sitio a Cerebro IA.", plan)
        necesita = ESP + MINIMO + 64 * MiB - tras_ultima + MARGEN_BTRFS - (dentro or 0)
        salir(2, f"NO HAY ESPACIO LIBRE para Cerebro IA. No se tocó nada.\n"
                 f"Bazzite ocupa todo el disco y por dentro solo tiene {gb(dentro or 0)} libres.\n"
                 f"Borra al menos {gb(max(necesita, 1e9))} de juegos o archivos en Bazzite y vuelve a arrancar\n"
                 f"la Legion con esta USB: la USB hará el resto.", plan)
    if "Windows" in sistemas:
        salir(2, f"NO HAY ESPACIO LIBRE para Cerebro IA. No se tocó nada.\n"
                 f"Hacen falta al menos {gb(ESP + MINIMO)} libres sin particionar (ideal {gb(ESP + IDEAL)}); hay {gb(mayor_b)}.\n"
                 f"En Windows: clic derecho en Inicio > Administración de discos > clic derecho en C: >\n"
                 f"«Reducir volumen» > {int((ESP + IDEAL) / MiB)} MB (mínimo {int(-(-falta // MiB))} MB).\n"
                 f"Luego vuelve a arrancar la Legion con esta USB.", plan)
    if luks:
        salir(2, f"NO HAY ESPACIO LIBRE para Cerebro IA y el disco está cifrado (LUKS). No se tocó nada.\n"
                 f"Hacen falta {gb(falta)} más de espacio sin particionar. Achicar un disco cifrado no lo hago solo.", plan)
    salir(2, f"NO HAY ESPACIO LIBRE para Cerebro IA. No se tocó nada.\n"
             f"Deja al menos {gb(falta)} más libres SIN PARTICIONAR desde tu sistema (ideal {gb(ESP + IDEAL)} en total)\n"
             f"y vuelve a arrancar la Legion con esta USB.", plan)


def guardar(ruta, config):
    if ruta == "-" or not os.path.exists(ruta):
        print(json.dumps(config, indent=1))
        return
    import yaml
    with open(ruta) as f:
        conf = yaml.safe_load(f)
    raiz = conf["autoinstall"] if "autoinstall" in conf else conf
    raiz["storage"] = {"swap": {"size": 0}, "config": config}
    with open(ruta, "w") as f:
        yaml.safe_dump(conf, f, sort_keys=False, allow_unicode=True)


if __name__ == "__main__":
    try:
        main()
    except SystemExit:
        raise
    except Exception as e:  # cualquier sorpresa: no se instala y no se toca nada
        import traceback
        traceback.print_exc()
        salir(3, f"Error al estudiar el disco ({e}). No se tocó nada.")
