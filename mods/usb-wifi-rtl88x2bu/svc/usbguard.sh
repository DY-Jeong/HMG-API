#!/system/bin/sh
# Keeps the RTL88x2BU adapter on the USB port usable as the unit's Wi-Fi.
#
# 1. The stock CarPlay app power-cycles the USB port when a wired session doesn't start
#    (resetUSB), which would drop the adapter and the hotspot. While a known adapter is on the
#    port, the kernel's port power control stays off. Init turns it on during boot, so the
#    actual value is checked every second.
# 2. An RTL8812BU the USB core enumerated before its driver was loaded can stop answering
#    register reads ("usb read 1 fail, status:-110", "Chip id is undefined"; CN7NPE KOR 260902).
#    The stock Wi-Fi HAL loads the driver only when Wi-Fi or the hotspot is turned on, long after
#    the adapter enumerated, so this is the usual case. When bcmdhd is loaded, a known adapter is
#    on the port and wlan0 hasn't appeared for 4 s, the port's power is cut for 2 s so the adapter
#    starts over and binds. Never cycle an empty port. At most three per boot, so a dead adapter can't keep cutting it.
# 3. The driver stays loaded, so the kernel binds the adapter the moment it enumerates. Unbound,
#    its usbfs node is open to the stock USB media and Android Auto stack, which probes it,
#    shows "unsupported media device" and resets it over and over (the port's power flickers
#    and the adapter wedges). The stock Wi-Fi HAL (KitKat libhardware_legacy) loads bcmdhd only
#    when Wi-Fi or the hotspot turns on and unloads it when they turn off; it skips its own load
#    while wlan.driver.status is ok and bcmdhd is in /proc/modules, so this loads it with the
#    HAL's arguments and sets that. After the HAL unloads it, 3 s first: the HAL loading it
#    straight back (Wi-Fi to hotspot) mustn't find a load of ours half done.
# 4. The stock framework's TXOP watch and channel switch (WifiStateMachine handleTxopPoll), which
#    it only runs when the hotspot's country is US. While the hotspot runs on the adapter, the
#    free airtime on its channel (txop, from the driver's hmg_csa: 100 - CLM busy %) is read every
#    second; below wifi.hotspot.txop_threshold (30) wifi.hotspot.txop_count (3) times in a row,
#    the AP moves on by the stock map (1 6 11, 36 157 44 149 at 40 MHz) after a channel switch
#    announcement to its stations, then rests 30 s. First reading 3 s after the hotspot starts.
#    persist.hmgapi.usbwifi.csa=0 turns it off.
S=${USBGUARD_ROOT:-}
EN=$S/sys/module/tcc_dwc_otg/parameters/vbus_control_enable
VBUS=$S/sys/devices/11980000.dwc_otg/vbus
STATE=${HMGAPI_DATA:-/data/local/tmp}/vbus-cycles
KO=$S/system/wifi/bcmdhd.ko
KO_ARGS="iface_name=wlan0 firmware_path=/data/misc/wifi/fw_bcmdhd.bin nvram_path=/data/misc/wifi/bcmdhd.cal clm_path=/system/wifi/89359.clm_blob"
INSMOD=${USBGUARD_INSMOD:-insmod}
SETPROP=${USBGUARD_SETPROP:-setprop}
GETPROP=${USBGUARD_GETPROP:-getprop}
WIFIAP=${USBGUARD_WIFIAP:-wifiap}
MODE_FILE=${USBGUARD_SETTINGS:-/data/hmgapi/settings/usb-wifi-rtl88x2bu.json}
WLAN=$S/sys/class/net/wlan0
MAC_PARAM=$S/sys/module/bcmdhd/parameters/mac_address_read
CSA=$S/proc/net/rtl88x2bu
# <vendor>:<product> the driver binds (rtw_usb_id_tbl, CONFIG_RTL8822B, with tools/patches/0005)
IDS=" 0bda:b82c 0bda:b812 0bda:b81a 0bda:b820 0bda:b82b 0846:9055 0b05:1841 0b05:184c 13b1:0043"
IDS="$IDS 2001:331c 2001:331e 2001:331f 2357:0115 2357:012d 2357:012e 2357:0138 7392:b822 7392:c822"
IDS="$IDS 20f4:808a 13b1:0045 "
loops=${USBGUARD_LOOPS:-0}

log() { echo "$(date) $*"; }

adapter() {
  for d in $S/sys/bus/usb/devices/*; do
    [ -f $d/idVendor ] && [ -f $d/idProduct ] || continue
    read -r v < $d/idVendor; read -r p < $d/idProduct
    case "$IDS" in *" $v:$p "*) echo ${d##*/}; return 0 ;; esac
  done
  return 1
}

vbus_on() {
  read -r l < $VBUS || return 1
  case $l in on|*' - on') return 0 ;; esac
  return 1
}

cycle() {
  read -r boot < $S/proc/sys/kernel/random/boot_id || return 1
  n=0
  if [ -f $STATE ]; then
    read -r line < $STATE
    case $line in "$boot "*) n=${line##* } ;; esac
  fi
  [ "$n" -lt 3 ] || return 1
  echo "$boot $((n + 1))" > $STATE
  log "$1: power-cycling the USB port ($((n + 1))/3)"
  echo 1 > $EN
  echo off > $VBUS
  sleep 2
  t=0
  until echo on > $VBUS && vbus_on; do
    t=$((t + 1))
    [ $t -lt 3 ] || { log "the USB port did not power on again"; return 1; }
    sleep 1
  done
}

loaded() { grep -q '^bcmdhd ' $S/proc/modules; }

# 3 s unloaded first (unl counts the seconds); three failed loads in a row and it stops trying
preload() {
  if loaded; then was_loaded=1; unl=0; return 0; fi
  if [ $was_loaded = 1 ]; then log "driver: bcmdhd unloaded"; was_loaded=0; fi
  [ $fails -lt 3 ] || return 1
  unl=$((unl + 1))
  [ $unl -gt 3 ] || return 1
  unl=0
  if $INSMOD $KO $KO_ARGS && loaded; then
    was_loaded=1
    $SETPROP wlan.driver.status ok
    fails=0
    log "driver: bcmdhd loaded, so the adapter binds as it enumerates"
  else
    fails=$((fails + 1))
    log "driver: loading bcmdhd failed ($fails/3)"
  fi
}

wifiap() { CLASSPATH=/system/framework/hmgapi-hook.jar app_process /system/bin hmgapi.engine.WifiAp "$@"; }

# read_mode joins lines with spaces; strip the remaining JSON whitespace in place.
# Literal CR: the head unit has no printf.
cr=''
trim_ws() {
  while :; do
    case $value in ' '*|'	'*|"$cr"*) value=${value#?} ;; *) return ;; esac
  done
}

# SettingsForm writes a flat object with one choice. Also accept formatted JSON
# and a final line without a newline. No JSON tools on the head unit.
read_mode() {
  cur_mode=projection
  [ -r "$MODE_FILE" ] || return
  json=
  while IFS= read -r line || [ -n "$line" ]; do json="$json $line"; done < "$MODE_FILE"
  case $json in *'"wifi_mode"'*) value=${json#*'"wifi_mode"'} ;; *) return ;; esac
  trim_ws
  case $value in :*) value=${value#:} ;; *) return ;; esac
  trim_ws
  case $value in '"client"'*) cur_mode=client ;; esac
}

# WifiAp may wait 15 s for Android. Do not stall the USB power guard or CSA polling.
ap_attempt() {
  case $action in
    client) "$WIFIAP" stop && "$WIFIAP" client on && { log "mode: client on"; return 0; } ;;
    projection) "$WIFIAP" client off && "$WIFIAP" start 2 && { log "mode: projection AP on"; return 0; } ;;
  esac
  log "mode: $action attempt $1/5 failed"
  return 1
}

ap_poll() {
  if [ -n "$ap_pid" ]; then
    kill -0 "$ap_pid" 2>/dev/null && return
    if wait "$ap_pid"; then
      [ "$ap_edge" != "$edge" ] || tries=0
    elif [ "$ap_edge" = "$edge" ]; then
      ap_wait=3
    fi
    ap_pid=
  fi
  [ $wlan_up = 1 ] && [ $tries -gt 0 ] || return
  if [ $ap_wait -gt 0 ]; then ap_wait=$((ap_wait - 1)); return; fi
  if [ "$("$GETPROP" persist.hmgapi.usbwifi.auto_ap)" = 0 ]; then tries=0; return; fi
  ap_edge=$edge
  ap_attempt $((6 - tries)) &
  ap_pid=$!
  tries=$((tries - 1))
}

wlan_poll() {
  if [ ! -d "$WLAN" ]; then
    if [ $wlan_up = 1 ]; then wlan_up=0; last_mode=; log "wlan0 gone"; tries=0; fi
    return
  fi
  read_mode
  if [ $wlan_up = 1 ]; then
    [ "$cur_mode" != "$last_mode" ] || return
    log "mode: $last_mode -> $cur_mode"
  else
    wlan_up=1
    mac=
    [ ! -r "$MAC_PARAM" ] || read -r mac < "$MAC_PARAM"
    if [ -z "$mac" ] && [ -r "$WLAN/address" ]; then read -r mac < "$WLAN/address"; fi
    log "wlan0 up (mac=${mac:-unknown}, mode=$cur_mode)"
    if [ -n "$mac" ] && [ -z "$("$GETPROP" wifi.info.macaddress)" ]; then
      "$SETPROP" wifi.info.macaddress "$mac" && log "set wifi.info.macaddress=$mac"
    fi
  fi
  action=$cur_mode
  last_mode=$cur_mode
  edge=$((edge + 1))
  tries=5
  ap_wait=0
}

prop() {
  v=$($GETPROP "$1" 2>/dev/null)
  case $v in ''|*[!0-9]*) echo "$2" ;; *) echo "$v" ;; esac
}

# the stock map: "<ch> <bw> <offset>" for hmg_csa (bw 1: 40 MHz, offset 1: secondary channel above)
next_ch() {
  case $1 in
  1) echo "6 0 0" ;; 6) echo "11 0 0" ;; 11) echo "1 0 0" ;;
  36) echo "157 1 1" ;; 44) echo "149 1 1" ;; 149) echo "36 1 1" ;; 157) echo "44 1 1" ;;
  *) return 1 ;;
  esac
}

csa_poll() {
  ap=
  for f in $CSA/*/hmg_csa; do
    [ -f "$f" ] && read -r l < "$f" || continue
    case " $l " in *" ap=1 "*) ap=$f; break ;; esac
  done
  if [ -z "$ap" ]; then csa_wait=3; low=0; csa_cfg=; return 0; fi
  if [ -z "$csa_cfg" ]; then
    csa_cfg=on
    [ "$($GETPROP persist.hmgapi.usbwifi.csa 2>/dev/null)" != 0 ] || csa_cfg=off
    thr=$(prop wifi.hotspot.txop_threshold 30)
    cnt=$(prop wifi.hotspot.txop_count 3)
  fi
  [ $csa_cfg = on ] || return 0
  if [ $csa_wait -gt 0 ]; then csa_wait=$((csa_wait - 1)); return 0; fi
  ch= txop=
  for kv in $l; do
    case $kv in ch=*) ch=${kv#ch=} ;; txop=*) txop=${kv#txop=} ;; esac
  done
  case $txop in ''|*[!0-9]*) return 0 ;; esac
  if [ $txop -ge $thr ]; then low=0; return 0; fi
  low=$((low + 1))
  log "channel watch: txop $txop on ch $ch ($low/$cnt)"
  [ $low -ge $cnt ] || return 0
  low=0
  csa_wait=30
  if ! n=$(next_ch $ch); then
    log "channel watch: ch $ch is busy but not in the switch map"
  elif echo "$n" > $ap; then
    log "channel watch: ch $ch is busy, moved the hotspot to ch ${n%% *}"
  else
    log "channel watch: moving the hotspot from ch $ch to ${n%% *} failed"
  fi
}

stuck=0
cool=0
unl=0
fails=0
was_loaded=0
wlan_up=0
ap_pid=
edge=0
tries=0
csa_wait=3
low=0
csa_cfg=
i=0
while true; do
  preload
  csa_poll
  wlan_poll
  ap_poll
  d=$(adapter)
  if [ -n "$d" ]; then want=0; else want=1; fi
  read -r cur < $EN
  if [ "$cur" != "$want" ]; then
    echo $want > $EN
    log "adapter guard: vbus_control_enable=$want${d:+ ($d)}"
  fi
  if [ $cool -gt 0 ]; then
    cool=$((cool - 1))   # after a power cycle, time for the adapter to enumerate and bind
  elif [ -n "$d" ] && loaded && [ ! -d $S/sys/class/net/wlan0 ]; then
    stuck=$((stuck + 1))
    if [ $stuck -gt 4 ]; then
      cycle "adapter $d on the port, bcmdhd loaded, no wlan0"
      stuck=0
      cool=10
    fi
  else
    stuck=0
  fi
  i=$((i + 1))
  [ "$loops" = 0 ] || [ $i -lt $loops ] || break
  sleep 1
done
# Finite host-test loop: collect the last attempt before returning.
[ -z "$ap_pid" ] || wait "$ap_pid" || :
