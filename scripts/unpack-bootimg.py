#!/usr/bin/env python3
"""scripts/unpack-bootimg.py — parser Android boot/vendor_boot image (header v0–v4).

Kenapa ada: `unpack_bootimg.py` (AOSP) sering tidak tersedia (paket pip tidak resmi,
di container/CI bisa absen). Skrip ini cukup untuk kebutuhan port ini:
  * membaca header (versi, cmdline, os_version/patch, pagesize)
  * memisahkan kernel / ramdisk / dtb ke file
  * mengekstrak kernel gzip bila perlu

Pakai:
  ./scripts/unpack-bootimg.py --info   boot.img
  ./scripts/unpack-bootimg.py --out DIR boot.img
  ./scripts/unpack-bootimg.py --kernel-only --out DIR boot.img
"""
import os
import struct
import sys

BOOT_MAGIC = b"ANDROID!"
VENDOR_BOOT_MAGIC = b"VNDRBOOT"


def page_align(n, page):
    return (n + page - 1) // page * page


def parse_boot(d):
    magic = d[:8]
    if magic == VENDOR_BOOT_MAGIC:
        return parse_vendor_boot(d)
    if magic != BOOT_MAGIC:
        raise SystemExit("bukan boot image (magic bukan ANDROID!/VNDRBOOT)")

    (kernel_size, ramdisk_size, os_version, header_size) = struct.unpack_from("<4I", d, 8)
    (header_version,) = struct.unpack_from("<I", d, 0x28)
    cmdline = d[0x2C:0x2C + 1536].split(b"\x00")[0].decode("latin1")
    info = {
        "type": "boot", "header_version": header_version, "kernel_size": kernel_size,
        "ramdisk_size": ramdisk_size, "header_size": header_size, "cmdline": cmdline,
        "os_version": os_version,
    }
    page = 2048 if header_version <= 1 else 4096
    if header_version >= 3:
        # v3/v4: tambahan field setelah cmdline
        (page_size,) = struct.unpack_from("<I", d, 0x2C + 1536)
        info["page_size"] = page_size
        page = page_size or page
        if header_version >= 4:
            (vbc_size,) = struct.unpack_from("<I", d, 0x2C + 1536 + 4)
            info["vendor_bootconfig_size"] = vbc_size
    info["page_size"] = page

    off = page_align(header_size, page)
    info["kernel_offset"] = off
    info["kernel"] = d[off:off + kernel_size]
    off2 = page_align(off + kernel_size, page)
    info["ramdisk_offset"] = off2
    info["ramdisk"] = d[off2:off2 + ramdisk_size]
    off3 = page_align(off2 + ramdisk_size, page)
    rest = d[off3:]
    # v4 dengan BOARD_INCLUDE_DTB_IN_BOOTIMG: FDT menempel setelah ramdisk
    dtb = None
    if len(rest) > 8 and struct.unpack_from(">I", rest, 0)[0] == 0xD00DFEED:
        (tot,) = struct.unpack_from(">I", rest, 4)
        dtb = rest[:tot]
    info["dtb"] = dtb
    info["os_version_str"] = decode_os_version(os_version)
    return info


def parse_vendor_boot(d):
    """Layout vendor_boot header v3/v4 (AOSP mkbootimg write_vendor_boot_header):
       magic[8] header_version[4] page_size[4] kernel_addr[4] ramdisk_addr[4]
       vendor_ramdisk_size[4] cmdline[2048] tags_addr[4] board[16] header_size[4]
       dtb_size[4] dtb_addr[8]  (v4:) ramdisk_table_size[4] entry_num[4]
                                    entry_size[4] (v4.0: +table_entry_num[4])
    Catatan: urutannya dtb_size LALU dtb_addr (8 byte) — bukan sebaliknya, dan ada
    board[16] + header_size[4] sebelum dtb. Salah membaca ini membuat DTB tampak
    0 byte dan offset ramdisk melenceng.
    """
    VENDOR_BOOT_ARGS_SIZE = 2048
    VENDOR_BOOT_NAME_SIZE = 16
    (header_version, page_size, kernel_addr, ramdisk_addr,
     vendor_ramdisk_size) = struct.unpack_from("<5I", d, 8)
    pos = 8 + 20
    cmdline = d[pos:pos + VENDOR_BOOT_ARGS_SIZE].split(b"\x00")[0].decode("latin1")
    pos += VENDOR_BOOT_ARGS_SIZE
    (tags_addr,) = struct.unpack_from("<I", d, pos); pos += 4
    board = d[pos:pos + VENDOR_BOOT_NAME_SIZE].split(b"\x00")[0].decode("latin1"); pos += VENDOR_BOOT_NAME_SIZE
    (header_size,) = struct.unpack_from("<I", d, pos); pos += 4
    dtb_size, = struct.unpack_from("<I", d, pos); pos += 4
    dtb_addr, = struct.unpack_from("<Q", d, pos); pos += 8
    info = {"type": "vendor_boot", "header_version": header_version,
            "page_size": page_size, "vendor_ramdisk_size": vendor_ramdisk_size,
            "cmdline": cmdline, "kernel_addr": hex(kernel_addr),
            "ramdisk_addr": hex(ramdisk_addr), "tags_addr": hex(tags_addr),
            "board": board, "header_size": header_size,
            "dtb_size": dtb_size, "dtb_addr": hex(dtb_addr)}
    if header_version >= 4:
        table_size, entry_num, entry_size = struct.unpack_from("<3I", d, pos); pos += 12
        info.update(ramdisk_table_size=table_size, ramdisk_table_num=entry_num,
                    ramdisk_table_entry_size=entry_size)
    off = page_align(header_size or 2128, page_size)
    info["ramdisk_offset"] = off
    info["vendor_ramdisk"] = d[off:off + vendor_ramdisk_size]
    dtb_off = page_align(off + vendor_ramdisk_size, page_size)
    info["dtb"] = d[dtb_off:dtb_off + dtb_size] if dtb_size else None
    return info


def decode_os_version(v):
    a = (v >> 25) & 0x7F
    b = (v >> 18) & 0x7F
    c = (v >> 11) & 0x7F
    y = ((v >> 4) & 0x7F) + 2000
    m = v & 0xF
    return f"Android {a}.{b}.{c} / patch {y:04d}-{m:02d}"


def main(argv):
    args = argv[1:]
    mode = "info"
    outdir = "."
    files = []
    i = 0
    while i < len(args):
        a = args[i]
        if a in ("--info", "--out", "--kernel-only"):
            mode = a[2:].replace("-", "_")
            if mode == "out":
                i += 1
                outdir = args[i] if i < len(args) else "."
        elif a in ("-h", "--help"):
            print(__doc__)
            return 0
        else:
            files.append(a)
        i += 1
    if not files:
        print(__doc__)
        return 1
    target = files[0]

    d = open(target, "rb").read()
    info = parse_boot(d)

    print(f"file            : {target}")
    print(f"type            : {info['type']}")
    print(f"header_version  : {info['header_version']}")
    print(f"page_size       : {info['page_size']}")
    if info["type"] == "boot":
        print(f"kernel          : {info['kernel_size']} bytes @ {info['kernel_offset']}")
        print(f"ramdisk         : {info['ramdisk_size']} bytes")
        print(f"dtb             : {len(info['dtb']) if info['dtb'] else 0} bytes")
        print(f"os              : {info['os_version_str']}")
    else:
        print(f"vendor_ramdisk  : {info['vendor_ramdisk_size']} bytes @ {info['ramdisk_offset']}")
        print(f"dtb             : {info['dtb_size']} bytes @ {info['dtb_addr']}")
        print(f"board           : {info.get('board')!r}  header_size: {info.get('header_size')}")
        if "ramdisk_table_num" in info:
            print(f"ramdisk table   : {info['ramdisk_table_num']} entri x {info['ramdisk_table_entry_size']} B")
    print(f"cmdline         : {info['cmdline']!r}")

    if mode in ("out", "kernel_only"):
        os.makedirs(outdir, exist_ok=True)
        if info["type"] == "boot":
            k = info["kernel"]
            open(os.path.join(outdir, "kernel"), "wb").write(k)
            print(f"\n-> {outdir}/kernel ({len(k)} bytes, magic {k[:2].hex()})")
            if mode == "out" and info["ramdisk"]:
                open(os.path.join(outdir, "ramdisk"), "wb").write(info["ramdisk"])
                print(f"-> {outdir}/ramdisk ({len(info['ramdisk'])} bytes)")
            if mode == "out" and info["dtb"]:
                open(os.path.join(outdir, "dtb"), "wb").write(info["dtb"])
                print(f"-> {outdir}/dtb ({len(info['dtb'])} bytes)")
        else:
            vr = info["vendor_ramdisk"]
            open(os.path.join(outdir, "vendor_ramdisk"), "wb").write(vr)
            print(f"\n-> {outdir}/vendor_ramdisk ({len(vr)} bytes)")
            if mode == "out" and info.get("dtb"):
                open(os.path.join(outdir, "dtb"), "wb").write(info["dtb"])
                print(f"-> {outdir}/dtb ({len(info['dtb'])} bytes, magic {info['dtb'][:4].hex()})")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
