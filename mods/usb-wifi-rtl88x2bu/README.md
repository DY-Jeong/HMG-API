# USB Wi-Fi (RTL88x2BU)

Runs the head unit's Wi-Fi on a Realtek RTL8812BU/RTL8822BU USB adapter in the USB port, in
place of the built-in Broadcom chip, on a Hyundai Avante N (CN7NPE) KOR 260902.

It replaces `/system/wifi/bcmdhd.ko` with the Realtek driver built under the same name, the way
Open-HMG/HMG-API#104 did for the RTL8811AU. The stock Wi-Fi HAL loads it with the Broadcom
arguments when Wi-Fi or the hotspot is turned on, and the stock hotspot and its settings drive
the adapter as `wlan0`. It asks HMG-API for the stock hotspot feature
and the stock client feature (`"wifi": {"hotspot": true, "client": true}`). Removing the mod puts the
Broadcom driver back.

## Use

1. Turn ADB over USB off before plugging the adapter in (both use the same port), and pull the
   adapter before turning it back on.
2. Install the mod and restart the head unit.
3. Plug the adapter in. In the HMG-API app, open the mod's settings and select **Wi-Fi mode**:
   - **Projection host (Wireless AA / CarPlay)** (default): the phone joins the head unit's AP.
   - **External Wi-Fi (client)**: the head unit joins another AP. Use the stock Wi-Fi settings
     to choose a network.

The stock stack uses the same `wlan0` for both roles; it cannot host wireless projection and
join an external network at the same time. Changing the choice ends the current connection.
After installation, mode changes take effect without **Apply changes** or a reboot: the app
saves the `settings.json` choice and the running guard reads it on its next poll.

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
  (`status:-110`, `Chip id is undefined`), and only a power cut brings it back. At most three cycles per
  boot. Unplugging the adapter does not cycle VBUS or spend a recovery attempt;
- logs `bcmdhd` unloads and `wlan0 up (mac=...)` / `wlan0 gone` on transitions. At appearance it
  fills an empty `wifi.info.macaddress` from `bcmdhd`'s `mac_address_read`, falling back to the
  interface address. An existing property is never overwritten;
- applies the selected mode when `wlan0` appears (including reinsertion). For projection it uses
  `WifiAp ensure-projection` (HMG-API 1.1.0-rc.8 or later), which leaves an active AP or an
  enabled/saved Wi-Fi client alone. Failures get up to five attempts, 3 s apart, without blocking
  port monitoring. An explicit switch to projection turns the client off first; selecting client
  stops the AP first. `setprop persist.hmgapi.usbwifi.auto_ap 0` disables automatic starts and switches;
  set it to `1` before the next insertion to re-enable. The mod does not declare `wifi.projection`:
  the engine's independent boot request would not honor this switch;
- moves the hotspot off a congested channel, as the stock framework does only for US units
  (`WifiStateMachine` TXOP watch: the Broadcom driver's free airtime, then a channel switch
  announcement). Every second it reads the driver's `/proc/net/rtl88x2bu/wlan0/hmg_csa`
  (`txop` = 100 − the channel's busy percentage from the PHY's CLM); when `txop` stays below
  `wifi.hotspot.txop_threshold` (default 30) `wifi.hotspot.txop_count` (default 3) times in a
  row, the AP moves by the stock map (1→6→11→1; 36→157, 44→149, 149→36, 157→44 at 40 MHz), the
  stations are told with a channel switch announcement first, and it waits 30 s before watching
  again. First reading 3 s after the hotspot comes up. `setprop persist.hmgapi.usbwifi.csa 0`
  turns it off (read when the hotspot starts). hostapd isn't told: the driver keeps the new
  channel in the beacons hostapd sends later. Phones that ignore the announcement drop and
  reconnect on the new channel.

Its log: `hmgapid service-log usbguard`.

In the stock Android Auto app (`com.google.android.projection.sink`, HKMC_GPM), two direct hooks
filter `StartReceiver.onReceive` and `GalReceiverService.onStartCommand` to suppress the
charging-only notice for the listed USB Wi-Fi adapters. A matching USB device extra is required;
phones, storage and other USB devices follow the stock path. HMG-API reports these direct hooks
as undeclared; neither method has a named hook point.

## Adapters

RTL8812BU/RTL8822BU, USB ids in `svc/usbguard.sh` (the driver's own table plus
`tools/patches/rtl88x2bu-0005`): ipTIME A3000mini (`0bda:b812`), TP-Link Archer T3U/T3U Plus/T4U
v3, ASUS USB-AC53 Nano/AC55 B1, D-Link DWA-181/182/183, Edimax EW-7822ULC/UTC, NETGEAR A6150,
TRENDnet TEW-808UBM, Linksys WUSB3600 v2.

## Vehicle verification

The driver was built and checked off the car (the car's vermagic, every symbol it needs exported
by the car's kernel config, the module name `bcmdhd`, the HAL's parameters), and the same driver
under its own name ran on a CN7NPE KOR 260902. The stock Wi-Fi client was confirmed to join an external network on the car. To check on
the car: the hotspot comes up on the adapter, 2.4 and 5 GHz (KR channels), the power cycle on a
wedged adapter, wired CarPlay/Android Auto next to it, and wireless CarPlay/Android Auto. The
channel switch was tested only on a fake `/proc` (`test.sh`): on the car, whether the phone keeps
wireless Android Auto through it, and whether the CLM figure tracks real congestion.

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
