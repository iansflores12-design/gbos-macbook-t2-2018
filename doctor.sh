#!/system/bin/sh
# doctor.sh: gbOS86 self-check (docs/architecture-layers.md). Validates checksums and state of every layer, before and after an update:
#   check [--deep]       print PASS / WARN / FAIL lines; exit 0 (no FAIL) or 1. --deep also re-hashes every file of the set (slow).
#   snapshot NAME        run check and keep its result as /data/gbos-doctor/NAME.txt (key=PASS|WARN|FAIL|SKIP)
#   compare A B          what got worse from snapshot A to B; exit 3 when a CRITICAL check went PASS -> FAIL
#   boot                 the boot service (gbos_doctor, a few minutes after boot_completed), as root:
#                          - always: full check into logs/boot-N/doctor.txt;
#                          - no update being tried and no FAIL: the result becomes the "last-good" snapshot;
#                          - an update is being tried (update/state): compare with last-good; a CRITICAL regression (the files of the set no
#                            longer match their manifest, or the GPU / battery / Wi-Fi / Linux rootfs that worked before are gone)
#                            asks the updater for a rollback (sysupdate.sh rollback-request: the next start puts the previous set back).
#                            DOCTOR_AUTOROLLBACK=0 in gbos.cfg turns that last step off (the comparison is still logged).
# It only reads (backlight and brightness values are read-only inputs to the report), except for its own files under /data/gbos-doctor.
# Layers (docs/architecture-layers.md): base set (immutable, hashed in system.manifest) / T2 overlay (kernel, stage0, Mac files) /
# persistent (/data: Android data, the Linux container, stub APKs, config).
G=${DOCTOR_G:-/postinstall/gbos}
DATA=${DOCTOR_DATA:-/data}
SYS=${DOCTOR_SYS:-/sys}
PROC=${DOCTOR_PROC:-/proc}
STORE=$DATA/gbos-doctor
SU=${DOCTOR_SU:-$G/sysupdate.sh}
BB=${DOCTOR_BB:-}
PM=${DOCTOR_PM:-pm}
GETPROP=${DOCTOR_GETPROP:-getprop}
CFG=$G/gbos.cfg
LAYERS=base,overlay,persistent
CRITICAL="manifest gpu battery wifi rootfs"
P=0; W=0; F=0; OUTF=""

emit() { # STATUS KEY DETAIL
  case "$1" in PASS) P=$((P + 1));; WARN) W=$((W + 1));; FAIL) F=$((F + 1));; esac
  echo "$1 $2: $3"; [ -n "$OUTF" ] && echo "$2=$1" >> "$OUTF"
  return 0   # always: callers chain "A && emit PASS ... || emit FAIL ..."
}
cfgv() { sed -n "s/^$1=\(.*\)$/\1/p" "$CFG" 2>/dev/null | tail -1; }
sha() { sha256sum "$1" 2>/dev/null | cut -c1-64; }
kb_free() { df -k "$1" 2>/dev/null | awk 'NR==2{print $4}'; }

check_base() {
  # the installed set against its system.manifest (the updater's own audit; --deep hashes everything)
  if [ -f "$G/system.manifest" ]; then
    if [ -f "$SU" ]; then
      r=$(${BB:+$BB }sh "$SU" audit "$G" $DEEP 2>&1); rc=$?
      if [ $rc = 0 ]; then emit PASS manifest "the installed set matches system.manifest ($(echo "$r" | tail -1 | cut -c1-80))"
      else emit FAIL manifest "audit failed ($rc): $(echo "$r" | tail -2 | tr '\n' ' ' | cut -c1-200)"; fi
    else emit WARN manifest "no sysupdate.sh: cannot audit the set"; fi
    emit PASS manifest_id "set $(sha "$G/system.manifest" | cut -c1-12), seq $(sed -n 's/^seq[ =]\([0-9]*\).*/\1/p' "$G/system.manifest" | head -1)"
  else emit WARN manifest "no system.manifest (a stick that was not made by the current tools): no checksums to verify"; fi
  # the project's public key for updates must exist, or no update can be verified
  [ -s "$G/sysupdate.pub" ] && emit PASS update_key "sysupdate.pub present" || emit WARN update_key "no sysupdate.pub: updates cannot be verified"
  u=$G/update
  if [ -f "$u/state" ]; then emit WARN update_state "an update is being tried: $(tr '\n' ' ' < "$u/state" | cut -c1-120)"; else emit PASS update_state "no update in progress"; fi
  [ -f "$u/rollback-request" ] && emit WARN rollback "a rollback is requested for the next start: $(head -1 "$u/rollback-request")"
  [ -f "$u/status.txt" ] && emit PASS update_last "$(head -1 "$u/status.txt" | cut -c1-140)"
  n=$(ls "$G/update.rejected" 2>/dev/null | wc -l); [ "$n" -gt 0 ] && emit WARN update_rejected "$n rejected or rolled-back bundle(s) in update.rejected"
  fr=$(kb_free "$G"); [ -n "$fr" ] && { [ "$fr" -gt 262144 ] && emit PASS space_system "$((fr / 1024)) MB free on the system partition" || emit WARN space_system "only $((fr / 1024)) MB free on the system partition (updates need more)"; }
}
check_overlay() {
  k=$(cat $PROC/version 2>/dev/null | cut -d' ' -f3); emit PASS kernel "$k"
  # Mac / T2 overlay
  vendor=$(cat $SYS/class/dmi/id/sys_vendor 2>/dev/null)
  if [ "$vendor" = "Apple Inc." ]; then
    emit PASS apple "$(cat $SYS/class/dmi/id/product_name 2>/dev/null)"
    t2=0; for d in $SYS/bus/pci/devices/*; do [ "$(cat $d/vendor 2>/dev/null)" = 0x106b ] && t2=1; done
    [ $t2 = 1 ] && emit PASS t2 "Apple T2 PCI device present" || emit WARN t2 "no Apple 106b PCI device (not a T2 Mac?)"
    case "$(cat $PROC/cmdline 2>/dev/null)" in *gbos_no_apple_props*) emit PASS t2_cmdline "T2 command line (gbos_no_apple_props) in use";; *) emit WARN t2_cmdline "kernel command line is not the T2 one";; esac
  fi
  # hardware that worked must keep working after an update
  if ls ${DOCTOR_DRI:-/dev/dri}/renderD* >/dev/null 2>&1; then emit PASS gpu "render node $(ls ${DOCTOR_DRI:-/dev/dri} 2>/dev/null | grep renderD | head -1)"
  else emit FAIL gpu "no /dev/dri/renderD*: the GPU driver did not start"; fi
  # AMD dGPU on a T2 Mac: the panel is on Intel, so a live amdgpu only holds the Radeon in D0. The blacklist is the low-power state.
  if grep -qs '^blacklist amdgpu' /etc/modprobe.d/gbos.conf 2>/dev/null; then
    if ls $SYS/bus/pci/drivers/amdgpu/ 2>/dev/null | grep -q '^0000:'; then
      emit WARN dgpu "amdgpu is blacklisted but bound this boot: the Radeon still draws power until reboot"
    else emit PASS dgpu "amdgpu blacklisted (panel on Intel; no idle dGPU draw)"
    fi
  fi
  bat=0; for b in $SYS/class/power_supply/*; do [ "$(cat $b/type 2>/dev/null)" = Battery ] && bat=1 && c=$(cat $b/capacity 2>/dev/null); done
  [ $bat = 1 ] && emit PASS battery "battery ${c}%" || { [ "$vendor" = "Apple Inc." ] && emit FAIL battery "no battery (ACPI SBS missing)" || emit SKIP battery "no battery on this machine"; }
  wl=$(ls $SYS/class/net 2>/dev/null | grep -E '^(wlan|wl)' | head -1)
  [ -n "$wl" ] && emit PASS wifi "interface $wl" || { [ "$vendor" = "Apple Inc." ] && emit FAIL wifi "no Wi-Fi interface (brcmfmac / firmware)" || emit WARN wifi "no Wi-Fi interface"; }
  # power rule: powerd running, mode, and the rule's evidence
  pl=$(ls -d $G/logs/boot-*/ 2>/dev/null | sort -t- -k2 -n | tail -1); pf=${pl}powerd.txt
  if [ -f "$pf" ]; then
    emit PASS powerd "$(grep -c . "$pf") lines; last: $(tail -1 "$pf" | cut -c1-110)"
    grep -q "brightness rule: battery saver dimming off" "$pf" && emit PASS brightness_rule "powerd told Android not to dim for Battery Saver; it never writes brightness or backlight" || emit WARN brightness_rule "no brightness-rule line in powerd.txt"
  else [ "$(cfgv CPU_POWER)" = "performance" ] && emit SKIP powerd "CPU_POWER=performance" || emit WARN powerd "no powerd.txt in the last boot's logs"; fi
  for bl in $SYS/class/backlight/* $SYS/class/leds/*kbd_backlight*; do [ -e "$bl/brightness" ] && echo "  (read-only) $(basename $bl) = $(cat $bl/brightness)/$(cat $bl/max_brightness 2>/dev/null)"; done
}
check_persistent() {
  # memory: swap in RAM and headroom (16 GB Macs)
  mt=$(sed -n 's/^MemTotal: *\([0-9]*\).*/\1/p' $PROC/meminfo 2>/dev/null); ma=$(sed -n 's/^MemAvailable: *\([0-9]*\).*/\1/p' $PROC/meminfo 2>/dev/null)
  [ -n "$mt" ] && emit PASS memory "$((mt / 1024)) MB total, $((${ma:-0} / 1024)) MB available"
  if grep -q zram $PROC/swaps 2>/dev/null; then emit PASS zram "zram swap active ($(grep zram $PROC/swaps | awk '{print int($3/1024)}' | head -1) MB)"
  else emit WARN zram "no zram swap: powerd sets it up at start when the kernel has CONFIG_ZRAM"; fi
  fr=$(kb_free "$DATA"); [ -n "$fr" ] && { [ "$fr" -gt 1048576 ] && emit PASS space_data "$((fr / 1024)) MB free in /data" || emit WARN space_data "only $((fr / 1024)) MB free in /data"; }
  # the Linux container layer
  L=$DATA/gbos-linux
  if [ "$(cfgv LINUX)" = 1 ] || [ -d "$L/rootfs" ]; then
    if [ -x "$L/rootfs/usr/bin/sh" ] || [ -x "$L/rootfs/bin/sh" ] || [ -L "$L/rootfs/bin" ]; then emit PASS rootfs "rootfs installed ($(du -sk $L/rootfs 2>/dev/null | cut -f1) KB)"
    elif [ -f "$G/linux/debian13-gbos.tar.gz" ]; then emit WARN rootfs "not unpacked yet (the first LINUX=1 start unpacks $G/linux/debian13-gbos.tar.gz, several minutes)"
    else emit FAIL rootfs "no rootfs and no tarball"; fi
    if [ -f "$G/linux/debian13-gbos.tar.gz.sha256" ] && [ "$DEEP" = "--deep" ]; then
      want=$(cut -c1-64 "$G/linux/debian13-gbos.tar.gz.sha256"); have=$(sha "$G/linux/debian13-gbos.tar.gz")
      [ "$want" = "$have" ] && emit PASS rootfs_tar "tarball checksum matches" || emit FAIL rootfs_tar "tarball checksum differs"
    fi
    if [ -S "$L/run/host.sock" ]; then emit PASS linuxd "host.sock is there"; else emit FAIL linuxd "no $L/run/host.sock: linuxd is not serving"; fi
    [ -S "$L/run/wl/wayland-0" ] && emit PASS compositor "wayland-0 socket" || emit WARN compositor "no wayland-0 socket (the host app starts it)"
    [ -S "$L/run/wl/gbos-host" ] && emit PASS host_socket "gbos-host socket (file picker, open, theme)" || emit WARN host_socket "no gbos-host socket"
    [ -x "$L/rootfs/usr/local/bin/gbos-app-manager" ] && emit PASS app_manager "Linux AppImage/.deb manager installed" || emit WARN app_manager "Linux app manager missing"
    # Gemini: la barra usa la nube con la clave de Linux Toolbox; no depende del
    # servicio firmado Gemini Nano/AICore, que en este puerto no tiene HAL.
    gcfg=$L/home/.config/gbos-gemini/config.json
    if [ -x "$L/rootfs/usr/local/bin/gbos-gemini" ]; then
      if [ -f "$gcfg" ] && grep -q '"api_keys"[[:space:]]*:[[:space:]]*\[[[:space:]]*"' "$gcfg"; then
        emit PASS gemini "cloud key configured (Linux Toolbox)"
      else
        emit WARN gemini "no Gemini key: run gbos-gemini-set-key in Linux Toolbox"
      fi
    else emit WARN gemini "gbos-gemini client missing from the rootfs"; fi
    # The host app installs AppImage/.deb files as its own uid; linux-launch.sh creates and owns this home for it.
    hm=$L/home
    host_uid=$(awk '$1=="os.gbos.linuxhost"{print $2}' /data/system/packages.list 2>/dev/null | head -n 1)
    home_uid=$(ls -ldn "$hm" 2>/dev/null | awk '{print $3}')
    if [ ! -d "$hm" ]; then emit WARN linux_home "no $hm yet: the host app cannot install AppImage/.deb until linux-launch.sh creates it"
    elif [ -z "${host_uid:-}" ]; then emit SKIP linux_home "$hm exists (host app not installed yet)"
    elif [ "$home_uid" = "$host_uid" ] && [ -d "$hm/.cache/gbos-install" ]; then emit PASS linux_home "$hm owned by host uid $host_uid, install dir ready"
    else emit WARN linux_home "$hm owner uid $home_uid != host uid $host_uid (linux-launch.sh fixes this at start)"; fi
    ap=$($PM path os.gbos.linuxhost 2>/dev/null | head -1 | sed 's/^package://')
    if [ -n "$ap" ]; then
      emit PASS host_app "installed: $ap"
      if [ -f "$G/apps/gbos-linuxhost.apk" ] && [ "$DEEP" = "--deep" ]; then
        [ "$(sha "$ap")" = "$(sha "$G/apps/gbos-linuxhost.apk")" ] && emit PASS host_app_sum "installed APK = the set's APK" || emit WARN host_app_sum "installed host APK differs from the set's (updated at next boot)"
      fi
      emit PASS stubs "$($PM list packages os.gbos.linux.app. 2>/dev/null | wc -l) Linux app stub(s) installed"
    else emit FAIL host_app "os.gbos.linuxhost is not installed"; fi
  else emit SKIP linuxd "Linux apps off (LINUX=0)"; fi
  [ -d "$DATA/data" ] && emit PASS persistent "/data present (apps, accounts, container and stubs live there, outside the base set)"
}

DEEP=""; cmd=${1:-check}; [ $# -gt 0 ] && shift
for a in "$@"; do [ "$a" = "--deep" ] && DEEP="--deep"; done
run_check() { check_base; check_overlay; check_persistent; echo "SUMMARY pass=$P warn=$W fail=$F"; [ $F = 0 ]; }

crit_regressions() { # PRE POST -> lines "key was PASS now FAIL" for CRITICAL keys
  for k in $CRITICAL; do
    a=$(sed -n "s/^$k=//p" "$1" | head -1); b=$(sed -n "s/^$k=//p" "$2" | head -1)
    [ "$a" = PASS ] && [ "$b" = FAIL ] && echo "$k: PASS -> FAIL"
  done
}
case "$cmd" in
  check) run_check; exit $? ;;
  snapshot)
    snap=${1:?snapshot NAME}; case "$snap" in *[!A-Za-z0-9_.-]*|.*) echo "bad name" >&2; exit 2;; esac
    mkdir -p "$STORE"; OUTF=$STORE/$snap.txt.part; : > "$OUTF"; run_check; rc=$?; mv -f "$OUTF" "$STORE/$snap.txt"; exit $rc ;;
  compare)
    [ -f "$1" ] && [ -f "$2" ] || { echo "usage: compare PRE.txt POST.txt" >&2; exit 2; }
    worse=$(for k in $(sed -n 's/=.*//p' "$1"); do a=$(sed -n "s/^$k=//p" "$1" | head -1); b=$(sed -n "s/^$k=//p" "$2" | head -1); [ "$a" = PASS ] && [ "$b" != PASS ] && echo "$k: PASS -> ${b:-gone}"; done)
    [ -n "$worse" ] && echo "$worse" || echo "nothing got worse"
    crit=$(crit_regressions "$1" "$2"); [ -n "$crit" ] && { echo "CRITICAL: $crit"; exit 3; }; exit 0 ;;
  boot)
    out=${1:-$G/logs/doctor.txt}; mkdir -p "$STORE" "$(dirname "$out")" 2>/dev/null
    { echo "# gbos-doctor $(date '+%F %T') kernel $(cat $PROC/version 2>/dev/null | cut -d' ' -f3)"
      OUTF=$STORE/current.txt.part; : > "$OUTF"; run_check; echo "rc=$?"; } > "$out" 2>&1
    mv -f $STORE/current.txt.part $STORE/current.txt 2>/dev/null
    if [ -f "$G/update/state" ]; then
      if [ -f "$STORE/last-good.txt" ]; then
        res=$(sh "$0" compare "$STORE/last-good.txt" "$STORE/current.txt"); rc=$?
        { echo "== after the update vs last-good"; echo "$res"; } >> "$out"
        if [ $rc = 3 ] && [ "$(cfgv DOCTOR_AUTOROLLBACK)" != 0 ]; then
          msg="doctor: $(echo "$res" | sed -n 's/^CRITICAL: //p' | head -1)"
          ${BB:+$BB }sh "$SU" rollback-request "$msg" >> "$out" 2>&1 && echo "ROLLBACK REQUESTED: $msg" >> "$out"
          echo "gbos-doctor: $msg: rollback requested" > ${DOCTOR_KMSG:-/dev/kmsg} 2>/dev/null
        fi
      else echo "== no last-good snapshot to compare with (first boot of the doctor)" >> "$out"; fi
    elif ! grep -q '^FAIL' "$out"; then cp "$STORE/current.txt" "$STORE/last-good.txt" 2>/dev/null; echo "== saved as last-good" >> "$out"; fi
    exit 0 ;;
  *) echo "usage: doctor.sh check [--deep] | snapshot NAME | compare A B | boot [OUTFILE]" >&2; exit 2 ;;
esac
