#!/usr/bin/env python3
"""向 iOS Mach-O 可执行文件注入一条 LC_LOAD_DYLIB。

原理：64 位 Mach-O 的头部（mach_header_64 + load commands）与第一个
section 的文件偏移之间通常留有 10 KB 以上的空洞（Xcode 默认把 __TEXT
的第一个 section 对齐到 0x4000）。把新命令写进这段空洞，不需要移动
任何既有数据，也就不需要修正 segment/section/symtab 的文件偏移。

同时删掉 LC_CODE_SIGNATURE：头部被改过之后原签名必然失效，重签工具
（全能签 / ldid / codesign）会重新生成。

用法：
    python inject_dylib.py --binary AXProMax --dylib @executable_path/Frameworks/AXGameHook.framework/AXGameHook
    python inject_dylib.py --binary AXProMax --list
"""

from __future__ import annotations

import argparse
import struct
import sys

LC_REQ_DYLD = 0x80000000
LC_SEGMENT_64 = 0x19
LC_LOAD_DYLIB = 0xC
LC_CODE_SIGNATURE = 0x1D
LC_ID_DYLIB = 0xD

MH_MAGIC_64 = 0xFEEDFACF
FAT_MAGIC = 0xCAFEBABE
FAT_CIGAM = 0xBEBAFECA

SECTION_64_SIZE = 80
SEGMENT_64_SIZE = 72


def align(value: int, alignment: int) -> int:
    return (value + alignment - 1) // alignment * alignment


def slices(data: bytes):
    """返回 [(cputype, offset, size)]；thin 文件返回单元素。"""
    if len(data) < 8:
        raise ValueError("文件过小，不是 Mach-O")
    magic_be = struct.unpack_from(">I", data, 0)[0]
    if magic_be in (FAT_MAGIC, FAT_CIGAM):
        nfat = struct.unpack_from(">I", data, 4)[0]
        out = []
        for index in range(nfat):
            cputype, _sub, offset, size, _align = struct.unpack_from(
                ">iiIII", data, 8 + index * 20
            )
            out.append((cputype, offset, size))
        return out
    magic_le = struct.unpack_from("<I", data, 0)[0]
    if magic_le != MH_MAGIC_64:
        raise ValueError(f"不支持的 Mach-O magic: {magic_le:#x}")
    return [(None, 0, len(data))]


def read_commands(data: bytes, base: int):
    magic, _cpu, _sub, _filetype, ncmds, sizeofcmds, _flags, _res = struct.unpack_from(
        "<IiiIIIII", data, base
    )
    if magic != MH_MAGIC_64:
        raise ValueError(f"slice @{base:#x} 不是 64 位 Mach-O")
    commands = []
    cursor = base + 32
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", data, cursor)
        if cmdsize < 8:
            raise ValueError(f"load command 尺寸非法: {cmdsize}")
        commands.append((cmd, cmdsize, data[cursor : cursor + cmdsize]))
        cursor += cmdsize
    if cursor != base + 32 + sizeofcmds:
        raise ValueError("sizeofcmds 与命令长度之和不一致")
    return commands, sizeofcmds


def first_text_section_offset(commands) -> int:
    best = None
    for cmd, _size, raw in commands:
        if cmd != LC_SEGMENT_64:
            continue
        segname = raw[8:24].split(b"\x00", 1)[0].decode("ascii", "replace")
        if segname != "__TEXT":
            continue
        nsects = struct.unpack_from("<I", raw, 64)[0]
        for index in range(nsects):
            section = raw[SEGMENT_64_SIZE + index * SECTION_64_SIZE :]
            if len(section) < SECTION_64_SIZE:
                break
            offset = struct.unpack_from("<I", section, 48)[0]
            if offset > 0 and (best is None or offset < best):
                best = offset
    if best is None:
        raise ValueError("找不到 __TEXT 的 section 文件偏移")
    return best


def make_dylib_command(path: str) -> bytes:
    encoded = path.encode("utf-8") + b"\x00"
    cmdsize = align(24 + len(encoded), 8)
    header = struct.pack(
        "<IIIIII",
        LC_LOAD_DYLIB,
        cmdsize,
        24,  # name.offset
        2,  # timestamp
        0x00010000,  # current_version
        0x00010000,  # compatibility_version
    )
    return header + encoded + b"\x00" * (cmdsize - 24 - len(encoded))


def describe(data: bytes) -> None:
    for cputype, offset, size in slices(data):
        commands, sizeofcmds = read_commands(data, offset)
        print(f"slice cputype={cputype} offset={offset:#x} size={size:#x} ncmds={len(commands)} sizeofcmds={sizeofcmds}")
        for cmd, cmdsize, raw in commands:
            if cmd == LC_LOAD_DYLIB:
                name_off = struct.unpack_from("<I", raw, 8)[0]
                name = raw[name_off:].split(b"\x00", 1)[0].decode("utf-8", "replace")
                print(f"  LC_LOAD_DYLIB  {name}")
            elif cmd == LC_ID_DYLIB:
                name_off = struct.unpack_from("<I", raw, 8)[0]
                name = raw[name_off:].split(b"\x00", 1)[0].decode("utf-8", "replace")
                print(f"  LC_ID_DYLIB    {name}")
            elif cmd == LC_CODE_SIGNATURE:
                dataoff, datasize = struct.unpack_from("<II", raw, 8)
                print(f"  LC_CODE_SIGNATURE dataoff={dataoff:#x} size={datasize:#x}")


def inject_slice(data: bytearray, base: int, dylib: str) -> bool:
    commands, sizeofcmds = read_commands(bytes(data), base)
    first_data = first_text_section_offset(commands)
    header_end = 32 + sizeofcmds
    slack = first_data - header_end
    if slack < 0:
        raise ValueError("头部与首个 section 重叠，文件结构异常")

    existing = []
    for cmd, _size, raw in commands:
        if cmd == LC_LOAD_DYLIB:
            name_off = struct.unpack_from("<I", raw, 8)[0]
            existing.append(raw[name_off:].split(b"\x00", 1)[0].decode("utf-8", "replace"))
    if dylib in existing:
        print(f"已存在 LC_LOAD_DYLIB {dylib}，跳过")
        return False

    new_command = make_dylib_command(dylib)
    kept = [raw for cmd, _size, raw in commands if cmd != LC_CODE_SIGNATURE]
    new_commands = kept + [new_command]
    new_sizeofcmds = sum(len(raw) for raw in new_commands)

    if new_sizeofcmds > first_data:
        raise ValueError(
            f"头部空洞不足：需要 {new_sizeofcmds} 字节，只有 {first_data} 字节"
            f"（slack={slack}）。请用 -Wl,-headerpad_max_install_names 重新链接目标。"
        )

    struct.pack_into("<I", data, base + 16, len(new_commands))
    struct.pack_into("<I", data, base + 20, new_sizeofcmds)
    cursor = base + 32
    for raw in new_commands:
        data[cursor : cursor + len(raw)] = raw
        cursor += len(raw)
    data[cursor : base + first_data] = b"\x00" * (base + first_data - cursor)

    print(
        f"注入完成：ncmds {len(commands)} -> {len(new_commands)}，"
        f"sizeofcmds {sizeofcmds} -> {new_sizeofcmds}，空洞 {slack} 字节，"
        f"首 section @{first_data:#x}"
    )
    return True


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--binary", required=True)
    parser.add_argument("--dylib", help="写入 LC_LOAD_DYLIB 的路径，例如 @executable_path/Frameworks/AXGameHook.framework/AXGameHook")
    parser.add_argument("--output")
    parser.add_argument("--list", action="store_true")
    args = parser.parse_args()

    with open(args.binary, "rb") as handle:
        original = handle.read()
    data = bytearray(original)

    if args.list:
        describe(bytes(data))
        return 0
    if not args.dylib:
        parser.error("--dylib 必填（或用 --list 查看现有命令）")

    changed = False
    for _cputype, offset, _size in slices(bytes(data)):
        try:
            changed = inject_slice(data, offset, args.dylib) or changed
        except ValueError as error:
            print(f"slice @{offset:#x} 失败：{error}", file=sys.stderr)
            return 2

    if not changed:
        print("没有任何修改")
        return 0

    output = args.output or args.binary
    with open(output, "wb") as handle:
        handle.write(data)
    print(f"写出 {output}（{len(data)} 字节）")

    print("--- 复核 ---")
    with open(output, "rb") as handle:
        describe(handle.read())
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
