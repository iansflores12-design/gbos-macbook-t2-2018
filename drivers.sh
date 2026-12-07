# gbOS86 driver-only update: install/upgrade the kernel drivers, firmware and
# hardware glue on an ALREADY INSTALLED gbOS86 (GBOSSYS) from the live USB.
# Nothing is reinstalled: super.img, Android /data, apps, accounts and gbos.cfg
# are not touched. Every replaced item is moved to
#   GBOSSYS/gbos/.driver-backup/<timestamp>/
# first, so --rollback restores the previous set byte for byte.
#
# Sourced by install.sh (ACTION=drivers / ACTION=drivers-rollback, or menu choice
# 4/5) and usable standalone from a live shell:
#   sh /postinstall/gbos/drivers.sh --check
#   sh /postinstall/gbos/drivers.sh --yes
#   sh /postinstall/gbos/drivers.sh --rollback
#   sh /postinstall/gbos/drivers.sh --status
#
# What it replaces (mac profile):
#   modules/            the whole module tree for the installed kernel
#   kmod/               Bluetooth modules built out of tree
#   audio/              HDA/SOF mixer and HAL configuration
#   firmware/brcm       BCM4364 Wi-Fi firmware, CLM and NVRAM (T2 Macs)
#   firmware/i915       Intel UHD 630 GuC/HuC/DMC (video decode, display)
#   firmware/cirrus     Cirrus audio codec firmware (newer Macs)
#   firmware/rtl_nic    USB Ethernet dongles (fallback network)
#   firmware/regulatory.db* + cs42l43.bin
#   hwdetect.sh mask_vendor_modules.sh drivers.sh
#
# It does NOT touch hook.sh, doctor.sh, powerd.sh/powerctl.sh, early_patch.sh or
# the update tooling: those are system files, and an older copy on the stick would
# downgrade them. super.img, /data, apps, accounts and gbos.cfg are never written.
#
# It NEVER writes the display brightness or the keyboard backlight. It reads
# both before and after only to prove they did not change.
#
# Profiles:
#   DRIVERS_PROFILE=mac      (default) what a MacBookPro15,1 needs
#   DRIVERS_PROFILE=minimal  Wi-Fi firmware only (fastest)
#   DRIVERS_FIRMWARE=full    copy the whole firmware tree (~490 MB)
#   DRIVERS_KERNEL=1         not supported: a kernel change is a system update
#   DRIVERS_YES=1            no confirmation prompt (ACTION=drivers uses it)
#   DRIVERS_TEST=1 + GBOSSYS_DIR=... + STICK_GBOS_DIR=...   offline test
#
# The installed module tree and the USB module tree must be the same kernel
# release and build id. If they differ, stop: use the full update (menu 1),
# because loading modules built for another kernel gives "no driver at all".

DRV_TS=$(date +%Y%m%d-%H%M%S 2>/dev/null || date +%s)
DRV_LOG=/tmp/gbos-drivers-$DRV_TS.log
DRV_TMP=/tmp/gbos-drivers-$DRV_TS
DRV_YCLE=0
DRV_RC=0

drv_have() { command -v "$1" >/dev/null 2>&1; }
drv_say() {
  if drv_have say; then say "$*"; else echo "$*"; fi
  drv_log "$*"
}
drv_log() {
  printf '[%s] %s\n' "$(date +%H:%M:%S 2>/dev/null || echo '--:--:--')" "$*" >> "$DRV_LOG" 2>/dev/null || true
  if [ -w /dev/kmsg ]; then echo "<7>gbos-drivers: $*" > /dev/kmsg 2>/dev/null || true; fi
}
drv_die() {
  drv_say "DRIVERS: $*"
  drv_log "FATAL: $*"
  if drv_have die; then die "$*"; else exit 1; fi
}
drv_ask() {
  if drv_have ask; then ask "$1"; else printf '%s' "$1"; read -r REPLY; fi
}
drv_model() {
  printf '%s %s' "$(cat /sys/class/dmi/id/sys_vendor 2>/dev/null)" \
                "$(cat /sys/class/dmi/id/product_name 2>/dev/null)"
}
drv_brightness() {
  for _d in /sys/class/backlight/*; do
    [ -e "$_d/brightness" ] || continue
    printf '%s=%s/%s ' "$_d" "$(cat "$_d/brightness" 2>/dev/null)" "$(cat "$_d/max_brightness" 2>/dev/null)"
  done
  for _d in /sys/class/leds/*; do
    [ -e "$_d/brightness" ] || continue
    printf '%s=%s ' "$_d" "$(cat "$_d/brightness" 2>/dev/null)"
  done
  echo
}
drv_cfg_value() {  # value of KEY from the stick's gbos.cfg, without sourcing it
  sed -n "s/^$1=//p" "$DRV_G/gbos.cfg" 2>/dev/null | tail -n 1
}

# findfs by label that never returns a partition on the USB stick's own disk:
# a "looper" stick carries its own GBOS_META / GBOS_DATA (and sometimes GBOSSYS)
# partitions, which must not be mistaken for the laptop's install.
drv_ifind() {
  _f=$(findfs LABEL=$1 2>/dev/null); [ -n "$_f" ] || return 0
  _sd=$(basename "$(readlink -f /sys/class/block/${_f##*/}/.. 2>/dev/null)" 2>/dev/null)
  _us=$(basename "$(readlink -f /sys/class/block/${DEV##*/}/.. 2>/dev/null)" 2>/dev/null)
  [ -n "$_us" ] && [ "$_sd" = "$_us" ] && return 0
  echo "$_f"
}

drv_find_source() {
  if [ -n "${STICK_GBOS_DIR:-}" ] && [ -d "$STICK_GBOS_DIR/modules/lib/modules" ]; then
    DRV_G=$STICK_GBOS_DIR; return 0
  fi
  if [ -n "${G:-}" ] && [ -d "$G/modules/lib/modules" ]; then DRV_G=$G; return 0; fi
  for _d in /gbos/gbos /postinstall/gbos /mnt/usb/gbos /mnt/GBOS/gbos; do
    [ -d "$_d/modules/lib/modules" ] && { DRV_G=$_d; return 0; }
  done
  drv_die "no encuentro gbos/ con modules/lib/modules en la USB (probé /gbos/gbos y /postinstall/gbos)"
}

drv_mount_installed() {  # ro|rw
  _want=$1
  if [ -n "${GBOSSYS_DIR:-}" ]; then DRV_M=$GBOSSYS_DIR; return 0; fi
  if [ -d /mnt/nsys/gbos ] && mountpoint -q /mnt/nsys 2>/dev/null; then
    DRV_M=/mnt/nsys/gbos; return 0
  fi
  if ! drv_have ifind; then ifind() { drv_ifind "$@"; }; fi
  _nsys=$(ifind GBOSSYS 2>/dev/null)
  [ -n "$_nsys" ] || _nsys=$(drv_ifind GBOSSYS 2>/dev/null)
  if [ -z "$_nsys" ]; then
    _nsys=$(findfs LABEL=GBOSSYS 2>/dev/null)
    [ -n "$_nsys" ] || drv_die "no hay una instalación gbOS86 en el disco interno (GBOSSYS no encontrada)"
    _sd=$(basename "$(readlink -f /sys/class/block/${_nsys##*/}/.. 2>/dev/null)" 2>/dev/null)
    _us=$(basename "$(readlink -f /sys/class/block/${DEV##*/}/.. 2>/dev/null)" 2>/dev/null)
    [ -n "$_us" ] && [ "$_sd" = "$_us" ] && drv_die "GBOSSYS encontrada en la propia USB; no es la instalación del disco"
  fi
  _ro=$(blockdev --getro "$_nsys" 2>/dev/null || echo 0)
  if [ "$_want" = rw ] && [ "$_ro" = 1 ]; then
    drv_die "$_nsys está en solo lectura (candado de Mac). Pon MAC_ALLOW_INSTALL=1 en gbos.cfg de la USB y vuelve a arrancar."
  fi
  mkdir -p /mnt/nsys || drv_die "no puedo crear /mnt/nsys"
  if [ "$_want" = rw ]; then
    mount -t vfat -o noatime "$_nsys" /mnt/nsys || drv_die "no puedo montar GBOSSYS ($_nsys)"
  else
    mount -t vfat -o noatime,ro "$_nsys" /mnt/nsys || drv_die "no puedo montar GBOSSYS ($_nsys) en solo lectura"
  fi
  DRV_M=/mnt/nsys/gbos
}

drv_check_writable() {
  [ -d "$DRV_M" ] || drv_die "no existe $DRV_M"
  [ -f "$DRV_M/super.img" ] || drv_die "$DRV_M no parece una instalación gbOS86 (falta super.img)"
  [ -f "$DRV_M/hook.sh" ] || drv_die "$DRV_M no parece una instalación gbOS86 (falta hook.sh)"
  [ -w "$DRV_M" ] || drv_die "$DRV_M no se puede escribir"
}

drv_kernel_check() {
  DRV_KINST=$(ls -1 "$DRV_M/modules/lib/modules" 2>/dev/null | head -n 1)
  [ -n "$DRV_KINST" ] || drv_die "la instalación no tiene modules/lib/modules; usa la actualización completa (menú 1)"
  if [ -d "$DRV_G/modules/lib/modules/$DRV_KINST" ]; then
    DRV_KSRC=$DRV_KINST
  else
    DRV_KSRC=$(ls -1 "$DRV_G/modules/lib/modules" 2>/dev/null | head -n 1)
  fi
  [ -n "$DRV_KSRC" ] || drv_die "la USB no tiene modules/lib/modules"
  [ "$DRV_KSRC" = "$DRV_KINST" ] || drv_die \
    "kernel distinto: USB=$DRV_KSRC instalado=$DRV_KINST. Un cambio de kernel es una actualización completa (menú 1), no de drivers."
  if [ -f "$DRV_G/modules/lib/modules/$DRV_KSRC/gbos-build-id" ] && \
     [ -f "$DRV_M/modules/lib/modules/$DRV_KINST/gbos-build-id" ]; then
    cmp -s "$DRV_G/modules/lib/modules/$DRV_KSRC/gbos-build-id" \
           "$DRV_M/modules/lib/modules/$DRV_KINST/gbos-build-id" || drv_die \
      "los módulos de la USB no son del mismo build que el kernel instalado. Usa la actualización completa (menú 1)."
  fi
  [ "$(uname -r)" = "$DRV_KSRC" ] || \
    drv_say "  aviso: el kernel live es $(uname -r) y los módulos son $DRV_KSRC (se comprueba el build id)"
}

drv_items() {
  DRV_DIRS="modules kmod audio"
  DRV_FW_DIRS="brcm i915 cirrus rtl_nic"
  DRV_FW_FILES="regulatory.db regulatory.db.p7s cs42l43.bin FIRMWARE_SOURCE.txt"
  # Only the pieces that load hardware. hook.sh, doctor.sh, powerd.sh, powerctl.sh,
  # early_patch.sh and the update tooling are system files: a driver update must not
  # replace them (an older copy on the stick would downgrade a newer install).
  DRV_FILES="hwdetect.sh mask_vendor_modules.sh drivers.sh"
  DRV_FW_FULL=0
  case "${DRIVERS_FIRMWARE:-${DRIVERS_PROFILE:-mac}}" in
    full) DRV_FW_FULL=1; DRV_FW_DIRS="";;
    minimal) DRV_FW_DIRS="brcm"; DRV_FW_FILES="regulatory.db regulatory.db.p7s";;
  esac
  _x=
  for _d in $DRV_DIRS; do [ -d "$DRV_G/$_d" ] && _x="$_x $_d"; done
  DRV_DIRS=$_x
  _x=
  for _d in $DRV_FW_DIRS; do [ -d "$DRV_G/firmware/$_d" ] && _x="$_x $_d"; done
  DRV_FW_DIRS=$_x
  _x=
  for _f in $DRV_FW_FILES; do [ -f "$DRV_G/firmware/$_f" ] && _x="$_x $_f"; done
  DRV_FW_FILES=$_x
  _x=
  for _f in $DRV_FILES; do [ -f "$DRV_G/$_f" ] && _x="$_x $_f"; done
  DRV_FILES=$_x
}

drv_size_kb() {
  _s=0
  for _d in $DRV_DIRS; do
    [ -d "$DRV_G/$_d" ] || continue
    _n=$(du -sk "$DRV_G/$_d" 2>/dev/null | awk '{print $1}')
    _s=$((_s + ${_n:-0}))
  done
  if [ "$DRV_FW_FULL" = 1 ]; then
    _n=$(du -sk "$DRV_G/firmware" 2>/dev/null | awk '{print $1}'); _s=$((_s + ${_n:-0}))
  else
    for _d in $DRV_FW_DIRS; do
      _n=$(du -sk "$DRV_G/firmware/$_d" 2>/dev/null | awk '{print $1}'); _s=$((_s + ${_n:-0}))
    done
    for _f in $DRV_FW_FILES; do
      _n=$(du -k "$DRV_G/firmware/$_f" 2>/dev/null | awk '{print $1}'); _s=$((_s + ${_n:-0}))
    done
  fi
  for _f in $DRV_FILES; do
    _n=$(du -k "$DRV_G/$_f" 2>/dev/null | awk '{print $1}'); _s=$((_s + ${_n:-0}))
  done
  echo $_s
}

drv_preflight() {
  drv_say "  modelo:    $(drv_model)"
  if [ "$(cat /sys/class/dmi/id/sys_vendor 2>/dev/null)" = "Apple Inc." ]; then
    if grep -q '^apple_bce ' /proc/modules 2>/dev/null || \
       ls -d /sys/bus/pci/drivers/apple-bce >/dev/null 2>&1; then
      drv_say "  T2:        apple-bce cargado (teclado interno disponible)"
    else
      drv_say "  T2:        apple-bce NO cargado; si el teclado interno no responde, usa uno USB externo"
    fi
    _mac=$(drv_cfg_value MAC_ALLOW_INSTALL)
    [ -n "$_mac" ] || _mac=${MAC_ALLOW_INSTALL:-0}
    [ "$_mac" = 1 ] || [ "${DRIVERS_TEST:-0}" = 1 ] || \
      drv_die "en un Mac hace falta MAC_ALLOW_INSTALL=1 en gbos.cfg para escribir en el SSD interno"
  fi
  drv_kernel_check
  _need=$(drv_size_kb)
  _free=$(df -k "$DRV_M" 2>/dev/null | awk 'NR==2 {print $4}')
  _free=${_free:-0}
  drv_say "  kernel:    $DRV_KSRC (live $(uname -r))"
  drv_say "  perfil:    ${DRIVERS_PROFILE:-mac}, firmware ${DRIVERS_FIRMWARE:-${DRIVERS_PROFILE:-mac}}"
  drv_say "  reemplaza: módulos, kmod, audio, firmware (${DRV_FW_DIRS:-completo}) y scripts de hardware"
  drv_say "  espacio:   necesito ~$((_need / 1024)) MB, libres $((_free / 1024)) MB"
  [ "$_free" -gt $((_need + _need / 4 + 8192)) ] || drv_die \
    "no hay espacio suficiente en GBOSSYS (necesito ~$((_need / 1024)) MB + backup; libres $((_free / 1024)) MB)"
  DRV_NEED=$_need
}

drv_note() { printf '%s\n' "$1" >> "$DRV_BK/items" 2>/dev/null || true; }

drv_move_dir() {  # relative path, e.g. modules or firmware/brcm
  _rel=$1
  [ -e "$DRV_M/$_rel" ] || return 0
  mkdir -p "$DRV_BK/$(dirname "$_rel")" || return 1
  drv_note "dir:$_rel"
  mv "$DRV_M/$_rel" "$DRV_BK/$_rel" || return 1
  return 0
}
drv_move_file() {
  _rel=$1
  [ -e "$DRV_M/$_rel" ] || return 0
  mkdir -p "$DRV_BK/$(dirname "$_rel")" || return 1
  drv_note "file:$_rel"
  mv "$DRV_M/$_rel" "$DRV_BK/$_rel" || return 1
  return 0
}
drv_copy_dir() {
  _rel=$1
  rm -rf "$DRV_M/$_rel"
  mkdir -p "$DRV_M/$(dirname "$_rel")" || return 1
  cp -R "$DRV_G/$_rel" "$DRV_M/$_rel" || return 1
  return 0
}
drv_copy_file() {
  _rel=$1
  mkdir -p "$DRV_M/$(dirname "$_rel")" || return 1
  cp "$DRV_G/$_rel" "$DRV_M/$_rel" || return 1
  return 0
}

drv_verify_tree() {
  _s=$1; _d=$2
  ( cd "$_s" && find . -type f -print ) > "$DRV_TMP.list" 2>/dev/null || return 1
  while IFS= read -r _f; do
    cmp -s "$_s/$_f" "$_d/$_f" || { drv_log "verify failed: $_d/$_f"; rm -f "$DRV_TMP.list"; return 1; }
  done < "$DRV_TMP.list"
  rm -f "$DRV_TMP.list"
  return 0
}

drv_restore_items() {
  _bk=${1:-$DRV_BK}
  [ -f "$_bk/items" ] || return 0
  drv_say "  restaurando desde $_bk ..."
  while IFS= read -r _line; do
    case "$_line" in
      dir:*)
        _rel=${_line#dir:}
        [ -e "$_bk/$_rel" ] || continue
        rm -rf "$DRV_M/$_rel"
        mkdir -p "$DRV_M/$(dirname "$_rel")"
        mv "$_bk/$_rel" "$DRV_M/$_rel" || drv_log "restore failed: $_rel"
        ;;
      file:*)
        _rel=${_line#file:}
        [ -e "$_bk/$_rel" ] || continue
        mkdir -p "$DRV_M/$(dirname "$_rel")"
        mv "$_bk/$_rel" "$DRV_M/$_rel" || drv_log "restore failed: $_rel"
        ;;
    esac
  done < "$_bk/items"
  sync
}

drv_fail() {
  drv_say "ERROR: $*"
  drv_log "ERROR: $*"
  drv_restore_items "$DRV_BK"
  printf 'status=rolled-back-after-error\nerror=%s\nfinished=%s\n' "$*" "$(date +%Y%m%d-%H%M%S)" >> "$DRV_M/.driver-state" 2>/dev/null
  drv_die "$* (se restauró la versión anterior)"
}

drv_required() {
  _k=$DRV_KSRC; _bad=0
  for _p in \
    "modules/lib/modules/$_k/kernel/drivers/staging/apple-bce/apple-bce.ko" \
    "modules/lib/modules/$_k/kernel/drivers/net/wireless/broadcom/brcm80211/brcmfmac/brcmfmac.ko" \
    "modules/lib/modules/$_k/kernel/sound/hda/codecs/cirrus/snd-hda-codec-cs8409.ko" \
    "modules/lib/modules/$_k/modules.dep" ; do
    [ -f "$DRV_M/$_p" ] || { drv_say "  FALTA: $_p"; _bad=1; }
  done
  ls "$DRV_M/firmware/brcm"/brcmfmac4364*.bin >/dev/null 2>&1 || { drv_say "  FALTA: firmware BCM4364 (.bin)"; _bad=1; }
  ls "$DRV_M/firmware/brcm"/brcmfmac4364*.clm_blob >/dev/null 2>&1 || { drv_say "  FALTA: CLM BCM4364"; _bad=1; }
  ls "$DRV_M/firmware/brcm"/brcmfmac4364*.txcap_blob >/dev/null 2>&1 || { drv_say "  FALTA: txcap BCM4364"; _bad=1; }
  [ -f "$DRV_M/firmware/regulatory.db" ] || { drv_say "  FALTA: regulatory.db"; _bad=1; }
  ls "$DRV_M/firmware/i915"/*.bin >/dev/null 2>&1 || { drv_say "  FALTA: firmware i915"; _bad=1; }
  if [ "$_bad" = 0 ]; then
    if ! grep -q 'uvcvideo' "$DRV_M/modules/lib/modules/$_k/modules.builtin" 2>/dev/null && \
       [ ! -f "$DRV_M/modules/lib/modules/$_k/kernel/drivers/media/usb/uvc/uvcvideo.ko" ]; then
      drv_say "  aviso: uvcvideo no está built-in ni como módulo (cámara)"
    fi
  fi
  [ "$_bad" = 0 ] || return 1
  return 0
}

drv_plan() {
  drv_say ""
  drv_say "  USB:        $DRV_G"
  drv_say "  instalado:  $DRV_M"
  drv_say "  backup:     $DRV_M/.driver-backup/$DRV_TS"
  drv_say "  se conserva: super.img, /data, apps, cuentas, gbos.cfg y logs"
  drv_say "  brillo/retroiluminación: solo lectura ($(drv_brightness))"
  drv_say ""
}

drv_confirm() {
  [ "${DRIVERS_YES:-0}" = 1 ] && return 0
  drv_say "Escribe INSTALAR para aplicar los drivers (cualquier otra cosa cancela):"
  drv_ask "> "
  case "$REPLY" in
    INSTALAR|INSTALL|instalar|install|SI|Si|si|S|s|YES|Yes|yes) return 0;;
    *) drv_say "Cancelado. No se escribió nada."; return 1;;
  esac
}

drv_apply() {
  DRV_BK="$DRV_M/.driver-backup/$DRV_TS"
  mkdir -p "$DRV_BK" || drv_die "no puedo crear el backup $DRV_BK"
  : > "$DRV_BK/items"
  {
    echo "ts=$DRV_TS"
    echo "profile=${DRIVERS_PROFILE:-mac}"
    echo "firmware=${DRIVERS_FIRMWARE:-${DRIVERS_PROFILE:-mac}}"
    echo "source=$DRV_G"
    echo "kernel=$DRV_KSRC"
    echo "build_id=$(cat "$DRV_G/modules/lib/modules/$DRV_KSRC/gbos-build-id" 2>/dev/null)"
    echo "backup=$DRV_BK"
    echo "status=applying"
    echo "started=$(date +%Y%m%d-%H%M%S)"
  } > "$DRV_M/.driver-state"
  drv_say "Instalando drivers (kernel $DRV_KSRC) ..."

  for _d in $DRV_DIRS; do
    [ -d "$DRV_G/$_d" ] || continue
    drv_say "  $_d/"
    drv_move_dir "$_d" || drv_fail "no puedo apartar $_d"
    drv_copy_dir "$_d" || drv_fail "no puedo copiar $_d"
    printf 'copy:dir:%s\n' "$_d" >> "$DRV_TMP.copied"
  done

  if [ "$DRV_FW_FULL" = 1 ]; then
    drv_say "  firmware/ (completo)"
    drv_move_dir firmware || drv_fail "no puedo apartar firmware"
    drv_copy_dir firmware || drv_fail "no puedo copiar firmware"
    printf 'copy:dir:firmware\n' >> "$DRV_TMP.copied"
  else
    for _d in $DRV_FW_DIRS; do
      drv_say "  firmware/$_d"
      drv_move_dir "firmware/$_d" || drv_fail "no puedo apartar firmware/$_d"
      drv_copy_dir "firmware/$_d" || drv_fail "no puedo copiar firmware/$_d"
      printf 'copy:dir:firmware/%s\n' "$_d" >> "$DRV_TMP.copied"
    done
    for _f in $DRV_FW_FILES; do
      drv_say "  firmware/$_f"
      drv_move_file "firmware/$_f" || drv_fail "no puedo apartar firmware/$_f"
      drv_copy_file "firmware/$_f" || drv_fail "no puedo copiar firmware/$_f"
      printf 'copy:file:firmware/%s\n' "$_f" >> "$DRV_TMP.copied"
    done
  fi

  for _f in $DRV_FILES; do
    drv_say "  $_f"
    drv_move_file "$_f" || drv_fail "no puedo apartar $_f"
    drv_copy_file "$_f" || drv_fail "no puedo copiar $_f"
    printf 'copy:file:%s\n' "$_f" >> "$DRV_TMP.copied"
  done

  # Read the copies back from the disk, not from the page cache. drop_caches is
  # root-only and not required: failure is reported by the shell before the
  # redirect, so the whole statement is wrapped.
  sync
  ( echo 3 > /proc/sys/vm/drop_caches ) 2>/dev/null || true
  drv_say "Verificando ..."
  while IFS= read -r _line; do
    case "$_line" in
      copy:dir:*)  _rel=${_line#copy:dir:};  drv_verify_tree "$DRV_G/$_rel" "$DRV_M/$_rel" || drv_fail "verificación falló: $_rel";;
      copy:file:*) _rel=${_line#copy:file:}; cmp -s "$DRV_G/$_rel" "$DRV_M/$_rel" || drv_fail "verificación falló: $_rel";;
    esac
  done < "$DRV_TMP.copied"
  drv_required || drv_fail "faltan archivos obligatorios del driver"
  sync

  printf 'status=ok\nfinished=%s\n' "$(date +%Y%m%d-%H%M%S)" >> "$DRV_M/.driver-state"
  drv_log "driver update ok: $DRV_TS"
  mkdir -p "$DRV_M/logs"
  cp "$DRV_LOG" "$DRV_M/logs/driver-$DRV_TS.log" 2>/dev/null || true
  [ -n "${L:-}" ] && cp "$DRV_LOG" "$L/driver.log" 2>/dev/null || true
  # Keep the two newest backups; older ones are only taking space on GBOSSYS.
  ls -1d "$DRV_M/.driver-backup"/* 2>/dev/null | sort -r | tail -n +3 | while IFS= read -r _old; do
    rm -rf "$_old" 2>/dev/null || true
  done
  _after=$(drv_brightness)
  [ "$_after" = "$DRV_BRIGHT_BEFORE" ] || drv_say "  AVISO: el brillo/retroiluminación cambió durante la copia (no lo hizo este script)"
  drv_say ""
  drv_say "Drivers instalados. Backup: $DRV_BK"
  drv_say "Reinicia sin la USB y revisa /postinstall/gbos/logs/boot-N/hwdetect.txt"
  if drv_have fat_off; then
    drv_ask "Pulsa Enter para apagar. "
    fat_off poweroff
  fi
  return 0
}

drv_rollback() {
  drv_mount_installed rw
  drv_check_writable
  _state=$DRV_M/.driver-state
  _bk=
  [ -f "$_state" ] && _bk=$(sed -n 's/^backup=//p' "$_state" | tail -n 1)
  if [ -z "$_bk" ] || [ ! -d "$_bk" ]; then
    _bk=$(ls -1d "$DRV_M/.driver-backup"/* 2>/dev/null | sort -r | head -n 1)
  fi
  [ -n "$_bk" ] && [ -d "$_bk" ] || drv_die "no hay ningún backup de drivers en $DRV_M/.driver-backup"
  drv_say "Restaurando drivers desde $_bk ..."
  drv_restore_items "$_bk"
  {
    echo "status=rolled-back"
    echo "finished=$(date +%Y%m%d-%H%M%S)"
    echo "backup=$_bk"
  } >> "$_state"
  mkdir -p "$DRV_M/logs"
  cp "$DRV_LOG" "$DRV_M/logs/driver-rollback-$DRV_TS.log" 2>/dev/null || true
  drv_say "Listo. Reinicia sin la USB; los drivers anteriores están de vuelta."
  if drv_have fat_off; then
    drv_ask "Pulsa Enter para apagar. "
    fat_off poweroff
  fi
  return 0
}

drv_status() {
  drv_mount_installed ro
  drv_say "Instalación: $DRV_M"
  if [ -f "$DRV_M/.driver-state" ]; then
    drv_say "--- .driver-state"
    while IFS= read -r _l; do drv_say "  $_l"; done < "$DRV_M/.driver-state"
  else
    drv_say "  (sin cambios de drivers aplicados por este script)"
  fi
  drv_say "--- backups"
  ls -1d "$DRV_M/.driver-backup"/* 2>/dev/null | while IFS= read -r _b; do
    drv_say "  $_b"
  done
  return 0
}

gbos_drivers_main() {
  _action=${1:-apply}
  : > "$DRV_LOG" 2>/dev/null || true
  mkdir -p "$DRV_TMP" 2>/dev/null || true
  : > "$DRV_TMP.copied" 2>/dev/null || true
  DRV_BRIGHT_BEFORE=$(drv_brightness)
  drv_say "=============================================================="
  drv_say " gbOS86 — instalación de drivers (sin reinstalar)"
  drv_say "=============================================================="
  drv_find_source
  drv_items
  case "$_action" in
    status)
      drv_status; return 0;;
    rollback)
      drv_rollback; return 0;;
  esac
  if [ "$_action" = check ]; then
    drv_mount_installed ro
    drv_preflight
    drv_plan
    drv_say "Modo comprobación: no se escribió nada."
    [ -n "${GBOSSYS_DIR:-}" ] || umount /mnt/nsys 2>/dev/null || true
    return 0
  fi
  drv_mount_installed rw
  drv_check_writable
  drv_preflight
  drv_plan
  drv_confirm || return 0
  drv_apply
}

case "${0##*/}" in
  drivers.sh)
    case "${1:-}" in
      --check|--dry-run|-n) gbos_drivers_main check;;
      --rollback) gbos_drivers_main rollback;;
      --status) gbos_drivers_main status;;
      *) gbos_drivers_main apply;;
    esac
    ;;
esac
