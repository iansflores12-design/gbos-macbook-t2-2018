#!/system/bin/sh
# powerdiag.sh OUT: power and thermal baseline (docs/linux-apps-architecture.md, P0). Run once per boot by the gbos_powerdiag
# service (gbos.rc, at boot_completed), as root. Waits POWERDIAG_DELAY seconds (default 180) so boot work has settled, then
# samples for POWERDIAG_WINDOW seconds (default 60): average power per RAPL domain and from the battery, package C-state
# residency (intel_pmc_core), i915 RC6, interrupts and wakeup sources per minute, top CPU processes, and who controls EPP,
# backlight and the keyboard light. Reads only; changes nothing. Math goes through awk (mksh arithmetic is 32-bit).
OUT=${1:-/postinstall/gbos/logs/power.txt}
CFG=${POWERDIAG_CFG:-/postinstall/gbos/gbos.cfg}
SYS=${POWERDIAG_SYS:-/sys}
DELAY=$(sed -n 's/^POWERDIAG_DELAY=\([0-9][0-9]*\)$/\1/p' "$CFG" 2>/dev/null | tail -1); DELAY=${DELAY:-180}
WIN=$(sed -n 's/^POWERDIAG_WINDOW=\([0-9][0-9]*\)$/\1/p' "$CFG" 2>/dev/null | tail -1); WIN=${WIN:-60}
grep -q '^POWERDIAG=0' "$CFG" 2>/dev/null && exit 0
T=/data/local/tmp/gbos-powerdiag; rm -rf $T; mkdir -p $T

rd() { cat "$1" 2>/dev/null || echo "-"; }
section() { echo; echo "== $*"; }

# ---- snapshot helpers (one file per source, before/after) ----
snap() {   # snap TAG
  for z in $SYS/class/powercap/intel-rapl:*; do
    [ -f $z/energy_uj ] && echo "$(rd $z/name) $(rd $z/energy_uj) $(rd $z/max_energy_range_uj)"
  done > $T/rapl.$1
  cat /proc/interrupts > $T/irq.$1 2>/dev/null
  cat $SYS/kernel/debug/wakeup_sources > $T/wake.$1 2>/dev/null
  cat $SYS/kernel/debug/pmc_core/package_cstate_show > $T/pc.$1 2>/dev/null
  rd $SYS/class/drm/card0/power/rc6_residency_ms > $T/rc6.$1
  for p in /proc/[0-9]*; do
    s=$(cat $p/stat 2>/dev/null) || continue
    echo "${p#/proc/} $(echo "$s" | awk '{print $14+$15}') $(cat $p/comm 2>/dev/null)"
  done > $T/cpu.$1
  b=$SYS/class/power_supply/BAT0
  echo "$(rd $b/power_now) $(rd $b/current_now) $(rd $b/voltage_now) $(rd $b/energy_now) $(rd $b/charge_now)" > $T/bat.$1
  date +%s > $T/t.$1
}

[ -d $SYS/kernel/debug/pmc_core ] || mount -t debugfs debugfs $SYS/kernel/debug 2>/dev/null
sleep "$DELAY"
snap a
sleep "$WIN"
snap b

{
  echo "powerdiag: $(date)  uptime $(cut -d' ' -f1 /proc/uptime) s  window ${WIN} s after ${DELAY} s"
  echo "cmdline: $(cat /proc/cmdline)"
  echo "model: $(rd $SYS/class/dmi/id/product_name)  cpu: $(grep -m1 'model name' /proc/cpuinfo | cut -d: -f2)"

  section "power supply"
  for s in $SYS/class/power_supply/*; do
    echo "${s##*/}: type=$(rd $s/type) online=$(rd $s/online) status=$(rd $s/status) capacity=$(rd $s/capacity) power_now=$(rd $s/power_now) current_now=$(rd $s/current_now) voltage_now=$(rd $s/voltage_now)"
  done
  echo "battery average over the window (W):"
  awk 'NR==FNR{p1=$1;c1=$2;v1=$3;e1=$4;next}{p2=$1;c2=$2;v2=$3;e2=$4}
       END{ if(p1!="-"&&p2!="-") printf "  power_now: %.2f -> %.2f\n",p1/1e6,p2/1e6;
            if(c1!="-"&&v1!="-") printf "  current*voltage: %.2f -> %.2f\n",c1*v1/1e12,c2*v2/1e12 }' $T/bat.a $T/bat.b

  section "RAPL (average W over the window, and limits)"
  awk -v w="$WIN" 'NR==FNR{e[$1]=$2;next}{d=$2-e[$1]; if(d<0)d+=$3; printf "  %-8s %.2f W\n",$1,d/1e6/w}' $T/rapl.a $T/rapl.b
  for z in $SYS/class/powercap/intel-rapl:*; do
    [ -d $z ] || continue
    echo "  ${z##*/} $(rd $z/name) enabled=$(rd $z/enabled)"
    for c in $z/constraint_*_name; do
      [ -f $c ] || continue; i=${c%_name}
      echo "    $(rd $c): limit=$(rd ${i}_power_limit_uw) uW window=$(rd ${i}_time_window_us) us"
    done
  done

  section "cpu (intel_pstate)"
  echo "status=$(rd $SYS/devices/system/cpu/intel_pstate/status) no_turbo=$(rd $SYS/devices/system/cpu/intel_pstate/no_turbo) hwp_dynamic_boost=$(rd $SYS/devices/system/cpu/intel_pstate/hwp_dynamic_boost) min_perf_pct=$(rd $SYS/devices/system/cpu/intel_pstate/min_perf_pct) max_perf_pct=$(rd $SYS/devices/system/cpu/intel_pstate/max_perf_pct)"
  for c in $SYS/devices/system/cpu/cpu[0-9]*/cpufreq; do
    echo "$(rd $c/scaling_governor) $(rd $c/energy_performance_preference) $(rd $c/scaling_min_freq) $(rd $c/scaling_max_freq)"
  done | sort | uniq -c | sed 's/^/  cpus: /'
  echo "  (count governor EPP min_khz max_khz)"

  section "package C-states (intel_pmc_core; delta over the window)"
  if [ -s $T/pc.a ]; then
    awk 'NR==FNR{split($0,a,":"); v[a[1]]=a[2]; next}{split($0,a,":"); printf "  %-10s +%s\n",a[1],a[2]-v[a[1]]}' $T/pc.a $T/pc.b
  else echo "  not available (intel_pmc_core not loaded or debugfs missing)"; fi

  section "gpu"
  echo "i915 rc6_residency_ms: $(cat $T/rc6.a) -> $(cat $T/rc6.b)"
  for p in enable_fbc enable_psr enable_dc enable_rc6; do echo "  i915.$p=$(rd $SYS/module/i915/parameters/$p)"; done
  for d in $SYS/bus/pci/devices/*; do
    case "$(rd $d/class)" in 0x03*) echo "  ${d##*/} $(rd $d/vendor):$(rd $d/device) driver=$(basename $(readlink $d/driver) 2>/dev/null) power_state=$(rd $d/power_state) runtime=$(rd $d/power/runtime_status) control=$(rd $d/power/control)";; esac
  done
  echo "  amdgpu.runpm=$(rd $SYS/module/amdgpu/parameters/runpm)"

  section "pci runtime power"
  echo "  aspm policy: $(rd $SYS/module/pcie_aspm/parameters/policy)"
  for d in $SYS/bus/pci/devices/*; do echo "$(rd $d/power/runtime_status) $(rd $d/power/control)"; done | sort | uniq -c | sed 's/^/  /'
  echo "  active, with control=on (never suspended):"
  for d in $SYS/bus/pci/devices/*; do
    [ "$(rd $d/power/runtime_status)" = active ] && echo "    ${d##*/} $(rd $d/vendor):$(rd $d/device) class=$(rd $d/class) driver=$(basename $(readlink $d/driver) 2>/dev/null) control=$(rd $d/power/control)"
  done
  echo "  nvme_core.default_ps_max_latency_us=$(rd $SYS/module/nvme_core/parameters/default_ps_max_latency_us)"

  section "thermal"
  for z in $SYS/class/thermal/thermal_zone*; do echo "  ${z##*/} $(rd $z/type) $(rd $z/temp) mC policy=$(rd $z/policy)"; done
  for c in $SYS/class/thermal/cooling_device*; do echo "  ${c##*/} $(rd $c/type) cur=$(rd $c/cur_state)/$(rd $c/max_state)"; done

  section "interrupts per minute (top 15)"
  awk -v w="$WIN" 'NR==FNR{if($1~/:$/){s=0;for(i=2;i<=NF;i++){if($i~/^[0-9]+$/)s+=$i;else break}; a[$1]=s};next}
       $1~/:$/{s=0;n="";for(i=2;i<=NF;i++){if($i~/^[0-9]+$/)s+=$i;else{n=n" "$i}}; d=s-a[$1]; if(d>0) printf "%10.0f %s%s\n",d*60/w,$1,n}' \
       $T/irq.a $T/irq.b | sort -rn | head -15

  section "wakeup sources (events per minute, top 15)"
  if [ -s $T/wake.a ]; then
    awk -v w="$WIN" 'NR==FNR{if(NR>1)e[$1]=$2+$4;next} FNR>1{d=$2+$4-e[$1]; if(d>0) printf "%8.1f %s\n",d*60/w,$1}' $T/wake.a $T/wake.b | sort -rn | head -15
  else echo "  not available"; fi

  section "processes by CPU over the window (top 20, % of one CPU)"
  awk -v w="$WIN" -v hz=100 'NR==FNR{c[$1]=$2;next}{if($1 in c){d=$2-c[$1]; if(d>0) printf "%6.2f %s %s\n",d/hz*100/w,$1,$3}}' $T/cpu.a $T/cpu.b | sort -rn | head -20

  section "init services restarting or failing (from the kernel log)"
  dmesg 2>/dev/null | grep -E "init: Service '[^']+' \(pid [0-9]+\) (exited with status [1-9]|received signal|killed)" \
    | sed -n "s/.*Service '\([^']*\)'.*/\1/p" | sort | uniq -c | sort -rn | head -20
  getprop | grep -E '^\[init\.svc\.[^]]+\]: \[restarting\]' | head -20

  section "who writes EPP / power: vendor power HAL files"
  ls -l /vendor/etc/*power* /vendor/etc/powerhint* /vendor/etc/perf* 2>/dev/null
  getprop | grep -iE 'power(hal|_hal)|vendor\.powerhal' | head -20

  section "display brightness"
  for b in $SYS/class/backlight/*; do echo "  ${b##*/} brightness=$(rd $b/brightness) actual=$(rd $b/actual_brightness) max=$(rd $b/max_brightness) type=$(rd $b/type)"; done
  echo "  settings: screen_brightness=$(settings get system screen_brightness) mode=$(settings get system screen_brightness_mode)"
  dumpsys display 2>/dev/null | grep -iE 'mBrightness|BrightnessSetting|backlight' | head -8 | sed 's/^/  /'

  section "keyboard light (LED class and Android input lights)"
  for l in $SYS/class/leds/*; do echo "  ${l##*/} brightness=$(rd $l/brightness) max=$(rd $l/max_brightness) device=$(readlink $l/device 2>/dev/null)"; done
  dumpsys input 2>/dev/null | grep -iE 'light|backlight' | head -10 | sed 's/^/  /'

  section "android power state"
  dumpsys power 2>/dev/null | grep -E 'mWakefulness=|mIsPowered=|mBatteryLevel=|mLowPowerModeEnabled=|Wake Locks: size' | sed 's/^/  /'
  dumpsys power 2>/dev/null | sed -n '/^Wake Locks:/,/^$/p' | head -20 | sed 's/^/  /'
  echo "  deviceidle: $(dumpsys deviceidle 2>/dev/null | grep -m1 'mState=')"
} > "$OUT" 2>&1
rm -rf $T
