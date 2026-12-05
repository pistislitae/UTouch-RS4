#!/bin/bash
# scripts/build-kernel-gki.sh — build kernel HALIUM-READY untuk RS4.
#
# Ini langkah yang wajib. Kernel Android (varian "vanilla") tidak bisa boot Halium:
# config ter-embed-nya punya USER_NS=n, PID_NS=n, DEVTMPFS=n, VT=n, APPARMOR=n.
# Varian "droidian" di tree kernel menambahkan semuanya + module_blacklist
# (scp/camera_dip/swpm) dan tetap lolos ABI gate 198 modul (0x7c24b32d).
#
# Sumber base config — tiga jalur, otomatis:
#   1. prebuilt/boot-stock.img          (paling akurat; kalau Anda punya)
#   2. workdir/stock.config             (hasil --extract-config)
#   3. diambil otomatis dari Image rilis Riza (config RS4 ter-embed: IKCFG_ST)
#      -> tidak wajib punya boot.img stock sama sekali.
#
# Resource: full-LTO link, ~20–40 menit, puncak RAM tinggi (pakai swap di CI).
#
# Pakai:
#   ./scripts/build-kernel-gki.sh                 # auto ambil config
#   ./scripts/build-kernel-gki.sh --pack          # + boot.img & AnyKernel3
#   ./scripts/build-kernel-gki.sh --from-boot prebuilt/boot-stock.img
set -euo pipefail
. "$(dirname "$0")/lib/common.sh"

PACK=""; BOOT_IMG=""
while [ $# -gt 0 ]; do
    case "$1" in
        --pack) PACK="--pack" ;;
        --from-boot) BOOT_IMG="$2"; shift ;;
        -h|--help) sed -n '2,26p' "$0"; exit 0 ;;
        *) die "argumen tidak dikenal: $1" ;;
    esac
    shift
done

require_cmds git make python3 flex bison bc

KDIR="$WORKDIR/itel-rs4-kernel"
# Cek build.sh, BUKAN hanya direktori: cache toolchain di CI juga hidup di
# workdir/itel-rs4-kernel/toolchain, sehingga direktori bisa sudah ada tanpa
# tree kernel-nya (dulu berujung "./build.sh: No such file or directory").
if [ ! -f "$KDIR/build.sh" ]; then
    log "Clone kernel tree (submodule kernel/common = GKI android12-5.10-lts)"
    rm -rf "$KDIR/.git-clone-tmp"
    if [ -d "$KDIR" ] && [ -n "$(ls -A "$KDIR" 2>/dev/null)" ]; then
        # simpan toolchain hasil cache, clone ke direktori sementara, lalu gabung
        TMPC="$(mktemp -d)"
        [ -d "$KDIR/toolchain" ] && cp -a "$KDIR/toolchain" "$TMPC/" || true
        rm -rf "$KDIR"; mkdir -p "$KDIR"
        git clone --recursive --depth 1 -b 5.10 \
            https://github.com/riza220201/itel-rs4-kernel "$KDIR"
        [ -d "$TMPC/toolchain" ] && cp -a "$TMPC/toolchain" "$KDIR/" || true
        rm -rf "$TMPC"
    else
        git clone --recursive --depth 1 -b 5.10 \
            https://github.com/riza220201/itel-rs4-kernel "$KDIR"
    fi
    [ -f "$KDIR/build.sh" ] || die "clone kernel tidak lengkap — build.sh tidak ada di $KDIR"
    chmod +x "$KDIR/build.sh" 2>/dev/null || true
fi
cd "$KDIR"

log "Toolchain (Neutron clang 24, sha256-pinned)"
[ -d toolchain ] || ./fetch-toolchain.sh

# Neutron clang 24 dibangun untuk glibc baru. Di runner lama (22.04 / glibc 2.35)
# binernya langsung gagal ("GLIBC_2.38 not found") dan build mati di olddefconfig.
# Deteksi di sini, lalu fallback ke AOSP clang-r416183b (clang 12 = compiler stock
# MTK; CFI type-id-nya sudah diverifikasi sama oleh maintainer kernel).
CLANG_DIR_DEFAULT="$(ls -d toolchain/neutron-clang-* 2>/dev/null | head -1)"
if [ -n "$CLANG_DIR_DEFAULT" ] && ! "$CLANG_DIR_DEFAULT/bin/clang" --version >/dev/null 2>&1; then
    warn "clang Neutron tidak bisa dijalankan di host ini (glibc terlalu lama) -> fallback"
    warn "ke clang-r416183b (AOSP clang 12). Untuk hasil persis maintainer, pakai runner"
    warn "ubuntu-24.04 (glibc >= 2.38)."
    CLANG_VER=clang-r416183b ./fetch-toolchain.sh
    export CLANG_DIR="$PWD/toolchain/clang-r416183b"
    "$CLANG_DIR/bin/clang" --version | head -1 || die "clang fallback pun tidak bisa jalan"
else
    ok "clang: $("$CLANG_DIR_DEFAULT/bin/clang" --version 2>/dev/null | head -1)"
fi

# ── Siapkan base config stock RS4 ────────────────────────────────────────────
mkdir -p .build/ikconfig
if [ -n "$BOOT_IMG" ]; then
    log "Base config dari boot.img: $BOOT_IMG"
    cp -f "$BOOT_IMG" ./boot.img
    ./extract-config.sh
elif [ -f "$PROJ_ROOT/prebuilt/boot-stock.img" ]; then
    log "Base config dari prebuilt/boot-stock.img"
    cp -f "$PROJ_ROOT/prebuilt/boot-stock.img" ./boot.img
    ./extract-config.sh
elif [ -f "$PROJ_ROOT/workdir/stock.config" ]; then
    log "Base config dari workdir/stock.config (hasil --extract-config)"
    cp -f "$PROJ_ROOT/workdir/stock.config" .build/ikconfig/stock.config
else
    log "Tidak ada boot.img/config — mengambil config ter-embed dari Image rilis RS4"
    "$PROJ_ROOT/scripts/fetch-prebuilt-kernel.sh" --extract-config \
        "${PREBUILT}/Image.gz" 2>/dev/null \
      || "$PROJ_ROOT/scripts/fetch-prebuilt-kernel.sh" --rizaboot
    [ -f "$PROJ_ROOT/workdir/stock.config" ] \
        || die "gagal memperoleh config stock RS4"
    cp -f "$PROJ_ROOT/workdir/stock.config" .build/ikconfig/stock.config
fi
grep -q '^CONFIG_CFI_CLANG=y' .build/ikconfig/stock.config \
    || die "config tanpa CONFIG_CFI_CLANG=y — bukan config kernel RS4/GKI yang benar"

# ── Serahkan modul vendor ke gate ABI tree kernel (198 modul) ────────────────
if [ -d "$WORKDIR/vendor-ko" ]; then
    mkdir -p .build/vendor_dlkm
    cp -f "$WORKDIR/vendor-ko"/*.ko .build/vendor_dlkm/ 2>/dev/null || true
    ok "vendor_dlkm referensi: $(ls .build/vendor_dlkm/*.ko 2>/dev/null | wc -l) modul"
else
    warn "workdir/vendor-ko belum ada — gate ABI hanya memeriksa module_layout"
fi

# Dua modul di set stock dibangun maintainer sendiri (bukan MTK), jadi vermagic-nya
# berbeda dari stock 5.10.237: mali_kbase_mt6789.ko dan mtk_gpufreq_mt6789.ko.
# build.sh mengekspor daftar pengecualian dari device.conf SETELAH environment
# induk, jadi export dari sini akan ditimpa — patch device.conf-nya langsung.
log "Patch device.conf: tambah mtk_gpufreq_mt6789.ko ke KMI_VERMAGIC_EXCEPTIONS"
if grep -q '^export KMI_VERMAGIC_EXCEPTIONS=' device.conf; then
    sed -i 's|^export KMI_VERMAGIC_EXCEPTIONS=.*|export KMI_VERMAGIC_EXCEPTIONS="mali_kbase_mt6789.ko mtk_gpufreq_mt6789.ko"|' device.conf
else
    echo 'export KMI_VERMAGIC_EXCEPTIONS="mali_kbase_mt6789.ko mtk_gpufreq_mt6789.ko"' >> device.conf
fi
grep -q 'mtk_gpufreq_mt6789.ko' device.conf \
    || die "gagal menambahkan pengecualian vermagic ke device.conf"
ok "pengecualian vermagic: $(grep -o '"[^"]*"' device.conf | tail -1)"

# AppArmor (dan beberapa opsi murah) TIDAK ada di config/droidian.fragment milik
# tree kernel — hanya USER_NS/PID_NS/DEVTMPFS/VT. Padahal Ubuntu Touch memakai
# AppArmor untuk confinement app, dan scripts/check-halium-config.sh menandainya
# sebagai satu-satunya item "wajib" yang KURANG. build.sh meng-compose config dari
# $KDIR/config/<variant>.fragment, jadi tambahan disisipkan di file itu.
EXTRA_FRAG="$PROJ_ROOT/config/halium-extra.fragment"
if [ -f "$EXTRA_FRAG" ] && [ -f config/droidian.fragment ]; then
    cp -f config/droidian.fragment config/droidian.fragment.orig
    { echo ""; echo "# ── tambahan UTouch-RS4 (scripts/build-kernel-gki.sh) ──";
      grep -vE '^\s*$' "$EXTRA_FRAG" ; } >> config/droidian.fragment
    ok "fragment tambahan disisipkan ke config/droidian.fragment ($(grep -c '^CONFIG_' "$EXTRA_FRAG") opsi)"
fi

# ── Build ────────────────────────────────────────────────────────────────────
log "Build varian 'droidian' (Halium-ready) — ini yang panjang"
# JOBS: puncak memori ada di full-LTO link (satu proses clang raksasa). Runner
# 4 core/16 GB + 12 GB swap: JOBS=4 untuk kompilasi, tapi tahap LTO dibatasi.
# Kalau runner lebih kecil, set JOBS=2 lewat env.
: "${JOBS:=$(nproc)}"
log "paralelisme: JOBS=$JOBS  (nproc=$(nproc))"
# LTO_NUM_JOBS dibaca build.sh kernel (membatasi parallelism saat LTO/link).
LTO_JOBS="${LTO_JOBS:-2}"
export LTO_NUM_JOBS="$LTO_JOBS" LTO_JOBS
log "LTO paralelisme: $LTO_JOBS (menekan puncak RAM saat link vmlinux.o)"
JOBS="$JOBS" ./build.sh droidian $PACK 2>&1 | tee "$WORKDIR/kernel-build.log"

CANDIDATE="$(ls -1 out/droidian/*Image.gz 2>/dev/null | head -1 || true)"
[ -n "$CANDIDATE" ] || CANDIDATE="$(find .build out/droidian -maxdepth 3 -name 'Image.gz' 2>/dev/null | head -1 || true)"
[ -n "$CANDIDATE" ] || die "Image.gz tidak ditemukan setelah build — cek out/droidian/ dan .build/logs/"

mkdir -p "$PREBUILT"
cp -f "$CANDIDATE" "$PREBUILT/Image.gz"
ok "kernel: $PREBUILT/Image.gz"

# ── Verifikasi bahwa hasilnya benar-benar layak Halium ───────────────────────
# build.sh mem-publish ke <tree-kernel>/out/droidian/, bukan akar repo kita.
built_config() {
    local c
    for c in "$KDIR/out/droidian/kernel.config" \
             "$PROJ_ROOT/out/droidian/kernel.config" \
             $(ls -1 "$KDIR"/.build/out-*/[.]config 2>/dev/null); do
        [ -f "$c" ] && { printf '%s' "$c"; return 0; }
    done
    return 1
}

log "Preflight Halium pada kernel hasil build"
"$PROJ_ROOT/scripts/fetch-prebuilt-kernel.sh" --extract-config "$PREBUILT/Image.gz" >/dev/null 2>&1 || true
# Preflight HARUS membaca config KERNEL HASIL BUILD (out/droidian/kernel.config),
# bukan stock.config — stock memang belum punya USER_NS/PID_NS dsb, jadi memakai
# stock membuat laporan selalu "belum siap" dan BUILD-INFO menandai kernel yang
# sebenarnya Halium-ready sebagai placeholder.
PREFLIGHT_CFG="$(built_config || true)"
if [ -n "$PREFLIGHT_CFG" ] && [ -f "$PREFLIGHT_CFG" ]; then
    log "Preflight memakai config hasil build: ${PREFLIGHT_CFG#$PWD/}"
    cp -f "$PREFLIGHT_CFG" "$WORKDIR/kernel.config"
    "$PROJ_ROOT/scripts/check-halium-config.sh" "$WORKDIR/kernel.config" \
        || warn "preflight belum lolos — lihat out/halium-preflight.log"
else
    warn "config hasil build tidak ditemukan — preflight dilewati"
fi

# Simpan symvers untuk gate ABI port
find . -name 'Module.symvers' -newer "$CANDIDATE" -exec cp {} "$WORKDIR/Module.symvers" \; 2>/dev/null || true

# Config hasil build wajib ikut disimpan: artefak CI + BUILD-INFO + preflight
# perakitan membaca prebuilt/kernel.config. Kalau dibiarkan, yang tersimpan adalah
# config STOCK (mis. "-Riza-vanilla") sehingga kernel Halium-ready terlihat
# seperti placeholder — persis kesalahan yang terjadi sebelum ini.
BUILT_CONFIG="$(built_config || true)"
if [ -n "$BUILT_CONFIG" ] && [ -f "$BUILT_CONFIG" ]; then
    cp -f "$BUILT_CONFIG" "$PREBUILT/kernel.config"
    ok "config hasil build disimpan: prebuilt/kernel.config ($(grep -m1 '^CONFIG_LOCALVERSION=' "$PREBUILT/kernel.config" || echo 'versi ?'))"
else
    warn "config hasil build tidak ditemukan — prebuilt/kernel.config dibiarkan apa adanya"
fi

{
    echo "kernel_source=riza220201/itel-rs4-kernel@5.10"
    echo "variant=droidian"
    echo "config_source=$([ -n "$BOOT_IMG" ] && echo "$BOOT_IMG" || echo "stock.config (embedded IKCFG)")"
    echo "localversion=$(grep -m1 '^CONFIG_LOCALVERSION=' "$PREBUILT/kernel.config" 2>/dev/null || echo '?')"
    echo "halium_must_have=$(grep -cE '^CONFIG_(USER_NS|PID_NS|DEVTMPFS|DEVTMPFS_MOUNT|VT)=y' "$PREBUILT/kernel.config" 2>/dev/null || echo 0)/5"
    sha256sum "$PREBUILT/Image.gz"
    echo "built_utc=$(date -u +%FT%TZ)"
} > "$PREBUILT/kernel-provenance.txt"
ok "provenans: $PREBUILT/kernel-provenance.txt"
log "Langkah berikutnya: ./scripts/build-port.sh"
