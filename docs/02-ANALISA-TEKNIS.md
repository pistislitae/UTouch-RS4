# 02 — Analisa Teknis: dari spesifikasi ke `deviceinfo`

Dokumen ini menjelaskan **asal setiap nilai** di `deviceinfo` dan `config/`.
Kalau ada nilai yang Anda ubah, ubah dengan alasan — bukan karena "kayaknya".

---

## 1. Spesifikasi RS4 (terverifikasi) vs data yang Anda tempel

| Item | RS4 (terverifikasi) | Catatan |
|---|---|---|
| SoC | MediaTek **MT6789** / Helio G99 | `TARGET_BOARD_PLATFORM := mt6789` (BoardConfig.mk) |
| CPU | 2×A76 @2.2 + 6×A55 @2.0 | `TARGET_CPU_VARIANT := cortex-a76`, 2nd arch `cortex-a55` |
| GPU | Mali-G57 MC2 (Valhall) | `TARGET_USES_VULKAN := true` |
| RAM/Storage | 8/12 GB, 128/256 GB UFS 2.2 | `ufs-mediatek-mod` di modul first-stage |
| Display | 6.56" 720×1612, 60/90/120 Hz, density 273–292 | `TARGET_SCREEN_DENSITY := 292`; panel **FT8057S** atau **TD4160** |
| Baterai | 5000 mAh, 45 W | charger `tran_chg`, `sc8510/sc8548` |
| Android | 13 (API 33) | → **Halium 13** |
| Partisi | Virtual A/B, super dinamis | `AB_OTA_UPDATER=true`, `launch_with_vendor_ramdisk` |

> Data "12.6 inci / 10.000 mAh / MT8781" yang Anda tempel adalah **Volla Tablet
> (mimir)**. Sudah saya buang dari `deviceinfo`; hanya strukturnya yang dipakai.

---

## 2. Geometri boot — dari `BoardConfig.mk` ke `deviceinfo`

```
BOARD_BOOT_HEADER_VERSION := 4           → deviceinfo_bootimg_header_version="4"
BOARD_USES_GENERIC_KERNEL_IMAGE := true  → kernel di boot, modul di vendor_boot
BOARD_RAMDISK_USE_LZ4 := true            → deviceinfo_ramdisk_compression="lz4"
BOARD_KERNEL_SEPARATED_DTBO := true      → dtbo.img terpisah (partisi dtbo)
BOARD_INCLUDE_DTB_IN_BOOTIMG := true     → dtb menempel di boot.img
BOARD_KERNEL_PAGESIZE := 4096            → deviceinfo_flash_pagesize="4096"
BOARD_KERNEL_BASE := 0x3fff8000          → deviceinfo_flash_offset_base
BOARD_KERNEL_OFFSET := 0x00008000        → deviceinfo_flash_offset_kernel
BOARD_RAMDISK_OFFSET := 0x26f08000       → deviceinfo_flash_offset_ramdisk
BOARD_KERNEL_TAGS_OFFSET := 0x07c88000   → deviceinfo_flash_offset_tags
BOARD_DTB_OFFSET := 0x07c88000           → deviceinfo_flash_offset_dtb
BOARD_BOOTIMAGE_PARTITION_SIZE := 67108864        → deviceinfo_bootimg_partition_size
BOARD_VENDOR_BOOTIMAGE_PARTITION_SIZE := 67108864 → deviceinfo_vendor_boot_partition_size
BOARD_SUPER_PARTITION_SIZE := 9126805504          → deviceinfo_super_partition_size
```

### Kenapa header 4 mengubah banyak hal
Dengan header v4, cmdline *kernel* ada di `vendor_boot` (`--vendor_cmdline`), bukan di
`boot.img`. Karena itu di `deviceinfo` saya isi `deviceinfo_kernel_vendor_cmdline`,
dan `deviceinfo_kernel_cmdline=""`. Adaptation tools UBports sudah menangani
perbedaan ini (`make-bootimage.sh`), tapi **`systempart=` harus tetap ada** — tanpa
itu first-stage tidak menemukan system di dalam super.

### Kenapa `systempart=/dev/mapper/system`
`BOARD_SUPER_PARTITION_GROUPS := mtk_dynamic_partitions` berisi
`odm_dlkm product system system_ext vendor vendor_dlkm`. Rootfs UT hidup sebagai
logical partition `system` di dalam super → harus diakses via device-mapper.

---

## 3. Kernel: mengapa varian `droidian`, dan mengapa ABI adalah segalanya

### KMI / `module_layout`
Di GKI, kernel tidak boleh mengubah layout struct yang terlihat modul. Setiap build
menghasilkan CRC `module_layout` dari genksyms. Modul `vendor_dlkm` RS4 hanya mau load
kalau CRC-nya **persis** sama.

**Terverifikasi oleh saya sendiri** (bukan percaya README):

```
$ ./scripts/koinfo.py --summary workdir/vendor-ko
modul terbaca : 198 / 198
vermagic      :
    197  5.10.226-android12-9-02192-ga68300f5587f-dirty SMP preempt mod_unload modversions aarch64
      1  5.10.209-android12-9-gf3090adc41a4-dirty SMP preempt mod_unload modversions aarch64
module_layout :
    198  0x7c24b32d
```

Tiga konsekuensi:
1. Kernel **harus** 5.10 android12 (bukan 6.1/6.12). RS4 di Android 16 memang pindah
   ke KMI 6.12 — **jangan** pakai tree itu untuk Halium, karena modul vendor 5.10
   tidak akan load.
2. Config harus menyertakan `CONFIG_CFI_CLANG=y`, full `LTO`, `MODVERSIONS` —
   kombinasi ini yang mereproduksi CRC. Karena itu base config diambil dari
   **boot.img stock**, bukan ditulis tangan.
3. `CONFIG_CGROUP_DEVICE` dan `CONFIG_CGROUP_PIDS` **harus tetap OFF**. `halium.config`
   UBports standar menyalakan `CGROUP_DEVICE=y`; di RS4 itu = brick. Fragment kita
   (`config/halium.config-rs4`) sengaja menghilangkannya, dan kernel tree riza
   memverifikasi ini di setiap build.

### Bukti terukur: config kernel RS4 yang beredar vs yang dibutuhkan Halium
Saya ekstrak config dari `Image` (rilis kernel RS4, varian `vanilla`):

| CONFIG | Vanilla (Android) | Dibutuhkan Halium | Varian `droidian` |
|---|---|---|---|
| `USER_NS` | **n** | y | y |
| `PID_NS` | **n** | y | y |
| `DEVTMPFS` | **n** | y | y |
| `VT` | **n** | y | y |
| `SECURITY_APPARMOR` | **n** | y | y |
| `SQUASHFS` | **n** | -*  | y |
| `CFI_CLANG` + `LTO_CLANG_FULL` + `MODVERSIONS` | y | y (ABI) | y |
| `CGROUP_DEVICE` / `CGROUP_PIDS` | n / n | n (ABI) | n / n |

\* UT memakai rootfs ext4; squashfs hanya "aman ada".
Kesimpulan praktis: **hanya varian `droidian` yang bisa boot Ubuntu Touch**, dan
itulah yang dibangun `scripts/build-kernel-gki.sh` (yang juga menjalankan
`check-halium-config.sh` sebagai gerbang).

### Fitur Halium lain yang dibutuhkan (dan ada di fragment `droidian`)
| CONFIG | Kenapa |
|---|---|
| `USER_NS`, `PID_NS` | container `lxc-android` tempat userspace Android berjalan |
| `DEVTMPFS`, `DEVTMPFS_MOUNT` | initramfs-tools + udev butuh `/dev`; MTK stock mematikannya |
| `VT`, `VT_CONSOLE` | kompositor (Lomiri/wlroots) ambil DRM master via `/dev/tty0` |
| `CMDLINE_EXTEND` + baked `module_blacklist` | supaya `scp`/`camera_dip_isp6s`/`swpm` tidak
  merusak boot walau cmdline dari vendor_boot berbeda |
| `SECURITY_APPARMOR` | confinement app Ubuntu Touch |

### Module blacklist — kenapa
Dari fragment kernel (dan diduplikasi di `overlay/etc/modprobe.d/blacklist-rs4.conf`):
- `scp` → SError/brownout saat init (SCP firmware RS4 rewel di non-Android);
- `camera_dip_isp6s` → CFI panic saat load;
- `mtk-swpm*`, `mtk_cm_mgr*` → follower register, ikut mati bila `scp` mati;
- `emi-mpu-v2` → memicu masalah IOMMU (device `mimir` juga mem-blacklist ini).

---

## 4. Modul untuk `vendor_boot`: satu-satunya bagian yang benar-benar "menyambung"

Skema GKI header v4:
```
boot.img        = kernel + FDT (mt6789.fdt.dtb)          [v4: tanpa ramdisk utama]
vendor_boot.img = vendor ramdisk (init + modules.load) + cmdline + dtb
```
Tanpa modul di vendor_boot, kernel tidak bisa mount rootfs (driver UFS adalah `=m`),
tidak menyalakan layar (DRM/panel `=m`), tidak mengisi baterai (`=m`).

Karena adaptation tools tidak menjalankan `modules_install`
(`deviceinfo_kernel_disable_modules="true"`) — dan **itu memang benar** karena kita
tidak ingin kernel GKI "mengklaim" modul vendor — `scripts/prepare-modules.sh`
menyusun `/lib/modules/<kver>` dari dua sumber:

1. **Modul hasil build kernel** (in-tree): first-stage, storage, fs, pinctrl, charger, touch.
2. **Modul vendor prebuilt** (198 dari `vendor_dlkm`, yang tidak ada padanannya di GKI):
   camera imgsensor, scp/adsp, mali kbase, dsb — **hanya** yang vermagic-nya cocok.

Urutan modul first-stage memakai urutan stock RS4 (`config/modules-first-stage-stock.txt`)
karena driver MTK sensitif terhadap urutan (pinctrl → clk → pmic → storage → display).

Daftar recovery stock (199 modul) tersedia di `config/modules-recovery-stock.txt`,
dipakai untuk recovery UBports.

---

## 5. Overlay rootfs: apa yang diadaptasi dari mimir, apa yang tidak

| File | Dari mimir? | Perubahan untuk RS4 |
|---|---|---|
| `etc/ofono/binder.d/mtk.conf` | ya | disimpan: RIL 1.4, dual SIM — platform MTK sama |
| `etc/ofono/ril_subscription.d/mtk.conf` | ya | disimpan |
| `etc/gbinder.conf` | ya | `ApiLevel = 33` (Android 13) — sama, karena mimir juga 13 |
| `etc/fscrypt.conf` | ya | disimpan (kebijakan enkripsi rootfs) |
| `etc/usb-moded/90-device-specific-config.ini` | ya | `musb-hdrc` — UDC MT6789 sama |
| `etc/NetworkManager/conf.d/*` | ya | disimpan (WiFi MTK `ap-with-password`) |
| `etc/deviceinfo/devices/S666LN.yaml` | diadaptasi | `deviceType: phone`, `GridUnit: 16` (ponsel, bukan tablet 18) |
| `etc/modprobe.d/blacklist-rs4.conf` | **baru** | dari fragment kernel `droidian` RS4 |
| `usr/lib/modules-load.d/*` | **tidak dipakai** | mimir memuat ±200 modul lewat systemd; untuk Halium modul dimuat dari `vendor_boot` — menduplikasinya justru berisiko |

**Yang sengaja tidak diambil dari mimir:** `init.mt8781.rc` (model tablet, ST NFC,
import rc yang tidak ada di RS4), `res/images` recovery ukuran tablet, konfigurasi
panel (mimir memakai `tb8781p1_*`; RS4 `s666ln` dengan FT8057S/TD4160).

---

## 6. Risiko teknis yang sudah teridentifikasi

| # | Risiko | Dampak | Mitigasi di repo ini |
|---|---|---|---|
| R1 | `boot.img` stock tidak tersedia untuk ekstraksi config | kernel tidak bisa dibangun dengan ABI benar | **teratasi**: config RS4 ter-embed di `Image` (`IKCFG_ST`) → `build-kernel-gki.sh` mengambilnya otomatis |
| R2 | Config stock RS4 punya opsi yang bergantung pada vendor patch | build kernel gagal di link/config | tree riza sudah melalui ini; `sources.lock` + `kmi-unresolved.baseline` |
| R3 | Panel ganda (FT8057S / TD4160) | layar mati di sebagian unit | kedua driver ada di modul; `dtbo.img` RS4 memilih overlay yang benar |
| R4 | Recovery UBports butuh touch | tidak bisa instal rootfs | `ramdisk-recovery-overlay/` + modul recovery; catatan: `adaptive-ts.ko` menolak init bila `bootmode==2` (RECOVERY_BOOT) — lihat docs/05 |
| R5 | Super partition penuh | rootfs gagal dibuat | `deviceinfo_system_partition_size="3584M"` konservatif; ukur `lpdump` dulu |
| R6 | Transsion DSP volume (`DSPVolumeSynchronizer`) | suara tidak sinkron / tidak ada | konfigurasi audio via `PulseaudioModulesDroid_ExtraCardArgs` + catatan docs/05 |
| R7 | Tidak ada fastboot yang andal di sebagian unit RS4 | flashing gagal | jalur MTK DA (`antumbra`/SP Flash Tool) + PBRP/OrangeFox |

---

## 7. Kenapa saya tidak memilih jalur lain

- **Mainline Linux (postmarketOS-style)** — MT6789 belum punya dukungan mainline
  yang cukup (panel, UFS, modem). Jalan berbulan-bulan, bukan jalur port UT.
- **Halium 12** — sebenarnya bisa (mimir memakai 13, kernel MT6789 UBports punya
  branch `halium-12.0`), tapi blobs RS4 adalah Android 13; memaksa 12 menambah
  masalah `gbinder`/`libhybris` tanpa keuntungan. Halium 13 = paling sedikit friksi.
- **Menunggu Itel merilis source kernel** — belum ada; GKI 5.10 dari tree riza
  sudah memenuhi syarat dan terbukti boot di stock & custom ROM.
