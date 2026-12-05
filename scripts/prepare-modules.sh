#!/bin/bash
# scripts/prepare-modules.sh — susun modul kernel untuk vendor_boot (Halium).
#
# Latar belakang:
#   RS4 memakai boot header v4 + BOARD_USES_GENERIC_KERNEL_IMAGE. Artinya:
#     * kernel ada di boot.img, tanpa ramdisk utama;
#     * ramdisk vendor (vendor_boot) harus memuat driver first-stage: UFS, pinctrl,
#       clk, PMIC/charger, DRM/panel, touch, USB. Tanpa itu rootfs tidak bisa
#       di-mount (no storage) dan layar tidak menyala.
#
#   Karena deviceinfo_kernel_disable_modules="true" (kita tidak ingin kernel GKI
#   mengklaim modul vendor), tidak ada `modules_install` otomatis. Skrip ini
#   menyiapkan /lib/modules/<kver> + modules.load dari dua sumber:
#     1) workdir/first-stage-ko  (206 modul ramdisk stock, sumber: vendor_dlkm RS4)
#     2) modul hasil build kernel sendiri (bila ada) — menimpa yang bertabrakan
#
# Pakai:
#   ./scripts/prepare-modules.sh
#   ./scripts/prepare-modules.sh --kout workdir/itel-rs4-kernel/.build/out-droidian
set -euo pipefail
. "$(dirname "$0")/lib/common.sh"

KOUT=""; VERIFY=1
while [ $# -gt 0 ]; do
    case "$1" in
        --kout) KOUT="$2"; shift ;;
        --no-verify) VERIFY=0 ;;
        -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
        *) die "argumen tidak dikenal: $1" ;;
    esac
    shift
done

FIRST_STAGE="${WORKDIR}/first-stage-ko"
[ -d "$FIRST_STAGE" ] && [ "$(find "$FIRST_STAGE" -name '*.ko' | wc -l)" -gt 0 ] \
    || die "modul first-stage belum ada — jalankan ./scripts/fetch-first-stage-modules.sh"

# Tentukan versi kernel yang dipakai. Modul first-stage berasal dari firmware
# 5.10.226; KMI (CRCl) yang harus cocok, bukan string vermagic.
KVER="$(python3 - "$FIRST_STAGE" <<'PY'
import glob, sys
sys.path.insert(0, "scripts")
from importlib.machinery import SourceFileLoader
m = SourceFileLoader("koinfo", "scripts/koinfo.py").load_module()
kos = sorted(glob.glob(sys.argv[1] + "/*.ko"))
vm = m.Elf(kos[0]).modinfo("vermagic") or ""
print(vm.split()[0])
PY
)"
[ -n "$KVER" ] || die "tidak bisa membaca vermagic modul first-stage"
log "kernel ABI target: $KVER (modul first-stage)"

STAGE="${WORKDIR}/stage"
MODDEST="$STAGE/lib/modules/$KVER"
rm -rf "$STAGE/lib"; mkdir -p "$MODDEST"

# ── 1. Modul hasil build kernel sendiri (bila ada) ───────────────────────────
if [ -n "$KOUT" ] && [ -d "$KOUT" ]; then
    log "Install modul hasil build ($KOUT)"
    make -s -C "$WORKDIR/itel-rs4-kernel/common" O="$KOUT" \
         INSTALL_MOD_PATH="$STAGE" INSTALL_MOD_STRIP=1 modules_install >/dev/null 2>&1 \
        || warn "modules_install gagal — memakai modul first-stage saja"
    ok "$(find "$MODDEST" -name '*.ko*' | wc -l) modul in-tree terpasang"
else
    warn "tidak ada --kout: memakai modul first-stage prebuilt (mode bootstrap)"
fi

# ── 2. Modul first-stage (yang tidak disediakan build kernel) ────────────────
log "Menambahkan modul first-stage prebuilt"
added=0; skipped=0
while IFS= read -r ko; do
    base="$(basename "$ko")"
    if find "$MODDEST" -name "$base" | grep -q .; then skipped=$((skipped+1)); continue; fi
    mkdir -p "$MODDEST/updates/rs4"
    cp -f "$ko" "$MODDEST/updates/rs4/"
    added=$((added+1))
done < <(find "$FIRST_STAGE" -name '*.ko')
ok "modul first-stage: $added ditambahkan, $skipped sudah ada dari build kernel"

# ── 3. modules.load (urutan mengikuti stock MTK) ─────────────────────────────
LOAD_OUT="$MODDEST/modules.load.first-stage"
: > "$LOAD_OUT"
present() { find "$MODDEST" -name "$1.ko*" | grep -q .; }

while IFS= read -r m; do
    [ -n "$m" ] || continue
    m="${m%.ko}"
    present "$m" && echo "$m" >> "$LOAD_OUT"
done < "$FIRST_STAGE/modules.load"

# tambahan Halium (loop/dm/squashfs/erofs/usb gadget) — dilewati bila tak ada
while IFS= read -r m; do
    [ -n "$m" ] || continue
    case "$m" in
        '#REQUIRED:'*)
            req="${m#\#REQUIRED: }"
            present "$req" || warn "modul wajib '$req' tidak tersedia di build kernel — pastikan config mengaktifkannya"
            present "$req" && { grep -qx "$req" "$LOAD_OUT" || echo "$req" >> "$LOAD_OUT"; }
            continue ;;
        \#*) continue ;;
    esac
    present "$m" && { grep -qx "$m" "$LOAD_OUT" || echo "$m" >> "$LOAD_OUT"; }
done < "$PROJ_ROOT/config/modules-halium-extra.txt"

# dedup tanpa mengubah urutan
awk '!seen[$0]++' "$LOAD_OUT" > "$LOAD_OUT.tmp" && mv "$LOAD_OUT.tmp" "$LOAD_OUT"
ok "modules.load: $(wc -l < "$LOAD_OUT") modul"

# ── 4. Verifikasi TIDAK ADA modul blacklist yang ikut dimuat ─────────────────
if [ "$VERIFY" -eq 1 ]; then
    bad=0
    while read -r bl; do
        if grep -qx "$bl" "$LOAD_OUT"; then
            warn "modul blacklist '$bl' ada di modules.load — menghapus"
            grep -vx "$bl" "$LOAD_OUT" > "$LOAD_OUT.t" && mv "$LOAD_OUT.t" "$LOAD_OUT"
            bad=$((bad+1))
        fi
    done < <(awk '/^blacklist/{print $2}' "$PROJ_ROOT/overlay/system/etc/modprobe.d/blacklist-rs4.conf")
    [ "$bad" -gt 0 ] && ok "$bad modul blacklist dibuang dari modules.load"
fi

# ── 4b. modules.dep: make-bootimage.sh UBports mewajibkannya ─────────────────
if command -v depmod >/dev/null 2>&1; then
    depmod -b "$STAGE" "$KVER" 2>/dev/null && ok "depmod: modules.dep dibuat" \
        || warn "depmod gagal — coba ulang dengan kmod lebih baru"
else
    warn "depmod tidak ada (kmod belum terpasang) — membuat modules.dep tanpa dependensi"
    # PENTING: make-bootimage.sh membaca kolom dependensi modules.dep dan menyalin
    # setiap path yang disebut. Path palsu/tidak ada -> "cp: cannot stat" dan
    # vendor_boot gagal dibuat. Jadi di sini kita tulis daftar modul saja, TANPA
    # dependensi. Urutan pemuatan tetap aman karena modules.load mengikuti urutan stock
    # (pinctrl -> clk -> pmic -> storage -> display), dan modul MTK saling menunggu
    # lewat deferred probe, bukan lewat urutan insmod.
    python3 - "$MODDEST" <<'PYDEP'
import os, sys
root = sys.argv[1]
lines = []
for dirpath, _d, files in os.walk(root):
    for f in sorted(files):
        if ".ko" in f and not f.endswith((".dep", ".alias", ".softdep", ".load", ".first-stage")):
            rel = os.path.relpath(os.path.join(dirpath, f), root)
            lines.append(f"{rel}:")
open(os.path.join(root, "modules.dep"), "w").write("\n".join(sorted(lines)) + "\n")
open(os.path.join(root, "modules.alias"), "w").write("")
open(os.path.join(root, "modules.softdep"), "w").write("")
print(f"  modules.dep tanpa dependensi: {len(lines)} modul")
PYDEP
fi

# ── 5. Salin ke vendor-ramdisk-overlay ───────────────────────────────────────
VD="$PROJ_ROOT/vendor-ramdisk-overlay/lib/modules"
mkdir -p "$VD"
# make-bootimage.sh MENULIS ULANG modules.dep dengan basename, jadi nama modul di
# modules.load harus basename saja — dan itu juga membuat modul saling menemukan
# karena semuanya flat di /lib/modules pada vendor ramdisk.
awk '{sub(/.*\//,"")} !seen[$0]++' "$LOAD_OUT" > "$VD/modules.load"
# Salinan bernama first-stage dipertahankan untuk dokumentasi/inspeksi.
cp -f "$VD/modules.load" "$VD/modules.load.first-stage"
cp -f "$FIRST_STAGE/modules.load.recovery" "$VD/modules.load.recovery" 2>/dev/null || true
for f in modules.dep modules.alias modules.softdep; do
    [ -f "$MODDEST/$f" ] && cp -f "$MODDEST/$f" "$VD/$f"
done

# ── 6. Cek anggaran ukuran vendor_boot ───────────────────────────────────────
NEEDED=$(awk '{print $1}' "$LOAD_OUT" | while read -r m; do
    find "$MODDEST" -name "$m.ko*" -printf '%s\n' 2>/dev/null || true
done | awk '{s+=$1} END{print s+0}')
NEEDED_MB=$((NEEDED / 1024 / 1024))
# lz4 ~ 2.5x pada .ko
EST_MB=$((NEEDED_MB * 5 / 12))
log "modul di modules.load: ${NEEDED_MB} MB mentah, ~${EST_MB} MB setelah lz4 (batas vendor_boot 64 MiB)"
if [ "$EST_MB" -gt 60 ]; then
    warn "risiko vendor_boot penuh. Pangkas modules.load (mis. touch panel yang tidak
     dipakai, camera_isp) — modul kamera tidak dibutuhkan untuk boot."
fi
ok "selesai: $VD/modules.load ($(wc -l < "$VD/modules.load") modul), modul di $MODDEST"
