#!/bin/sh
# Pasa a Download de Android los archivos que dejamos en este volumen.
#
# El volumen entero entra a Android como /postinstall y solo root lo ve (es un
# bind de solo lectura), así que el navegador de archivos ("Files") no muestra
# nada de gbos/: ni los documentos, ni los APK, ni lo que uno deje suelto.
# Este script corre una vez por arranque (service gbos_downloads de gbos.rc) y
# deja en /storage/emulated/<usuario>/Download/gbos/:
#
#   INSTALABLE-FINAL.md        el estado del equipo
#   touchbar/index.html        la barra, para abrirla en el navegador
#   touchbar/README.md
#   security/README.md         PIN y huella del T2
#   *.apk                      los APK de gbos/apps/ (los AppImage son de linuxd)
#   download/*                 lo que dejes en gbos/download/ para pasarlo a mano
#
# Solo copia lo que cambió (cmp), así el arranque no reescribe todo en el stick,
# y deja los archivos con dueño media_rw para que Files los abra.
#
# uso: downloads.sh <número de arranque>
N=$1
G=/postinstall/gbos
OUT=$G/logs/boot-$N/downloads.txt

exec >>"$OUT" 2>&1
echo "== downloads $(date) (boot $N)"

copy() { # $1 origen, $2 carpeta destino
  [ -f "$1" ] || return 0
  _b=${1##*/}
  if cmp -s "$1" "$2/$_b"; then return 0; fi
  if cp -f "$1" "$2/$_b"; then echo "ok   $1"; else echo "FALLO $1"; return 1; fi
}

# /storage/emulated tarda un poco en aparecer después de boot_completed.
i=0
while [ $i -lt 30 ] && [ ! -d /storage/emulated/0 ]; do sleep 2; i=$((i + 1)); done
[ -d /storage/emulated/0 ] || { echo "FALLO: /storage/emulated/0 no apareció"; exit 0; }

for U in 0 10; do
  M=/storage/emulated/$U
  [ -d "$M" ] || continue
  D=$M/Download/gbos
  mkdir -p "$D/touchbar" "$D/security" || { echo "FALLO: mkdir $D"; continue; }
  copy "$G/INSTALABLE-FINAL.md" "$D"
  copy "$G/touchbar/index.html" "$D/touchbar"
  copy "$G/touchbar/README.md" "$D/touchbar"
  copy "$G/security/README.md" "$D/security"
  for f in "$G"/apps/*.apk; do copy "$f" "$D"; done
  for f in "$G"/download/*; do copy "$f" "$D"; done
  # dueño media_rw y modo de archivo compartido, igual que lo que baja el navegador
  chown -R 1023:1023 "$D" 2>/dev/null
  find "$D" -type f -exec chmod 0664 {} \; 2>/dev/null
  echo "== $D: $(find "$D" -type f | wc -l) archivo(s)"
done
echo "== fin"
