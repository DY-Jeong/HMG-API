# Wireless CarPlay + Android Auto, Korean Avante N build

[Wireless CarPlay + Android Auto](https://github.com/Open-HMG/hmgapi-wireless-cp-aa) (id
`wireless-carplay-aa`) supports the Avante N only on the US 260903 build. This folder turns
upstream's signed release (the one `tools/release-mods.txt` pins) into a build for the Korean
one, `CN7NPE.KOR.0000.V039.001.260902`, with these changes:

- `"system"`: one more setup, CN7NPE / KOR / 260902 with `hmgapi.wifi`;
- `patches.json` `"cars"`: that product on the set `cn7npe_kr` (`patches/cn7npe_kr`: the
  stock app fingerprints, from the car's dump; no app is replaced);
- `"wifi"`: `"hotspot": true` next to `"projection": true`. The unit has the Wi-Fi driver but
  never powers the chip (`hmgapi.wifi.unpowered`), and HMG-API releases before the
  projection fix only let a mod that asks for the hotspot run there;
- the Android Auto turn-by-turn recipes keep complete UTF-8 characters when limiting road
  names to 96 bytes. Short Korean names such as `임원로` keep their final syllable;
- on guidance end, `AaTurns.release()` sends `Cluster.tbtInfo` symbol `8` (NO_ROUTE_GUIDE)
  instead of `0` (NO_SYMBOL), returning the cluster to the compass instead of a loading icon;
- `2.2.0-rc.9` upstream becomes `2.2.0-rc.11` (KOR Avante N), so **Check USB updates**
  offers **Update** for the previous same-key KOR build, rather than **Reinstall**.

It's signed with the builder's key, not upstream's, so an installed upstream (or Korea
Projection) `wireless-carplay-aa` has to be removed first (`hmgapid engine remove
wireless-carplay-aa`): updates only come from the key that installed the mod.

On this car the Wi-Fi is the USB adapter: install `usb-wifi-rtl88x2bu` too. The hotspot
(the projection AP, apMode 2) then comes up on it each boot. If Android Auto doesn't connect
over it, turn on the mod's `aa_firewall` setting.

    sh mods/wireless-carplay-aa-kor/mkkor.sh <wireless-carplay-aa-2.2.0-rc.9.zip> <author key>
    sh tools/mknemesismod.sh out/packages/wireless-carplay-aa-2.2.0-rc.11.zip
    HMGAPI_SDK=out/sdk sh mods/wireless-carplay-aa-kor/test.sh <release zip> [stock /system]

Not tested on the car yet: the phone joining the adapter's AP, Android Auto and CarPlay
sessions, and the CarPlay audio and utils recipes on this build's libraries.
