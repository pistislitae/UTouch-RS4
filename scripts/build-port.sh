#!/bin/bash
# scripts/build-port.sh — entrypoint TUNGGAL untuk CI (GitHub Actions) maupun lokal.
#
# Yang dikerjakan, berurutan, dengan output di ./out:
#   1. prasyarat kernel (prebuilt/Image.gz) + preflight kesiapan Halium
#   2. DTB/DTBO prebuilt  (fetch-dt.sh)
#   3. modul: vendor_dlkm (ABI) + ramdisk/first-stage (isi vendor_boot)
#   4. prepare-modules.sh  -> /lib/modules + modules.load untuk vendor_boot
#   5. GATE ABI (verify-abi.sh)
#   6. adaptation tools UBports + dependensi (mkbootimg, avbtool, halium initrd, recovery)
#   7. make-bootimage.sh  -> boot.img + vendor_boot.img
#   8. build-tarball-mainline.sh -> device_<codename>.tar.xz (overlay RS4)
#   9. verify-images.sh   -> validasi isi image
#
# Pakai:
#   ./scripts/build-port.sh                      # jalur CI normal
#   ./scripts/build-port.sh --allow-non-halium   # rakit image dgn kernel placeholder
#   ./scripts/build-port.sh --only-images        # lewati langkah modul/ABI (debug cepat)
#   ./scripts/build-port.sh --with-rootfs        # + ubuntu.img (butuh sudo/loop, ~15 mnt)
set -uo pipefail
. "$(dirname "$0")/lib/common.sh"

ALLOW_NON_HALIUM=0; ONLY_IMAGES=0; WITH_ROOTFS=0
while [ $# -gt 0 ]; do
    case "$1" in
        --allow-non-halium) ALLOW_NON_HALIUM=1 ;;
        --only-images)      ONLY_IMAGES=1 ;;
        --with-rootfs)      WITH_ROOTFS=1 ;;
        -h|--help) sed -n '2,22p' "$0"; exit 0 ;;
        *) die "argumen tidak dikenal: $1" ;;
    esac
    shift
done

mkdir -p "$OUTDIR" "$WORKDIR"
CKPT="$OUTDIR/.progress"; : > "$CKPT"
mark() { echo "$1" >> "$CKPT"; log "$*"; }

# ── 1. Prasyarat kernel ─────────────────────────────────────────────────────
mark "1/9 prasyarat kernel"
if [ ! -f "$PREBUILT/Image.gz" ]; then
    warn "prebuilt/Image.gz tidak ada — mengambil kernel rilis RS4 (placeholder)"
    "$PROJ_ROOT/scripts/fetch-prebuilt-kernel.sh" --rizaboot \
        || die "gagal menyiapkan kernel. Bangun: ./scripts/build-kernel-gki.sh"
fi
KCFG="$WORKDIR/kernel.config"
HALIUM_READY=0
if "$PROJ_ROOT/scripts/fetch-prebuilt-kernel.sh" --extract-config "$PREBUILT/Image.gz" >/dev/null 2>&1 \
   && [ -s "$WORKDIR/stock.config" ]; then
    cp -f "$WORKDIR/stock.config" "$KCFG"
    if "$PROJ_ROOT/scripts/check-halium-config.sh" "$KCFG" > "$OUTDIR/halium-preflight.log" 2>&1; then
        HALIUM_READY=1; ok "kernel SIAP untuk Halium"
    else
        sed 's/^/    /' "$OUTDIR/halium-preflight.log" | tail -20
        if [ "$ALLOW_NON_HALIUM" = "1" ]; then
            warn "ALLOW_NON_HALIUM=1 — melanjutkan dengan kernel placeholder."
            warn "Image akan valid strukturnya, TAPI device tidak akan boot UT sampai"
            warn "kernel varian 'droidian' dibangun (./scripts/build-kernel-gki.sh)."
        else
            die "kernel belum layak Halium. Bangun 'droidian' atau pakai --allow-non-halium."
        fi
    fi
else
    warn "config kernel tidak bisa diekstrak — preflight dilewati"
fi

# ── 2. DTB / DTBO ───────────────────────────────────────────────────────────
mark "2/9 DTB/DTBO"
[ -f "$PREBUILT/mt6789.fdt.dtb" ] && [ -f "$PREBUILT/dtbo.img" ] || "$PROJ_ROOT/scripts/fetch-dt.sh"

# ── 3+4. Modul ──────────────────────────────────────────────────────────────
if [ "$ONLY_IMAGES" -eq 0 ]; then
    mark "3/9 modul vendor + first-stage"
    [ -d "$WORKDIR/vendor-ko" ] && [ "$(ls "$WORKDIR/vendor-ko"/*.ko 2>/dev/null | wc -l)" -ge 190 ] \
        || "$PROJ_ROOT/scripts/fetch-vendor-modules.sh"
    [ -d "$WORKDIR/first-stage-ko" ] && [ "$(ls "$WORKDIR/first-stage-ko"/*.ko 2>/dev/null | wc -l)" -ge 190 ] \
        || "$PROJ_ROOT/scripts/fetch-first-stage-modules.sh"

    mark "4/9 susun modul untuk vendor_boot"
    "$PROJ_ROOT/scripts/prepare-modules.sh"

    mark "5/9 GATE ABI"
    SYMVERS="$(find "$WORKDIR/itel-rs4-kernel" -name 'Module.symvers' 2>/dev/null | head -1 || true)"
    if [ -n "$SYMVERS" ]; then
        "$PROJ_ROOT/scripts/verify-abi.sh" --symvers "$SYMVERS" --vendor-dir "$WORKDIR/vendor-ko"
    else
        "$PROJ_ROOT/scripts/verify-abi.sh" --vendor-dir "$WORKDIR/vendor-ko"
    fi
else
    mark "3-5/9 dilewati (--only-images)"
fi

# ── 6. Adaptation tools + dependensi ────────────────────────────────────────
mark "6/9 adaptation tools + dependensi"
BASE_TMP="$WORKDIR/tmpdown"
mkdir -p "$BASE_TMP/partitions" "$BASE_TMP/KERNEL_OBJ/arch/arm64/boot"

if [ ! -d "$PROJ_ROOT/build/.git" ]; then
    rm -rf "$PROJ_ROOT/build"
    git clone --depth 1 "$ADAPT_TOOLS_REPO" "$PROJ_ROOT/build" \
        || die "gagal clone adaptation tools"
fi

[ -d "$BASE_TMP/android_system_tools_mkbootimg" ] || \
    git clone --depth 1 -b lineage-20.0 https://github.com/LineageOS/android_system_tools_mkbootimg \
        "$BASE_TMP/android_system_tools_mkbootimg" || die "gagal clone mkbootimg"
[ -d "$BASE_TMP/avb" ] || \
    git clone --depth 1 -b android13-gsi https://android.googlesource.com/platform/external/avb \
        "$BASE_TMP/avb" || die "gagal clone avb"
export PYTHONPATH="$BASE_TMP/android_system_tools_mkbootimg:$BASE_TMP/avb${PYTHONPATH:+:$PYTHONPATH}"

# kernel untuk make-bootimage.sh
cp -f "$PREBUILT/Image.gz" "$BASE_TMP/KERNEL_OBJ/arch/arm64/boot/Image.gz"
cp -f "$PREBUILT/Image.gz" "$BASE_TMP/KERNEL_OBJ/arch/arm64/boot/Image" 2>/dev/null || true

# halium initrd (dynparts = mendukung dynamic partition / systempart=)
if [ ! -f "$BASE_TMP/halium-boot-ramdisk.img" ]; then
    for i in 1 2 3; do
        curl -fL --retry 3 -o "$BASE_TMP/halium-boot-ramdisk.img" \
            https://github.com/halium/initramfs-tools-halium/releases/download/dynparts/initrd.img-touch-arm64 \
            && break || { warn "unduh initrd percobaan $i gagal"; sleep 5; }
    done
fi
[ -s "$BASE_TMP/halium-boot-ramdisk.img" ] || die "halium initrd tidak terunduh"

# recovery ramdisk UBports (URL deviceinfo sudah diverifikasi hidup)
if [ ! -s "$PROJ_ROOT/ramdisk-recovery.img" ]; then
    REC_URL="$(dev_var deviceinfo_prebuilt_recovery_ramdisk_source)"
    curl -fL --retry 3 -o "$PROJ_ROOT/ramdisk-recovery.img" "$REC_URL" \
      || { warn "recovery UBports gagal diunduh, memakai salinan port mimir"; \
           curl -fL --retry 3 -o "$PROJ_ROOT/ramdisk-recovery.img" \
             "https://gitlab.com/ubports/porting/reference-device-ports/halium13/volla-tablet/volla-mimir/-/raw/main/ramdisk-overlay/ramdisk-recovery.img"; }
fi
[ -s "$PROJ_ROOT/ramdisk-recovery.img" ] || warn "tanpa recovery ramdisk (image tetap dibuat)"

# ── 7. boot.img + vendor_boot.img ───────────────────────────────────────────
mark "7/9 make-bootimage (boot.img + vendor_boot.img)"
MODSTAGE="$WORKDIR/stage"
bash "$PROJ_ROOT/build/make-bootimage.sh" "$BASE_TMP" "$BASE_TMP/KERNEL_OBJ" \
     "$BASE_TMP/halium-boot-ramdisk.img" "$OUTDIR/boot.img" "$MODSTAGE" \
     > "$OUTDIR/make-bootimage.log" 2>&1
RC=$?
grep -E "cannot stat|cannot open|Error|error:" "$OUTDIR/make-bootimage.log" | head -5 || true
[ $RC -eq 0 ] || die "make-bootimage gagal (lihat out/make-bootimage.log)"
[ -f "$OUTDIR/vendor_boot.img" ] || die "vendor_boot.img tidak dihasilkan"

# normalisasi modules.load: make-bootimage menulis ulang modules.dep dengan basename
VD="$PROJ_ROOT/vendor-ramdisk-overlay/lib/modules"
[ -f "$VD/modules.load" ] && awk '{sub(/.*\//,"")} !seen[$0]++' "$VD/modules.load" > "$VD/.ml" && mv "$VD/.ml" "$VD/modules.load"

cp -f "$PREBUILT/dtbo.img" "$OUTDIR/dtbo.img"

# ── 8. device tarball (overlay RS4) ─────────────────────────────────────────
mark "8/9 device tarball"
UB="$WORKDIR/ubuild"
rm -rf "$UB"; mkdir -p "$UB/tmp/partitions" "$UB/tmp/system" "$UB/out"
cp -f "$OUTDIR/boot.img" "$OUTDIR/vendor_boot.img" "$UB/tmp/partitions/"
if [ -d "$MODSTAGE/lib/modules" ]; then
    mkdir -p "$UB/tmp/system/lib"
    cp -rf "$MODSTAGE/lib/modules" "$UB/tmp/system/lib/"
fi
bash "$PROJ_ROOT/build/build-tarball-mainline.sh" "$(dev_var deviceinfo_codename)" "$UB/out" "$UB/tmp" overlaystore \
    > "$OUTDIR/build-tarball.log" 2>&1 || warn "device tarball gagal (lihat out/build-tarball.log)"
[ -f "$UB/out/device_"*.tar.xz ] && cp -f "$UB/out/device_"*.tar.xz "$OUTDIR/"

# ── 9. Verifikasi image ─────────────────────────────────────────────────────
mark "9/9 verifikasi image"
VERIFY_RC=0
"$PROJ_ROOT/scripts/verify-images.sh" --dir "$OUTDIR" 2>&1 | tee "$OUTDIR/verify-images.log" || VERIFY_RC=$?

cat > "$OUTDIR/BUILD-INFO.txt" <<EOF
Port        : Ubuntu Touch $(dev_var deviceinfo_ubuntu_touch_release) / Halium $(dev_var deviceinfo_halium_version)
Device      : $(dev_var deviceinfo_name) ($(dev_var deviceinfo_codename), MT6789)
Dibangun    : $(date -u +%FT%TZ)
Kernel      : $(cat "$PREBUILT/kernel-provenance.txt" 2>/dev/null | tr '\n' ' ' || echo '-')
Halium-ready: $([ "$HALIUM_READY" = "1" ] && echo "YA" || echo "TIDAK (kernel placeholder — bangun varian droidian)")
Artefak     : $(cd "$OUTDIR" && ls -1 *.img *.tar.xz 2>/dev/null | tr '\n' ' ')
EOF

log "── ringkasan ──"
ls -lh "$OUTDIR" | tail -8
[ "$VERIFY_RC" -eq 0 ] && ok "BUILD SELESAI — semua pemeriksaan image lulus" \
                       || die "verifikasi image GAGAL (lihat out/verify-images.log)"

if [ "$WITH_ROOTFS" -eq 1 ]; then
    "$PROJ_ROOT/scripts/fetch-rootfs.sh" --device-tar "$(ls "$OUTDIR"/device_*.tar.xz | head -1)"
fi
