#!/usr/bin/env python3
"""Simulate QuanNengQian IPA import checks locally.

Usage: python3 scripts/verify-ipa.py LinkParse.ipa
Checks: Payload/*.app exists; Info.plist CFBundleExecutable present and the
named executable exists in the bundle; executable zip entry carries +x;
Mach-O is arm64 device (not simulator); appex plists likewise.
Exit 0 = all pass.
"""
import plistlib
import struct
import sys
import zipfile

def macho_arch(data: bytes) -> str:
    if len(data) < 12:
        return "too-small"
    magic = data[:4].hex()
    if magic == "cffaedfe":  # MH_MAGIC_64 little-endian
        cputype, cpusub = struct.unpack("<ii", data[4:12])
        cputype &= 0xFFFFFFFF
        cpusub &= 0xFFFFFFFF
        if cputype == 0x0100000C:
            return "arm64-sim" if cpusub == 0x80000002 else "arm64"
        if cputype == 0x01000007:
            return "x86_64"
        return f"cputype={hex(cputype)}"
    if magic in ("cafebabe", "cafebabf"):
        return "fat"
    return f"magic={magic}"

def main() -> int:
    path = sys.argv[1] if len(sys.argv) > 1 else "LinkParse.ipa"
    z = zipfile.ZipFile(path)
    names = z.namelist()
    entries = {i.filename: i for i in z.infolist()}
    failures = []

    apps = sorted({n.split("/")[1] for n in names if n.startswith("Payload/") and n.count("/") >= 2 and n.split("/")[1].endswith(".app")})
    if not apps:
        failures.append("no Payload/*.app found")
        apps = []
    for app in apps:
        bundles = [f"Payload/{app}"] + sorted({"/".join(n.split("/")[:4]) for n in names if n.startswith(f"Payload/{app}/PlugIns/") and n.split("/")[3].endswith(".appex")})
        for bundle in bundles:
            plist_name = f"{bundle}/Info.plist"
            if plist_name not in names:
                failures.append(f"{bundle}: Info.plist missing")
                continue
            info = plistlib.loads(z.read(plist_name))
            exe = info.get("CFBundleExecutable")
            if not exe:
                failures.append(f"{bundle}: CFBundleExecutable missing")
                continue
            exe_name = f"{bundle}/{exe}"
            if exe_name not in names:
                failures.append(f"{bundle}: executable {exe} not in bundle")
                continue
            mode = (entries[exe_name].external_attr >> 16) & 0xFFFF
            if not (mode & 0o111):
                failures.append(f"{bundle}: executable lacks +x (mode {oct(mode)})")
            arch = macho_arch(z.read(exe_name)[:64])
            if arch not in ("arm64", "fat"):
                failures.append(f"{bundle}: Mach-O arch is {arch}, expected arm64 device")
            print(f"OK {bundle}: CFBundleExecutable={exe} mode={oct(mode)} arch={arch} version={info.get('CFBundleShortVersionString')}")

    if failures:
        print("FAIL:")
        for f in failures:
            print(" -", f)
        return 1
    print("ALL CHECKS PASSED")
    return 0

if __name__ == "__main__":
    sys.exit(main())
