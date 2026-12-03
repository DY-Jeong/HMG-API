#!/bin/sh
# Off-car test of the Korean Avante N build with the mod SDK: built from upstream's release
# (mkkor.sh), on a unit like this car (Wi-Fi driver and firmware, the chip never powered,
# featurexml.cfg deleting the hotspot and both wireless projection features), the engine
# accepts it (hmgapi.wifi.unpowered: the mod asks for the hotspot), turns on the hotspot and
# both wireless features, adds the libraries and sets the props, and restore gives back every
# stock byte. With the car's stock /system (HMGAPI_CAR, or the second argument), against its
# real apps, libraries and featurexml.cfg.
#   HMGAPI_SDK=<sdk> sh mods/wireless-carplay-aa-kor/test.sh <upstream release zip> [stock /system]
set -e
H=$(cd "$(dirname "$0")" && pwd)
Z=${1:?usage: test.sh <upstream release zip> [stock /system]}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
R=$T/root
. "${HMGAPI_SDK:?set HMGAPI_SDK to the unpacked mod SDK}/test/lib.sh"
export HMGAPI_PRODUCT=CN7NPE.KOR.0000.V039.001.260902 HMGAPI_ONEBIN=cn7npe_kr
M=$T/wireless-carplay-aa
sh "$H/mkkor.sh" "$Z" /dev/null "$M"
sh "$HMGAPI_SDK/bin/check-scripts.sh" "$M"
python3 "$H/tools/release_dex.py" check "$M/hooks.jar"
# Compare against the pinned archive, including every byte outside the helper slot.
python3 - "$Z" "$M" <<'PY'
import re, sys, zipfile
from pathlib import Path

old = b"6029024628bf602108460139535c03f0c003802b00d070470029f5d108467047"
new = b"602901d80846704702466020135cc0210b40802b01d10138f8d1704700bf00bf"
with zipfile.ZipFile(sys.argv[1]) as z:
    names = [n for n in z.namelist() if Path(n).match("aa-tbt-*.recipe")]
    if "recipes/aa-tbt-dbfe7bd2.recipe" not in names:
        sys.exit("missing KOR stock TBT recipe")
    for name in names:
        before, after = z.read(name), (Path(sys.argv[2]) / name).read_bytes()
        seg = re.search(rb"^segment \S+ ([0-9a-f]+)$", after, re.M)
        slot = seg[1][2 * 0x17a:2 * (0x17a + 32)] if seg else None
        if slot != new or old in after or after.replace(new, old, 1) != before:
            sys.exit(f"{name}: expected only the 32-byte helper at +0x17a to change")
        print(f"ok    {name}: only UTF-8 helper changed")

# Optional host emulator; the byte checks above do not require third-party packages.
try:
    from unicorn import Uc, UC_ARCH_ARM, UC_MODE_THUMB
    from unicorn.arm_const import UC_ARM_REG_LR, UC_ARM_REG_R0, UC_ARM_REG_R1
except ImportError:
    print("skip  Thumb execution (python unicorn not installed)")
else:
    vm = Uc(UC_ARCH_ARM, UC_MODE_THUMB)
    vm.mem_map(0x1000, 0x2000)
    vm.mem_write(0x1000, bytes.fromhex(slot.decode()))
    for text, expected in [("임원로", 9), ("로" * 32, 96), ("a" * 95 + "로", 95)]:
        data = text.encode()
        vm.mem_write(0x2000, data)
        for reg, value in [(UC_ARM_REG_R0, 0x2000), (UC_ARM_REG_R1, len(data)), (UC_ARM_REG_LR, 0x1101)]:
            vm.reg_write(reg, value)
        vm.emu_start(0x1001, 0x1100, count=256)
        if vm.reg_read(UC_ARM_REG_R0) != expected:
            sys.exit(f"Thumb UTF-8 helper returned wrong byte count for {text!r}")
    print("ok    Thumb UTF-8 helper: 임원로 = 9 bytes; 96-byte boundaries intact")
PY
S=${2:-$(car_tree || true)}
P=$R/system/etc/permissions
F=$R/system/onebin/cn7npe_kr/featurexml.cfg

mkdir -p $R/system/app $R/system/lib $R/system/wifi $P $R/system/onebin/cn7npe_kr $R/data/hmgapi/settings
printf 'ro.build.product=%s\nro.board.platform=tcc803x\nro.build.version.release=4.4.2\nro.mobis.onebindir=cn7npe_kr\n' \
	$HMGAPI_PRODUCT > $R/props.txt
printf 'ro.build.product=%s\npersist.ium.support=none\n' $HMGAPI_PRODUCT > $R/system/build.prop
if [ -n "$S" ] && [ -d "$S/app" ]; then
	echo "stock tree: $S"
	cp $S/app/HKMC_BtSettings.* $S/app/HKMC_DiPO.* $S/app/HKMC_GPM.* $S/app/Iap2ServerApp.* $R/system/app/
	cp $S/lib/libautoreceiver_infobank.so $S/lib/libCarPlay*.so $S/lib/libiap2session.so $R/system/lib/ 2>/dev/null || true
	cp $S/onebin/cn7npe_kr/featurexml.cfg $F
	cp $S/etc/permissions/com.hkmc.software.wifi.module.xml $P/
	cp $S/wifi/bcmdhd.ko $S/wifi/fw_bcmdhd.bin $R/system/wifi/
else
	echo "no stock tree: a fake unit (the app fingerprints aren't checked)"
	printf '<permissions><feature name="com.hkmc.software.wifi.module"/></permissions>\n' > $P/com.hkmc.software.wifi.module.xml
	: > $R/system/wifi/bcmdhd.ko; : > $R/system/wifi/fw_bcmdhd.bin
	printf -- '-/system/etc/permissions/%s\n' com.hkmc.software.connectivity.carplay_wireless.xml \
		com.hkmc.software.connectivity.androidauto_wireless.xml com.hkmc.software.wifihotspot.xml > $F
fi
install_mod "$M"
BEFORE=$(tree)

eng plan
check "plan has no problems (unpowered chip, a mod that asks for the hotspot)" 0 $rc
[ $rc = 0 ] || echo "$out"
check "the car is in the build's setups" "" "$(echo "$out" | grep -i 'not for this\|supported setups\|needs hmgapi.wifi')"
eng apply
check "apply" 0 $rc
[ $rc = 0 ] || echo "$out"
for x in carplay_wireless androidauto_wireless; do
	has "feature on: $x" "com.hkmc.software.connectivity.$x" "$(cat $P/com.hkmc.software.connectivity.$x.xml 2>/dev/null)"
	check "... and not deleted at boot" "" "$(grep "^-.*connectivity.$x.xml" $F)"
done
has "hotspot feature on" "com.hkmc.software.wifihotspot" "$(cat $P/com.hkmc.software.wifihotspot.xml 2>/dev/null)"
check "... and not deleted at boot" "" "$(grep '^-.*wifihotspot.xml' $F)"
has "audio converter added" "/system/lib/libleafiaaac.so" "$out"
has "CarPlay identity serializer added" "/system/lib/libcarplayidentity.so" "$out"
has "props live" "prop/persist.ium.support=carplay" "$(cat $R/settings.txt)"
check "build.prop untouched" "persist.ium.support=none" "$(grep persist.ium $R/system/build.prop)"
check "no stock app replaced" "" "$(echo "$out" | grep 'HKMC_\|Iap2ServerApp')"

eng restore
check "restore" 0 $rc
check "every stock byte back" "$BEFORE" "$(tree)"
exit $fail
