# Where the driver's inputs come from

`build-driver.sh` builds `files/bcmdhd-rtl88x2bu.ko` from these, all pinned by hash or commit:

| Input | Pin |
| --- | --- |
| Linux 3.18.24 (kernel.org) | tarball SHA-256 `ed54cf8c…8c1b` |
| AOSP `prebuilts/gcc/linux-x86/arm/arm-eabi-4.7` | commit `8b880805…`, extracted tree SHA-256 `dac5133a…c975` |
| Realtek RTL88x2BU driver, [cilynx/rtl88x2bu](https://github.com/cilynx/rtl88x2bu) (GPL-2.0) | commit `04ed7009bac4b235fe1880ba29e23159f49a6121` |
| `tcc803x.config` | SHA-256 `d35af8a0e9d098a47720ea66de594f21691d3d9608ce388ed199e0a5f82f9913` |

## Patches (GPL-2.0, as the driver)

| Patch | What |
| --- | --- |
| `rtl88x2bu-0001-hmg-gen5w-platform.patch` | the Gen5W platform (little-endian ARMv7, cfg80211/nl80211), no MP code, PHY tables built in, and a pinned build stamp so the module builds byte for byte |
| `rtl88x2bu-0003-mark-unplugged-device-before-teardown.patch` | an unplugged adapter is marked gone before teardown, so no USB request waits on it |
| `rtl88x2bu-0004-hide-usbfs-node-while-bound.patch` | the stock Android Auto stack doesn't open the adapter's usbfs node while the driver has it |
| `rtl88x2bu-0005-bind-more-rtl8822bu-adapters.patch` | more RTL8812BU/8822BU product ids sold in Korea (ipTIME A3000 family) |
| `rtl88x2bu-0006-hmg-api-bcmdhd.patch` | HMG-API: the module is named `bcmdhd` (`CONFIG_HMG_BCMDHD`), takes the stock Wi-Fi HAL's insmod arguments (`iface_name`, `firmware_path`, `nvram_path`, `clm_path`, read-only `mac_address_read` with the adapter's address), answers the stock hostapd's `add_ie` private command, and starts in the KR regulatory domain |
| `rtl88x2bu-0007-hmg-api-ap-channel-switch.patch` | HMG-API: `/proc/net/rtl88x2bu/<if>/hmg_csa` reports the AP's channel and free airtime (100 − PHY CLM busy %) and moves the AP to a written channel; AP channel changes send a channel switch announcement (`CONFIG_SPCT_CH_SWITCH`) instead of dropping the stations, and later beacon updates from hostapd get the new channel |
0001 and 0003–0005 are the HMG-Seogaemo patches (`kernel/usb-wifi/patches`), unchanged. Its 0002
(interface `rtwlan%d`) is left out: the stock HAL drives `wlan0`. 0006's `add_ie` handler is the
one from Open-HMG/HMG-API#104 (RTL8811AU), moved to this driver.

## The kernel config

`tcc803x.config` is a Linux 3.18.24 `.config` dump from a Gen5W tcc803x head unit, kept
byte for byte as data. Source: [GRT47/HKG_5W_USB_Wlan](https://github.com/GRT47/HKG_5W_USB_Wlan)
at commit `2e9a74c853a379139b1aab56d49d76fe56845419`, `package_usbwifi_hotspot/kernel_build/config_tcc803x.txt`.
That repository has no license; only this dump was taken, as factual data about the cars' kernel.
No script, patch or code from it is used.

The module built from it carries the car's vermagic (`3.18.24-tcc SMP preempt mod_unload ARMv7
p2v8`, the same as the stock `bcmdhd.ko` on CN7NPE KOR 260902), and the same build of the
unrenamed driver (`88x2bu.ko`) ran on a CN7NPE KOR 260902 in November 2026.

## Reproducibility

Two builds in a row on WSL Ubuntu (`HMGAPI_USBWIFI_LOCAL=1`, host GCC 15 with
`HOSTCFLAGS="-O2 -std=gnu89 -fcommon"` for the 3.18 host programs) gave the same bytes:
SHA-256 `55ed82448a20a1cf84dd3a8185ab8b5b7291c17ceedc8412d2a87030510eab00`, MD5
`10d4b68b5bfc0906c9290766e30d3912`. The Docker build (Ubuntu 20.04) has not been run yet.
