#!/bin/sh
# The Korean Avante N build of the Wireless CarPlay + Android Auto mod: upstream's signed
# release (Open-HMG/hmgapi-wireless-cp-aa, pinned in tools/release-mods.txt), checked against
# its pin, with this car's setup and app fingerprints (patches/cn7npe_kr) added, signed again
# with the given author key. Patch the TBT UTF-8 helper and the end-of-guidance symbol.
#   sh mods/wireless-carplay-aa-kor/mkkor.sh <upstream release zip> <author key> [mod dir out]
# Makes out/packages/wireless-carplay-aa-<version>.zip (tools/mkmodpkg.sh); with a third
# argument, only the unsigned mod dir there (for test.sh).
set -e
HERE=$(cd "$(dirname "$0")/.." && pwd)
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
python3 "$HERE/tools/release_dex.py" patch "$M/hooks.jar"
python3 - "$M" <<'PY'
import json, re, sys
from pathlib import Path
m = sys.argv[1]
def load(n):
    with open(f"{m}/{n}", encoding="utf-8") as f:
        return json.load(f)
def save(n, d):
    with open(f"{m}/{n}", "w", encoding="utf-8", newline="\n") as f:
        json.dump(d, f, indent=2, ensure_ascii=False)
        f.write("\n")
mod = load("mod.json")
# Only this 32-byte slot changes. Splice the original file bytes (not re-serialized
# directives), so segment length, verify windows and relocations are preserved.
old = b"6029024628bf602108460139535c03f0c003802b00d070470029f5d108467047"
new = b"602901d80846704702466020135cc0210b40802b01d10138f8d1704700bf00bf"
recipes = sorted(Path(m).rglob("aa-tbt-*.recipe"))
if not recipes or len(old) != len(new) or len(new) != 64:
    sys.exit("mkkor: missing TBT recipes or invalid helper length")
for path in recipes:
    data = path.read_bytes()
    segments = list(re.finditer(rb"^segment \S+ ([0-9a-f]+)$", data, re.M))
    if len(segments) != 1:
        sys.exit(f"{path.name}: expected one segment")
    seg = segments[0]
    slot = seg.start(1) + 2 * 0x17a
    if seg[1][2 * 0x17a:2 * 0x17a + 64] != old or data.count(old) != 1:
        sys.exit(f"{path.name}: expected exactly one original helper at segment +0x17a")
    path.write_bytes(data[:slot] + new + data[slot + len(old):])

# USB offers Reinstall for an equal version; use the next NEMESIS-compatible RC
# for an Update from the original KOR build. Review again when the pin changes.
if mod["version"] != "2.2.0-rc.9":
    sys.exit("mkkor: review the KOR version for the new upstream release")
mod["version"] = "2.2.0-rc.11"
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
