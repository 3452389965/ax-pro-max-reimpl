#!/usr/bin/env python3
"""把一个 .framework 注入 IPA：改主二进制的 LC_LOAD_DYLIB，再把 framework
放进 Payload/<App>.app/Frameworks/，其余 zip 条目原样保留（含 Unix 权限位）。

用法：
    python ipa_inject.py \
        --ipa dist/AXProMax-unsigned.ipa \
        --framework build/hook/AXGameHook.framework \
        --output dist/AXProMax-injected.ipa
"""

from __future__ import annotations

import argparse
import os
import plistlib
import struct
import sys
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from inject_dylib import inject_slice, slices  # noqa: E402


def find_app_prefix(names) -> str:
    for name in names:
        parts = name.split("/")
        if len(parts) >= 3 and parts[0] == "Payload" and parts[1].endswith(".app"):
            return f"{parts[0]}/{parts[1]}"
    raise SystemExit("IPA 里找不到 Payload/*.app")


def read_executable_name(zf: zipfile.ZipFile, app_prefix: str) -> str:
    info_name = f"{app_prefix}/Info.plist"
    raw = zf.read(info_name)
    plist = plistlib.loads(raw)
    name = plist.get("CFBundleExecutable")
    if not name:
        raise SystemExit("Info.plist 缺少 CFBundleExecutable")
    return name


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--ipa", required=True)
    parser.add_argument("--framework", required=True, help="AXGameHook.framework 目录")
    parser.add_argument("--install-name", default="@executable_path/Frameworks/AXGameHook.framework/AXGameHook")
    parser.add_argument("--output", required=True)
    args = parser.parse_args()

    framework_dir = os.path.abspath(args.framework)
    if not os.path.isdir(framework_dir):
        raise SystemExit(f"framework 目录不存在: {framework_dir}")

    with zipfile.ZipFile(args.ipa) as zin:
        names = zin.namelist()
        app_prefix = find_app_prefix(names)
        executable = read_executable_name(zin, app_prefix)
        binary_name = f"{app_prefix}/{executable}"
        if binary_name not in names:
            raise SystemExit(f"找不到主二进制 {binary_name}")
        original = bytearray(zin.read(binary_name))

        changed = False
        for _cputype, offset, _size in slices(bytes(original)):
            if inject_slice(original, offset, args.install_name):
                changed = True
        if not changed:
            print("主二进制未修改（可能已注入）")

        framework_name = os.path.basename(framework_dir)
        added = []
        for root, _dirs, files in os.walk(framework_dir):
            for name in files:
                full = os.path.join(root, name)
                rel = os.path.relpath(full, framework_dir).replace(os.sep, "/")
                arcname = f"{app_prefix}/Frameworks/{framework_name}/{rel}"
                added.append((arcname, full))

        with zipfile.ZipFile(args.output, "w", zipfile.ZIP_DEFLATED) as zout:
            for info in zin.infolist():
                payload = zin.read(info.filename)
                if info.filename == binary_name:
                    payload = bytes(original)
                new_info = zipfile.ZipInfo(info.filename, date_time=info.date_time)
                new_info.external_attr = info.external_attr
                new_info.compress_type = zipfile.ZIP_DEFLATED
                zout.writestr(new_info, payload)

            for arcname, full in added:
                with open(full, "rb") as handle:
                    payload = handle.read()
                is_exec = "/" not in arcname.split("/")[-1] and not arcname.endswith((".plist", ".json"))
                new_info = zipfile.ZipInfo(arcname, date_time=(2026, 1, 1, 0, 0, 0))
                mode = 0o755 if is_exec else 0o644
                new_info.external_attr = (mode << 16) | 0o100000
                new_info.compress_type = zipfile.ZIP_DEFLATED
                zout.writestr(new_info, payload)

    size = os.path.getsize(args.output)
    print(f"写出 {args.output}（{size} 字节），framework 条目 {len(added)} 个")
    print(f"LC_LOAD_DYLIB = {args.install_name}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
