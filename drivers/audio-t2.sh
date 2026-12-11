#!/system/bin/sh
# gbOS86 — T2 audio: speakers, headphone jack, internal mic array
# ---------------------------------------------------------------------------
# The MacBookPro15,1 has a CS42L83 codec behind the T2's BCE bridge plus an
# internal 3-mic array. On this port audio needs, in order:
#   1. apple-bce bound (it carries the audio DMA), snd_hda_intel on the codec,
#   2. the right firmware/coefficients (loaded by the T2, not by Linux),
#   3. an ALSA card with a working speaker + headset + DMIC path,
#   4. PipeWire/WirePlumber profiles that expose them and switch the jack,
#   5. device permissions for the Android audio HAL and Linux apps.
#
#   audio-t2.sh --check   read-only report (default)
#   audio-t2.sh --apply   load modules, apply the T2 mixer hints, restart audio
#   audio-t2.sh --test    play a short tone and record 2 s from the mic
#   audio-t2.sh --json    machine-readable state for the Toolbox
# Never rewrites the mixer without --apply. Log: $GBOS_STATE/gbos-audio.log.
# ---------------------------------------------------------------------------
set -u

SYS=${GBOS_SYS:-/sys}
PROC=${GBOS_PROC:-/proc}
STATE=${GBOS_STATE:-/data/local/tmp}
LOG=${GBOS_AUDIO_LOG:-$STATE/gbos-audio.log}
HERE=$(dirname "$0")
mkdir -p "$STATE" 2>/dev/null

say() { printf '%s\n' "$*"; }
log() { say "$*"; [ -n "${LOG:-}" ] && say "$(date '+%H:%M:%S') $*" >> "$LOG" 2>/dev/null; }
ok() { say "  [ok]   $*"; }
warn() { say "  [warn] $*"; }
bad() { say "  [fail] $*"; }

MODULE_PATH=$SYS/module
CARD_DIR=$PROC/asound

module_loaded() { [ -d "$MODULE_PATH/$1" ] || grep -q "^$1 " "$PROC/modules" 2>/dev/null; }

find_card() { # $1 = id/codec substring; echo cardN
  for c in "$CARD_DIR"/card[0-9]*; do
    [ -d "$c" ] || continue
    id=$(cat "$c/id" 2>/dev/null)
    case "$id$c" in *"$1"*) basename "$c"; return 0;; esac
  done
  return 1
}

have() { command -v "$1" >/dev/null 2>&1; }

check() {
  say "== T2 audio ($(date '+%F %T'))"
  fail=0

  say "-- kernel modules"
  for m in apple_bce snd_hda_intel snd_hda_codec snd_soc_cs42l83 snd_soc_cs42l42 snd_aloop; do
    if module_loaded "$m"; then ok "$m"; else warn "$m not loaded"; fi
  done
  # apple-bce is the hard dependency: without it the codec never appears.
  module_loaded apple_bce || { bad "apple-bce missing: no T2 audio DMA"; fail=1; }

  say "-- codecs and cards"
  ncard=0
  for c in "$CARD_DIR"/card[0-9]*; do
    [ -d "$c" ] || continue
    id=$(cat "$c/id" 2>/dev/null)
    ncard=$((ncard+1))
    say "  ${c##*/}: $id"
    for pc in "$c"/pcm*p; do
      [ -e "$pc" ] || continue
      sub=$(cat "$pc/subdevice" 2>/dev/null | head -n 1)
      st=$(sed -n 's/^state: //p' "$pc/status" 2>/dev/null)
      [ -n "$sub" ] && say "    pcm ${pc##*/} ($st)"
    done
    grep -qiE 'cs42|apple|t2|bce' "$id" && ok "T2 codec card present" || warn "card $id does not look like the T2 codec"
  done
  [ "$ncard" -gt 0 ] || { bad "no ALSA card: codec did not probe"; fail=1; }

  say "-- firmware / calibration"
  for f in "$SYS/class/firmware/apple-bce" "$SYS/firmware/apple-bce" /vendor/firmware/apple/audio; do
    [ -e "$f" ] && ok "firmware node $f"
  done
  if [ -e /lib/firmware/apple/t2/audio.bin ] || [ -e /vendor/firmware/apple/t2/audio.bin ]; then
    ok "T2 audio firmware present"
  else
    warn "no audio.bin in /lib/firmware/apple/t2 (T2 usually loads it itself; only needed for a cold codec)"
  fi

  say "-- mixer paths"
  if have amixer; then
    for ctl in "Speaker" "Headphone" "Master" "PCM" "Capture" "Internal Mic"; do
      v=$(amixer sget "$ctl" 2>/dev/null | sed -n "s/.*\[\([0-9]*%\)\].*/\1/p" | head -n 1)
      [ -n "$v" ] && say "  $ctl: $v" || warn "control '$ctl' not found"
    done
  else
    warn "amixer not available (tinyalsa image?)"
  fi

  say "-- jack detection"
  if have amixer; then
    j=$(amixer sget "Headphone Jack" 2>/dev/null || amixer sget "Jack" 2>/dev/null)
    [ -n "$j" ] && ok "jack control present" || warn "no jack control: automatic headphone switch will not work"
  fi
  for j in "$SYS"/class/switch/*; do [ -e "$j" ] && say "  switch ${j##*/}=$(cat "$j/state" 2>/dev/null)"; done

  say "-- PipeWire / WirePlumber (Linux side)"
  if have pipewire; then
    ok "pipewire $(pipewire --version 2>/dev/null | head -n 1)"
    if have wpctl; then
      wpctl status 2>/dev/null | sed -n '1,40p' | sed 's/^/  /'
    else
      warn "wpctl missing: cannot verify profiles"
    fi
  else
    warn "pipewire not in PATH (Android uses audioserver; Linux apps need it)"
  fi

  say "-- permissions"
  for d in /dev/snd "$SYS/class/sound"; do
    [ -e "$d" ] && { ls -ld "$d" 2>/dev/null | sed 's/^/  /'; }
  done
  if [ -r /dev/snd/controlC0 ]; then ok "/dev/snd readable"; else warn "/dev/snd/controlC0 not readable by this user"; fi

  say "-- result: $([ $fail = 0 ] && echo 'audio stack present' || echo 'audio stack incomplete')"
  return $fail
}

apply() {
  log "== audio apply"
  for m in snd_hda_intel snd_hda_codec snd_soc_core snd_aloop apple_bce; do
    modprobe -q "$m" 2>/dev/null && log "modprobe $m" || log "modprobe $m skipped/failed"
  done
  # T2 speaker/headphone routing hints. Only touch controls that exist.
  if have amixer; then
    for pair in "Speaker unmute" "Headphone unmute" "Master unmute" "PCM unmute" "Internal Mic cap"; do
      set -- $pair
      amixer sset "$1" "$2" >/dev/null 2>&1 && log "amixer $1 $2" || true
    done
    for pair in "Speaker 80%" "Master 80%" "PCM 80%" "Capture 75%"; do
      set -- $pair
      amixer sset "$1" "$2" >/dev/null 2>&1 && log "amixer $1 $2" || true
    done
  fi
  # Restart the audio services so profiles are rebuilt; tolerate absence.
  for svc in gbos_audioserver audioserver; do
    stop "$svc" >/dev/null 2>&1 && start "$svc" >/dev/null 2>&1 && log "restarted $svc"
  done
  if have systemctl; then
    systemctl --user restart wireplumber pipewire pipewire-pulse >/dev/null 2>&1 && log "restarted pipewire user units"
  fi
  log "audio apply done"
  check
}

test_audio() {
  say "== audio test"
  if have speaker-test; then
    say "playing 1 s stereo tone"
    speaker-test -t sine -f 440 -l 1 -c 2 >/dev/null 2>&1 && ok "tone played" || warn "speaker-test failed"
  else
    warn "speaker-test not installed"
  fi
  if have arecord; then
    tmp=$STATE/gbos-mic-test.wav
    say "recording 2 s from default capture -> $tmp"
    if timeout 5 arecord -q -d 2 -f S16_LE -r 48000 -c 1 "$tmp" 2>/dev/null; then
      sz=$(wc -c < "$tmp" 2>/dev/null || echo 0)
      [ "${sz:-0}" -gt 1000 ] && ok "captured $sz bytes" || warn "capture produced no audio"
    else
      warn "arecord failed (device busy or no capture path)"
    fi
  else
    warn "arecord not installed"
  fi
}

json() {
  card=$(find_card cs42 2>/dev/null || echo none)
  a=$(module_loaded apple_bce && echo true || echo false)
  p=$(have pipewire && echo true || echo false)
  printf '{"apple_bce":%s,"card":"%s","pipewire":%s,"state":"%s"}\n' \
    "$a" "$card" "$p" "$([ "$a" = true ] && echo ready || echo incomplete)"
}

case "${1:---check}" in
  --check|--status|"") check ;;
  --apply) apply ;;
  --test) test_audio ;;
  --json) json ;;
  *) echo "usage: audio-t2.sh [--check|--apply|--test|--json]" >&2; exit 2 ;;
esac
