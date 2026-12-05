#!/bin/bash
# scripts/lib/common.sh — helper bersama untuk semua script port RS4.
# Dipakai dengan: . "$(dirname "$0")/lib/common.sh"

set -euo pipefail

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m  ok\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m  !!\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m ERR\033[0m %s\n' "$*" >&2; exit 1; }

PROJ_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DEVICEINFO="${PROJ_ROOT}/deviceinfo"
PREBUILT="${PROJ_ROOT}/prebuilt"
WORKDIR="${PROJ_ROOT}/workdir"
OUTDIR="${PROJ_ROOT}/out"
ADAPT_TOOLS_REPO="https://gitlab.com/ubports/porting/community-ports/halium-generic-adaptation-build-tools.git"

# Baca satu variabel dari deviceinfo tanpa mengeksekusi seluruh file di shell kita.
dev_var() {
    local key="$1"
    # shellcheck disable=SC1090
    ( set +u; . "$DEVICEINFO" >/dev/null 2>&1; printf '%s' "${!key:-}" )
}

require_cmds() {
    local missing=0 c
    for c in "$@"; do
        command -v "$c" >/dev/null 2>&1 || { warn "perintah tidak ada: $c"; missing=1; }
    done
    [ "$missing" -eq 0 ] || die "instal dependensi yang kurang lebih dulu (lihat docs/04-BUILD-GITHUB-ACTIONS.md)"
}

# Verifikasi sha256: verify_sha256 <file> <sha256>
verify_sha256() {
    local file="$1" want="$2" got
    got="$(sha256sum "$file" | awk '{print $1}')"
    [ "$got" = "$want" ] || die "sha256 mismatch untuk $file (dapat $got, harus $want)"
}

# Ekstrak kernel image dari boot.img. Memakai parser bawaan repo
# (scripts/unpack-bootimg.py) supaya tidak bergantung pada paket eksternal.
extract_kernel_from_bootimg() {
    local bootimg="$1" outdir="$2"
    [ -f "$bootimg" ] || die "boot.img tidak ada: $bootimg"
    mkdir -p "$outdir"
    python3 "${PROJ_ROOT}/scripts/unpack-bootimg.py" --out "$outdir" "$bootimg" >&2
}
