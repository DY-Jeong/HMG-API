#!/bin/sh
# The Korean Avante N build of the Wireless CarPlay + Android Auto mod: upstream's signed
# release (Open-HMG/hmgapi-wireless-cp-aa, pinned in tools/release-mods.txt), checked against
# its pin, with this car's setup and app fingerprints (patches/cn7npe_kr) added, signed again
# with the given author key. Upstream's code, hooks and recipes are not changed.
#   sh mods/wireless-carplay-aa-kor/mkkor.sh <upstream release zip> <author key> [mod dir out]
# Makes out/packages/wireless-carplay-aa-<version>.zip (tools/mkmodpkg.sh); with a third
# argument, only the unsigned mod dir there (for test.sh).
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
Z=${1:?usage: mkkor.sh <upstream release zip> <author key> [mod dir out]}
KEY=${2:?usage: mkkor.sh <upstream release zip> <author key> [mod dir out]}
case $Z in /*) ;; *) Z=$PWD/$Z ;; esac
case $KEY in /*) ;; *) KEY=$PWD/$KEY ;; esac
PIN=$(awk '$1 == "wireless-carplay-aa" { print $2, $4 }' "$ROOT/tools/release-mods.txt")
UPVER=${PIN% *} SHA=${PIN#* }
[ "$(sha256sum < "$Z" | cut -c1-64)" = "$SHA" ] || { echo "mkkor.sh: $Z is not the pinned wireless-carplay-aa $UPVER"; exit 1; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
M=$W/wireless-carplay-aa
mkdir -p "$M" && (cd "$M" && unzip -q "$Z")
rm -rf "$M/META-HMGAPI"
cp -r "$HERE/patches/." "$M/patches/"
python3 - "$M" <<'PY'
import json, sys
m = sys.argv[1]
def load(n):
    with open(f"{m}/{n}", encoding="utf-8") as f:
        return json.load(f)
def save(n, d):
    with open(f"{m}/{n}", "w", encoding="utf-8", newline="\n") as f:
        json.dump(d, f, indent=2, ensure_ascii=False)
        f.write("\n")
mod = load("mod.json")
# upstream's version: NEMESIS (and HMG-API's NemesisSync) take no other pre-release form;
# the name tells the builds apart, and an update only comes from the key that installed it
mod["name"] += " (KOR Avante N)"
mod["description"] += " Korean Avante N (CN7NPE, 260902) build: upstream's release plus this car's setup."
mod["system"].append({"model": "CN7NPE", "region": "KOR", "firmware": "260902", "features": ["hmgapi.wifi"]})
# the hotspot too: this unit never powers its chip without it, and HMG-API releases before
# the projection fix count only "hotspot" for an unpowered chip (hmgapi.wifi.unpowered)
mod["wifi"]["hotspot"] = True
save("mod.json", mod)
p = load("patches.json")
p["cars"]["CN7NPE.KOR.0000.V039.001.260902"] = "cn7npe_kr"
save("patches.json", p)
PY
if [ -n "$3" ]; then rm -rf "$3"; mkdir -p "$(dirname "$3")"; cp -r "$M" "$3"; exit 0; fi
sh "$ROOT/tools/mkmodpkg.sh" "$M" "$KEY"
