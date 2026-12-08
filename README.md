# Legion IA (Cerebro IA para Legion Go)

Código de la IA personal que corre en una Legion Go conectada a la TV (Ubuntu Server 24.04 + Ollama + Gemma 4,
portada web, voz, Wikipedia offline, generación de imágenes) y del instalador por USB.

- `cerebro/kit/`: lo que se instala en `/opt/cerebro/versiones/<versión>` (programas, portada, servicios).
- `cerebro/`: scripts del instalador (early/late, planear-espacio, achicar-btrfs).
- `construir-iso.sh`: crea las USB `Legion-Completa.iso` y `Cerebro-IA-DualBoot.iso` (ver LEEME.txt).
- `publicar-actualizacion.sh`: publica una versión como Release firmado (minisign); las Legion lo instalan solas
  y vuelven a la versión anterior si algo falla. Clave pública: `llaves/actualizar.pub`.

No contiene contraseñas, claves de Wi-Fi ni llaves de acceso.
