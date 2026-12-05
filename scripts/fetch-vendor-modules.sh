#!/bin/bash
# scripts/fetch-vendor-modules.sh — ambil 198 modul vendor_dlkm RS4 (prebuilt).
#
# Kenapa perlu:
#   * modul vendor (camera imgsensor, scp/adsp, dsb) tidak dibangun oleh kernel GKI;
#   * kernel tree memverifikasi ABI-nya (198 modul) — kita pakai set yang SAMA
#     sebagai referensi, supaya build UT dan gate ABI berbicara tentang hal yang sama;
#   * modul ini yang membuat kamera/audio-dsp berfungsi di Halium.
#
# Sumber yang dipakai (penting, pernah salah):
#   riza220201/device_itel_S666LN-kernel@lineage-23.2 — modul STOCK device ini,
#   vermagic 5.10.237-android12-9-gf280f42a626b = sama dengan KMI_EXPECT_VERMAGIC
#   di device.conf kernel. Repo KimelaZX/...@sixteen berisi set LAMA (5.10.226)
#   -> gate ABI menolaknya sebagai "wrong reference set" (itu benar, bukan bug).
#
# Pakai: ./scripts/fetch-vendor-modules.sh [--ref lineage-23.2]
set -euo pipefail
. "$(dirname "$0")/lib/common.sh"
. "$(dirname "$0")/lib/gh-fetch.sh"

REF="lineage-23.2"
while [ $# -gt 0 ]; do
    case "$1" in
        --ref) REF="$2"; shift ;;
        -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
        *) die "argumen tidak dikenal: $1" ;;
    esac
    shift
done

DEST="$WORKDIR/vendor-ko"
mkdir -p "$DEST"
require_cmds curl tar

log "Listing modul vendor_dlkm dari riza220201/device_itel_S666LN-kernel@$REF"
gh_tree_listing "riza220201/device_itel_S666LN-kernel" "$REF" "modules/vendor_dlkm/" "$WORKDIR/vendor-ko-list.txt"

N=$(wc -l < "$WORKDIR/vendor-ko-list.txt")
log "$N modul ditemukan — mengunduh (raw, paralel 8)"
export -f gh_raw_fetch
export GH_REPO="riza220201/device_itel_S666LN-kernel" GH_REF="$REF" DEST
xargs -a "$WORKDIR/vendor-ko-list.txt" -P8 -I{} bash -c '
  f="$1"; b=$(basename "$f")
  [ -s "$DEST/$b" ] || gh_raw_fetch "$GH_REPO" "$GH_REF" "$f" "$DEST/$b" \
      || echo "gagal: $f" >&2
' _ {}
ok "$(find "$DEST" -name '*.ko' | wc -l) modul tersimpan di $DEST"

log "Verifikasi vermagic & ABI (module_layout harus 0x7c24b32d)"
require_cmds python3
python3 "${PROJ_ROOT}/scripts/koinfo.py" --summary "$DEST"

cat > "$DEST/README.txt" <<EOF
Modul vendor_dlkm prebuilt untuk itel RS4 (S666LN), sumber:
  riza220201/device_itel_S666LN-kernel @ $REF
Jumlah: $(find "$DEST" -name '*.ko' | wc -l)
Diunduh: $(date -u +%FT%TZ)
Dipakai oleh: scripts/prepare-modules.sh --vendor-ko-dir workdir/vendor-ko
Catatan: modul ini HANYA load pada kernel dengan module_layout = 0x7c24b32d.
EOF
ok "selesai"
