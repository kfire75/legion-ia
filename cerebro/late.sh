#!/bin/bash
# Cerebro IA (Legion Go) — al final de la instalación (corre en el instalador; el sistema nuevo está en /target).
# Copia el kit, los modelos, la Wi-Fi y el tema del menú de arranque; deja todo listo para el primer arranque.
T=/target
mkdir -p $T/var/log/cerebro
exec >>$T/var/log/cerebro/instalacion.log 2>&1
set -x
date

# --- kit del Cerebro
# por versiones: /opt/cerebro/versiones/<v> y el enlace «actual» (las actualizaciones cambian solo el enlace)
V=$(awk '{print $1; exit}' /cdrom/cerebro/kit/VERSION)
mkdir -p $T/opt/cerebro/versiones/$V $T/etc/cerebro $T/var/lib/cerebro/fases
cp -a /cdrom/cerebro/kit/. $T/opt/cerebro/versiones/$V/
chown -R root:root $T/opt/cerebro/versiones/$V
chmod 755 $T/opt/cerebro/versiones/$V/bin/* $T/opt/cerebro/versiones/$V/lib.sh
ln -sfn versiones/$V $T/opt/cerebro/actual
for e in bin lib.sh portada refind-tema refind-bin systemd conf VERSION; do ln -sfn actual/$e $T/opt/cerebro/$e; done
[ -s /cdrom/cerebro/llaves/actualizar.pub ] && install -m 644 /cdrom/cerebro/llaves/actualizar.pub $T/etc/cerebro/actualizar.pub
for f in /cdrom/cerebro/kit/conf/*; do
  [ -e "$T/etc/cerebro/$(basename "$f")" ] || cp "$f" $T/etc/cerebro/
done
if [ -s /cdrom/cerebro/llaves/tailscale-authkey ]; then
  install -m 600 /cdrom/cerebro/llaves/tailscale-authkey $T/etc/cerebro/tailscale-authkey
fi
install -m 600 /cdrom/cerebro/llaves/wifi-propia $T/etc/cerebro/wifi-propia

# --- modelos de IA ya incluidos en la USB (no se bajan: ~12 GB)
mkdir -p $T/var/lib/cerebro/modelos
cp -a /cdrom/cerebro/modelos/. $T/var/lib/cerebro/modelos/ || echo "AVISO: no se copiaron los modelos"
du -sh $T/var/lib/cerebro/modelos

# --- Wikipedia y Wikivoyage offline incluidas en la USB (Kiwix)
mkdir -p $T/var/lib/cerebro/kiwix
cp /cdrom/cerebro/kiwix/*.zim $T/var/lib/cerebro/kiwix/ 2>/dev/null || echo "AVISO: sin Wikipedia en la USB (se baja después)"
chmod 755 $T/var/lib/cerebro/kiwix; chmod 644 $T/var/lib/cerebro/kiwix/*.zim 2>/dev/null

# --- paquetes que hacen falta antes de tener internet (NetworkManager, pantalla de la TV), desde la USB
mkdir -p $T/var/cache/cerebro-debs
cp /cdrom/cerebro/debs/*.deb $T/var/cache/cerebro-debs/
curtin in-target --target=$T -- sh -c 'DEBIAN_FRONTEND=noninteractive apt-get install -y --no-download /var/cache/cerebro-debs/*.deb' \
  || curtin in-target --target=$T -- sh -c 'DEBIAN_FRONTEND=noninteractive dpkg -i /var/cache/cerebro-debs/*.deb' || true
rm -rf $T/var/cache/cerebro-debs

# --- la red la lleva NetworkManager: Wi-Fi propia «Legion-IA» y redes elegidas desde el celular
for f in $T/etc/netplan/*.yaml; do [ -e "$f" ] && mv -f "$f" "$f.antes-cerebro"; done
printf 'network:\n  version: 2\n  renderer: NetworkManager\n' > $T/etc/netplan/01-cerebro-nm.yaml
chmod 600 $T/etc/netplan/01-cerebro-nm.yaml
curtin in-target --target=$T -- systemctl enable NetworkManager.service || true
curtin in-target --target=$T -- systemctl disable systemd-networkd-wait-online.service || true

cp /tmp/cerebro-early.log /tmp/cerebro-disco-elegido $T/var/log/cerebro/ 2>/dev/null
# --- USB: completa (borra todo y pone Bazzite) o solo-ia (junto al sistema que ya había)
MODO=$(cat /cdrom/cerebro/MODO 2>/dev/null || echo completa); echo "$MODO" > $T/etc/cerebro/modo
for f in /tmp/cerebro-particiones-antes.json /tmp/cerebro-plan.json /tmp/cerebro-mensaje.txt /tmp/cerebro-achicar.log \
         /tmp/cerebro-tabla-antes-de-achicar.sfdisk /tmp/cerebro-tabla-despues-de-achicar.sfdisk /tmp/cerebro-btrfs-check-*.log; do
  [ -e "$f" ] && cp "$f" $T/var/log/cerebro/
done
[ -e /tmp/cerebro-particiones-antes.json ] && cp /tmp/cerebro-particiones-antes.json $T/etc/cerebro/particiones-antes.json
if [ "$MODO" = solo-ia ] && [ -e /tmp/cerebro-particiones-antes.json ]; then
  # comprobación: cada partición que ya existía sigue idéntica (inicio, tamaño, tipo, UUID, nombre)
  python3 - "$(python3 -c "import json;print(json.load(open('/tmp/cerebro-plan.json'))['disco'])")" <<'VERIF' > $T/var/log/cerebro/particiones-verificacion.txt 2>&1
import hashlib, json, subprocess, sys
antes = json.load(open("/tmp/cerebro-particiones-antes.json"))["partitiontable"]["partitions"]
ahora = {p["node"]: p for p in json.loads(subprocess.check_output(["sfdisk", "--json", sys.argv[1]]))["partitiontable"]["partitions"]}
clave = lambda p: {k: p.get(k) for k in ("node", "start", "size", "type", "uuid", "name", "attrs")}
mal = [p["node"] for p in antes if clave(p) != clave(ahora.get(p["node"], {}))]
h1 = hashlib.sha256(json.dumps([clave(p) for p in antes], sort_keys=True).encode()).hexdigest()
h2 = hashlib.sha256(json.dumps([clave(ahora.get(p["node"], {})) for p in antes], sort_keys=True).encode()).hexdigest()
print("antes ", h1); print("ahora ", h2)
print("PARTICIONES ANTERIORES IDÉNTICAS" if not mal else "CAMBIARON: " + ", ".join(mal))
VERIF
  cat $T/var/log/cerebro/particiones-verificacion.txt
fi
printf 'instalado=%s\nkit=%s\n' "$(date '+%F %T')" "$(cat /cdrom/cerebro/VERSION 2>/dev/null)" > $T/etc/cerebro/instalado
ln -sf /opt/cerebro/bin/cerebro $T/usr/local/bin/cerebro

# --- servicios del Cerebro
install -m 644 /cdrom/cerebro/kit/systemd/* $T/etc/systemd/system/
mkdir -p $T/etc/systemd/system/multi-user.target.wants
# clave de la portada (va en el QR de la TV; sin ella la portada no deja entrar)
python3 -c "import secrets;print(secrets.token_urlsafe(18))" > $T/etc/cerebro/portada-clave; chmod 600 $T/etc/cerebro/portada-clave
mkdir -p $T/etc/systemd/system/timers.target.wants
ln -sf /etc/systemd/system/cerebro-actualizar.timer $T/etc/systemd/system/timers.target.wants/cerebro-actualizar.timer
for u in cerebro-fases.service cerebro-vigia.service cerebro-pantalla.service cerebro-wifi-propia.service cerebro-portada.service cerebro-nucleo.service; do
  ln -sf /etc/systemd/system/$u $T/etc/systemd/system/multi-user.target.wants/$u
done

# --- nunca suspender ni hibernar; tapa del portátil ignorada
for t in sleep suspend hibernate hybrid-sleep suspend-then-hibernate; do ln -sf /dev/null $T/etc/systemd/system/$t.target; done
mkdir -p $T/etc/systemd/logind.conf.d $T/etc/systemd/system.conf.d $T/etc/systemd/sleep.conf.d
cat > $T/etc/systemd/logind.conf.d/cerebro.conf <<'EOF'
[Login]
HandleLidSwitch=ignore
HandleLidSwitchExternalPower=ignore
HandleLidSwitchDocked=ignore
HandleSuspendKey=ignore
HandleHibernateKey=ignore
IdleAction=ignore
EOF
cat > $T/etc/systemd/sleep.conf.d/cerebro.conf <<'EOF'
[Sleep]
AllowSuspend=no
AllowHibernation=no
AllowSuspendThenHibernate=no
AllowHybridSleep=no
EOF

# --- si el sistema se cuelga, el perro guardián del hardware lo reinicia solo
cat > $T/etc/systemd/system.conf.d/cerebro.conf <<'EOF'
[Manager]
RuntimeWatchdogSec=60s
RebootWatchdogSec=10min
EOF
cat > $T/etc/sysctl.d/90-cerebro.conf <<'EOF'
kernel.panic = 10
kernel.printk = 3 4 1 3
vm.swappiness = 10
EOF

# --- GRUB: nunca se queda esperando en el menú (ni tras un corte de luz)
mkdir -p $T/etc/default/grub.d
cat > $T/etc/default/grub.d/99-cerebro.cfg <<'EOF'
GRUB_TIMEOUT_STYLE=hidden
GRUB_TIMEOUT=2
GRUB_RECORDFAIL_TIMEOUT=3
GRUB_CMDLINE_LINUX_DEFAULT="quiet consoleblank=0 amd_pstate=active video=eDP-1:d"
EOF
# Memoria que la Radeon 780M puede usar para los modelos (GTT): toda la RAM menos 3 GB para el sistema.
RAM=$(awk '/MemTotal/{printf "%d", $2/1048576 + 0.5}' /proc/meminfo); GB=$(( RAM - 3 )); [ "$GB" -lt 8 ] && GB=8
cat > $T/etc/default/grub.d/99z-cerebro-gtt.cfg <<EOF
# Cerebro IA: memoria para la GPU integrada (${GB} GB de ${RAM} GB)
GRUB_CMDLINE_LINUX_DEFAULT="\$GRUB_CMDLINE_LINUX_DEFAULT amdgpu.gttsize=$(( GB * 1024 )) ttm.pages_limit=$(( GB * 262144 ))"
EOF

# --- consola con símbolos de bloque (para el QR de la pantalla)
if [ -f $T/etc/default/console-setup ]; then
  sed -i 's/^CODESET=.*/CODESET="Uni2"/; s/^FONTFACE=.*/FONTFACE="Fixed"/; s/^FONTSIZE=.*/FONTSIZE="8x16"/' $T/etc/default/console-setup
fi

# --- la red la maneja el Cerebro (Wi-Fi), no cloud-init
mkdir -p $T/etc/cloud/cloud.cfg.d
echo 'network: {config: disabled}' > $T/etc/cloud/cloud.cfg.d/99-cerebro-red.cfg

# --- usuario cerebro: sudo sin contraseña (control remoto del Cerebro)
echo 'cerebro ALL=(ALL) NOPASSWD:ALL' > $T/etc/sudoers.d/90-cerebro
chmod 440 $T/etc/sudoers.d/90-cerebro

# --- SSH: solo llaves; puerto 22 (red local) y 2222 (para la HP por Tailscale)
mkdir -p $T/etc/ssh/sshd_config.d
cat > $T/etc/ssh/sshd_config.d/90-cerebro.conf <<'EOF'
Port 22
Port 2222
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
AllowUsers cerebro
EOF

# --- actualizaciones: solo seguridad; el kernel lo actualiza el Cerebro a mano
cat > $T/etc/apt/apt.conf.d/52-cerebro-unattended <<'EOF'
Unattended-Upgrade::Package-Blacklist {
    "linux-";
    "nvidia-";
    "libnvidia-";
    "cuda-";
};
Unattended-Upgrade::Automatic-Reboot "false";
EOF
mkdir -p $T/etc/needrestart/conf.d
echo "\$nrconf{restart} = 'a';" > $T/etc/needrestart/conf.d/90-cerebro.conf

# --- GRUB dentro del sistema nuevo; la TV muestra la pantalla de Cerebro IA en lugar del login
curtin in-target --target=$T -- usermod -aG video,render cerebro || true
curtin in-target --target=$T -- systemctl disable getty@tty1.service || true
curtin in-target --target=$T -- update-grub
curtin in-target --target=$T -- update-initramfs -u || true

# --- arrancar siempre desde el disco (la USB queda segunda)
entrada=$(efibootmgr 2>/dev/null | grep -i ' ubuntu' | head -1 | grep -oE 'Boot[0-9A-Fa-f]{4}' | cut -c5-)
if [ -n "$entrada" ]; then
  resto=$(efibootmgr | awk -F': ' '/^BootOrder/{print $2}' | tr ',' '\n' | grep -vi "^$entrada$" | paste -sd, -)
  efibootmgr -o "$entrada${resto:+,$resto}" || true
fi
date
exit 0
