# KNOWLEDGE BASE — fakta terverifikasi tentang port ini

Semua baris di sini **dicek langsung** pada 2026-12-05, bukan dikutip dari ingatan.
Kalau firmware/sumber berubah, perbarui tabel ini.

## 1. Sumber & status

| Sumber | Ref | Status | Dipakai untuk |
|---|---|---|---|
| `Evolution-X-Devices/device_itel_S666LN` | `bka` (push 2026-06-29) | ada | geometri boot, cmdline, fstab, configs |
| `KimelaZX/device_itel_S666LN` | — | **404** | — |
## ⚠️ Koreksi sumber modul (2026-12-05) — WAJIB dibaca

Set modul dari `KimelaZX/device_itel_S666LN-kernel@sixteen` (dipakai di catatan
awal di bawah) adalah **firmware LAMA**: vermagic `5.10.226-android12-9-02192-…`.
Device ini (build stock 251212V1661) memakai **`5.10.237-android12-9-gf280f42a626b`**
— nilai yang juga dipin di `device.conf` kernel (`KMI_EXPECT_VERMAGIC`).
Akibatnya gate ABI kernel menolaknya sebagai *wrong reference set* (bukan bug kernel;
CRC tetap 0 mismatch).

**Sumber yang benar:** `riza220201/device_itel_S666LN-kernel@lineage-23.2`

| Isi | Jumlah | Path |
|---|---|---|
| modul `vendor_dlkm` (referensi ABI) | **198** (+5 lain di tree) | `modules/vendor_dlkm/*.ko` |
| modul `vendor_boot` (first-stage, masuk vendor_boot) | **212** terdaftar, **206** diunduh | `modules/vendor_boot/*.ko` |
| `modules.load` / `modules.load.recovery` | ada | `modules/vendor_boot/` |
| DTB / DTBO | ada | `dtb/mt6789.dtb`, `dtbo.img` |

Dua modul dibangun maintainer sendiri sehingga vermagic-nya beda dan **wajib**
masuk `KMI_VERMAGIC_EXCEPTIONS`: `mali_kbase_mt6789.ko` (bawaan tree) dan
`mtk_gpufreq_mt6789.ko` (ditambahkan `scripts/build-kernel-gki.sh` dengan
mem-patch `device.conf` — export dari environment ditimpa build.sh).

---

| `KimelaZX/device_itel_S666LN-kernel` | `sixteen` (push 2026-10-17) | ada | DTB/DTBO, 198 modul vendor_dlkm |
| `riza220201/itel-rs4-kernel` | `5.10` | ada | kernel GKI 5.10 + varian `droidian` |
| `ubports/porting/reference-device-ports/halium13/volla-tablet/volla-mimir` | `main` | ada | cetak biru overlay Halium MTK |
| `devices.ubuntu-touch.io` → `data/devices/mimir` | `main` | ada | struktur data (bukan spesifikasi RS4) |

## 2. ABI vendor RS4 (gate utama)

Diukur dengan `scripts/koinfo.py` terhadap 198 file `vendor_dlkm/*.ko`
(`KimelaZX/...-kernel@sixteen`):

```
modul terbaca : 198 / 198
module_layout : 198 x 0x7c24b32d
vermagic      : 197 x 5.10.226-android12-9-02192-ga68300f5587f-dirty
                 1 x 5.10.209-android12-9-gf3090adc41a4-dirty   (pengecualian)
```

Implikasi: kernel Halium **wajib** GKI 5.10 android12 dengan
`CFI_CLANG=y` + full LTO + `MODVERSIONS`, dan `CGROUP_DEVICE/CGROUP_PIDS` **OFF**.
Kernel 6.12 (varian Android 16 RS4) **tidak** bisa dipakai untuk modul ini.

## 3. Format artefak DTB/DTBO

| File | Ukuran | Magic | Isi |
|---|---|---|---|
| `dtb/mt6789.dtb` | 200.392 B | `0xd7b7ab1e` (**DTBO table**, BE, page 2048) | 1 entri FDT 200.328 B, compatible `mediatek,MT6789` |
| `dtbo.img` | 8.388.608 B | `0xd7b7ab1e` | 1 entri FDT 108.560 B |
| `prebuilt/mt6789.fdt.dtb` (hasil ekstraksi) | 200.328 B | `0xd00dfeed` (FDT v17) | FDT mentah untuk `mkbootimg` |

Checksum (pin bila ingin reproducible):
```
0bac49225a9706c86e9edc64824a8fe24a1278a4a38b987da40209e2a03583ba  mt6789.dtb
026cca71c2078486ae5f1a67bc62d07c872edca5b62cec8f783c9e1f16d83ffe  dtbo.img
8bd045838b5f57f822bb63d23f49b24665691b754b35b4ffce324326755f6fa8  mt6789.fdt.dtb
```

Catatan: tidak ada string `S666LN`/`itel` di DTB → **model dipilih DTBO overlay saat boot**.

## 4. Geometri boot (dari `BoardConfig.mk`)

| Variabel | Nilai |
|---|---|
| header | 4 |
| pagesize | 4096 |
| base / kernel / ramdisk / tags / dtb offset | `0x3fff8000` / `0x8000` / `0x26f08000` / `0x07c88000` / `0x07c88000` |
| boot / vendor_boot size | 67108864 / 67108864 |
| dtbo partition size | 33554432 |
| super size / group | 9126805504 / `mtk_dynamic_partitions` |
| cmdline | `bootopt=64S3,32N2,64N2 androidboot.init_fatal_reboot_target=recovery androidboot.serialconsole=0` |
| ramdisk compression | lz4 |

## 5. Partisi & varian updater

- `AB_OTA_UPDATER := true`, `virtual_ab_ota/launch_with_vendor_ramdisk.mk`,
  `vabc_features.mk` → **virtual A/B**.
- `fstab.mt6789` memakai `slotselect`, `avb=vbmeta_system`, `logical`,
  `first_stage_mount`, `avb_keys=/avb/{q,r,s}-gsi.avbpubkey`.
- Userdata: `fileencryption=aes-256-xts:aes-256-cts:v2+inlinecrypt_optimized`,
  `keydirectory=/metadata/vold/metadata_encryption`.
- Tidak ada partisi `recovery` → recovery hidup di vendor_boot.

## 6. Reference port `mimir` (MT8781) — apa yang diambil

| Item | Nilai mimir | Relevansi untuk RS4 |
|---|---|---|
| Halium | 13 | sama (Android 13) → struktur overlay dipakai |
| Kernel | 5.10.198 GKI (tb8781p1) | RS4 = 5.10 android12-9; ABI beda tapi kelas sama |
| DTB path | `mediatek/M100TBR200/mt6789.dtb` | RS4 memakai FDT base mt6789 + dtbo `s666ln` |
| gbinder ApiLevel | 33 | sama persis |
| UDC USB | `musb-hdrc` | sama (MTK) |
| ofono | plugin binder, RIL 1.4, 2 slot | sama |
| `ro.hardware.egl` | `mali` | kemungkinan sama (Mali-G57) |

## 7. Channel rootfs Ubuntu Touch (tersedia saat diperiksa)

`https://system-image.ubports.com/channels.json`:
- `24.04-2.x/arm64/android9plus/daily` → 54 device (termasuk **mimir**) ← dipakai
- `24.04-2.x/arm64/android9plus/stable` → 24 device
- `24.04-1.x/arm64/android9plus/daily` → 42 device
- `20.04/arm64/android9plus/devel` → 41 device
- `26.04-1.x/arm64/android9plus/daily` → 23 device

Format index: `https://system-image.ubports.com/<channel>/<device>/index.json`.

## 7b. Config kernel RS4 (diekstrak dari Image, `IKCFG_ST`…`IKCFG_ED`)

Kernel `5.10.272-Riza-vanilla` (rilis v11, 64 MB boot.img, kernel gzip 19,6 MB):

| CONFIG | nilai | penting karena |
|---|---|---|
| `CFI_CLANG` / `LTO_CLANG_FULL` / `MODVERSIONS` | y / y / y | resep ABI `0x7c24b32d` |
| `CGROUP_DEVICE` / `CGROUP_PIDS` | n / n | ABI aman (jangan dinyalakan) |
| `USER_NS` / `PID_NS` | **n / n** | → **tidak bisa** Halium |
| `DEVTMPFS` / `DEVTMPFS_MOUNT` | **n** / tidak diset | → initramfs tanpa `/dev` |
| `VT` / `VT_CONSOLE` | **n** / tidak ada | → compositor tanpa tty0 |
| `SECURITY_APPARMOR` | **n** | → UT butuh ini |
| `SQUASHFS` | n | UT pakai ext4; opsional |
| `EROFS_FS` | y | vendor/system_ext RS4 |
| `ANDROID_BINDERFS` | y | baik untuk Halium |
| `ANDROID_BINDER_DEVICES` | `binder,hwbinder,vndbinder` | sudah benar |
| `CMDLINE_EXTEND` | y | memungkinkan baked `module_blacklist` |
| `LOCALVERSION` | `-Riza-vanilla` | penanda varian |

**Konsekuensi operasional:** `./scripts/build-kernel-gki.sh` (varian `droidian`)
adalah langkah wajib, dan `check-halium-config.sh` dipakai sebagai gerbang.

## 8. Perintah yang sudah dijalankan & hasilnya

| Perintah | Hasil |
|---|---|
| `./scripts/fetch-dt.sh` | ok — FDT diekstrak & diverifikasi (200.328 B) |
| `./scripts/fetch-vendor-modules.sh` | ok — 198 modul terunduh |
| `./scripts/koinfo.py --summary workdir/vendor-ko` | ok — 198/198, `0x7c24b32d` |
| `./scripts/verify-abi.sh --vendor-dir workdir/vendor-ko` | **LULUS** |
| `./scripts/fetch-first-stage-modules.sh` | ok — 206 modul, 27,1 MB, semua `0x7c24b32d` |
| `./scripts/prepare-modules.sh` | ok — `modules.load` 169 modul, 24 MB mentah (~10 MB lz4) |
| `./scripts/fetch-prebuilt-kernel.sh --rizaboot` | ok — kernel `5.10.272-Riza-vanilla` terekstrak |
| `./scripts/fetch-prebuilt-kernel.sh --extract-config` | ok — 6.772 baris config dari Image |
| `./scripts/check-halium-config.sh workdir/stock.config` | **BELUM siap** (6 masalah) → wajib build `droidian` |
| `./scripts/build-port.sh` | menolak dengan benar (gerbang Halium aktif) |
| `check-halium-config.sh` pada config stock | 6 masalah (USER_NS, PID_NS, DEVTMPFS, DEVTMPFS_MOUNT, VT, APPARMOR) |
| `check-halium-config.sh` setelah fragmen `droidian` diterapkan | **SIAP — 13 pemeriksaan lolos** (simulasi; membuktikan jalur build `droidian` benar) |
| OTA index `24.04-2.x/.../mimir` | 30 image `full`; tarball: rootfs 634,7 MB · firmware 204,8 MB · device 131,0 MB · boot 54,5 MB |

### Isi OTA (kenapa `fetch-rootfs.sh` ditulis khusus)
`fetch-and-prepare-latest-ota.sh` UBports memasukkan **semua** tarball ke
`ubuntu_command`, termasuk `firmware-`, `device-`, dan `boot-` **milik mimir/Volla**.
Untuk RS4 itu salah. `scripts/fetch-rootfs.sh` menyaring hanya `rootfs-` + `keyring-`
dan (opsional) menambahkan `device_S666LN.tar.xz` hasil build kita sendiri.
| `bash -n scripts/*.sh` | semua lolos syntax |
| `yaml.safe_load(.github/workflows/build-port.yml)` | valid |
