#!/system/bin/sh
# gbOS86 · huella del T2: sondeo de la cadena completa (no cambia nada)
#
#   fingerprint.sh           informe corto
#   fingerprint.sh --full    informe + comandos exactos del siguiente paso
#
# La cadena para desbloquear con el dedo en esta máquina:
#
#   sensor del Touch Bar → SEP (T2) → AKS/ACM → módulo t2_sep_transport
#   → BridgeXPC por la red interna del T2 (cdc_ncm, ac:de:48:00:11:22)
#   → daemon → HAL android.hardware.biometrics.fingerprint → bloqueo de Android
#
# El pareo y la comparación del dedo ocurren DENTRO del SEP. Lo que falta no es
# "un driver del sensor": es el transporte al SEP (módulo de kernel) y el
# consumidor Android (HAL). Este script dice cuál de los dos falta.
#
# Salida: 0 si Android puede usar huella ahora; 1 si falta algún eslabón.

say() { printf '%s\n' "$*"; }
ok()  { printf '  [ok]   %s\n' "$*"; }
no()  { printf '  [falta] %s\n' "$*"; }
warn(){ printf '  [ojo]  %s\n' "$*"; }

# GBOS_SYS permite probar el script contra un árbol falso (no se usa en gbOS).
SYS=${GBOS_SYS:-/sys}

FULL=0
case "${1:-}" in
  --full|-v|--verbose) FULL=1 ;;
  -h|--help) sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
esac

# ---------------------------------------------------------------- equipo ----
say "== equipo"
model=$(getprop ro.product.device 2>/dev/null)
board=$(getprop ro.boot.hardware 2>/dev/null)
say "producto: ${model:-?}   placa: ${board:-?}"

ibridge=""
for f in $SYS/class/dmi/id/bios_version $SYS/devices/virtual/dmi/id/bios_version; do
  [ -r "$f" ] || continue
  ibridge=$(sed -n 's/.*iBridge: *\([0-9][0-9.]*\).*/\1/p' "$f" 2>/dev/null | head -n1)
  [ -n "$ibridge" ] && break
done
if [ -n "$ibridge" ]; then
  say "bridgeOS: $ibridge"
  # identity_create_version validada por t2touch según el build de bridgeOS
  case "$ibridge" in
    23.16.16068*) say "          = 23P6068 → create v5 (el build validado)" ;;
    23.16.12048*|23.16.16048*) say "          = 23P2048 → create v4" ;;
    22.16.*) warn "bridgeOS 9.x: en 22P6083 create v5 y v4 dan SEP -13; probá igual" ;;
    *) warn "build no validado: arrancá con v5 (default); si el SEP da -13, probá v4" ;;
  esac
else
  say "bridgeOS: no legible en DMI"
fi

# ------------------------------------------------------------------- SEP ----
say
say "== SEP del T2 (PCI 106b:1802)"
sep=""; sepd=""
for d in $SYS/bus/pci/devices/*; do
  [ -r "$d/vendor" ] || continue
  [ "$(cat "$d/vendor" 2>/dev/null)" = "0x106b" ] || continue
  [ "$(cat "$d/device" 2>/dev/null)" = "0x1802" ] || continue
  sep=${d##*/}; sepd=$d; break
done
if [ -n "$sep" ]; then
  link=$(readlink "$sepd/driver" 2>/dev/null)
  drv=${link##*/}
  if [ -n "$drv" ]; then ok "$sep con driver $drv"
  else no "$sep visible y SIN driver (nadie habla con el SEP)"; fi
else
  no "no aparece 106b:1802 (¿no es un Mac con T2?)"
fi
for n in /dev/t2-aks /dev/t2-acm; do
  if [ -e "$n" ]; then ok "$n"; else no "$n (lo crea el módulo t2_sep_transport)"; fi
done
if lsmod 2>/dev/null | grep -q '^t2_sep_transport'; then
  ok "módulo t2_sep_transport cargado"
elif ls /lib/modules/*/kernel/drivers/*/t2_sep_transport.ko \
        /lib/modules/*/updates/t2_sep_transport.ko \
        /lib/modules/*/extra/t2_sep_transport.ko \
        /vendor/lib/modules/t2_sep_transport.ko \
        /postinstall/gbos/modules/lib/modules/*/updates/t2_sep_transport.ko \
        >/dev/null 2>&1; then
  ok "módulo t2_sep_transport en disco (sin cargar)"
else
  no "módulo t2_sep_transport ausente (hay que compilarlo para $(uname -r 2>/dev/null))"
fi

# -------------------------------------------------- red interna del T2 ------
say
say "== red interna del T2 (BridgeXPC)"
ncm=""
for i in $SYS/class/net/*; do
  [ -r "$i/address" ] || continue
  [ "$(cat "$i/address" 2>/dev/null)" = "ac:de:48:00:11:22" ] && { ncm=${i##*/}; break; }
done
if [ -n "$ncm" ]; then
  ok "interfaz $ncm (cdc_ncm del T2)"
  st=$(cat "$SYS/class/net/$ncm/operstate" 2>/dev/null)
  [ "$st" = "up" ] || warn "$ncm en estado ${st:-?}: el daemon la sube con IPv6 link-local"
else
  no "no hay interfaz cdc_ncm del T2: el primer USB del T2 no expuso red"
fi

# ------------------------------------------------- HAL de huella (Android) --
say
say "== HAL android.hardware.biometrics.fingerprint"
hal=0
for f in /vendor/etc/vintf/manifest.xml /vendor/etc/vintf/manifest/*.xml \
         /vendor/etc/vintf/manifest.xml.d/*.xml /system_ext/etc/vintf/manifest.xml; do
  [ -f "$f" ] || continue
  if grep -q -i 'android.hardware.biometrics.fingerprint' "$f" 2>/dev/null; then
    say "declarado en $f"; hal=1
  fi
done
[ -d /vendor/lib64/hw ] && ls /vendor/lib64/hw 2>/dev/null | grep -i fingerprint | sed 's/^/lib: /'
pm list features 2>/dev/null | grep -i fingerprint | sed 's/^/feature: /'
[ "$hal" = 0 ] && no "ningún HAL declarado (el bloqueo no puede pedir huella)"

# ------------------------------------------------------------ veredicto -----
say
if [ "$hal" = 1 ] && [ -n "$sep" ] && [ -n "$drv" ]; then
  say "RESULTADO: hay cadena completa. Enrolá y probá en Ajustes > Seguridad > Huella."
  exit 0
fi
say "RESULTADO: falta la cadena del T2. Detalle:"
[ -n "$sep" ] && [ -z "$drv" ] && say "  · kernel: compilar t2_sep_transport para $(uname -r 2>/dev/null)"
[ ! -e /dev/t2-aks ] && say "  · kernel: sin /dev/t2-aks no hay AKS (autorización ni keybag)"
[ -z "$ncm" ] && say "  · red: sin cdc_ncm no hay BridgeXPC (el SEP no recibe órdenes)"
[ "$hal" = 0 ] && say "  · Android: falta el HAL que traduce la verificación a BiometricPrompt"

if [ "$FULL" = 1 ]; then
  say
  say "Siguiente paso, de abajo hacia arriba:"
  say "  1. módulo:  t2_sep_transport de KaiT2EN/t2touch compilado contra"
  say "     /lib/modules/$(uname -r 2>/dev/null)/build (necesita headers del kernel gbOS)."
  say "  2. red:     ip link set ${ncm:-<ifaz-del-T2>} up; el peer bridgeOS responde en IPv6 link-local."
  say "  3. daemon:  BiometricKit por BridgeXPC  →  verificación (sí/no) y enrolamiento."
  say "  4. HAL:     android.hardware.biometrics.fingerprint (AIDL) que hable con el daemon,"
  say "     declarado en el manifest de vendor + política SELinux."
  say "  5. bloqueo: Ajustes > Seguridad > Huella; si no hay PIN, primero pin.sh set."
fi
say
say "Mientras tanto, el desbloqueo real de gbOS es el PIN:  sh $(dirname "$0")/pin.sh set"
exit 1
