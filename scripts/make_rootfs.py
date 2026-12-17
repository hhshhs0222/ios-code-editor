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
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export HOME=/root
/bin/busybox mount -t proc none /proc
/bin/busybox mount -t sysfs none /sys
/bin/busybox mount -t devtmpfs none /dev 2>/dev/null
/bin/busybox mkdir -p /dev/pts /tmp /run /root /mnt
/bin/busybox mount -t devpts none /dev/pts 2>/dev/null
/bin/busybox mount -t tmpfs none /tmp 2>/dev/null
/bin/busybox mount -t tmpfs none /run 2>/dev/null
/bin/busybox hostname moustache
echo 127.0.0.1 localhost > /etc/hosts
echo moustache > /etc/hostname
echo "nameserver 10.0.2.3" > /etc/resolv.conf
/bin/busybox ip link set lo up 2>/dev/null
/bin/busybox ip link set eth0 up 2>/dev/null
/bin/busybox udhcpc -i eth0 -q -n -t 4 -b 2>/dev/null
echo ""
echo "  MOUSTACHE Linux  ·  aarch64  ·  Alpine $(cat /etc/alpine-release 2>/dev/null)"
echo "  真内核 $(uname -r)  ·  内存 $(free -m | awk 'NR==2{print $2}') MB  ·  $(nproc) 核"
echo ""
echo "  左边写代码，点 ▶ 运行；这里也可以直接敲命令。"
echo ""
echo MSTREADY
exec /bin/sh -i < /dev/ttyAMA0 > /dev/ttyAMA0 2>&1
"""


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


def cpio_newc(entries, out_file):
    """entries: list of (archive_name, source_path, forced_bytes or None)"""
    ino = 1
    with gzip.open(out_file, "wb", compresslevel=9) as out:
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

    out = os.path.join(OUT, "initramfs.cpio.gz")
    cpio_newc(entries, out)
    print("kernel:", kernel, os.path.getsize(kernel))
    print("initramfs:", out, os.path.getsize(out))


if __name__ == "__main__":
    main()
