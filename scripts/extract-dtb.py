#!/usr/bin/env python3
"""scripts/extract-dtb.py — ambil FDT mentah dari DTBO/DTB table (magic 0xd7b7ab1e).

Kenapa perlu:
  File `dtb/mt6789.dtb` di repo kernel RS4 BUKAN FDT (.dtb) mentah, melainkan
  **DTBO table** (header big-endian, magic 0xd7b7ab1e, page_size 2048) yang berisi
  satu entri FDT di offset 64. `mkbootimg` untuk boot header v4 butuh file FDT
  mentah (magic 0xd00dfeed), jadi harus diekstrak dulu.

Pakai:
  ./scripts/extract-dtb.py prebuilt/mt6789.dtb prebuilt/mt6789.fdt.dtb
  ./scripts/extract-dtb.py --info prebuilt/mt6789.dtb

Exit code: 0 sukses, 2 input bukan format yang dikenal, 3 tidak ada entri valid.
"""
import struct
import sys

DTBO_MAGIC = 0xD7B7AB1E
FDT_MAGIC = 0xD00DFEED


def read_table(path):
    data = open(path, "rb").read()
    if len(data) < 32:
        raise SystemExit(f"{path}: terlalu kecil untuk header DTBO")
    magic, total, hsize, esize, count, off = struct.unpack_from(">6I", data, 0)
    if magic != DTBO_MAGIC:
        return None, data
    entries = []
    for i in range(count):
        base = off + i * esize
        size, off_dt, did, rev = struct.unpack_from(">4I", data, base)
        blob = data[off_dt:off_dt + size]
        if len(blob) < 8 or struct.unpack_from(">I", blob, 0)[0] != FDT_MAGIC:
            raise SystemExit(f"{path}: entri {i} bukan FDT (offset {off_dt})")
        entries.append({"index": i, "size": size, "offset": off_dt, "id": did, "rev": rev, "blob": blob})
    return {"total": total, "header": hsize, "entry_size": esize, "count": count,
            "table_offset": off, "entries": entries, "filesize": len(data)}, data


def main(argv):
    if len(argv) < 3:
        print(__doc__)
        return 1
    if argv[1] == "--info":
        path = argv[2]
        tbl, data = read_table(path)
        if tbl is None:
            print(f"{path}: FDT mentah ({len(data)} bytes)")
            return 0
        print(f"{path}: DTBO table, {tbl['count']} entri, {tbl['filesize']} bytes (page {2048})")
        for e in tbl["entries"]:
            print(f"  entry {e['index']}: fdt={e['size']} bytes @ {e['offset']} id=0x{e['id']:x} rev=0x{e['rev']:x}")
        return 0

    src, dst = argv[1], argv[2]
    tbl, data = read_table(src)
    if tbl is None:
        if struct.unpack_from(">I", data, 0)[0] != FDT_MAGIC:
            print(f"{src}: bukan DTBO table maupun FDT", file=sys.stderr)
            return 2
        open(dst, "wb").write(data)  # sudah FDT mentah
        print(f"{src}: sudah FDT mentah -> {dst} ({len(data)} bytes)")
        return 0

    if tbl["count"] == 0:
        print(f"{src}: table tanpa entri", file=sys.stderr)
        return 3

    # Untuk RS4 hanya ada satu entri; bila kelak multi-entry, ambil entri id terkecil
    # (id 0x0 = base). Overlay model spesifik tetap ditangani oleh dtbo.img.
    entry = sorted(tbl["entries"], key=lambda e: e["id"])[0]
    open(dst, "wb").write(entry["blob"])
    print(f"{src}: ekstrak entry {entry['index']} -> {dst} ({entry['size']} bytes FDT)")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
