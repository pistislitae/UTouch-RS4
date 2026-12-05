#!/usr/bin/env python3
"""scripts/koinfo.py — baca vermagic + CRC versi dari file .ko TANPA butuh kmod.

Kenapa ada: `modprobe --dump-modversions` butuh kmod >= 27. Di CI minimal, di
container, atau di mesin porter yang tidak boleh install paket, kmod bisa absen.
Padahal verifikasi ABI (module_layout) adalah gate terpenting port ini.

Struktur yang dibaca:
  * section `__versions` -> pasangan (crc, name) untuk MODVERSIONS
  * section `__ksymtab*` / `.modinfo` -> string "vermagic=..."

Pakai:
  ./scripts/koinfo.py --vermagic workdir/vendor-ko/btif_drv.ko
  ./scripts/koinfo.py --crc module_layout workdir/vendor-ko/*.ko
  ./scripts/koinfo.py --summary workdir/vendor-ko      # ringkasan seluruh direktori
"""
import glob
import os
import struct
import sys

SHT_NOBITS = 8


class Elf:
    def __init__(self, path):
        self.path = path
        self.data = open(path, "rb").read()
        d = self.data
        if d[:4] != b"\x7fELF":
            raise ValueError("bukan ELF")
        if d[4] != 2:
            raise ValueError("bukan ELF64")
        self.le = d[5] == 1
        e = "<" if self.le else ">"
        (self.shoff,) = struct.unpack_from(e + "Q", d, 0x28)
        (self.shentsize,) = struct.unpack_from(e + "H", d, 0x3A)
        (self.shnum,) = struct.unpack_from(e + "H", d, 0x3C)
        (self.shstrndx,) = struct.unpack_from(e + "H", d, 0x3E)
        self.sections = []
        for i in range(self.shnum):
            off = self.shoff + i * self.shentsize
            name, stype, flags, addr, offset, size, link, info, align, entsize = \
                struct.unpack_from(e + "IIQQQQIIQQ", d, off)
            self.sections.append(dict(name_off=name, type=stype, offset=offset,
                                      size=size, link=link, entsize=entsize))
        strtab = self.sections[self.shstrndx]
        self.strtab = d[strtab["offset"]:strtab["offset"] + strtab["size"]]
        for s in self.sections:
            s["name"] = self._str(s["name_off"])

    def _str(self, off):
        end = self.strtab.find(b"\x00", off)
        return self.strtab[off:end].decode("latin1")

    def section(self, name):
        for s in self.sections:
            if s["name"] == name:
                return s
        return None

    def section_data(self, name):
        s = self.section(name)
        if not s or s["type"] == SHT_NOBITS:
            return b""
        return self.data[s["offset"]:s["offset"] + s["size"]]

    def modversions(self):
        """Kembalikan dict {symbol_name: crc_hex} dari section __versions."""
        sec = self.section("__versions")
        if not sec:
            return {}
        data = self.section_data("__versions")
        out = {}
        # struct modversion_info { unsigned long crc; char name[MODULE_NAME_LEN=56]; }
        rec = 8 + 56
        for i in range(len(data) // rec):
            crc, = struct.unpack_from(("Q" if self.le else ">Q"), data, i * rec)
            name = data[i * rec + 8:i * rec + 8 + 56].split(b"\x00")[0].decode("latin1")
            if name:
                out[name] = f"{crc:08x}"
        return out

    def modinfo(self, key):
        blob = self.section_data(".modinfo")
        for entry in blob.split(b"\x00"):
            if entry.startswith(key.encode() + b"="):
                return entry.split(b"=", 1)[1].decode("latin1")
        return None


def summarize(directory):
    kos = sorted(glob.glob(os.path.join(directory, "*.ko")))
    if not kos:
        print(f"tidak ada .ko di {directory}", file=sys.stderr)
        return 2
    vermagics, layouts = {}, {}
    for ko in kos:
        try:
            e = Elf(ko)
        except Exception as ex:                      # noqa: BLE001
            print(f"  lewati {os.path.basename(ko)}: {ex}", file=sys.stderr)
            continue
        vm = e.modinfo("vermagic") or "?"
        vermagics[vm] = vermagics.get(vm, 0) + 1
        crc = e.modversions().get("module_layout")
        if crc:
            layouts[crc] = layouts.get(crc, 0) + 1
    print(f"modul terbaca : {sum(vermagics.values())} / {len(kos)}")
    print("vermagic      :")
    for vm, n in sorted(vermagics.items(), key=lambda x: -x[1]):
        print(f"   {n:4d}  {vm}")
    print("module_layout :")
    for crc, n in sorted(layouts.items(), key=lambda x: -x[1]):
        print(f"   {n:4d}  0x{crc}")
    return 0


def main(argv):
    if len(argv) < 3:
        print(__doc__)
        return 1
    mode = argv[1]
    if mode == "--summary":
        return summarize(argv[2])
    if mode == "--vermagic":
        for p in argv[2:]:
            print(f"{Elf(p).modinfo('vermagic')}\t{p}")
        return 0
    if mode == "--crc":
        if len(argv) < 4:
            print("butuh nama simbol", file=sys.stderr)
            return 1
        sym = argv[2]
        for p in sorted(sum([glob.glob(a) for a in argv[3:]], [])):
            print(f"{(Elf(p).modversions().get(sym) or '-'):>10}  {os.path.basename(p)}")
        return 0
    print(f"mode tidak dikenal: {mode}", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
