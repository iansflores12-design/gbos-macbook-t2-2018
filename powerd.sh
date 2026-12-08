#!/system/bin/sh
# powerd.sh: power and thermal governor (docs/linux-apps-architecture.md P1/P2). Service gbos_powerd, CPU_POWER=adaptive (the default
# on Apple Macs). After boot it is the single writer of: EPP, intel_pstate max_perf_pct / no_turbo, RAPL PL1 and PL2, the i915
# maximum clock, and runtime PM of idle PCI / USB devices. Two modes (POWER_MODE in gbos.cfg, or `sh powerctl.sh steady|hybrid` at run time):
#   steady  conservative and flat, for long compiles and continuous work: no short-term boost (PL2 = PL1), a clock ceiling below
#           turbo, EPP balance_power. Predictable temperature and fan, small differences between plugged in and battery.
#   hybrid  (default) runs a low-noise base and boosts only on sustained CPU or measurable iGPU busy demand. A mere raised GPU
#           clock is not demand: on the Mac it stayed boosted at idle desktop load. HYBRID_HOLD avoids rapid fan oscillation.
# Sources: ac / battery / low (battery under POWERD_LOW %, default 20: turbo off, lower ceilings). Thermal: package temperature above
# POWERD_HOT C (default 75) on two checks in a row lowers active PL1 by 5 W; below POWERD_COOL (default 62) it climbs back.
#
# RULE: this script never reads-to-change or writes screen brightness, keyboard backlight, panel power or any LED. The user keeps
# direct control of both at all times. tools/test_powerd.sh fails if the source contains a write to those paths, and checks that
# a fake /sys keeps its backlight and LED values untouched. At start it also tells Android not to dim the screen for Battery Saver
# (battery_saver_constants adjust_brightness_disabled=true) and leaves the brightness mode as the user set it (read, never written).
# Every change is one line in OUT (logs/boot-N/powerd.txt). POWERD_SYS (tests) replaces /sys, POWERD_POLLS=N stops after N polls.
OUT=${1:-/postinstall/gbos/logs/powerd.txt}
CFG=${POWERD_CFG:-/postinstall/gbos/gbos.cfg}
SYS=${POWERD_SYS:-/sys}
MODE_FILE=${POWERD_MODE_FILE:-/data/local/tmp/gbos-power-mode}
STAT=${POWERD_STAT:-/proc/stat}
cfg() { v=$(sed -n "s/^$1=\([0-9][0-9]*\)$/\1/p" "$CFG" 2>/dev/null | tail -1); echo "${v:-$2}"; }
cfgs() { v=$(sed -n "s/^$1=\([a-z]*\)$/\1/p" "$CFG" 2>/dev/null | tail -1); echo "${v:-$2}"; }
POLL=$(cfg POWERD_POLL 2); LOW=$(cfg POWERD_LOW 20); HOT=$(cfg POWERD_HOT 75); COOL=$(cfg POWERD_COOL 62)
# Sustained CPU/GPU thresholds plus a long hold keep the i7-8750H responsive without treating
# ordinary iGPU clock changes as demand; the previous frequency trigger held boost at desktop idle.
UP=$(cfg HYBRID_UP 45); GUP=$(cfg HYBRID_GPU_UP 55); HOLD=$(cfg HYBRID_HOLD 15); SLOWEVERY=$(cfg POWERD_SLOW_EVERY 5)
log() { echo "$(date +%H:%M:%S) $*" >> "$OUT"; }
wr() { [ -w "$1" ] || [ -n "$POWERD_SYS" -a -f "$1" ] || return 1; [ "$(cat "$1" 2>/dev/null)" = "$2" ] && return 0; echo "$2" > "$1" 2>/dev/null; }

PROCD=${POWERD_PROC:-/proc}
RAPL=$SYS/class/powercap/intel-rapl:0; GT=$SYS/class/drm/card0; PS=$SYS/devices/system/cpu/intel_pstate
GPU_FW=$(cat $GT/gt_RP0_freq_mhz 2>/dev/null); GPU_BASE=$(cat $GT/gt_RP1_freq_mhz 2>/dev/null)
# the firmware's PL1/PL2 survive a restart of this service within one boot (it must not mistake its own limits for the firmware's)
STATE=${POWERD_STATE:-/data/local/tmp/gbos-powerd.state}; BOOT=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)
if [ -f $STATE ] && [ "$(sed -n 's/^BOOT=//p' $STATE)" = "$BOOT" ]; then
  PL1_FW=$(sed -n 's/^PL1_FW=//p' $STATE); PL2_FW=$(sed -n 's/^PL2_FW=//p' $STATE)
else
  PL1_FW=$(cat $RAPL/constraint_0_power_limit_uw 2>/dev/null); PL2_FW=$(cat $RAPL/constraint_1_power_limit_uw 2>/dev/null)
  printf 'BOOT=%s\nPL1_FW=%s\nPL2_FW=%s\n' "$BOOT" "$PL1_FW" "$PL2_FW" > $STATE 2>/dev/null
fi
W1=$(( ${PL1_FW:-45000000} / 1000000 )); W2=$(( ${PL2_FW:-${PL1_FW:-45000000}} / 1000000 ))

mode() {   # current mode: the run-time file wins over gbos.cfg
  m=$(cat "$MODE_FILE" 2>/dev/null); case "$m" in steady|hybrid) echo $m; return;; esac
  m=$(cfgs POWER_MODE hybrid); case "$m" in steady|hybrid) echo $m;; *) echo hybrid;; esac
}
on_ac() {
  for p in $SYS/class/power_supply/*; do [ "$(cat $p/type 2>/dev/null)" = Mains ] && [ "$(cat $p/online 2>/dev/null)" = 1 ] && return 0; done
  for p in $SYS/class/power_supply/*; do [ "$(cat $p/type 2>/dev/null)" = Mains ] && return 1; done
  for p in $SYS/class/power_supply/*; do [ "$(cat $p/type 2>/dev/null)" = Battery ] && [ "$(cat $p/status 2>/dev/null)" = Discharging ] && return 1; done
  return 0
}
capacity() { for p in $SYS/class/power_supply/*; do [ "$(cat $p/type 2>/dev/null)" = Battery ] && { cat $p/capacity 2>/dev/null; return; }; done; echo 100; }
pkg_temp() {
  t=""; for z in $SYS/class/thermal/thermal_zone*; do [ "$(cat $z/type 2>/dev/null)" = x86_pkg_temp ] && t=$(cat $z/temp 2>/dev/null); done
  [ -n "$t" ] || t=$(cat $SYS/class/thermal/thermal_zone*/temp 2>/dev/null | sort -n | tail -1)
  echo $(( ${t:-0} / 1000 ))
}
cpu_busy() {   # % busy since the last call, from /proc/stat
  [ -n "$POWERD_BUSY" ] && { cat "$POWERD_BUSY"; return; }   # tests
  set -- $(head -1 $STAT); shift; tot=0; for v in "$@"; do tot=$((tot + v)); done
  idle=$(( $4 + ${5:-0} )); dt=$((tot - PT)); di=$((idle - PI)); PT=$tot; PI=$idle
  [ $dt -gt 0 ] && echo $(( (dt - di) * 100 / dt )) || echo 0
}
gpu_busy() {
  for f in "$SYS/class/drm/card0/gt/gt0/gt_busy_percent" "$SYS/class/drm/card0/gt_busy_percent"; do
    [ -r "$f" ] || continue
    v=$(cat "$f" 2>/dev/null)
    case "$v" in ''|*[!0-9]*) continue;; esac
    echo "$v"; return 0
  done
  echo 0
}

epp() { for c in $SYS/devices/system/cpu/cpu[0-9]*/cpufreq; do wr $c/energy_performance_preference $1; done; }
pci_pm() {   # auto|on for every PCI device except the T2 (106b:1801/1802): its sleep breaks the keyboard and the SSD
  for d in $SYS/bus/pci/devices/*; do
    case "$(cat $d/vendor 2>/dev/null):$(cat $d/device 2>/dev/null)" in 0x106b:0x1801|0x106b:0x1802) continue;; esac
    wr $d/power/control $1
  done
}
usb_pm() {   # not storage (08: this system may run from a stick), HID (03), or USB hubs (09)
  for d in $SYS/bus/usb/devices/*; do
    [ -f $d/power/control ] || continue
    skip=0; for i in $d/*:*/bInterfaceClass; do case "$(cat $i 2>/dev/null)" in 08|03|09) skip=1;; esac; done
    [ $skip = 1 ] || wr $d/power/control $1
  done
}
min() { [ $1 -lt $2 ] && echo $1 || echo $2; }

# profile MODE SOURCE BOOST -> E PCT TB P1 P2 G (watts, MHz; PL1/PL2 never above the firmware's)
profile() {
  m=$1; s=$2; b=$3
  case "$m:$s" in
    steady:ac)      E=balance_power PCT=65 TB=1 P1=$(min 15 $W1) P2=$(min 18 $W2) G=700 ;;
    steady:battery) E=power PCT=45 TB=1 P1=$(min 9 $W1) P2=$(min 11 $W2) G=500 ;;
    hybrid:ac)      if [ "$b" = 1 ]; then E=balance_performance PCT=90 TB=0 P1=$(min 45 $W1) P2=$(min 65 $W2) G=1000
                    else E=balance_power PCT=65 TB=1 P1=$(min 14 $W1) P2=$(min 18 $W2) G=650; fi ;;
    hybrid:battery) if [ "$b" = 1 ]; then E=balance_performance PCT=75 TB=0 P1=$(min 18 $W1) P2=$(min 25 $W2) G=800
                    else E=power PCT=50 TB=1 P1=$(min 10 $W1) P2=$(min 12 $W2) G=550; fi ;;
    *:low)          E=power PCT=35 TB=1 P1=8 P2=10 G=450 ;;
  esac
  [ -n "$GPU_FW" ] && [ "$G" -gt "$GPU_FW" ] 2>/dev/null && G=$GPU_FW
}
apply() {   # apply MODE SOURCE BOOST
  profile $1 $2 $3
  epp $E; wr $PS/no_turbo $TB; wr $PS/max_perf_pct $PCT
  [ -n "$G" ] && wr $GT/gt_max_freq_mhz $G
  tgt1=$P1; tgt2=$P2
  # Keep idle PCI devices (e.g. unused AMD dGPU) in runtime PM auto even on AC; T2 stays excluded in pci_pm().
  pci_pm auto
  if [ "$2" = ac ]; then usb_pm on; else usb_pm auto; fi
}
set_pl() {   # active limits = targets minus the thermal offset (floor 8 W)
  a=$((tgt1 - off)); [ $a -lt 8 ] && a=8; b=$((tgt2 - off)); [ $b -lt $a ] && b=$a
  [ -f $RAPL/constraint_0_power_limit_uw ] && wr $RAPL/constraint_0_power_limit_uw $((a * 1000000))
  [ -f $RAPL/constraint_1_power_limit_uw ] && wr $RAPL/constraint_1_power_limit_uw $((b * 1000000))
  cur1=$a; cur2=$b
}

# Memory (16 GB Macs): compressed swap in RAM so background Linux apps and Android apps can be pushed out instead of killed. Only when no
# zram swap is active already (Android's own fstab may have set one up); ZRAM=0 in gbos.cfg turns it off, ZRAM_PERCENT (default 50) sizes it.
zram_setup() {
  [ "$(cfg ZRAM 1)" = 0 ] && return
  if grep -q zram $PROCD/swaps 2>/dev/null; then log "zram: swap already active ($(grep zram $PROCD/swaps | awk '{print $1, int($3/1024) " MB"}' | head -1))"
  elif [ -d $SYS/block/zram0 ]; then
    bytes=$(awk -v p="$(cfg ZRAM_PERCENT 50)" '/^MemTotal:/ {printf "%.0f", $2 * 1024 * p / 100}' $PROCD/meminfo)
    for a in zstd lz4; do echo $a > $SYS/block/zram0/comp_algorithm 2>/dev/null && break; done
    zd=${POWERD_ZDEV:-/dev/block/zram0}
    if echo $bytes > $SYS/block/zram0/disksize 2>/dev/null && ${POWERD_MKSWAP:-mkswap} $zd >/dev/null 2>&1 && ${POWERD_SWAPON:-swapon} -p 100 $zd >/dev/null 2>&1; then
      log "zram: $(awk -v b=$bytes 'BEGIN{printf "%d", b / 1048576}') MB swap on $zd ($(cat $SYS/block/zram0/comp_algorithm 2>/dev/null | sed 's/.*\[\(.*\)\].*/\1/'))"
    else log "zram: setup failed (disksize $bytes): the kernel may lack CONFIG_ZRAM or mkswap/swapon"; fi
  else log "zram: no /sys/block/zram0 (kernel without CONFIG_ZRAM)"; return; fi
  # the swap is in RAM: swap early, no read-ahead clustering; Android's lmkd still decides what to kill
  echo ${ZRAM_SWAPPINESS:-100} > $PROCD/sys/vm/swappiness 2>/dev/null; echo 0 > $PROCD/sys/vm/page-cluster 2>/dev/null; return 0
}
zram_setup

mkdir -p "$(dirname "$OUT")" 2>/dev/null
# Android side of the rule: Battery Saver must not dim the screen; the brightness mode stays as the user set it (read, never written)
SET=${POWERD_SETTINGS:-settings}
if command -v $SET >/dev/null 2>&1; then
  cur=$($SET get global battery_saver_constants 2>/dev/null)
  case "$cur" in *adjust_brightness_disabled=true*) ;; null|"") $SET put global battery_saver_constants adjust_brightness_disabled=true 2>/dev/null;;
    *) $SET put global battery_saver_constants "${cur},adjust_brightness_disabled=true" 2>/dev/null;; esac
  log "brightness rule: battery saver dimming off (battery_saver_constants=$($SET get global battery_saver_constants 2>/dev/null)), brightness mode untouched ($($SET get system screen_brightness_mode 2>/dev/null))"
fi
log "powerd start: poll ${POLL}s low ${LOW}% hot ${HOT}C cool ${COOL}C CPU-up ${UP}% GPU-up ${GUP}% hold ${HOLD}; firmware PL1 ${W1} W PL2 ${W2} W, GPU ${GPU_BASE:-?}-${GPU_FW:-?} MHz; mode $(mode)"

# P2 service trimming: TRIM_PACKAGES="pkg pkg ..." in gbos.cfg. Disabled for user 0 once; a package taken off the list is enabled again.
TRIM=$(sed -n 's/^TRIM_PACKAGES="\([^"]*\)"$/\1/p' "$CFG" 2>/dev/null | tail -1)
ST=${POWERD_TRIM_STATE:-/data/gbos-trimmed}; PM=${POWERD_PM:-pm}
for p in $(cat $ST 2>/dev/null); do case " $TRIM " in *" $p "*) ;; *) $PM enable --user 0 $p >/dev/null 2>&1 && log "trim: $p enabled again";; esac; done
: > $ST.new
for p in $TRIM; do
  grep -qx "$p" $ST 2>/dev/null || { $PM disable-user --user 0 $p >/dev/null 2>&1 && log "trim: $p disabled" || log "trim: $p not disabled (missing?)"; }
  echo $p >> $ST.new
done
mv $ST.new $ST 2>/dev/null

PT=0; PI=0; cpu_busy >/dev/null
cur_mode=""; src=""; boost=0; quiet=0; off=0; hotn=0; n=0; tick=0; tgt1=0; tgt2=0; cur1=0; cur2=0
while :; do
  m=$(mode); cap=$(capacity)
  if on_ac; then s=ac; elif [ "${cap:-100}" -lt "$LOW" ]; then s=low; else s=battery; fi
  busy=$(cpu_busy)
  want=0   # demand (hybrid only): sustained CPU use or actual iGPU busy percent, not its idle frequency
  gbusy=$(gpu_busy)
  if [ "$m" = hybrid ]; then if [ "$busy" -ge "$UP" ] || [ "$gbusy" -ge "$GUP" ]; then want=1; fi; fi
  if [ $want = 1 ]; then quiet=0; nb=1; else quiet=$((quiet + 1)); if [ $quiet -ge $HOLD ]; then nb=0; else nb=$boost; fi; fi
  [ "$m" = steady ] && nb=0
  if [ "$m" != "$cur_mode" ] || [ "$s" != "$src" ] || [ "$nb" != "$boost" ]; then
    boost=$nb; apply $m $s $boost; cur_mode=$m; src=$s; set_pl
    log "mode $m, source $s (battery ${cap}%), boost $boost, busy ${busy}% GPU-busy ${gbusy}%: EPP $E ceiling ${PCT}% turbo-off $TB PL1 ${cur1} W PL2 ${cur2} W GPU max ${G:-?} MHz"
  fi
  tick=$((tick + 1))   # thermal: every POWERD_SLOW_EVERY polls
  if [ $((tick % SLOWEVERY)) = 0 ]; then
    t=$(pkg_temp)
    if [ "$t" -ge "$HOT" ]; then hotn=$((hotn + 1)); else hotn=0; fi
    if [ $hotn -ge 2 ] && [ $((tgt1 - off)) -gt 10 ]; then off=$((off + 5)); set_pl; hotn=0; log "hot ${t}C: PL1 ${cur1} W PL2 ${cur2} W"
    elif [ "$t" -le "$COOL" ] && [ $off -gt 0 ]; then off=$((off - 5)); [ $off -lt 0 ] && off=0; set_pl; log "cool ${t}C: PL1 ${cur1} W PL2 ${cur2} W"; fi
  fi
  n=$((n + 1)); [ -n "$POWERD_POLLS" ] && [ $n -ge "$POWERD_POLLS" ] && break
  ${POWERD_SLEEP:-sleep} "$POLL"
done
