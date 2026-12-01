#!/bin/sh
# Rebuilds files/bcmdhd-rtl88x2bu.ko from public sources: the Realtek RTL88x2BU driver under the
# stock Broadcom driver's name, for Telechips tcc803x head units (Linux 3.18.24-tcc).
#
#   sh mods/usb-wifi-rtl88x2bu/tools/build-driver.sh [output.ko]   (default ../files/bcmdhd-rtl88x2bu.ko)
#   JOBS=N                        parallel make jobs (default: all CPUs)
#   HMGAPI_USBWIFI_LOCAL=1        build on this Linux host instead of in Docker (the kernel trees
#                                 go to $HMGAPI_USBWIFI_WORK, default ~/.cache/hmgapi-usbwifi, which
#                                 must be case-sensitive); HOSTCFLAGS is passed on for a newer host gcc
#
# No source for the car's exact kernel is public. Modules are built against kernel.org 3.18.24 with
# the car's .config (tcc803x.config) written straight into auto.conf/autoconf.h, by AOSP arm-eabi-4.7.
# The build fails unless the vermagic is the car's, the module is named bcmdhd, and every symbol it
# needs is exported by a full 3.18.24 vmlinux built from the same config.
set -eu

KERNEL_VERSION=3.18.24
KERNEL_URL=https://cdn.kernel.org/pub/linux/kernel/v3.x/linux-$KERNEL_VERSION.tar.xz
KERNEL_SHA256=ed54cf8c3ac6b95fc17b07b3a236bc42719c96fee08fe696cabfb5b8e07f8c1b

# Gitiles regenerates the archive on every request, so the toolchain is pinned by commit and by a
# hash over its extracted files.
TOOLCHAIN_COMMIT=8b880805d454664b3eed11d0f053cdeafa1ff06e
TOOLCHAIN_URL=https://android.googlesource.com/platform/prebuilts/gcc/linux-x86/arm/arm-eabi-4.7/+archive/$TOOLCHAIN_COMMIT.tar.gz
TOOLCHAIN_TREE_SHA256=dac5133ab9b74a0350288bbd18fca0e21826410b385c94e83d9dbbcdf326c975

DRIVER_URL=https://github.com/cilynx/rtl88x2bu.git
DRIVER_COMMIT=04ed7009bac4b235fe1880ba29e23159f49a6121

CAR_VERMAGIC='3.18.24-tcc SMP preempt mod_unload ARMv7 p2v8'
PLAT=tcc803x
NR_IRQS=256
IMAGE=hmgapi-usb-wifi-rtl88x2bu
WORK_VOLUME=hmgapi-usb-wifi-rtl88x2bu-work

# Car config symbols left out of the module build tree, because only the Telechips kernel source has
# what they include (NEED_MACH_IO_H -> <mach/io.h>, WAKELOCK -> <linux/wakelock.h>); GCC 4.7 has no
# -fstack-protector-strong, so modules use the regular protector. None changes the vermagic.
DROPPED_SYMBOLS='CONFIG_NEED_MACH_IO_H CONFIG_WAKELOCK CONFIG_CC_STACKPROTECTOR_STRONG'

die() { echo "build-driver.sh: $*" >&2; exit 1; }
log() { echo "== $*"; }

here=$(cd "$(dirname "$0")" && pwd)

if [ "${HMGAPI_USBWIFI_INSIDE:-}" != 1 ]; then
	dest=${1:-$here/../files/bcmdhd-rtl88x2bu.ko}
	mkdir -p "$here/out"
	if [ "${HMGAPI_USBWIFI_LOCAL:-}" = 1 ]; then
		HMGAPI_USBWIFI_INSIDE=1 SRC=$here OUT=$here/out \
			WORK=${HMGAPI_USBWIFI_WORK:-$HOME/.cache/hmgapi-usbwifi} sh "$here/build-driver.sh"
	else
		command -v docker >/dev/null 2>&1 || die "docker is required (or HMGAPI_USBWIFI_LOCAL=1 on Linux)"
		docker build --platform linux/amd64 -t "$IMAGE" "$here"
		docker run --rm --platform linux/amd64 \
			-e HMGAPI_USBWIFI_INSIDE=1 -e JOBS="${JOBS:-}" -e SRC=/src -e OUT=/out -e WORK=/work \
			-v "$here:/src:ro" -v "$here/out:/out" -v "$WORK_VOLUME:/work" \
			"$IMAGE" sh /src/build-driver.sh
	fi
	cp "$here/out/bcmdhd-rtl88x2bu.ko" "$dest"
	log "$dest"
	md5sum "$dest"
	exit 0
fi

JOBS=${JOBS:-$(nproc)}
CACHE=$WORK/cache
mkdir -p "$CACHE" "$WORK"

fetch() {
	[ -f "$2" ] && return 0
	curl -fsSL --retry 3 -o "$2.part" "$1"
	mv "$2.part" "$2"
}

tree_sha256() (
	cd "$1"
	find . -type f -o -type l | LC_ALL=C sort | while IFS= read -r f; do
		if [ -L "$f" ]; then
			echo "L $(readlink "$f") $f"
		else
			echo "$(sha256sum "$f" | cut -d' ' -f1) $f"
		fi
	done | sha256sum | cut -d' ' -f1
)

get_kernel() {
	tarball=$CACHE/linux-$KERNEL_VERSION.tar.xz
	fetch "$KERNEL_URL" "$tarball"
	echo "$KERNEL_SHA256  $tarball" | sha256sum -c - >/dev/null || die "kernel tarball sha256 mismatch"
	if [ ! -d "$WORK/linux-pristine" ]; then
		rm -rf "$WORK/linux-unpack"
		mkdir -p "$WORK/linux-unpack"
		tar -xJf "$tarball" -C "$WORK/linux-unpack"
		mv "$WORK/linux-unpack/linux-$KERNEL_VERSION" "$WORK/linux-pristine"
		rmdir "$WORK/linux-unpack"
	fi
	log "kernel linux-$KERNEL_VERSION sha256 ok"
}

get_toolchain() {
	tc=$WORK/arm-eabi-4.7
	if [ ! -x "$tc/bin/arm-eabi-gcc" ]; then
		archive=$CACHE/arm-eabi-4.7-$TOOLCHAIN_COMMIT.tar.gz
		fetch "$TOOLCHAIN_URL" "$archive"
		rm -rf "$tc"
		mkdir -p "$tc"
		tar -xzf "$archive" -C "$tc"
	fi
	[ "$(tree_sha256 "$tc")" = "$TOOLCHAIN_TREE_SHA256" ] || die "toolchain tree sha256 mismatch"
	PATH=$tc/bin:$PATH
	export PATH
	log "toolchain arm-eabi-4.7 @$TOOLCHAIN_COMMIT ok: $(arm-eabi-gcc -dumpversion)"
}

get_driver() {
	repo=$CACHE/rtl88x2bu.git
	[ -d "$repo" ] || git init -q --bare "$repo"
	git --git-dir="$repo" cat-file -e "$DRIVER_COMMIT^{commit}" 2>/dev/null \
		|| git --git-dir="$repo" fetch -q --depth 1 "$DRIVER_URL" "$DRIVER_COMMIT"
	[ "$(git --git-dir="$repo" rev-parse "$DRIVER_COMMIT^{commit}")" = "$DRIVER_COMMIT" ] \
		|| die "rtl88x2bu: pinned commit $DRIVER_COMMIT not found"
	log "driver rtl88x2bu @$DRIVER_COMMIT"
}

kmake() {
	if [ -n "${HOSTCFLAGS:-}" ]; then set -- HOSTCFLAGS="$HOSTCFLAGS" "$@"; fi
	make ARCH=arm CROSS_COMPILE=arm-eabi- KBUILD_BUILD_USER=hmgapi \
		KBUILD_BUILD_HOST=build KBUILD_BUILD_TIMESTAMP=pinned -j"$JOBS" "$@"
}

# auto.conf and autoconf.h straight from the car's .config: vanilla Kconfig doesn't know the
# Telechips symbols, so olddefconfig alone would change values that shape structures.
write_car_autoconf() {
	cfg=$1 tree=$2
	conf=$tree/include/config/auto.conf
	hdr=$tree/include/generated/autoconf.h
	echo "# Generated by build-driver.sh from $(basename "$cfg")" > "$conf"
	echo "/* Generated by build-driver.sh from $(basename "$cfg") */" > "$hdr"
	while IFS= read -r line; do
		case $line in CONFIG_*=*) ;; *) continue ;; esac
		name=${line%%=*}
		value=${line#*=}
		case " $DROPPED_SYMBOLS " in *" $name "*) continue ;; esac
		echo "$line" >> "$conf"
		case $value in
		y) echo "#define $name 1" >> "$hdr" ;;
		m) echo "#define ${name}_MODULE 1" >> "$hdr" ;;
		n) ;;
		*) echo "#define $name $value" >> "$hdr" ;;
		esac
	done < "$cfg"
	if grep -q '^CONFIG_CC_STACKPROTECTOR_STRONG=y' "$cfg"; then
		echo 'CONFIG_CC_STACKPROTECTOR_REGULAR=y' >> "$conf"
		echo '#define CONFIG_CC_STACKPROTECTOR_REGULAR 1' >> "$hdr"
	fi
}

prepare_module_tree() {
	tree=$WORK/kernel-$PLAT
	cfg=$SRC/$PLAT.config
	log "module build tree"
	rm -rf "$tree"
	cp -a "$WORK/linux-pristine" "$tree"
	cp "$cfg" "$tree/.config"
	kmake -C "$tree" olddefconfig > "$WORK/olddefconfig.log"
	kmake -C "$tree" prepare scripts > "$WORK/prepare.log"
	write_car_autoconf "$cfg" "$tree"
	# No SPARSE_IRQ in the car config: <asm/irq.h> needs the machine's NR_IRQS from <mach/irqs.h>
	mkdir -p "$tree/include/mach"
	printf '#ifndef __HMGAPI_MACH_IRQS_H\n#define __HMGAPI_MACH_IRQS_H\n#define NR_IRQS %s\n#endif\n' \
		"$NR_IRQS" > "$tree/include/mach/irqs.h"
	touch "$tree/include/config/auto.conf"
	rm -f "$tree/include/generated/bounds.h" "$tree/include/generated/asm-offsets.h"
	kmake -C "$tree" prepare > "$WORK/prepare-car.log"
	release=$(cat "$tree/include/config/kernel.release")
	[ "$release" = "3.18.24-tcc" ] || die "kernel release is '$release'"
}

# A full 3.18.24 vmlinux from the car config (Telechips machine swapped for the generic ARMv7 virt
# machine) gives Module.symvers, so modpost reports any symbol the module needs but the kernel lacks.
build_exports_tree() {
	tree=$WORK/exports-$PLAT
	cfg=$SRC/$PLAT.config
	if [ -f "$tree/.hmgapi-done" ]; then
		log "export tree cached"
		return 0
	fi
	log "export tree: vmlinux + Module.symvers (slow)"
	rm -rf "$tree"
	cp -a "$WORK/linux-pristine" "$tree"
	grep -v -e '^CONFIG_CC_STACKPROTECTOR' "$cfg" > "$tree/.config"
	printf 'CONFIG_ARCH_MULTIPLATFORM=y\nCONFIG_ARCH_MULTI_V7=y\nCONFIG_ARCH_VIRT=y\nCONFIG_CC_STACKPROTECTOR_REGULAR=y\n' \
		>> "$tree/.config"
	kmake -C "$tree" olddefconfig > "$WORK/exports-config.log"
	for sym in CONFIG_CPU_V7 CONFIG_SMP CONFIG_PREEMPT CONFIG_MODULE_UNLOAD \
		CONFIG_ARM_PATCH_PHYS_VIRT CONFIG_ARM_LPAE CONFIG_CFG80211 CONFIG_USB; do
		want=$(grep "^$sym=" "$cfg" || true)
		have=$(grep "^$sym=" "$tree/.config" || true)
		[ "$want" = "$have" ] || die "export tree $sym: car '$want', tree '$have'"
	done
	kmake -C "$tree" vmlinux modules > "$WORK/exports-build.log" 2>&1 \
		|| { tail -40 "$WORK/exports-build.log"; die "export tree build failed"; }
	[ -s "$tree/Module.symvers" ] || die "no Module.symvers"
	touch "$tree/.hmgapi-done"
}

build_driver() {
	tree=$WORK/kernel-$PLAT
	exports=$WORK/exports-$PLAT/Module.symvers
	drv=$WORK/build/rtl88x2bu
	logf=$WORK/build/rtl88x2bu.log
	log "bcmdhd.ko"
	rm -rf "$drv"
	mkdir -p "$drv"
	git --git-dir="$CACHE/rtl88x2bu.git" archive "$DRIVER_COMMIT" | tar -x -C "$drv"
	for p in "$SRC"/patches/rtl88x2bu-*.patch; do
		(cd "$drv" && git apply --whitespace=nowarn "$p") || die "$(basename "$p") does not apply"
	done
	cp "$exports" "$tree/Module.symvers"
	kmake -C "$tree" M="$drv" TopDIR="$drv" CONFIG_RTL8822BU=m CONFIG_HMG_BCMDHD=y modules > "$logf" 2>&1 \
		|| { grep -E 'error|Error' "$logf" | head -40; die "build failed (log: $logf)"; }
	if grep -q 'undefined!' "$logf"; then
		grep 'undefined!' "$logf"
		die "bcmdhd.ko needs symbols the kernel does not export"
	fi
	arm-eabi-strip --strip-debug -o "$OUT/bcmdhd-rtl88x2bu.ko" "$drv/bcmdhd.ko"
	verify_module "$OUT/bcmdhd-rtl88x2bu.ko" "$exports"
}

verify_module() {
	ko=$1 exports=$2
	arm-eabi-objcopy -O binary --only-section=.modinfo "$ko" "$WORK/modinfo.bin"
	vermagic=$(tr '\0' '\n' < "$WORK/modinfo.bin" | sed -n 's/^vermagic=//p')
	vermagic=${vermagic% }
	[ "$vermagic" = "$CAR_VERMAGIC" ] || die "vermagic '$vermagic' != car '$CAR_VERMAGIC'"
	echo "   vermagic: $vermagic (matches car)"
	# struct module on 32-bit ARM: state (4 bytes), list (8), then name: what /proc/modules shows
	arm-eabi-objcopy -O binary --only-section=.gnu.linkonce.this_module "$ko" "$WORK/this_module.bin"
	name=$(dd if="$WORK/this_module.bin" bs=1 skip=12 count=60 2>/dev/null | tr -d '\0')
	[ "$name" = bcmdhd ] || die "module name '$name', the stock HAL needs bcmdhd"
	echo "   module name: $name"
	cut -f2 "$exports" | LC_ALL=C sort -u > "$WORK/exports.list"
	arm-eabi-nm -u "$ko" | awk '{print $2}' | LC_ALL=C sort -u > "$WORK/needed.list"
	missing=$(LC_ALL=C comm -23 "$WORK/needed.list" "$WORK/exports.list")
	[ -z "$missing" ] || die "missing exports: $missing"
	echo "   undefined symbols: $(wc -l < "$WORK/needed.list"), all exported by 3.18.24 with the $PLAT config"
}

get_kernel
get_toolchain
get_driver
build_exports_tree
prepare_module_tree
build_driver
(cd "$OUT" && sha256sum bcmdhd-rtl88x2bu.ko)
