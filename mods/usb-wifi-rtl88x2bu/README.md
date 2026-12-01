# USB Wi-Fi (RTL88x2BU)

Runs the head unit's Wi-Fi on a Realtek RTL8812BU/RTL8822BU USB adapter in the USB port, in
place of the built-in Broadcom chip, on a Hyundai Avante N (CN7NPE) KOR 260902.

It replaces `/system/wifi/bcmdhd.ko` with the Realtek driver built under the same name, the way
Open-HMG/HMG-API#104 did for the RTL8811AU. The stock Wi-Fi HAL loads it with the Broadcom
arguments when Wi-Fi or the hotspot is turned on, and the stock hotspot and its settings drive
the adapter as `wlan0`. It asks HMG-API for the stock hotspot feature
(`"wifi": {"hotspot": true}`), which Korean units delete at boot. Removing the mod puts the
Broadcom driver back.

## Use

1. Turn ADB over USB off before plugging the adapter in (both use the same port), and pull the
   adapter before turning it back on.
2. Install the mod and restart the head unit.
3. Plug the adapter in and turn the hotspot on.

The `usbguard` service (root, from boot):

- keeps the driver loaded, so the kernel binds the adapter the moment it enumerates. The stock
  HAL loads `bcmdhd` only while Wi-Fi or the hotspot is on; an adapter with no driver is taken by
  the stock USB media and Android Auto stack, which shows "unsupported media device" and resets
  it again and again (on the car: the port's power flickering, the adapter never coming up). The
  guard loads it with the HAL's arguments and sets `wlan.driver.status=ok`, so the HAL uses it as
  loaded; after the HAL unloads it (Wi-Fi and hotspot off) it waits 3 s first;
- keeps the kernel's USB port power control off while a supported adapter is on the port, so the
  stock CarPlay app's `resetUSB` doesn't cut the adapter's power;
- power-cycles the port when `bcmdhd` is loaded, the adapter is on the port and `wlan0` hasn't
  appeared for 4 s: an RTL8812BU the USB core saw before its driver was loaded can stop answering
  (`status:-110`, `Chip id is undefined`), and only a power cut brings it back. Also when the
  adapter dropped off the port and didn't come back in 5 s. At most three times per boot. If the
  hotspot failed to start meanwhile, turn it off and on again.

Its log: `hmgapid service-log usbguard`.

## Adapters

RTL8812BU/RTL8822BU, USB ids in `svc/usbguard.sh` (the driver's own table plus
`tools/patches/rtl88x2bu-0005`): ipTIME A3000mini (`0bda:b812`), TP-Link Archer T3U/T3U Plus/T4U
v3, ASUS USB-AC53 Nano/AC55 B1, D-Link DWA-181/182/183, Edimax EW-7822ULC/UTC, NETGEAR A6150,
TRENDnet TEW-808UBM, Linksys WUSB3600 v2.

## Not tested on a car yet

The driver was built and checked off the car (the car's vermagic, every symbol it needs exported
by the car's kernel config, the module name `bcmdhd`, the HAL's parameters), and the same driver
under its own name ran on a CN7NPE KOR 260902. Under the stock HAL it has not run yet. To check on
the car: the hotspot comes up on the adapter, 2.4 and 5 GHz (KR channels), the power cycle on a
wedged adapter, wired CarPlay/Android Auto next to it, and wireless CarPlay/Android Auto.

While the mod is on, the built-in Broadcom Wi-Fi isn't used.

## Building the driver

```
sh mods/usb-wifi-rtl88x2bu/tools/build-driver.sh                 # in Docker (linux/amd64)
HMGAPI_USBWIFI_LOCAL=1 HOSTCFLAGS="-O2 -std=gnu89 -fcommon" \
  sh mods/usb-wifi-rtl88x2bu/tools/build-driver.sh                # on a Linux host
```

It writes `files/bcmdhd-rtl88x2bu.ko`; the build fails unless the module matches the car. Inputs
and patches: `tools/PROVENANCE.md`.

## License

The driver and its patches are GPL-2.0 (the Realtek driver's license). The mod's scripts are
AGPL-3.0.
