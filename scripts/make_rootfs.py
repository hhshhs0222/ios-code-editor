#!/usr/bin/env python3
"""Build a bootable Alpine aarch64 initramfs for the embedded QEMU engine.

Downloads the Alpine minirootfs and netboot kernel, adds a tiny /init that
mounts the pseudo filesystems and hands the serial console to a root shell,
then packs everything into a newc cpio archive.
"""
import gzip
import io
import os
import re
import shutil
import stat
import sys
import tarfile
import urllib.request

ALPINE = os.environ.get("ALPINE_VERSION", "v3.22")
BASE = f"https://dl-cdn.alpinelinux.org/alpine/{ALPINE}/releases/aarch64"
OUT = os.environ.get("OUT_DIR", "build/kernel")

INIT_SCRIPT = r"""#!/bin/busybox sh
export PATH=/sbin:/usr/sbin:/bin:/usr/bin
export HOME=/root
busybox mount -t proc none /proc
busybox mount -t sysfs none /sys
busybox mount -t devtmpfs none /dev 2>/dev/null
busybox mkdir -p /tmp
busybox mount -t tmpfs none /tmp 2>/dev/null
echo 127.0.0.1 localhost > /etc/hosts
busybox ip link set lo up 2>/dev/null
busybox ip link set eth0 up 2>/dev/null
busybox ip addr add 10.0.2.15/24 dev eth0 2>/dev/null
busybox ip route add default via 10.0.2.2 2>/dev/null
printf "nameserver 10.0.2.3\nnameserver 223.5.5.5\n" > /etc/resolv.conf
read -r rel < /etc/alpine-release 2>/dev/null
printf "
  MOUSTACHE Linux Â· aarch64 Â· Alpine %s

  ready Â· type commands, or press â¶ to run the file

" "${rel:-3}"
echo MSTREADY
exec /bin/sh -i < /dev/ttyAMA0 > /dev/ttyAMA0 2>&1
"""

# Directories that cost boot time and carry no runtime value on a serial console.
TRIM_DIRS = [
    "usr/share/man",
    "usr/share/doc",
    "usr/share/info",
    "usr/share/i18n",
    "usr/share/zoneinfo",
    "usr/share/gdb",
    "usr/lib/modules",
    "usr/lib/gcc",
    "usr/lib/python3.12",
    "usr/lib/python3",
    "var/cache/apk",
    "var/cache/misc",
]


def fetch(url, dest=None):
    print("download", url)
    req = urllib.request.Request(url, headers={"User-Agent": "moustache-build"})
    with urllib.request.urlopen(req) as r:
        data = r.read()
    if dest:
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        with open(dest, "wb") as f:
            f.write(data)
    return data


def latest_minirootfs():
    html = fetch(BASE + "/").decode(errors="replace")
    names = sorted(set(re.findall(r"alpine-minirootfs-[0-9.]+-aarch64\.tar\.gz", html)))
    if not names:
        raise SystemExit("cannot find minirootfs in listing")
    return BASE + "/" + names[-1]


def extract_rootfs(tar_path, root):
    if os.path.isdir(root):
        shutil.rmtree(root)
    os.makedirs(root)
    with tarfile.open(tar_path) as tar:
        for member in tar.getmembers():
            try:
                # Alpine's rootfs uses absolute symlinks (e.g. /usr/bin/yes ->
                # /bin/busybox); newer Pythons reject those by default.
                tar.extract(member, root, filter="fully_trusted")
            except TypeError:
                tar.extract(member, root)
            except (PermissionError, OSError):
                pass


def cpio_newc(entries, out_file, compress=False):
    """entries: list of (archive_name, source_path, forced_bytes or None)

    Uncompressed by default: on an interpreter-only engine the guest CPU has to
    execute the kernel's gunzip on every boot, which costs far more than reading
    a few extra megabytes.
    """
    ino = 1
    opener = gzip.open if compress else open
    with opener(out_file, "wb") as out:
        for name, src, data in entries:
            st = os.lstat(src) if src else None
            if data is not None:
                content = data
                mode = stat.S_IFREG | 0o755
                nlink = 1
            elif stat.S_ISLNK(st.st_mode):
                content = os.readlink(src).encode()
                mode = stat.S_IFLNK | 0o777
                nlink = 1
            elif stat.S_ISDIR(st.st_mode):
                content = b""
                mode = stat.S_IFDIR | (st.st_mode & 0o777)
                nlink = 2
            else:
                with open(src, "rb") as f:
                    content = f.read()
                mode = stat.S_IFREG | (st.st_mode & 0o777)
                nlink = 1

            name_bytes = name.encode() + b"\0"
            # newc fields: ino, mode, uid, gid, nlink, mtime, filesize,
            #              devmajor, devminor, rdevmajor, rdevminor, namesize, check
            fields = [ino, mode, 0, 0, nlink, 0, len(content), 0, 0, 0, 0, len(name_bytes), 0]
            header = "070701" + "".join("%08X" % f for f in fields)
            out.write(header.encode())
            out.write(name_bytes)
            pad = (-(110 + len(name_bytes))) % 4
            out.write(b"\0" * pad)
            out.write(content)
            data_pad = (-len(content)) % 4
            out.write(b"\0" * data_pad)
            ino += 1

        trailer = "070701" + "".join("%08X" % f for f in [0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 11, 0])
        out.write(trailer.encode())
        out.write(b"TRAILER!!!\0")
        out.write(b"\0" * 3)


def trim(root):
    freed = 0
    for rel in TRIM_DIRS:
        path = os.path.join(root, rel)
        if not os.path.isdir(path):
            continue
        for dirpath, _, filenames in os.walk(path):
            for fn in filenames:
                try:
                    freed += os.path.getsize(os.path.join(dirpath, fn))
                except OSError:
                    pass
        shutil.rmtree(path, ignore_errors=True)
    for rel in ("etc/motd", "etc/profile.d/color_prompt.sh"):
        path = os.path.join(root, rel)
        if os.path.exists(path):
            try:
                freed += os.path.getsize(path)
            except OSError:
                pass
            try:
                os.remove(path)
            except OSError:
                pass
    print("trimmed %.1f MB" % (freed / 1048576.0))


def main():
    os.makedirs(OUT, exist_ok=True)
    work = os.path.join(OUT, "work")
    os.makedirs(work, exist_ok=True)

    rootfs_tar = os.path.join(work, "minirootfs.tar.gz")
    if not os.path.exists(rootfs_tar):
        fetch(latest_minirootfs(), rootfs_tar)

    root = os.path.join(work, "root")
    extract_rootfs(rootfs_tar, root)

    kernel = os.path.join(OUT, "vmlinuz")
    if not os.path.exists(kernel):
        fetch(f"{BASE}/netboot/vmlinuz-virt", kernel)

    trim(root)

    init_path = os.path.join(root, "init")
    with open(init_path, "w") as f:
        f.write(INIT_SCRIPT)
    os.chmod(init_path, 0o755)

    entries = []
    for dirpath, dirnames, filenames in os.walk(root):
        rel = os.path.relpath(dirpath, root)
        arc = "" if rel == "." else rel
        if arc:
            entries.append((arc, dirpath, None))
        for fn in filenames:
            p = os.path.join(dirpath, fn)
            entries.append(((arc + "/" + fn).lstrip("/"), p, None))

    # /init must be overridden with the exact script bytes
    entries = [(n, s, d) for (n, s, d) in entries if n != "init"]
    entries.append(("init", init_path, INIT_SCRIPT.encode()))
    entries.sort(key=lambda e: e[0])

    out = os.path.join(OUT, "initramfs.cpio")
    cpio_newc(entries, out, compress=False)
    print("kernel:", kernel, os.path.getsize(kernel))
    print("initramfs:", out, os.path.getsize(out))


if __name__ == "__main__":
    main()
