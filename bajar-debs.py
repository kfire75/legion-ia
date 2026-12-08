#!/usr/bin/env python3
"""Baja los .deb (amd64, Ubuntu 24.04 noble) que la Legion necesita SIN internet en el primer arranque:
NetworkManager (para crear su Wi-Fi «Legion-IA» y conectarse a la de casa desde el celular), la pantalla
de la TV (PIL, qrcode, fuentes) y socat. Resuelve dependencias contra lo que ya trae ubuntu-server-minimal.

Uso: bajar-debs.py <ubuntu-24.04.x-live-server-amd64.iso> <carpeta-destino>
"""
import lzma
import os
import re
import subprocess
import sys
import urllib.request

PAQUETES = ["network-manager", "dnsmasq-base", "iw", "socat", "python3-pil", "python3-qrcode",
            "fonts-dejavu-core", "curl", "jq", "ufw"]
ESPEJO = "http://archive.ubuntu.com/ubuntu"
SUITES = ["noble", "noble-updates", "noble-security"]   # las últimas ganan
COMPONENTES = ["main", "universe"]

iso, destino = sys.argv[1:3]
os.makedirs(destino, exist_ok=True)

# lo que ya trae el sistema instalado
tmp = os.path.join(destino, ".manifest")
subprocess.run(["xorriso", "-osirrox", "on", "-indev", iso, "-extract",
                "/casper/ubuntu-server-minimal.manifest", tmp], capture_output=True, check=True)
man = open(tmp).read(); os.remove(tmp)
# el manifiesto viene como diff («+paquete versión»); ignora las cabeceras ---/+++
instalados = {l.lstrip("+").split()[0].split(":")[0] for l in man.splitlines()
              if l.strip() and not l.startswith(("---", "+++", "@@"))}
instalados |= {"linux-firmware", "wireless-regdb", "efibootmgr"}  # van en autoinstall.packages
print(f"base: {len(instalados)} paquetes ya instalados")

indice, provee = {}, {}
for suite in SUITES:
    for comp in COMPONENTES:
        url = f"{ESPEJO}/dists/{suite}/{comp}/binary-amd64/Packages.xz"
        texto = lzma.decompress(urllib.request.urlopen(url, timeout=120).read()).decode("utf-8", "replace")
        for bloque in texto.split("\n\n"):
            campos = dict(re.findall(r"^([A-Za-z-]+): (.*)$", bloque, re.M))
            if "Package" not in campos:
                continue
            indice[campos["Package"]] = campos
            for p in campos.get("Provides", "").split(","):
                p = p.strip().split(" ")[0]
                if p:
                    provee.setdefault(p, campos["Package"])

def deps(c):
    salida = []
    for campo in ("Pre-Depends", "Depends"):
        for grupo in c.get(campo, "").split(","):
            alts = [a.strip().split(" ")[0].split(":")[0] for a in grupo.split("|") if a.strip()]
            if alts:
                salida.append(alts)
    return salida

hace_falta, pendientes = set(), list(PAQUETES)
while pendientes:
    p = pendientes.pop()
    if p in hace_falta or (p in instalados and p not in PAQUETES):
        continue
    real = p if p in indice else provee.get(p)
    if not real:
        print("AVISO: no encuentro", p); continue
    if real in instalados and real not in PAQUETES:
        continue
    hace_falta.add(real)
    for alts in deps(indice[real]):
        if any(a in instalados or a in hace_falta for a in alts):
            continue
        pendientes.append(next((a for a in alts if a in indice or a in provee), alts[0]))

total = 0
for p in sorted(hace_falta):
    nombre = os.path.basename(indice[p]["Filename"])
    ruta = os.path.join(destino, nombre)
    if not os.path.exists(ruta):
        urllib.request.urlretrieve(f"{ESPEJO}/{indice[p]['Filename']}", ruta)
    total += os.path.getsize(ruta)
print(f"{len(hace_falta)} paquetes, {total / 1e6:.1f} MB en {destino}")
