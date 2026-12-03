#!/bin/sh
# Off-car test with the mod SDK: the driver goes in over the expected stock file only, the
# hotspot and the service are planned, removing the mod gives the stock bytes back, and the
# USB guard (svc/usbguard.sh) on a fake sysfs keeps port power control off and power-cycles a
# wedged adapter at most three times per boot.
#   HMGAPI_SDK=<sdk> [HMGAPI_MOD_BUILD=<built mod>] sh usb-wifi-rtl88x2bu/test.sh
# With HMGAPI_CAR (tools/cars.py test) the driver also goes in over that car's stock bcmdhd.ko.
set -e
M=$(cd "$(dirname "$0")" && pwd)
B=${HMGAPI_MOD_BUILD:?set HMGAPI_MOD_BUILD to the build-mod output}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
R=$T/root
. "${HMGAPI_SDK:?set HMGAPI_SDK to the unpacked mod SDK}/test/lib.sh"
export HMGAPI_PRODUCT=CN7NPE.KOR.0000.V039.001.260902 HMGAPI_ONEBIN=cn7npe_kr
sum() { md5sum < "$1" | cut -c1-32; }

fresh() {
	rm -rf $R; mkdir -p $R/system/wifi $R/system/onebin/cn7npe_kr $R/data/hmgapi/settings
	printf 'ro.board.platform=tcc803x\n' > $R/props.txt
	# as on the car: the unit deletes the hotspot feature at boot
	printf -- '-/system/etc/permissions/com.hkmc.software.wifihotspot.xml\n' > $R/system/onebin/cn7npe_kr/featurexml.cfg
	install_mod "$M"
	cp "$B/hooks.jar" "$R/data/hmgapi/mods/${M##*/}/hooks.jar"
}
HOTSPOT=$R/system/etc/permissions/com.hkmc.software.wifihotspot.xml

check "built dex contains hook entry" yes "$(unzip -p "$B/hooks.jar" classes.dex | grep -q 'Lhmgapi/mod/usbwifi/UsbWifiHook;' && echo yes)"
cmp "$M/settings.json" "$B/settings.json"
if [ -n "${HMGAPI_MOD_PACKAGE:-}" ]; then
	unzip -p "$HMGAPI_MOD_PACKAGE" settings.json | cmp "$M/settings.json" -
fi
ids=$(grep -oE '[0-9a-f]{4}:[0-9a-f]{4}' "$M/svc/usbguard.sh" | tr -d ':' | sort)
hookids=$(grep -oE 'case 0x[0-9a-f]{8}' "$M/src/hmgapi/mod/usbwifi/UsbWifiHook.java" | cut -c8- | sort)
check "hook matches exactly the driver's 20 IDs" "$ids" "$hookids"
sh "$HMGAPI_SDK/bin/check-scripts.sh" "$M"

fresh
echo "not the expected stock driver" > $R/system/wifi/bcmdhd.ko
ORIG=$(sum $R/system/wifi/bcmdhd.ko)
eng apply; has "unknown stock driver refused" "$ORIG" "$out"
check "... and left alone" "$ORIG" "$(sum $R/system/wifi/bcmdhd.ko)"
printf '{"overrides":{"accept_baseline":[{"path":"/system/wifi/bcmdhd.ko","md5":"%s"}]}}\n' "$ORIG" \
	> $R/data/hmgapi/settings/hmgapi.json
eng plan; has "service planned" "usb-wifi-rtl88x2bu/usbguard as root, at boot" "$out"
eng apply; check "apply" 0 $rc
check "driver in place" "$(sum "$M/files/bcmdhd-rtl88x2bu.ko")" "$(sum $R/system/wifi/bcmdhd.ko)"
check "hotspot feature on" yes "$([ -f $HOTSPOT ] && echo yes)"
CLIENT=$R/system/etc/permissions/android.hardware.wifi.xml
check "client feature on" yes "$([ -f $CLIENT ] && echo yes)"
eng restore; check "restore" 0 $rc
check "stock bytes back" "$ORIG" "$(sum $R/system/wifi/bcmdhd.ko)"
check "hotspot feature off again" no "$([ -f $HOTSPOT ] && echo yes || echo no)"

check "client feature restored" no "$([ -f $CLIENT ] && echo yes || echo no)"

if S=$(car_tree) && [ -f "$S/wifi/bcmdhd.ko" ]; then
	fresh
	cp "$S/wifi/bcmdhd.ko" $R/system/wifi/bcmdhd.ko
	[ ! -f "$S/onebin/cn7npe_kr/featurexml.cfg" ] || cp "$S/onebin/cn7npe_kr/featurexml.cfg" $R/system/onebin/cn7npe_kr/
	mkdir -p $R/system/etc/permissions
	for f in build.prop etc/permissions/android.hardware.wifi.xml etc/permissions/com.hkmc.software.wifihotspot.xml; do
		[ ! -f "$S/$f" ] || cp "$S/$f" "$R/system/$f"
	done
	BEFORE=$(tree)
	STOCK=$(sum $R/system/wifi/bcmdhd.ko)
	eng apply; check "apply over the car tree's stock driver" 0 $rc
	check "... driver in place" "$(sum "$M/files/bcmdhd-rtl88x2bu.ko")" "$(sum $R/system/wifi/bcmdhd.ko)"
	eng restore; check "... stock system files restored" "$BEFORE" "$(tree)"
	check "... stock driver back" "$STOCK" "$(sum $R/system/wifi/bcmdhd.ko)"
else
	echo "no stock tree with wifi/bcmdhd.ko (car test skipped)"
fi

# The guard on a fake sysfs: U is its root, the adapter (ipTIME A3000mini) sits at 1-1.
U=$T/unit
# Accelerate the one-second polling clock; allow the asynchronous WifiAp stub to finish.
mkdir -p $T/clock $T/bin
printf '#!/bin/sh\nexec /bin/sleep 0.05\n' > $T/clock/sleep
chmod +x $T/clock/sleep
PATH=$T/clock:$PATH
# fake insmod: records its arguments, and bcmdhd shows up in /proc/modules unless INSMOD_FAIL
cat > $T/bin/insmod << 'END'
#!/bin/sh
echo "$*" >> "$T/insmod.log"
[ -z "$INSMOD_FAIL" ] || exit 1
echo "bcmdhd 2711324 0 - Live 0xbf000000" > "$U/proc/modules"
END
printf '#!/bin/sh\necho "$*" >> "$T/setprop.log"\n' > $T/bin/setprop
printf '#!/bin/sh\nsed -n "s/^$1=//p" "$T/props" 2>/dev/null\n' > $T/bin/getprop
chmod +x $T/bin/insmod $T/bin/setprop $T/bin/getprop
printf '#!/bin/sh\necho "$*" >> "$T/wifiap.log"\n[ "$(wc -l < "$T/wifiap.log")" -gt "${AP_FAILURES:-0}" ]\n' > $T/bin/wifiap
chmod +x $T/bin/wifiap
export USBGUARD_SETTINGS=$T/settings.json
export USBGUARD_WIFIAP=$T/bin/wifiap
export T U
guard() {
	USBGUARD_ROOT=$U USBGUARD_LOOPS=$1 HMGAPI_DATA=$T/data USBGUARD_INSMOD=$T/bin/insmod \
		USBGUARD_SETPROP=$T/bin/setprop USBGUARD_GETPROP=$T/bin/getprop sh "$M/svc/usbguard.sh" > $T/guard.log 2>&1
}
mkdir -p $U/sys/module/tcc_dwc_otg/parameters $U/sys/devices/11980000.dwc_otg $U/sys/bus/usb/devices/1-1 \
	$U/sys/class/net $U/proc/sys/kernel/random $T/data
echo 0bda > $U/sys/bus/usb/devices/1-1/idVendor
echo b812 > $U/sys/bus/usb/devices/1-1/idProduct
echo 1 > $U/sys/module/tcc_dwc_otg/parameters/vbus_control_enable
echo on > $U/sys/devices/11980000.dwc_otg/vbus
echo boot-a > $U/proc/sys/kernel/random/boot_id
: > $U/proc/modules

guard 1
check "adapter on the port: port power control off" 0 "$(cat $U/sys/module/tcc_dwc_otg/parameters/vbus_control_enable)"
check "... driver not loaded: no power cycle" no "$([ -f $T/data/vbus-cycles ] && echo yes || echo no)"

echo "bcmdhd 2711324 0 - Live 0xbf000000" > $U/proc/modules
mkdir $U/sys/class/net/wlan0
echo 00:11:22:33:44:55 > $U/sys/class/net/wlan0/address
P=$U/sys/module/bcmdhd/parameters
mkdir -p $P
echo aa:bb:cc:dd:ee:ff > $P/mac_address_read
AP_FAILURES=1 guard 9
check "wlan0 up: no power cycle" no "$([ -f $T/data/vbus-cycles ] && echo yes || echo no)"
check "MAC set once from driver" 'wifi.info.macaddress aa:bb:cc:dd:ee:ff' "$(cat $T/setprop.log)"
has "property update logged" "set wifi.info.macaddress=aa:bb:cc:dd:ee:ff" "$(cat $T/guard.log)"
check "one wlan0 up edge" 1 "$(grep -c 'wlan0 up (mac=aa:bb:cc:dd:ee:ff, mode=projection)' $T/guard.log)"
check "AP retry then stop after success" 'client off
client off
start 2' "$(cat $T/wifiap.log)"
# Start in client mode, then change the choice twice in one guard process.
rm -f $T/wifiap.log
printf '{\n "wifi_mode" \t\r\n :\n\t "client"\n}' > "$USBGUARD_SETTINGS"
guard 3
check "client on appearance" 'stop
client on' "$(cat $T/wifiap.log)"
rm -f $T/wifiap.log
printf '{"wifi_mode":"projection"}' > "$USBGUARD_SETTINGS"
cat > $T/bin/sleep <<'END'
#!/bin/sh
case "$(tail -1 "$T/wifiap.log" 2>/dev/null)" in
'start 2') [ -f "$T/switched" ] || { touch "$T/switched"; printf '{"wifi_mode":"client"}' > "$USBGUARD_SETTINGS"; } ;;
'client on') printf '{"wifi_mode":"projection"}' > "$USBGUARD_SETTINGS" ;;
esac
exec /bin/sleep 0.05
END
chmod +x $T/bin/sleep
PATH=$T/bin:$PATH guard 10
check "live role changes, one ordered pair each" 'client off
start 2
stop
client on
client off
start 2' "$(cat $T/wifiap.log)"
has "client selection logged" "mode: projection -> client" "$(cat $T/guard.log)"
has "projection selection logged" "mode: client -> projection" "$(cat $T/guard.log)"
has "client switch logged" 'mode: client on' "$(cat $T/guard.log)"
has "projection switch logged" 'mode: projection AP on' "$(cat $T/guard.log)"
rm -f "$USBGUARD_SETTINGS" $T/bin/sleep
: > $P/mac_address_read
echo persist.hmgapi.usbwifi.auto_ap=0 > $T/props
rm -f $T/setprop.log $T/wifiap.log
guard 2
check "MAC falls back to interface" 'wifi.info.macaddress 00:11:22:33:44:55' "$(cat $T/setprop.log)"
check "AP opt-out" no "$([ -f $T/wifiap.log ] && echo yes || echo no)"
echo wifi.info.macaddress=aa:bb:cc:dd:ee:ff > $T/props
: > $T/setprop.log
AP_FAILURES=99 guard 22
check "AP retries capped" 5 "$(wc -l < $T/wifiap.log)"
check "existing MAC untouched" '' "$(cat $T/setprop.log)"
rm -f $T/props
rm -r $U/sys/class/net/wlan0
guard 6
check "wedged adapter: one power cycle" "boot-a 1" "$(cat $T/data/vbus-cycles)"
has "... logged" "power-cycling the USB port (1/3)" "$(cat $T/guard.log)"
check "... port powered again" on "$(cat $U/sys/devices/11980000.dwc_otg/vbus)"
check "... power control back off" 0 "$(cat $U/sys/module/tcc_dwc_otg/parameters/vbus_control_enable)"

echo "boot-a 3" > $T/data/vbus-cycles
guard 5
check "three per boot at most" "boot-a 3" "$(cat $T/data/vbus-cycles)"
echo boot-b > $U/proc/sys/kernel/random/boot_id
guard 5
check "counted again on the next boot" "boot-b 1" "$(cat $T/data/vbus-cycles)"

rm -r $U/sys/bus/usb/devices/1-1
guard 1
check "adapter gone: port power control back on" 1 "$(cat $U/sys/module/tcc_dwc_otg/parameters/vbus_control_enable)"

# the driver stays loaded (the stock HAL loads it only for Wi-Fi or the hotspot): after 3 s unloaded
: > $U/proc/modules
rm -f $T/insmod.log $T/setprop.log
guard 3
check "unloaded 3 s: not loaded yet" no "$([ -f $T/insmod.log ] && echo yes || echo no)"
guard 4
check "... then loaded with the HAL's arguments" "/system/wifi/bcmdhd.ko iface_name=wlan0 firmware_path=/data/misc/wifi/fw_bcmdhd.bin nvram_path=/data/misc/wifi/bcmdhd.cal clm_path=/system/wifi/89359.clm_blob" \
	"$(sed "s#^$U##" $T/insmod.log)"
check "... and the HAL told" "wlan.driver.status ok" "$(cat $T/setprop.log)"
has "... logged" "bcmdhd loaded" "$(cat $T/guard.log)"
guard 6
check "loaded: not loaded again" 1 "$(wc -l < $T/insmod.log | tr -d ' ')"
: > $U/proc/modules
rm -f $T/insmod.log
export INSMOD_FAIL=1
guard 20
unset INSMOD_FAIL
check "a failing load: three tries, then none" 3 "$(wc -l < $T/insmod.log | tr -d ' ')"

# physical removal: do not cut power (fake sleep: it goes at the 2nd second)
echo "bcmdhd 2711324 0 - Live 0xbf000000" > $U/proc/modules
mkdir -p $U/sys/bus/usb/devices/1-1 $U/sys/class/net/wlan0
echo 0bda > $U/sys/bus/usb/devices/1-1/idVendor
echo b812 > $U/sys/bus/usb/devices/1-1/idProduct
echo boot-c > $U/proc/sys/kernel/random/boot_id
printf '#!/bin/sh\nn=$(($(cat "$T/sleeps" 2>/dev/null || echo 0) + 1)); echo $n > "$T/sleeps"\n[ $n != 2 ] || { rm -r "$U/sys/bus/usb/devices/1-1" "$U/sys/class/net/wlan0"; : > "$U/proc/modules"; }\n' > $T/bin/sleep
chmod +x $T/bin/sleep
PATH=$T/bin:$PATH guard 9
check "manual removal: no power cycle" "boot-b 1" "$(cat $T/data/vbus-cycles)"
check "one wlan0 gone edge" 1 "$(grep -c 'wlan0 gone' $T/guard.log)"
check "one unload edge" 1 "$(grep -c 'bcmdhd unloaded' $T/guard.log)"

# The same running service sees a fresh interface and restarts the bounded AP check.
rm -f $T/wifiap.log $T/sleeps
mkdir -p $U/sys/class/net/wlan0
printf '#!/bin/sh\nn=$(($(cat "$T/sleeps" 2>/dev/null || echo 0) + 1)); echo $n > "$T/sleeps"\ncase $n in 2) rmdir "$U/sys/class/net/wlan0" ;; 5) mkdir "$U/sys/class/net/wlan0" ;; esac\nexec /bin/sleep 0.05\n' > $T/bin/sleep
PATH=$T/bin:$PATH guard 10
check "reinsert: one AP start per appearance" 'client off
start 2
client off
start 2' "$(cat $T/wifiap.log)"

# channel watch: the driver's hmg_csa (a plain file here, so a switch overwrites it)
mkdir -p $T/fast $U/proc/net/rtl88x2bu/wlan0
printf '#!/bin/sh\n' > $T/fast/sleep; chmod +x $T/fast/sleep
H=$U/proc/net/rtl88x2bu/wlan0/hmg_csa
ap() { echo "ap=1 ch=$1 bw=$2 offset=$3 sta=1 clm=$((100 - $4)) txop=$4" > $H; }
ap 6 0 0 80
PATH=$T/fast:$PATH guard 10
check "free channel: stays" "ap=1 ch=6 bw=0 offset=0 sta=1 clm=20 txop=80" "$(cat $H)"
ap 6 0 0 20
PATH=$T/fast:$PATH guard 5
check "busy 3 s, right after the hotspot came up: stays" "ap=1 ch=6 bw=0 offset=0 sta=1 clm=80 txop=20" "$(cat $H)"
PATH=$T/fast:$PATH guard 6
check "busy 3 polls in a row: 6 -> 11" "11 0 0" "$(cat $H)"
has "... logged" "ch 6 is busy, moved the hotspot to ch 11" "$(cat $T/guard.log)"
ap 36 2 1 10
PATH=$T/fast:$PATH guard 7
check "5 GHz: 36 -> 157 at 40 MHz" "157 1 1" "$(cat $H)"
ap 6 0 0 20
echo "wifi.hotspot.txop_threshold=15" > $T/props
PATH=$T/fast:$PATH guard 10
check "the stock threshold prop" "ap=1 ch=6 bw=0 offset=0 sta=1 clm=80 txop=20" "$(cat $H)"
echo "persist.hmgapi.usbwifi.csa=0" > $T/props
PATH=$T/fast:$PATH guard 10
check "turned off" "ap=1 ch=6 bw=0 offset=0 sta=1 clm=80 txop=20" "$(cat $H)"
rm -f $T/props
echo "ap=0 ch=6 bw=0 offset=0 sta=0 clm=80 txop=20" > $H
PATH=$T/fast:$PATH guard 10
check "no hotspot: stays" "ap=0 ch=6 bw=0 offset=0 sta=0 clm=80 txop=20" "$(cat $H)"
exit $fail
