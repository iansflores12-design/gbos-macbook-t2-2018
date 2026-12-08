#!/system/bin/sh
# gbOS86 — traduce los toques de la Touch Bar a acciones del sistema.
#
# El APK de la barra escribe una línea por evento en su cola
# (/data/data/org.gbos.touchbar/files/cmd) y este script, que corre como root
# (service gbos_tbexec, gbos.rc), la vacía cada 300 ms y ejecuta:
#
#   key <id>        input keyevent <código>   (esc, f1..f12, play, next, back…)
#   text <texto>    input text                (solo ASCII; los acentos y emojis
#                                              se anotan en el log y no se envían)
#   vol <0-100>     cmd media_session volume --stream 3 --set <0-100>
#   bright <0-100>  settings put system screen_brightness <0-255>
#   media <accion>  play/pause/next/prev por keyevent; seek queda en el log
#
# El log de cada evento está en logs/boot-N/touchbar-keys.txt.
#
# uso: tb-exec.sh <número de arranque>
N=$1
G=/postinstall/gbos
# The host writes to device-protected storage so the bar also works on the lock
# screen (before the first unlock). Keep reading the old path for upgrades.
Q1=/data/user_de/10/org.gbos.touchbar/files/cmd
Q2=/data/user/10/org.gbos.touchbar/files/cmd
LOG=$G/logs/boot-$N/touchbar-keys.txt
T=/data/local/tmp/gbos-tb.cmd

exec >>"$LOG" 2>&1
echo "== tb-exec $(date) (boot $N)"

keycode() { # $1 id de la barra -> código de Android (vacío = no acción)
  case "$1" in
    esc|escape)      echo 111 ;;
    back)            echo 4 ;;
    forward)         echo 125 ;;
    reload)          echo 285 ;;
    enter|send)      echo 66 ;;
    tab)             echo 61 ;;
    del|borrar)      echo 67 ;;
    up)              echo 19 ;;
    down)            echo 20 ;;
    left)            echo 21 ;;
    right)           echo 22 ;;
    play)            echo 85 ;;
    prev)            echo 88 ;;
    next)            echo 87 ;;
    mute)            echo 164 ;;
    search)          echo 84 ;;
    share|star)      echo "" ;;
    f1)  echo 131 ;; f2)  echo 132 ;; f3)  echo 133 ;; f4)  echo 134 ;;
    f5)  echo 135 ;; f6)  echo 136 ;; f7)  echo 137 ;; f8)  echo 138 ;;
    f9)  echo 139 ;; f10) echo 140 ;; f11) echo 141 ;; f12) echo 142 ;;
    *)               echo "" ;;
  esac
}

while :; do
  for Q in "$Q1" "$Q2"; do
  [ -s "$Q" ] || continue
  # leer y vaciar rápido: entre el cat y el truncado no se pierde nada nuevo
  cat "$Q" > "$T" 2>/dev/null
  : > "$Q" 2>/dev/null
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    cmd=${line%% *}
    rest=${line#* }
    case "$cmd" in
      key)
        k=$(keycode "$rest")
        if [ -z "$k" ]; then echo "key $rest: sin equivalente de Android (el host no lo envía)"; continue; fi
        input keyevent "$k" >/dev/null 2>&1 && echo "key $rest -> $k" || echo "key $rest -> $k FALLÓ"
        ;;
      text)
        # input text no acepta UTF-8: los acentos y emojis se pierden
        ascii=$(printf '%s' "$rest" | tr -d '\000-\010\013\014\016-\037' | LC_ALL=C sed 's/[^ -~]//g')
        if [ -z "$ascii" ]; then echo "text: \"$rest\" no es ASCII imprimible (no se envía)"; continue; fi
        input text "$(printf '%s' "$ascii" | sed 's/ /%s/g')" >/dev/null 2>&1 \
          && echo "text: $ascii" || echo "text: $ascii FALLÓ"
        ;;
      vol)
        v=$(printf '%s' "$rest" | tr -cd '0-9')
        v=${v:-50}; [ "$v" -gt 100 ] && v=100
        cmd media_session volume --stream 3 --set "$v" >/dev/null 2>&1 \
          && echo "vol $v" || echo "vol $v FALLÓ"
        ;;
      bright)
        v=$(printf '%s' "$rest" | tr -cd '0-9')
        v=${v:-100}; [ "$v" -gt 100 ] && v=100
        max=$(cat /sys/class/backlight/*/max_brightness 2>/dev/null | head -n 1)
        max=${max:-255}
        set -- $((v * max / 100))
        settings put system screen_brightness "$1" >/dev/null 2>&1 \
          && echo "bright $v% -> $1/$max" || echo "bright $v% FALLÓ"
        ;;
      kbd)
        v=$(printf '%s' "$rest" | tr -cd '0-9')
        v=${v:-0}; [ "$v" -gt 100 ] && v=100
        found=0
        for f in /sys/class/leds/*kbd_backlight*/brightness /sys/class/backlight/*kbd*/brightness; do
          [ -w "$f" ] || continue
          max=$(cat "${f%brightness}max_brightness" 2>/dev/null)
          max=${max:-512}
          n=$((v * max / 100))
          echo "$n" > "$f" 2>/dev/null && found=1
        done
        [ "$found" = 1 ] && echo "kbd $v%" || echo "kbd $v%: sin luz de teclado"
        ;;
      gemini)
        p=$(printf '%s' "$rest" | sed 's/[\x00-\x08\x0b\x0c\x0e-\x1f]//g')
        if [ -f /postinstall/gbos/tools/gemini/gemini.py ]; then
          python3 /postinstall/gbos/tools/gemini/gemini.py "$p" > /data/local/tmp/gbos-gemini-response.json 2>&1
          echo "gemini: solicitud completada"
        else
          echo '{"ok":false,"error":"gemini.py no encontrado"}' > /data/local/tmp/gbos-gemini-response.json
        fi
        ;;
      media)
        act=${rest%% *}
        case "$act" in
          play)  input keyevent 126 >/dev/null 2>&1; echo "media play" ;;   # KEYCODE_MEDIA_PLAY
          pause) input keyevent 127 >/dev/null 2>&1; echo "media pause" ;;  # KEYCODE_MEDIA_PAUSE
          toggle|play_pause|'') input keyevent 85 >/dev/null 2>&1; echo "media toggle" ;;
          next)  input keyevent 87 >/dev/null 2>&1; echo "media next" ;;
          prev)  input keyevent 88 >/dev/null 2>&1; echo "media prev" ;;
          seek)  echo "media seek $rest: sin keyevent (salto desde la app)" ;;
          *)     echo "media $act: desconocido" ;;
        esac
        ;;
      *)
        echo "ignorado: $line"
        ;;
    esac
  done < "$T"
  done
  sleep 0.3
done
