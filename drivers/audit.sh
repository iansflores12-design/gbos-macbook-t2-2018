#!/system/bin/sh
# gbOS86 — driver audit (everything except Wi-Fi)
# ---------------------------------------------------------------------------
# Produces a reproducible Markdown (and optional JSON) report of every driver
# the MacBookPro15,1 needs, based on sysfs + modules + dmesg. Wi-Fi is out of
# scope on purpose: network devices (class 0x0280) and the brcmfmac/iwlwifi/
# ath/rtw/mt76 drivers are skipped and listed as excluded.
#
#   audit.sh                       report to stdout
#   audit.sh --out FILE            write Markdown to FILE
#   audit.sh --json                machine-readable summary
#   audit.sh --root DIR            audit a mounted image/fake sysfs (tests)
#
# Exit status: 0 if every *required* component is bound, 1 if something is
# missing. Read-only: this never loads, unloads or writes a driver.
# ---------------------------------------------------------------------------
set -u

ROOT=${GBOS_AUDIT_ROOT:-}
OUT=
JSON=0
while [ $# -gt 0 ]; do
  case "$1" in
    --root) shift; ROOT=${1:-} ;;
    --root=*) ROOT=${1#--root=} ;;
    --out) shift; OUT=${1:-} ;;
    --out=*) OUT=${1#--out=} ;;
    --json) JSON=1 ;;
    -h|--help) sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "audit: unknown option $1" >&2; exit 2 ;;
  esac
  shift
done
SYS=$ROOT/sys
PROC=$ROOT/proc
STATE=${GBOS_STATE:-/data/local/tmp}

say() { printf '%s\n' "$*"; }
have() { command -v "$1" >/dev/null 2>&1; }
mkdir -p "$STATE" 2>/dev/null || STATE=/tmp

# Wi-Fi exclusion: never report on these, but say they were excluded.
is_wifi() { # $1 class $2 vendor $3 device $4 driver
  case "${1:-}" in 0x0280|0x028000) return 0;; esac
  case "${4:-}" in brcmfmac*|brcm80211*|iwlwifi*|iwlmvm*|ath*|rtw*|mt76*|r8188*|8821*) return 0;; esac
  case "${2:-}:${3:-}" in 14e4:4464|14e4:43*) return 0;; esac
  return 1
}

pci_rows() {
  for d in "$SYS"/bus/pci/devices/*; do
    [ -d "$d" ] || continue
    id=${d##*/}
    cls=$(cat "$d/class" 2>/dev/null)
    ven=$(cat "$d/vendor" 2>/dev/null)
    dev=$(cat "$d/device" 2>/dev/null)
    drv=$(readlink "$d/driver" 2>/dev/null); drv=${drv##*/}
    pm=$(cat "$d/power/control" 2>/dev/null)
    [ -n "$ven" ] || continue
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$id" "$cls" "$ven" "$dev" "${drv:--}" "${pm:--}"
  done
}

usb_rows() {
  for d in "$SYS"/bus/usb/devices/*; do
    [ -f "$d/idVendor" ] || continue
    printf '%s\t%s\t%s\t%s\n' "${d##*/}" "$(cat "$d/idVendor" 2>/dev/null)" \
      "$(cat "$d/idProduct" 2>/dev/null)" "$(cat "$d/product" 2>/dev/null)"
  done
}

modules() {
  if [ -f "$PROC/modules" ]; then awk '{print $1}' "$PROC/modules"
  elif have lsmod; then lsmod | awk 'NR>1{print $1}'
  fi
}

dmesg_errors() {
  if [ -z "$ROOT" ] && have dmesg; then
    dmesg 2>/dev/null | grep -iE 'error|failed|timeout|firmware.*(missing|not found)|unable to' \
      | grep -viE 'wifi|brcmfmac|iwlwifi|ath[0-9]|wlan' | tail -n 40
  fi
}

# Known components of MacBookPro15,1 (A1990). "required" means the port does
# not work without it.
known_component() { # vendor:device -> "name|required|note"
  case "$1" in
    106b:1801) echo "T2 bridge (PCIe)|required|apple-bce carries audio, camera, Touch Bar, SSD DMA";;
    106b:1802) echo "T2 SEP|optional|AKS/ACM mailboxes; needs t2_sep_transport + fingerprint HAL";;
    106b:1803) echo "T2 iBridge NVMe|required|storage path";;
    8086:3e9b) echo "Intel UHD 630 iGPU|required|i915/xe, primary display";;
    8086:a170) echo "Intel 100 Series HDA|required|speakers/jack via CS42L83";;
    1002:67ef|1002:67ff|1002:67df) echo "AMD Polaris dGPU|optional|amdgpu; power-gated by powerd";;
    14e4:4464) echo "Broadcom BCM4364 Wi-Fi|excluded|out of scope (Wi-Fi)";;
    *) return 1;;
  esac
}

report() {
  mods=$(modules)
  printf '# gbOS86 driver audit — MacBookPro15,1 (A1990, T2)\n\n'
  printf 'Generated: %s\n' "$(date '+%F %T')"
  printf 'Scope: every driver **except Wi-Fi** (network devices and brcmfmac/iwlwifi/ath/rtw/mt76 are excluded).\n'
  [ -n "$ROOT" ] && printf 'Root: `%s`\n' "$ROOT"
  printf '\n## PCI devices\n\n| Address | Class | Vendor:Device | Driver | Power |\n|---|---|---|---|---|\n'
  wifi_excluded=0
  missing=0
  pci_rows > "$STATE/.gbos-audit-pci.$$" 2>/dev/null
  while IFS='	' read -r id cls ven dev drv pm; do
    [ -n "${id:-}" ] || continue
    if is_wifi "$cls" "$ven" "$dev" "$drv"; then wifi_excluded=$((wifi_excluded+1)); continue; fi
    printf '| %s | %s | %s:%s | %s | %s |\n' "$id" "${cls:-?}" "${ven:-?}" "${dev:-?}" "${drv:--}" "${pm:--}"
    key="${ven#0x}:${dev#0x}"
    if kc=$(known_component "$key"); then
      name=${kc%%|*}; rest=${kc#*|}; req=${rest%%|*}; note=${rest#*|}
      if [ "$req" = required ] && [ "$drv" = - ]; then
        printf '\n- **MISSING DRIVER** — %s (%s): %s\n' "$name" "$key" "$note"
        missing=$((missing+1))
      fi
    fi
  done < "$STATE/.gbos-audit-pci.$$"
  rm -f "$STATE/.gbos-audit-pci.$$"

  printf '\n## USB devices\n\n| Port | VID:PID | Product |\n|---|---|---|\n'
  usb_rows | while IFS='	' read -r p v d n; do
    case "$v:$d" in 14e4:*) continue;; esac   # Bluetooth is fine; Wi-Fi dongles are not in scope
    printf '| %s | %s:%s | %s |\n' "$p" "$v" "$d" "${n:--}"
  done

  printf '\n## Modules\n\n'
  for m in apple_bce apple_ibridge appletbdrm hid_appletb_bl hid_appletb_kbd applespi \
           snd_hda_intel snd_aloop snd_soc_cs42l83 uvcvideo facetimehd i915 xe amdgpu \
           t2_sep_transport; do
    if printf '%s\n' "$mods" | grep -qx "$m"; then printf -- '- `%s` loaded\n' "$m"
    else printf -- '- `%s` **not loaded**\n' "$m"; fi
  done

  printf '\n## Kernel messages (filtered)\n\n'
  errs=$(dmesg_errors)
  if [ -n "$errs" ]; then printf '```\n%s\n```\n' "$errs"; else printf 'No matching errors (or dmesg unavailable).\n'; fi

  printf '\n## Known gaps on this model\n\n'
  printf -- '- **Touch ID / SEP**: `106b:1802` has no driver and no biometrics HAL; see `security/README.md`.\n'
  if [ -d "${SYS:-/sys}/module/appletbdrm" ]; then
    printf -- '- **Touch Bar OLED**: `appletbdrm` loaded; check `touchbar/isolation.sh status`.\n'
  else
    printf -- '- **Touch Bar OLED**: `appletbdrm` not loaded; nothing can draw on the strip (firmware key mode).\n'
  fi
  printf -- '- **Camera**: needs `apple-bce` + `uvcvideo`; check `drivers/camera-t2.sh --check`.\n'
  printf -- '- **Audio**: CS42L83 behind the T2; check `drivers/audio-t2.sh --check`.\n'
  printf -- '- **Suspend**: `security/suspend.sh --check` verifies the s2idle path and input re-arm.\n'
  printf -- '\n## Summary\n\n'
  printf -- '- Wi-Fi devices excluded: %s\n' "$wifi_excluded"
  printf -- '- Required components without a driver: %s\n' "$missing"
  printf -- '- Verdict: %s\n' "$([ "$missing" = 0 ] && echo 'all required non-Wi-Fi components bound' || echo 'action required')"
}

json_report() {
  mods=$(modules)
  b=$(printf '%s\n' "$mods" | grep -qx apple_bce && echo true || echo false)
  s=$(printf '%s\n' "$mods" | grep -qx t2_sep_transport && echo true || echo false)
  a=$(printf '%s\n' "$mods" | grep -qx snd_hda_intel && echo true || echo false)
  c=$(printf '%s\n' "$mods" | grep -qx uvcvideo && echo true || echo false)
  g=$(printf '%s\n' "$mods" | grep -qxE 'i915|xe' && echo true || echo false)
  d=$(printf '%s\n' "$mods" | grep -qx amdgpu && echo true || echo false)
  printf '{"apple_bce":%s,"sep":%s,"audio":%s,"camera":%s,"igpu":%s,"dgpu":%s,"wifi":"excluded"}\n' \
    "$b" "$s" "$a" "$c" "$g" "$d"
}

if [ "$JSON" = 1 ]; then
  json_report
  exit 0
fi
if [ -n "$OUT" ]; then
  report > "$OUT" && say "audit: wrote $OUT" && exit 0
  say "audit: could not write $OUT" >&2; exit 1
fi
report
