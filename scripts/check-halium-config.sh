#!/bin/bash
# scripts/check-halium-config.sh — PREFLIGHT: apakah .config kernel siap untuk Halium/UT?
#
# Kenapa ada:
#   Saya mengekstrak config dari kernel prebuilt rilis Riza (varian "vanilla"):
#       CONFIG_USER_NS=n  CONFIG_PID_NS=n  CONFIG_DEVTMPFS=n
#       CONFIG_VT=n       CONFIG_SECURITY_APPARMOR=n  CONFIG_SQUASHFS=n
#   -> kernel itu TIDAK BISA menjalankan Halium, sebaik apa pun ia menjalankan ROM.
#   Tanpa pemeriksaan ini, mudah sekali membuang hari men-debug boot yang memang
#   tidak mungkin berhasil. Skrip ini menjawab pertanyaan itu dalam 1 detik.
#
# Pakai:
#   ./scripts/check-halium-config.sh workdir/stock.config
#   ./scripts/extract-config.sh && ./scripts/check-halium-config.sh .build/ikconfig/stock.config
#
# Exit: 0 = siap, 1 = ada yang kurang, 2 = file tidak terbaca
set -uo pipefail
. "$(dirname "$0")/lib/common.sh"

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
    sed -n '2,22p' "$0"; exit 0
fi
CFG="${1:-}"
[ -n "$CFG" ] || die "pakai: $0 <path/ke/.config>"
[ -f "$CFG" ] || { warn "file tidak ada: $CFG"; exit 2; }

get() {  # get CONFIG_X -> nilai (y/n/m/string) atau "<tidak diset>"
    local v
    v="$(grep -m1 -E "^$1=" "$CFG" | cut -d= -f2- || true)"
    if [ -z "$v" ]; then
        grep -qm1 -E "^# $1 is not set" "$CFG" && { echo "n"; return; }
        echo "<tidak diset>"
    else
        echo "$v"
    fi
}

ok_n=0; bad_n=0
need_y() {
    local k="$1" why="$2" v; v="$(get "$k")"
    case "$v" in y|m) printf '  \033[1;32mOK\033[0m   %-34s %s\n' "$k" "$why"; ok_n=$((ok_n+1)) ;;
        *) printf '  \033[1;31mKURANG\033[0m %-34s %s (sekarang: %s)\n' "$k" "$why" "$v"; bad_n=$((bad_n+1)) ;; esac
}
need_off() {
    local k="$1" why="$2" v; v="$(get "$k")"
    case "$v" in
        n|"<tidak diset>") printf '  \033[1;32mOK\033[0m   %-34s %s\n' "$k (off)" "$why"; ok_n=$((ok_n+1)) ;;
        *) printf '  \033[1;31mBAHAYA\033[0m %-34s %s (sekarang: %s)\n' "$k" "$why" "$v"; bad_n=$((bad_n+1)) ;; esac
}
warn_if_missing() {
    local k="$1" why="$2" v; v="$(get "$k")"
    case "$v" in y|m) printf '  \033[1;32mOK\033[0m   %-34s %s\n' "$k" "$why" ;;
        *) printf '  \033[1;33mopsional\033[0m %-30s %s (sekarang: %s)\n' "$k" "$why" "$v" ;; esac
}

echo "Memeriksa: $CFG"
echo "versi: $(get CONFIG_LOCALVERSION)   (CFI=$(get CONFIG_CFI_CLANG) LTO=$(get CONFIG_LTO_CLANG) MODVERSIONS=$(get CONFIG_MODVERSIONS))"
echo
echo "── Wajib untuk Halium/UT ─────────────────────────────────────────────"
need_y CONFIG_MODULES            "modul first-stage di vendor_boot"
need_y CONFIG_USER_NS            "container lxc-android"
need_y CONFIG_PID_NS             "container lxc-android"
need_y CONFIG_NAMESPACES         "container lxc-android"
need_y CONFIG_DEVTMPFS           "initramfs-tools/udev butuh /dev"
need_y CONFIG_DEVTMPFS_MOUNT     "/dev otomatis ter-mount"
need_y CONFIG_VT                 "compositor ambil DRM master via /dev/tty0"
need_y CONFIG_SECURITY_APPARMOR  "confinement app Ubuntu Touch"
need_y CONFIG_ANDROID_BINDERFS   "binder per-container"
echo
echo "── ABI (jangan diubah!) ──────────────────────────────────────────────"
need_y CONFIG_CFI_CLANG          "ABI vendor (module_layout 0x7c24b32d)"
need_y CONFIG_MODVERSIONS        "CRC per simbol vs modul vendor"
need_off CONFIG_CGROUP_DEVICE    "menggeser module_layout -> 198 modul ditolak"
need_off CONFIG_CGROUP_PIDS      "menggeser module_layout -> 198 modul ditolak"
echo
echo "── Sangat dianjurkan ────────────────────────────────────────────────"
warn_if_missing CONFIG_SQUASHFS       "image squashfs (UT memakai ext4, tapi aman ada)"
warn_if_missing CONFIG_EROFS_FS       "vendor/system_ext RS4 memakai erofs"
warn_if_missing CONFIG_BT_HCIVHCI     "Bluetooth di container (bluebinder)"
warn_if_missing CONFIG_V4L2_LOOPBACK  "kamera via container (Waydroid/Anbox)"
warn_if_missing CONFIG_DM_CRYPT       "enkripsi rootfs UT"
warn_if_missing CONFIG_EXT4_FS        "rootfs.img UT diformat ext4"
echo
echo "── Catatan khusus RS4 ───────────────────────────────────────────────"
printf '  %-50s %s\n' "CONFIG_ZRAM" "$(get CONFIG_ZRAM)  <- sengaja OFF (brick OrangeFox)"
printf '  %-50s %s\n' "CONFIG_ANDROID_BINDER_DEVICES" "$(get CONFIG_ANDROID_BINDER_DEVICES)"
printf '  %-50s %s\n' "CONFIG_CMDLINE_EXTEND" "$(get CONFIG_CMDLINE_EXTEND)"

echo
if [ "$bad_n" -eq 0 ]; then
    ok "SIAP untuk Halium ($ok_n pemeriksaan lolos)"
    exit 0
else
    warn "BELUM siap: $bad_n masalah. Pakai fragmen config/halium.config-rs4 saat build,
     atau bangun varian 'droidian' (./scripts/build-kernel-gki.sh) yang menambahkan
     USER_NS/PID_NS/DEVTMPFS/VT."
    exit 1
fi
