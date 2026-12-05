#!/bin/bash
# scripts/fetch-dt.sh — ambil DTB + DTBO prebuilt RS4 dan siapkan FDT mentah.
#
# Kenapa prebuilt: DTS spesifik RS4 (panel, touch, camera) ada di source kernel
# MediaTek/Itel yang tidak dipublikasikan. dtb/dtbo hanya bergantung pada hardware,
# bukan versi kernel, jadi aman dipakai lintas kernel 5.10.
#
# Temuan penting: `dtb/mt6789.dtb` di repo itu adalah DTBO **table**, bukan FDT mentah.
# mkbootimg header v4 butuh FDT mentah -> diekstrak ke prebuilt/mt6789.fdt.dtb.
#
# Pakai: ./scripts/fetch-dt.sh [--ref lineage-23.2]
set -euo pipefail
. "$(dirname "$0")/lib/common.sh"

REF="lineage-23.2"
while [ $# -gt 0 ]; do
    case "$1" in
        --ref) REF="$2"; shift ;;
        -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
        *) die "argumen tidak dikenal: $1" ;;
    esac
    shift
done

BASE="https://raw.githubusercontent.com/riza220201/device_itel_S666LN-kernel/${REF}"
mkdir -p "$PREBUILT"
require_cmds curl sha256sum python3

log "Download dtb + dtbo (ref=$REF)"
curl -fsSL -o "${PREBUILT}/mt6789.dtb" "${BASE}/dtb/mt6789.dtb"
curl -fsSL -o "${PREBUILT}/dtbo.img"   "${BASE}/dtbo.img"

log "Inspeksi format"
python3 "${PROJ_ROOT}/scripts/extract-dtb.py" --info "${PREBUILT}/mt6789.dtb"
python3 "${PROJ_ROOT}/scripts/extract-dtb.py" --info "${PREBUILT}/dtbo.img"

log "Ekstrak FDT mentah untuk boot.img (header v4 butuh FDT, bukan DTBO table)"
python3 "${PROJ_ROOT}/scripts/extract-dtb.py" "${PREBUILT}/mt6789.dtb" "${PREBUILT}/mt6789.fdt.dtb"

# Sanity: FDT valid + berisi platform mt6789
python3 - "${PREBUILT}/mt6789.fdt.dtb" <<'PY'
import struct, sys
d = open(sys.argv[1], 'rb').read()
m, tot = struct.unpack_from('>2I', d, 0)
assert m == 0xD00DFEED, "bukan FDT"
assert tot == len(d), f"ukuran FDT tidak konsisten ({tot} vs {len(d)})"
assert b'mediatek,MT6789' in d, "FDT tidak berisi compatible mediatek,MT6789"
print(f"  ok FDT {len(d)} bytes, compatible mediatek,MT6789 ditemukan")
PY

# Catat checksum untuk pinning
sha256sum "${PREBUILT}/mt6789.dtb" "${PREBUILT}/dtbo.img" "${PREBUILT}/mt6789.fdt.dtb" \
    | tee "${PREBUILT}/dt.sha256"
ok "siap: prebuilt/mt6789.fdt.dtb (untuk boot.img) + prebuilt/dtbo.img (partisi dtbo)"
warn "Catatan: model RS4 dipilih lewat DTBO overlay saat boot. Jangan mengganti dtbo.img
     dengan milik device lain — panel/touch akan salah dan layar bisa mati."
