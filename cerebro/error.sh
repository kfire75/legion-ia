#!/bin/bash
# Si la instalación falla: lo dice en pantalla y deja los registros a mano.
for t in /dev/tty1 /dev/console; do
  printf '\n\n   ======================================================\n   LA INSTALACIÓN DE CEREBRO IA FALLÓ.\n   Vuelve a arrancar la Legion desde la USB.\n   Registro: /var/log/installer/ (Alt+F2 para una consola)\n   ======================================================\n\n' > $t 2>/dev/null
done
exit 0
