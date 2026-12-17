#!/usr/bin/env python3
"""Copy only the frameworks the aarch64 QEMU engine actually links against.

The engine ships as a dynamic framework set; resolving the dependency graph and
copying just that closure keeps the IPA small (and every framework gets
re-signed by the packaging step).
"""
import os
import shutil
import struct
import sys

LOAD_COMMANDS = {0xC, 0x18, 0x1F, 0x20, 0x8000001F, 0x80000023}


def load_dylibs(path):
    try:
        with open(path, "rb") as f:
            data = f.read()
    except OSError:
        return []
    if len(data) < 32 or data[:4] != b"\xcf\xfa\xed\xfe":
        return []
    ncmds = struct.unpack("<I", data[16:20])[0]
    off = 32
    out = []
    for _ in range(ncmds):
        if off + 8 > len(data):
            break
        cmd, size = struct.unpack("<II", data[off:off + 8])
        if cmd in LOAD_COMMANDS and size > 12:
            nameoff = struct.unpack("<I", data[off + 8:off + 12])[0]
            end = min(off + size, len(data))
            if off + nameoff < end:
                name = data[off + nameoff:end].split(b"\0")[0].decode(errors="replace")
                out.append(name)
        off += size
    return out


def framework_name(install_name):
    if "/" not in install_name:
        return None
    if not install_name.startswith("@rpath/"):
        return None
    rest = install_name[len("@rpath/"):]
    parts = rest.split("/")
    if not parts or not parts[0].endswith(".framework"):
        return None
    return parts[0][:-len(".framework")]


def main():
    if len(sys.argv) < 3:
        print("usage: collect_frameworks.py <app_dir> <out_dir> [seed...]")
        return 1
    app_dir = sys.argv[1]
    out_dir = sys.argv[2]
    seeds = sys.argv[3:] or ["qemu-aarch64-softmmu"]

    fw_dir = os.path.join(app_dir, "Frameworks")
    os.makedirs(out_dir, exist_ok=True)

    queue = list(seeds)
    seen = set()
    while queue:
        name = queue.pop()
        if name in seen:
            continue
        seen.add(name)
        src = os.path.join(fw_dir, name + ".framework")
        if not os.path.isdir(src):
            print("missing framework:", name)
            continue
        binary = os.path.join(src, name)
        for dep in load_dylibs(binary):
            dep_name = framework_name(dep)
            if dep_name and dep_name not in seen:
                queue.append(dep_name)
        dst = os.path.join(out_dir, name + ".framework")
        if os.path.isdir(dst):
            shutil.rmtree(dst)
        shutil.copytree(src, dst, symlinks=True)
        sig = os.path.join(dst, "_CodeSignature")
        if os.path.isdir(sig):
            shutil.rmtree(sig)

    print("copied:", ", ".join(sorted(seen)))
    total = 0
    for n in sorted(seen):
        p = os.path.join(out_dir, n + ".framework", n)
        if os.path.exists(p):
            total += os.path.getsize(p)
    print("total bytes: %.1f MB" % (total / 1048576.0))
    return 0


if __name__ == "__main__":
    sys.exit(main())
