#!/bin/bash
# scripts/fetch-vendor-modules.sh — ambil 198 modul vendor_dlkm RS4 (prebuilt).
#
# Kenapa perlu:
#   * modul vendor (camera imgsensor, scp/adsp, dsb) tidak dibangun oleh kernel GKI;
#   * kernel tree memverifikasi ABI-nya (198 modul) — kita pakai set yang SAMA
#     sebagai referensi, supaya build UT dan gate ABI berbicara tentang hal yang sama;
#   * modul ini yang membuat kamera/audio-dsp berfungsi di Halium.
#
# Pakai: ./scripts/fetch-vendor-modules.sh [--ref sixteen]
set -euo pipefail
. "$(dirname "$0")/lib/common.sh"

REF="sixteen"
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

log "Listing modul dari KimelaZX/device_itel_S666LN-kernel@$REF"
curl -fsSL "https://api.github.com/repos/KimelaZX/device_itel_S666LN-kernel/git/trees/$REF?recursive=1" \
  | python3 -c '
import json,sys
t=json.load(sys.stdin)["tree"]
paths=[e["path"] for e in t if e["path"].startswith("vendor_dlkm/") and e["path"].endswith(".ko")]
print("\n".join(paths))
' > "$WORKDIR/vendor-ko-list.txt"

N=$(wc -l < "$WORKDIR/vendor-ko-list.txt")
log "$N modul ditemukan — mengunduh (raw, paralel 8)"
cat "$WORKDIR/vendor-ko-list.txt" | xargs -P8 -I{} sh -c '
  f="{}"; b=$(basename "$f")
  [ -s "'"$DEST"'/$b" ] || curl -fsSL -o "'"$DEST"'/$b" "https://raw.githubusercontent.com/KimelaZX/device_itel_S666LN-kernel/'"$REF"'/$f" || echo "gagal: $f" >&2
'
ok "$(find "$DEST" -name '*.ko' | wc -l) modul tersimpan di $DEST"

log "Verifikasi vermagic & ABI (module_layout harus 0x7c24b32d)"
require_cmds python3
python3 "${PROJ_ROOT}/scripts/koinfo.py" --summary "$DEST"

cat > "$DEST/README.txt" <<EOF
Modul vendor_dlkm prebuilt untuk itel RS4 (S666LN), sumber:
  KimelaZX/device_itel_S666LN-kernel @ $REF
Jumlah: $(find "$DEST" -name '*.ko' | wc -l)
Diunduh: $(date -u +%FT%TZ)
Dipakai oleh: scripts/prepare-modules.sh --vendor-ko-dir workdir/vendor-ko
Catatan: modul ini HANYA load pada kernel dengan module_layout = 0x7c24b32d.
EOF
ok "selesai"
