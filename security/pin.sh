#!/system/bin/sh
# gbOS86 · PIN de desbloqueo (usuarios 0 y 10)
#
#   pin.sh set        pide el PIN dos veces (no se ve al escribir) y lo aplica
#   pin.sh verify     comprueba un PIN contra el bloqueo actual
#   pin.sh clear      quita el PIN (pide el actual)
#   pin.sh status     dice si el bloqueo está activo
#
# Opciones:
#   --users "0 10"        usuarios a tocar (por defecto "0 10")
#   --no-fix-skip-login   NO toca gbos.cfg. Por defecto sí: pone SKIP_LOGIN=0 y
#                         guarda gbos.cfg.bak-pin, porque con SKIP_LOGIN=1 el
#                         arranque desactiva el bloqueo y el PIN no serviría.
#
# No guarda el PIN en ningún archivo: vive en /data, dentro de
# LockSettingsService (el mismo sitio que el PIN de Ajustes).

CFG=${GBOS_CFG:-/postinstall/gbos/gbos.cfg}
USERS="0 10"
# Con PIN puesto, SKIP_LOGIN tiene que quedar en 0: si no, gbos_skip_login
# vuelve a poner lockscreen.disabled=1 y el PIN no serviría de nada.
FIX_SKIP=1
CMD=""

say() { printf '%s\n' "$*"; }
die() { printf 'pin: %s\n' "$*" >&2; exit 1; }

while [ $# -gt 0 ]; do
  case "$1" in
    set|verify|clear|status) CMD="$1" ;;
    --users) shift; [ $# -gt 0 ] || die "--users necesita valor"; USERS="$1" ;;
    --users=*) USERS="${1#--users=}" ;;
    --fix-skip-login) FIX_SKIP=1 ;;
    --no-fix-skip-login) FIX_SKIP=0 ;;
    -h|--help) sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "opción desconocida: $1" ;;
  esac
  shift
done
[ -n "$CMD" ] || die "usá: pin.sh set|verify|clear|status"

# --- qué herramienta de bloqueo hay en esta imagen --------------------
if command -v cmd >/dev/null 2>&1 && cmd lock_settings help >/dev/null 2>&1; then
  LS="cmd lock_settings"
elif command -v locksettings >/dev/null 2>&1; then
  LS="locksettings"
else
  die "no hay 'cmd lock_settings' ni 'locksettings' en esta imagen"
fi
say "pin: usando «$LS»"

# shellcheck disable=SC2086
ls_call() { _sub="$1"; shift; $LS "$_sub" "$@" >/dev/null 2>&1; }

# deja el PIN leído en PIN_READ (sin subshell: si no, stty y el prompt se pierden)
read_pin() {
  PIN_READ=""
  printf '%s' "$1" >&2
  if [ -t 0 ] && command -v stty >/dev/null 2>&1; then
    stty -echo 2>/dev/null
    IFS= read -r PIN_READ
    stty echo 2>/dev/null
    printf '\n' >&2
  else
    IFS= read -r PIN_READ
    printf '\n' >&2
  fi
}

check_pin() {
  case "$1" in
    ''|*[!0-9]*) die "el PIN tiene que ser solo números" ;;
  esac
  [ "${#1}" -ge 4 ] || die "el PIN tiene que tener al menos 4 dígitos"
  [ "${#1}" -le 16 ] || die "el PIN no puede pasar de 16 dígitos"
}

skip_login_warning() {
  [ -f "$CFG" ] || return 0
  grep -q '^[[:space:]]*SKIP_LOGIN=1' "$CFG" 2>/dev/null || return 0
  if [ "$FIX_SKIP" = 1 ]; then
    # sin 'sed -i': en FAT/BDS cambia de comportamiento; así vale en Android y macOS
    if cp "$CFG" "$CFG.bak-pin" 2>/dev/null &&
       sed 's/^[[:space:]]*SKIP_LOGIN=1/SKIP_LOGIN=0/' "$CFG" > "$CFG.tmp" 2>/dev/null &&
       cat "$CFG.tmp" > "$CFG" 2>/dev/null; then
      rm -f "$CFG.tmp"
      say "pin: SKIP_LOGIN=0 en $CFG (copia en gbos.cfg.bak-pin)"
    else
      say "pin: no pude editar $CFG; poné SKIP_LOGIN=0 a mano"
    fi
    # si el servicio ya arrancó en este boot, se para para que no vuelva a
    # desactivar el bloqueo
    stop gbos_skip_login >/dev/null 2>&1 || true
  else
    say "pin: OJO, $CFG tiene SKIP_LOGIN=1 y no lo toqué (--no-fix-skip-login):"
    say "     en el próximo arranque gbos_skip_login vuelve a desactivar el"
    say "     bloqueo y el PIN quedaría de adorno. Poné SKIP_LOGIN=0."
  fi
}

do_set() {
  read_pin "PIN nuevo (4-16 dígitos): "; p1=$PIN_READ
  check_pin "$p1"
  read_pin "Repetilo: "; p2=$PIN_READ
  [ "$p1" = "$p2" ] || die "no coinciden"
  for u in $USERS; do
    if ls_call set-pin --user "$u" "$p1"; then
      say "pin: usuario $u → PIN aplicado con $LS"
    elif ls_call set-pin "$p1" --user "$u"; then
      say "pin: usuario $u → PIN aplicado (orden alternativo de argumentos)"
    else
      die "usuario $u: LockSettingsService rechazó el PIN (¿ya hay uno? usá clear primero)"
    fi
    ls_call set-disabled --user "$u" false || true
    settings put --user "$u" secure lockscreen.disabled 0 2>/dev/null || true
  done
  skip_login_warning
  say "pin: listo. Al reiniciar, gbOS pide el PIN para entrar."
  say "pin: para la huella, mirá fingerprint.sh (en este Mac no hay HAL)."
}

do_verify() {
  read_pin "PIN a comprobar: "; p1=$PIN_READ
  check_pin "$p1"
  for u in $USERS; do
    if ls_call verify --old "$p1" --user "$u"; then
      say "pin: usuario $u → correcto"
    else
      say "pin: usuario $u → incorrecto (o ese usuario no tiene PIN)"
    fi
  done
}

do_clear() {
  read_pin "PIN actual: "; p1=$PIN_READ
  check_pin "$p1"
  for u in $USERS; do
    if ls_call clear --old "$p1" --user "$u"; then
      say "pin: usuario $u → PIN quitado"
    else
      say "pin: usuario $u → no pude quitarlo (¿PIN equivocado?)"
    fi
  done
}

do_status() {
  for u in $USERS; do
    disabled=$(settings get --user "$u" secure lockscreen.disabled 2>/dev/null)
    printf 'pin: usuario %s → lockscreen.disabled=%s\n' "$u" "${disabled:-?}"
  done
  say "pin: sin credencial, el bloqueo es «deslizar»; con PIN, pide el PIN."
}

case "$CMD" in
  set) do_set ;;
  verify) do_verify ;;
  clear) do_clear ;;
  status) do_status ;;
esac
