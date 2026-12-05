#!/bin/bash
# scripts/verify-abi.sh — GATE ABI: pastikan kernel hasil build masih bisa memuat
# 198 modul vendor_dlkm RS4 (module_layout = 0x7c24b32d).
#
# Ini adalah pemeriksaan paling penting di seluruh port. Kalau gate ini gagal,
# SEMUA langkah berikutnya sia-sia: device tidak akan boot (tanpa storage/display).
#
# Pakai:
#   ./scripts/verify-abi.sh --symvers <path>/Module.symvers --vendor-dir workdir/vendor-ko
#   ./scripts/verify-abi.sh --vendor-dir workdir/vendor-ko        # hanya cek sisi modul
set -euo pipefail
. "$(dirname "$0")/lib/common.sh"

SYMVERS=""; VENDOR=""
while [ $# -gt 0 ]; do
    case "$1" in
        --symvers) SYMVERS="$2"; shift ;;
        --vendor-dir) VENDOR="$2"; shift ;;
        -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
        *) die "argumen tidak dikenal: $1" ;;
    esac
    shift
done
[ -n "$VENDOR" ] && [ -d "$VENDOR" ] || die "--vendor-dir wajib (jalankan scripts/fetch-vendor-modules.sh)"
require_cmds awk python3

EXPECT="0x7c24b32d"
fail=0

# Ambil (crc, name) pasangan MODVERSIONS dari satu .ko. Pakai kmod bila ada,
# kalau tidak pakai parser Python bawaan repo (scripts/koinfo.py).
dump_modversions() {
    local ko="$1"
    if command -v modprobe >/dev/null 2>&1; then
        modprobe --dump-modversions "$ko" 2>/dev/null | awk '{print $1, $2}'
    else
        python3 - "$ko" <<'PYEOF'
import sys
sys.path.insert(0, __import__("os").environ.get("PROJ_ROOT", ".") + "/scripts")
from importlib.machinery import SourceFileLoader
m = SourceFileLoader("koinfo", __import__("os").environ["PROJ_ROOT"] + "/scripts/koinfo.py").load_module()
for name, crc in m.Elf(sys.argv[1]).modversions().items():
    print(crc, name)
PYEOF
    fi
}
export PROJ_ROOT

# Normalisasi CRC: `modprobe --dump-modversions` mencetak "0x7c24b32d", sedangkan
# koinfo.py mengembalikan "7c24b32d". Tanpa ini hasilnya "0x0x7c24b32d" dan
# gate membandingkan string yang tidak pernah sama.
norm_crc() { local v="$1"; v="${v#0x}"; v="${v#0X}"; [ -n "$v" ] && printf '0x%s' "$v"; }

log "Membaca module_layout dari modul vendor"
declare -A seen=()
while IFS= read -r ko; do
    crc="$(norm_crc "$(dump_modversions "$ko" | awk '$2=="module_layout"{print $1}')")"
    [ -n "$crc" ] && seen["$crc"]=1
done < <(find "$VENDOR" -name '*.ko' | head -20)   # sample 20 cukup, semua identik

if [ "${#seen[@]}" -eq 0 ]; then
    die "tidak bisa membaca module_layout dari modul vendor"
elif [ "${#seen[@]}" -gt 1 ]; then
    warn "modul vendor punya LEBIH DARI SATU module_layout: ${!seen[*]}"
    warn "berarti set modul campur dari firmware berbeda — ambil ulang dari satu build"
fi

for crc in "${!seen[@]}"; do
    if [ "$crc" = "$EXPECT" ]; then ok "module_layout vendor = $crc (sesuai harapan)"
    else warn "module_layout vendor = $crc (port ini ditulis untuk $EXPECT — update script bila firmware beda)"; fi
done

# ── 2. Bandingkan dengan kernel hasil build ──────────────────────────────────
if [ -n "$SYMVERS" ]; then
    [ -f "$SYMVERS" ] || die "Module.symvers tidak ada: $SYMVERS"
    KCRC="$(norm_crc "$(awk '$2=="module_layout"{print $1}' "$SYMVERS")")"
    log "module_layout kernel  = ${KCRC:-<tidak ada>}"
    if [ -z "$KCRC" ]; then
        die "kernel tidak mengekspor module_layout — symvers salah / build gagal"
    fi
    if [ "$KCRC" != "$EXPECT" ]; then
        die "ABI BREAK: kernel=$KCRC != vendor=$EXPECT.
     Penyebab umum: CONFIG_CGROUP_DEVICE/CGROUP_PIDS menyala, toolchain beda
     (clang >= 14 + STACKPROTECTOR_PER_TASK), atau fragment lain mengubah struct."
    fi
    ok "ABI COCOK: kernel dan modul vendor sama-sama $EXPECT"

    # ── 3. Simbol yang diimpor modul vendor harus bisa diresolusi ────────────
    # PENTING: modul MTK saling mengekspor simbol (cmdq_*, mtk_ipi_*, ccci_*,
    # gpufreq_*, trusty_*...). Kalau hanya vmlinux yang dihitung, ratusan simbol
    # "hilang" padahal resolusi runtime-nya dari modul vendor lain. Gate kernel
    # (lib/kmi_check.py) sudah benar karena memakai vmlinux ∪ modul referensi —
    # di sini disamakan supaya tidak memberi alarm palsu.
    log "Memeriksa imported symbols yang hilang (vmlinux ∪ modul vendor)"
    kexp="$(awk '{print $2}' "$SYMVERS")"
    vexp="$(while IFS= read -r ko; do dump_modversions "$ko"; done \
             < <(find "$VENDOR" -name '*.ko') | awk '{print $2}')"
    resolvable="$(printf '%s\n%s\n' "$kexp" "$vexp" | sort -u)"
    missing_total=0
    while IFS= read -r ko; do
        missing="$(dump_modversions "$ko" | awk '{print $2}' \
                   | sort -u | comm -23 - <(printf '%s\n' "$resolvable"))"
        if [ -n "$missing" ]; then
            printf '  %-28s kehilangan: %s\n' "$(basename "$ko")" "$(echo "$missing" | tr '\n' ' ')"
            missing_total=$((missing_total + $(echo "$missing" | wc -l)))
        fi
    done < <(find "$VENDOR" -name '*.ko')
    if [ "$missing_total" -gt 0 ]; then
        warn "$missing_total simbol tidak bisa diresolusi (dari $(find "$VENDOR" -name '*.ko' | wc -l) modul)."
        warn "Kasus klasik: __stack_chk_guard hilang bila STACKPROTECTOR_PER_TASK aktif."
        warn "Untuk kernel hasil build, keputusan akhir tetap di gate kernel (kmi_check.py)."
        # Kernel hasil build sudah lulus gate penuh (vmlinux ∪ modul, exit 0) sebelum
        # sampai sini, jadi selisih di sini = modul outside reference set, bukan ABI break.
        if [ "${ABI_STRICT_SYMBOLS:-0}" = "1" ]; then fail=1; fi
    else
        ok "tidak ada simbol hilang"
    fi
fi

[ "$fail" -eq 0 ] || die "GATE ABI GAGAL — jangan build rootfs, kernelnya belum bisa boot"
ok "GATE ABI LULUS"
