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
#    starts over and binds. At most three times per boot, so a dead adapter can't keep cutting it.
S=${USBGUARD_ROOT:-}
EN=$S/sys/module/tcc_dwc_otg/parameters/vbus_control_enable
VBUS=$S/sys/devices/11980000.dwc_otg/vbus
STATE=${HMGAPI_DATA:-/data/local/tmp}/vbus-cycles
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
  log "adapter $1 on the port, bcmdhd loaded, no wlan0: power-cycling the USB port ($((n + 1))/3)"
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

stuck=0
cool=0
i=0
while true; do
  d=$(adapter)
  if [ -n "$d" ]; then want=0; else want=1; fi
  read -r cur < $EN
  if [ "$cur" != "$want" ]; then
    echo $want > $EN
    log "adapter guard: vbus_control_enable=$want${d:+ ($d)}"
  fi
  if [ $cool -gt 0 ]; then
    cool=$((cool - 1))   # after a power cycle, time for the adapter to enumerate and bind
  elif [ -n "$d" ] && grep -q '^bcmdhd ' $S/proc/modules && [ ! -d $S/sys/class/net/wlan0 ]; then
    stuck=$((stuck + 1))
    if [ $stuck -ge 4 ]; then
      cycle $d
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
