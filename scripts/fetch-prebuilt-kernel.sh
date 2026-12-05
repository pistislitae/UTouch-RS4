#!/bin/bash
# scripts/fetch-prebuilt-kernel.sh — siapkan kernel untuk build UT.
#
# ⚠️ TEMUAN PENTING (diverifikasi, jangan diabaikan):
#   1) Repo riza220201/device_itel_S666LN-kernel@lineage-23.2 berisi modul stock,
#      dtb/, dtbo.img, dan prebuilt/Image.gz — tetapi Image di sana adalah kernel
#      stock (bukan kernel Halium), jadi mode "build" tetap wajib untuk rilis.
#   2) Kernel rilis Riza varian "vanilla" bisa diambil, TAPI **tidak bisa** boot
#      Halium. Config ter-embed-nya: USER_NS=n, PID_NS=n, DEVTMPFS=n, VT=n,
#      SECURITY_APPARMOR=n, SQUASHFS=n. Itu kernel Android, bukan kernel Halium.
#      -> Untuk boot UT wajib build varian "droidian" (scripts/build-kernel-gki.sh).
#   3) Kabar baiknya: config kernel RS4 ter-embed di dalam Image (IKCFG_ST/IKCFG_ED),
#      jadi `extract-config.sh` tidak butuh boot.img stock — cukup ambil dari Image
#      apa pun yang dibuat dengan config stock RS4 (termasuk rilis Riza).
#
# Pakai:
#   ./scripts/fetch-prebuilt-kernel.sh --rizaboot
#       unduh boot.img rilis Riza (v11) lalu ekstrak kernelnya ke prebuilt/Image.gz
#
#   ./scripts/fetch-prebuilt-kernel.sh --extract-config [Image]
#       ekstrak .config ter-embed -> workdir/stock.config
#
#   ./scripts/fetch-prebuilt-kernel.sh --boot <boot.img>
#       ekstrak kernel dari boot.img milik Anda (stock ROM / hasil build)
#
#   ./scripts/fetch-prebuilt-kernel.sh --check <Image.gz>
#       verifikasi format & versi
set -euo pipefail
. "$(dirname "$0")/lib/common.sh"

MODE=""; SRC=""
while [ $# -gt 0 ]; do
    case "$1" in
        --boot)           MODE=boot; SRC="$2"; shift ;;
        --rizaboot)       MODE=riza ;;
        --extract-config) MODE=cfg; SRC="${2:-}"; [ -n "${2:-}" ] && shift ;;
        --check)          MODE=check; SRC="$2"; shift ;;
        -h|--help)        sed -n '2,30p' "$0"; exit 0 ;;
        *) die "argumen tidak dikenal: $1" ;;
    esac
    shift
done

mkdir -p "$PREBUILT" "$WORKDIR"

verify_kernel() {
    local img="$1"
    [ -f "$img" ] || die "file tidak ada: $img"
    if head -c 2 "$img" | od -An -tx1 | grep -q "1f 8b"; then
        ok "format: gzip (KERNEL_FMT=gzip)"
    else
        warn "bukan gzip — cek apakah Image mentah / lz4"
    fi
    python3 - "$img" <<'PYVER'
import gzip, re, sys
d = open(sys.argv[1], 'rb').read()
if d[:2] == b'\x1f\x8b':
    d = gzip.decompress(d)
m = re.search(rb'5\.10\.[0-9]{1,4}[^\x00 \n]{0,40}', d)
print("  versi :", m.group(0).decode('latin1') if m else "tidak terdeteksi")
for k in (b'IKCFG_ST', b'apparmor', b'devtmpfs', b'squashfs', b'erofs'):
    print(f"  {k.decode():10s}: {'ada' if k in d else 'TIDAK'}")
PYVER
    # Kalau config ter-embed tersedia, langsung nilai kesiapan Halium-nya.
    if python3 - "$img" <<'PYHAL'
import gzip, sys, io
d = open(sys.argv[1], 'rb').read()
if d[:2] == b'\x1f\x8b':
    d = gzip.decompress(d)
s = d.find(b'IKCFG_ST'); e = d.find(b'IKCFG_ED')
if s < 0 or e < 0:
    raise SystemExit(1)
cfg = gzip.decompress(d[s+8:e]).decode('latin1')
need = ['CONFIG_USER_NS=y','CONFIG_PID_NS=y','CONFIG_DEVTMPFS=y','CONFIG_VT=y',
        'CONFIG_SECURITY_APPARMOR=y','CONFIG_ANDROID_BINDERFS=y']
miss = [n for n in need if n not in cfg]
if miss:
    print("  HALIUM : TIDAK siap, kurang:", ", ".join(m.split('=')[0] for m in miss))
else:
    print("  HALIUM : siap (USER_NS/PID_NS/DEVTMPFS/VT/APPARMOR/BINDERFS aktif)")
raise SystemExit(0)
PYHAL
    then :; else warn "config tidak ter-embed — jalankan ./scripts/check-halium-config.sh setelah build"; fi
}

extract_config_to() {  # $1 = Image path, $2 = output .config
    python3 - "$1" "$2" <<'PYCFG'
import gzip, sys
data = open(sys.argv[1], 'rb').read()
if data[:2] == b'\x1f\x8b':
    data = gzip.decompress(data)
s = data.find(b'IKCFG_ST'); e = data.find(b'IKCFG_ED')
if s < 0 or e < 0:
    raise SystemExit("config tidak ter-embed (CONFIG_IKCONFIG tidak aktif pada Image ini)")
cfg = gzip.decompress(data[s + 8:e]).decode('latin1')
open(sys.argv[2], 'w').write(cfg)
print(f"config diekstrak: {len(cfg)} byte, {len(cfg.splitlines())} baris -> {sys.argv[2]}")
PYCFG
}

case "$MODE" in
    boot)
        require_cmds python3
        log "Ekstrak kernel dari $SRC"
        rm -rf "$WORKDIR/boot-extract"
        extract_kernel_from_bootimg "$SRC" "$WORKDIR/boot-extract"
        [ -f "$WORKDIR/boot-extract/kernel" ] || die "kernel tidak ada di hasil unpack"
        cp -f "$WORKDIR/boot-extract/kernel" "$PREBUILT/Image.gz"
        verify_kernel "$PREBUILT/Image.gz"
        ok "menulis $PREBUILT/Image.gz ($(stat -c %s "$PREBUILT/Image.gz") bytes)"
        ;;
    riza)
        require_cmds curl python3
        URL="https://github.com/riza220201/itel-rs4-kernel/releases/download/v11/ItelRS4-boot-vanilla-20261116.img"
        DEST="$WORKDIR/ItelRS4-boot-vanilla-20261116.img"
        if [ ! -f "$DEST" ]; then
            log "Download $URL"
            curl -fL --retry 3 -o "$DEST" "$URL"
        fi
        "$0" --boot "$DEST"
        extract_config_to "$PREBUILT/Image.gz" "$WORKDIR/stock.config" || true
        warn "Kernel ini varian 'vanilla' (Android): TIDAK ada USER_NS/DEVTMPFS/VT/APPARMOR."
        warn "Bangun varian 'droidian' untuk boot Ubuntu Touch:
     ./scripts/build-kernel-gki.sh --from-boot \$DEST"
        ;;
    cfg)
        IMG="${SRC:-$PREBUILT/Image.gz}"
        [ -f "$IMG" ] || die "Image belum ada: $IMG (jalankan --rizaboot dulu)"
        require_cmds python3
        extract_config_to "$IMG" "$WORKDIR/stock.config"
        ok "selanjutnya: ./scripts/check-halium-config.sh $WORKDIR/stock.config"
        ;;
    check)
        verify_kernel "$SRC"
        ;;
    *)
        echo "Pakai: $0 [--rizaboot | --boot <boot.img> | --extract-config [Image] | --check <Image.gz>]" >&2
        exit 1
        ;;
esac
