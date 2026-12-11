#!/system/bin/sh
# gbOS86 — Touch Bar
# ---------------------------------------------------------------------------
# Resuelve la app en primer plano y el color que usa el sistema, y abre
# gbos/touchbar/index.html con ?app=<perfil>&seed=<hex>&theme=dark|light.
#
#   touchbar.sh              resuelve app + color y abre la barra
#   touchbar.sh --print      imprime app, perfil, color y URL (no abre nada)
#   touchbar.sh --color      solo el color detectado (#RRGGBB)
#   touchbar.sh --app chrome abre forzando un perfil
#   touchbar.sh --watch 2    sondea cada 2 s y reabre solo cuando cambia algo
#
# El color se toma, en este orden:
#   1. TOUCHBAR_SEED (si lo exportas)
#   2. ACCENT=#RRGGBB o ACCENT=<nombre> en gbos.cfg
#   3. el acento del tema del sistema (Settings.Secure theme_customization_overlay_packages)
#   4. #7C4DFF (violeta M3) si no hay nada
# El modo (dark/light) sale de Settings.Secure ui_night_mode: 2 = oscuro.
# ---------------------------------------------------------------------------

set -u
TB_DIR=${TOUCHBAR_DIR:-/postinstall/gbos/touchbar}
PAGE=$TB_DIR/index.html
GBOS_CFG=${GBOS_CFG:-/postinstall/gbos/gbos.cfg}

say() { echo "touchbar: $*"; }

cfg_value() { sed -n "s/^$1=//p" "$GBOS_CFG" 2>/dev/null | tail -n 1; }

# nombre de acento de Android -> hex (los que usa el tema dinámico)
accent_hex() {
  case "$1" in
    ''|'*') return 1 ;;
    \#*) printf '%s' "$1" ;;
    blue) echo '#0B57D0' ;; purple|violet) echo '#7C4DFF' ;; green) echo '#00696D' ;;
    red) echo '#B3261E' ;; orange|pink) echo '#8F4C38' ;; yellow) echo '#7A5900' ;;
    teal) echo '#00696D' ;; brown) echo '#7A5900' ;; gray|grey) echo '#5E5E5E' ;;
    *) return 1 ;;
  esac
}

system_accent() {
  [ -n "${TOUCHBAR_SEED:-}" ] && { printf '%s' "$TOUCHBAR_SEED"; return 0; }
  _c=$(cfg_value ACCENT)
  [ -n "${_c:-}" ] && accent_hex "$_c" && return 0
  _p=$(settings get secure theme_customization_overlay_packages 2>/dev/null \
        | tr ',' '\n' | sed -n 's/.*accent_color=//p' | head -n 1)
  [ -n "${_p:-}" ] && accent_hex "$_p" && return 0
  echo '#7C4DFF'
}

system_theme() {
  case "${TOUCHBAR_THEME:-}" in
    dark|light) printf '%s' "$TOUCHBAR_THEME"; return 0 ;;
  esac
  case "$(settings get secure ui_night_mode 2>/dev/null)" in
    1) echo light ;;
    2) echo dark ;;
    *) echo dark ;;
  esac
}

focused_pkg() {
  dumpsys window 2>/dev/null \
    | sed -n 's/.*mCurrentFocus=.*[ }]\([A-Za-z0-9_.]*\)\/[^ }]*.*/\1/p' \
    | tail -n 1
}

profile_for() {
  case "${1:-}" in
    ''|'*')                      echo desktop ;;
    *chrome*|*chromium*|*brave*|*firefox*|*browser*|*webview*) echo chrome ;;
    *anthropic*|*claude*)        echo claude ;;
    *freebuff*)                  echo freebuff ;;
    *apps.photos*|*gallery*)     echo photos ;;
    *documentsui*|*filemanager*|*files*) echo files ;;
    *android.gm.|*.gm$|*gmail*)  echo gmail ;;
    *calendar*)                  echo calendar ;;
    *apps.docs*|*drive*)         echo drive ;;
    *apps.maps*|*geo.app*)       echo maps ;;
    *GoogleCamera*|*camera*)     echo camera ;;
    *deskclock*|*clock*)         echo clock ;;
    *calculator*|*calc*)         echo calc ;;
    *vending*|*play.store*)      echo store ;;
    *youtube.music*|*music*)     echo ytmusic ;;
    *spotify*)                   echo spotify ;;
    *youtube*)                   echo youtube ;;
    *vlc*|*mpv*|*video*|*player*) echo videoplayer ;;
    *terminal*|*shell*|*term*)   echo terminal ;;
    *editors.docs*|*docs*|*note*|*keep*|*office*|*word*) echo editor ;;
    *settings*|*ajustes*)        echo settings ;;
    *)                           echo otra ;;
  esac
}

# Preferencias del Toolbox (píldoras visibles y modo Touch-Only). Viven en
# /data/local/tmp/gbos-toolbox/touchbar.kv, que escribe gbos-toolboxd.
TB_PREFS=${GBOS_STATE:-/data/local/tmp}/gbos-toolbox/touchbar.kv
tb_pref() { sed -n "s/^$1=//p" "$TB_PREFS" 2>/dev/null | tail -n 1; }

build_url() {
  _p=$(tb_pref TOUCHBAR_PILLS); _t=$(tb_pref TOUCHBAR_TOUCH_ONLY)
  _extra=
  [ -n "${_p:-}" ] && _extra="$_extra&pills=$(printf '%s' "$_p" | tr ',' '\n' | grep -E '^(bright|vol|kbd)$' | tr '\n' ',' | sed 's/,$//')"
  [ "${_t:-0}" = 1 ] && _extra="$_extra&touchonly=1"
  printf 'file://%s?app=%s&seed=%s&theme=%s%s' "$PAGE" "$1" "$(printf '%s' "$2" | sed 's/#/%23/')" "$3" "$_extra"
}

open_url() {
  if [ -n "${TOUCHBAR_OPEN:-}" ]; then
    sh -c "$TOUCHBAR_OPEN \"\$1\"" _ "$1"
    return
  fi
  # Both routes below draw on the main display (overlay APK or browser).
  [ "${TOUCHBAR_OVERLAY:-$(cfg_value TOUCHBAR_OVERLAY | tr -d '\r')}" = 1 ] || return 0
  # 1. el host de overlay (gbos/apps/gbos-touchbar.apk): la barra queda encima
  #    de la app en primer plano y cambia de perfil sin recargar
  if pm path --user 10 org.gbos.touchbar >/dev/null 2>&1; then
    _out=$(am start --user 10 -n org.gbos.touchbar/.TouchBarActivity -d "$1" 2>&1); _rc=$?
    [ $_rc = 0 ] && return
    say "host activity falló (user 10, rc=$_rc): $_out"
  fi
  # 2. sin host, abre en el navegador del usuario interactivo (sin overlay)
  _out=$(am start --user 10 -a android.intent.action.VIEW -d "$1" 2>&1); _rc=$?
  [ $_rc = 0 ] || say "fallback browser falló (user 10, rc=$_rc): $_out"
}

MODE=${1:---run}
SEED=$(system_accent); THEME=$(system_theme)
case "$MODE" in
  --color) echo "$SEED" ;;
  --print)
    PKG=$(focused_pkg); PROF=$(profile_for "$PKG")
    say "app=${PKG:-desconocida} perfil=$PROF color=$SEED modo=$THEME"
    build_url "$PROF" "$SEED" "$THEME"; echo ;;
  --app)
    PROF=${2:-desktop}
    say "perfil forzado=$PROF color=$SEED"
    build_url "$PROF" "$SEED" "$THEME"; echo ;;
  --watch)
    EVERY=${2:-2}; LAST=
    while :; do
      PKG=$(focused_pkg); PROF=$(profile_for "$PKG"); SEED=$(system_accent); THEME=$(system_theme)
      NOW="$PROF|$SEED|$THEME"
      if [ "$NOW" != "$LAST" ]; then
        LAST=$NOW
        say "app=${PKG:-desconocida} perfil=$PROF color=$SEED"
        open_url "$(build_url "$PROF" "$SEED" "$THEME")"
      fi
      sleep "$EVERY"
    done ;;
  *)
    PKG=$(focused_pkg); PROF=$(profile_for "$PKG")
    say "app=${PKG:-desconocida} perfil=$PROF color=$SEED modo=$THEME"
    open_url "$(build_url "$PROF" "$SEED" "$THEME")" ;;
esac
