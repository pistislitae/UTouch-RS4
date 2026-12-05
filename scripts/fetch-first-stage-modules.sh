#!/bin/bash
# scripts/fetch-first-stage-modules.sh — ambil modul FIRST-STAGE RS4 (yang masuk vendor_boot).
#
# Kenapa perlu skrip terpisah dari fetch-vendor-modules.sh:
#   * `vendor_dlkm/*.ko` (198) adalah modul non-boot-critical: tetap ada di partisi
#     /vendor saat boot, jadi TIDAK wajib ada di vendor_boot.
#   * `ramdisk/*.ko` (206) adalah modul yang HARUS dimuat sebelum rootfs bisa di-mount:
#     UFS, pinctrl, clk, PMIC/charger, DRM/panel, touch, USB musb.
#   Tanpa mereka: no storage, no display.
#
# Ukuran total ~28 MB mentah; dengan kompresi lz4 muat di vendor_boot 64 MiB.
#
# Pakai: ./scripts/fetch-first-stage-modules.sh [--ref sixteen] [--dest DIR]
set -euo pipefail
. "$(dirname "$0")/lib/common.sh"
. "$(dirname "$0")/lib/gh-fetch.sh"

REF="sixteen"; DEST=""
while [ $# -gt 0 ]; do
    case "$1" in
        --ref) REF="$2"; shift ;;
        --dest) DEST="$2"; shift ;;
        -h|--help) sed -n '2,16p' "$0"; exit 0 ;;
        *) die "argumen tidak dikenal: $1" ;;
    esac
    shift
done
DEST="${DEST:-$WORKDIR/first-stage-ko}"
mkdir -p "$DEST"
require_cmds curl python3

log "Listing modul ramdisk dari KimelaZX/device_itel_S666LN-kernel@$REF"
gh_tree_listing "KimelaZX/device_itel_S666LN-kernel" "$REF" "ramdisk/" "$WORKDIR/first-stage-list.txt"

N=$(wc -l < "$WORKDIR/first-stage-list.txt")
log "$N modul ($(du -sh "$DEST" 2>/dev/null | cut -f1) sudah ada) — mengunduh paralel 8"
export -f gh_raw_fetch
export GH_REPO="KimelaZX/device_itel_S666LN-kernel" GH_REF="$REF" DEST
xargs -a "$WORKDIR/first-stage-list.txt" -P8 -I{} bash -c '
  f="$1"; b=$(basename "$f")
  [ -s "$DEST/$b" ] || gh_raw_fetch "$GH_REPO" "$GH_REF" "$f" "$DEST/$b" \
      || echo "gagal: $f" >&2
' _ {}

# modules.load dari stock (urutan MTK penting: pinctrl -> clk -> pmic -> storage -> display)
gh_raw_fetch "KimelaZX/device_itel_S666LN-kernel" "$REF" "ramdisk/modules.load" \
    "$DEST/modules.load"
curl -fsSL -o "$DEST/modules.load.recovery" \
    "https://raw.githubusercontent.com/KimelaZX/device_itel_S666LN-kernel/$REF/ramdisk/modules.load.recovery" 2>/dev/null || true

TOT=$(find "$DEST" -name '*.ko' | wc -l)
MB=$(find "$DEST" -name '*.ko' -printf '%s\n' | awk '{s+=$1} END{printf "%.1f", s/1048576}')
ok "$TOT modul first-stage (${MB} MB) di $DEST"
[ "$TOT" -ge 180 ] || warn "jumlah modul lebih sedikit dari perkiraan (206) — cek koneksi"

python3 "${PROJ_ROOT}/scripts/koinfo.py" --summary "$DEST" || true
warn "Catatan: modul ini dari firmware 5.10.226. Kernel varian \"droidian\" (5.10.27x)
     tetap bisa memuatnya karena KMI/CRC-nya sama (0x7c24b32d); sufiks vermagic
     diabaikan bila CONFIG_MODVERSIONS aktif. Gate ABI tetap wajib lulus."
