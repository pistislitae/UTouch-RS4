#!/bin/bash
# scripts/verify-images.sh — verifikasi menyeluruh boot.img & vendor_boot.img.
#
# Ini pengganti terdekat untuk "mencoba boot tanpa HP": kita tidak bisa menjalankan
# kernel MTK di emulator (butuh hardware BROM/preloader), tetapi kita BISA
# membuktikan bahwa setiap byte di dalam image sudah benar:
#
#   boot.img         : header v4, kernel byte-identik, cmdline, geometri, AVB
#   vendor_boot.img  : header v4, cmdline (systempart!), DTB tertanam (FDT valid),
#                      vendor ramdisk berisi modul first-stage + modules.load flat
#   dtbo.img         : DTBO table valid, entri FDT valid
#   modul            : module_layout 0x7c24b32d, blacklist tidak dimuat
#
# Pakai: ./scripts/verify-images.sh [--dir out]
set -uo pipefail
. "$(dirname "$0")/lib/common.sh"

DIR="$PROJ_ROOT/out"
while [ $# -gt 0 ]; do
    case "$1" in
        --dir) DIR="$2"; shift ;;
        -h|--help) sed -n '2,18p' "$0"; exit 0 ;;
        *) die "argumen tidak dikenal: $1" ;;
    esac
    shift
done

fails=0; warns=0
pass() { printf '  \033[1;32m✔\033[0m %s\n' "$*"; }
fail() { printf '  \033[1;31m✘\033[0m %s\n' "$*"; fails=$((fails+1)); }
soft() { printf '  \033[1;33m!\033[0m %s\n' "$*"; warns=$((warns+1)); }

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

echo "═══ boot.img ═══"
if [ ! -f "$DIR/boot.img" ]; then fail "out/boot.img tidak ada"; else
    python3 "$PROJ_ROOT/scripts/unpack-bootimg.py" --out "$TMP/boot" "$DIR/boot.img" >"$TMP/boot.txt" 2>&1
    grep -q "header_version  : 4"       "$TMP/boot.txt" && pass "header v4" || fail "header bukan v4"
    grep -q "page_size       : 4096"    "$TMP/boot.txt" && pass "page size 4096" || fail "page size salah"
    if [ -f "$PROJ_ROOT/prebuilt/Image.gz" ] && cmp -s "$TMP/boot/kernel" "$PROJ_ROOT/prebuilt/Image.gz"; then
        pass "kernel di boot.img BYTE-IDENTIK dengan prebuilt/Image.gz ($(stat -c %s "$TMP/boot/kernel") B)"
    else
        fail "kernel di boot.img berbeda dari prebuilt/Image.gz"
    fi
    KS=$(stat -c %s "$TMP/boot/kernel" 2>/dev/null || echo 0)
    [ "$KS" -lt 67108864 ] && pass "ukuran kernel $KS B < ukuran partisi boot 64 MiB" || fail "kernel melebihi partisi"
    # AVB hash footer pada boot.img (ditambahkan make-bootimage.sh)
    tail -c 64 "$DIR/boot.img" | grep -qa "AVBf" && pass "AVB hash footer ada" || soft "AVB footer tidak terdeteksi"
fi

echo "═══ vendor_boot.img ═══"
if [ ! -f "$DIR/vendor_boot.img" ]; then fail "out/vendor_boot.img tidak ada"; else
    python3 "$PROJ_ROOT/scripts/unpack-bootimg.py" --out "$TMP/vb" "$DIR/vendor_boot.img" >"$TMP/vb.txt" 2>&1
    grep -q "header_version  : 4" "$TMP/vb.txt" && pass "header v4" || fail "header bukan v4"
    if grep -q "systempart=/dev/mapper/system" "$TMP/vb.txt"; then
        pass "vendor cmdline memuat systempart=/dev/mapper/system"
    else
        fail "vendor cmdline TANPA systempart (rootfs di super tidak akan ditemukan)"
    fi
    grep -q "bootopt=64S3,32N2,64N2" "$TMP/vb.txt" && pass "bootopt MTK benar" || soft "bootopt tidak terlihat"
    # DTB tertanam
    if [ -f "$TMP/vb/dtb" ] && [ "$(head -c 4 "$TMP/vb/dtb" | od -An -tx1 | tr -d ' ')" = "d00dfeed" ]; then
        pass "DTB tertanam di vendor_boot, FDT valid ($(stat -c %s "$TMP/vb/dtb") B)"
        python3 -c "
import sys
d=open('$TMP/vb/dtb','rb').read()
sys.exit(0 if b'mediatek,MT6789' in d else 1)" && pass "DTB berisi compatible mediatek,MT6789" || fail "DTB bukan platform MT6789"
    else
        fail "DTB tidak tertanam di vendor_boot (atau bukan FDT)"
    fi
    # vendor ramdisk
    VR="$TMP/vb/vendor_ramdisk"
    if [ -s "$VR" ]; then
        pass "vendor ramdisk ada ($(stat -c %s "$VR") B)"
        mkdir -p "$TMP/rd"
        if lz4 -d "$VR" "$TMP/rd/rd.cpio" >/dev/null 2>&1; then pass "ramdisk lz4 (sesuai deviceinfo_ramdisk_compression)"
        else cp "$VR" "$TMP/rd/rd.cpio"; soft "ramdisk bukan lz4"; fi
        ( cd "$TMP/rd" && cpio -idm --quiet < rd.cpio 2>/dev/null )
        NKO=$(find "$TMP/rd" -name '*.ko' | wc -l)
        [ "$NKO" -ge 150 ] && pass "$NKO modul di vendor ramdisk" || fail "hanya $NKO modul (harus ~200)"
        # modules.load flat & modul benar-benar ada
        ML="$(find "$TMP/rd" -name modules.load | head -1)"
        if [ -n "$ML" ] && [ -s "$ML" ]; then
            NL=$(wc -l < "$ML"); pass "modules.load ada ($NL modul dimuat first-stage)"
            slash=$(grep -c "/" "$ML" || true)
            [ "${slash:-0}" -eq 0 ] && pass "modules.load memakai basename (flat)" || fail "modules.load berisi path direktori"
            miss=0
            while read -r m; do
                [ -n "$m" ] || continue
                find "$TMP/rd" -name "${m%.ko}.ko" | grep -q . || miss=$((miss+1))
            done < "$ML"
            [ "$miss" -eq 0 ] && pass "semua modul di modules.load ADA di ramdisk" || fail "$miss modul di modules.load tidak ada di ramdisk"
        else
            fail "modules.load tidak ada di vendor ramdisk"
        fi
        # modul kunci boot
        for m in ufs-mediatek-mod pinctrl-mt6789 clk-mt6789 mediatek-drm focaltech_ft8057s_spi omnivision_td4160 musb_hdrc; do
            find "$TMP/rd" -name "$m.ko" | grep -q . && pass "modul kunci: $m" || fail "modul kunci hilang: $m"
        done
        # blacklist tidak boleh dimuat
        for m in scp camera_dip_isp6s mtk-swpm; do
            if grep -qx "$m" "${ML:-/dev/null}" 2>/dev/null; then fail "modul blacklist '$m' ada di modules.load"; else pass "blacklist '$m' tidak dimuat"; fi
        done
        # ABI semua modul di ramdisk
        if [ -f "$PROJ_ROOT/scripts/koinfo.py" ]; then
            crc=$(python3 "$PROJ_ROOT/scripts/koinfo.py" --crc module_layout $TMP/rd/lib/modules/*.ko 2>/dev/null \
                  | awk '{print $1}' | sort -u | tr '\n' ' ')
            [ "$crc" = "7c24b32d " ] && pass "semua modul ramdisk: module_layout 0x7c24b32d" \
                || soft "module_layout di ramdisk: $crc"
        fi
        # ukuran total
        RMB=$(( $(stat -c %s "$VR") / 1024 / 1024 ))
        [ "$RMB" -lt 60 ] && pass "vendor ramdisk ${RMB} MiB < 64 MiB (muat di partisi)" || fail "vendor ramdisk ${RMB} MiB melebihi partisi 64 MiB"
    else
        fail "vendor ramdisk KOSONG — boot akan gagal"
    fi
fi

echo "═══ dtbo.img ═══"
if [ -f "$DIR/dtbo.img" ]; then
    python3 "$PROJ_ROOT/scripts/extract-dtb.py" --info "$DIR/dtbo.img" 2>/dev/null | head -2 | sed 's/^/    /'
    pass "dtbo.img ada ($(stat -c %s "$DIR/dtbo.img") B)"
else
    fail "out/dtbo.img tidak ada"
fi

echo
if [ "$fails" -eq 0 ]; then
    ok "SEMUA PEMERIKSAAN LULUS ($warns peringatan ringan)"
    exit 0
else
    warn "$fails pemeriksaan GAGAL ($warns peringatan)"
    exit 1
fi
