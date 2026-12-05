# Ubuntu Touch untuk Itel RS4 (S666LN / MediaTek MT6789)

Repo porting **Ubuntu Touch (Halium 13)** untuk **Itel RS4**, dibangun dari fakta
terverifikasi tentang device ini — bukan copy-paste dari port lain.

> Status: **artefak build LENGKAP & terverifikasi di CI; belum pernah di-boot di hardware.**
>
> Run final: `47563413456` (2026-12-05) — `kernel_mode=build`, `strict_halium=true`,
> `build_rootfs=true` → **sukses**, `Halium-ready: YA`.
>
> | Artefak | Ukuran | Catatan |
> |---|---|---|
> | `boot.img` | 64 MiB | kernel droidian byte-identik (`-Riza-droidian`) |
> | `vendor_boot.img` | 64 MiB | header v4, DTB MT6789, 203 modul, ABI `0x7c24b32d` |
> | `dtbo.img` | 8 MiB | 1 entri FDT panel RS4 |
> | `device_S666LN.tar.xz` | 47 MB | overlay Halium + `partitions/` |
> | `ubuntu.img.zst` | 707 MB | rootfs UT 24.04-2.x, 2,9 GB setelah dekompresi |
>
> Sisa satu langkah yang **hanya bisa dilakukan di HP**: flash + boot pertama.
> Ikuti [`docs/03-FLASHING-DAN-TESTING.md`](docs/03-FLASHING-DAN-TESTING.md)
> (backup wajib dulu — device belum pernah di-flash ROM/kernel custom).

---

## Ringkasan keputusan (dan alasannya)

| Keputusan | Pilihan | Alasan singkat |
|---|---|---|
| Versi Halium | **13** | RS4 = Android 13 (`ro.build.version.release=13`), vendor blobs API 33 → `gbinder.conf ApiLevel=33`. Rootfs UT 24.04-2.x. |
| Sumber kernel | **GKI 5.10 android12-9** (`riza220201/itel-rs4-kernel@5.10`) varian **`droidian`** | Modul `vendor_dlkm` RS4 hanya load pada satu ABI: `module_layout=0x7c24b32d`. Tree itu memverifikasi 198/198 modul dan punya fragment `droidian` (USER_NS/PID_NS/DEVTMPFS/VT/CMDLINE_EXTEND) yang dibutuhkan Halium. **Kernel prebuilt varian `vanilla` TIDAK bisa dipakai** — config ter-embed-nya `USER_NS=n DEVTMPFS=n VT=n APPARMOR=n` (saya ekstrak & verifikasi). |
| Device tree Android | `Evolution-X-Devices/device_itel_S666LN@bka` | Sumber geometri boot, cmdline, daftar partisi, config audio/wifi/NFC. **Hanya dipakai sebagai referensi**, tidak dibangun. |
| DTB / DTBO | prebuilt dari `riza220201/device_itel_S666LN-kernel@lineage-23.2` | DTS spesifik RS4 (panel, touch, kamera) tidak dipublikasikan. |
| Rootfs | OTA UBports resmi (channel `arm64/android9plus`) | Port UT tidak membangun rootfs dari nol. Adaptasi per-device lewat overlay + kernel. |
| Partisi | **Virtual A/B**, system di **super** dinamis | `AB_OTA_UPDATER=true`, `launch_with_vendor_ramdisk`, `BOARD_SUPER_PARTITION_GROUPS=mtk_dynamic_partitions`. |

**Anda tidak perlu "punya Halium".** Halium tidak dibangun manual: repo ini hanya
menyiapkan *kernel*, *overlay*, dan *deviceinfo*; image Halium + rootfs diambil
dari infrastruktur UBports oleh `halium-generic-adaptation-build-tools`.

---

## Struktur repo

```
.
├── deviceinfo                     # konfigurasi utama port (geometri boot, kernel, rootfs)
├── config/
│   ├── halium.config-rs4          # fragment kernel untuk Halium (hati-hati: CGROUP_*!)
│   ├── modules-first-stage-stock.txt   # urutan modul first-stage stock RS4
│   ├── modules-vendor-stock.txt        # 177 modul vendor_dlkm stock
│   └── modules-halium-extra.txt        # modul tambahan Halium + penanda #REQUIRED
├── overlay/system/...             # overlay rootfs UT (ofono MTK, gbinder, NM, deviceinfo UI)
├── vendor-ramdisk-overlay/lib/modules/ # modul yang masuk vendor_boot (diisi otomatis)
├── ramdisk-recovery-overlay/       # overlay recovery UBports
├── prebuilt/                       # Image.gz, dtb, dtbo (hasil fetch/build; git-ignored)
├── scripts/                        # semua otomasi (lihat tabel di bawah)
├── .github/workflows/build-port.yml # CI GitHub Actions 4 tahap
├── .gitlab-ci.yml                  # alternatif: CI UBports (bila repo di GitLab)
└── docs/                           # rencana, analisa, flashing, CI, troubleshooting
```

### Skrip

| Skrip | Fungsi |
|---|---|
| `scripts/fetch-dt.sh` | ambil DTB/DTBO prebuilt → **ekstrak FDT mentah** (file `dtb/mt6789.dtb` ternyata DTBO table, bukan FDT!) |
| `scripts/fetch-vendor-modules.sh` | unduh 198 modul `vendor_dlkm` (referensi ABI) |
| `scripts/fetch-prebuilt-kernel.sh` | ekstrak `Image.gz` dari `boot.img`, dan **ekstrak `.config` ter-embed** (`IKCFG_ST`) — jadi tidak wajib punya `boot.img` stock |
| `scripts/check-halium-config.sh` | **PREFLIGHT**: apakah kernel layak Halium (USER_NS/DEVTMPFS/VT/AppArmor/BinderFS) + guard ABI |
| `scripts/fetch-first-stage-modules.sh` | unduh 206 modul `ramdisk/*` → isi `vendor_boot` |
| `scripts/unpack-bootimg.py` | parser boot/vendor_boot image (header v0–v4) tanpa paket eksternal |
| `scripts/build-kernel-gki.sh` | build kernel varian `droidian` (Halium-ready) dari tree GKI 5.10 |
| `scripts/prepare-modules.sh` | susun `/lib/modules/<kver>` + `modules.load` untuk vendor_boot |
| `scripts/verify-abi.sh` | **GATE ABI**: `module_layout` + simbol hilang |
| `scripts/koinfo.py` | baca vermagic/CRC dari `.ko` tanpa `kmod` |
| `scripts/extract-dtb.py` | parser DTBO table (big-endian) → FDT |
| `scripts/build-port.sh` | orkestrator: prasyarat → modul → gate → boot/vendor_boot → tarball |
| `scripts/fetch-rootfs.sh` | unduh OTA UBports → `ubuntu.img.zst` |

---

## Mulai cepat (lokal, Linux)

```bash
# 0. Dependensi (Ubuntu 22.04/24.04)
sudo apt install -y git curl python3 jq kmod bc bison build-essential cpio \
    fakeroot flex libelf-dev libssl-dev lz4 xz-utils zstd unzip \
    python2 pahole libbpf-dev img2simg android-sdk-libsparse-utils

# 1. DTB/DTBO + modul vendor (cepat, ~4 menit)
./scripts/fetch-dt.sh
./scripts/fetch-vendor-modules.sh
./scripts/verify-abi.sh --vendor-dir workdir/vendor-ko     # harus LULUS

# 2. Modul first-stage (206 modul, untuk vendor_boot)
./scripts/fetch-first-stage-modules.sh
./scripts/prepare-modules.sh

# 3. WAJIB: build kernel varian "droidian" (Halium-ready).
#    Base config diambil otomatis dari config stock RS4 yang ter-embed di Image
#    (tidak perlu boot.img stock). ~20-40 menit, butuh swap.
./scripts/build-kernel-gki.sh

# 4. Bangun boot.img + vendor_boot.img + device tarball
./scripts/build-port.sh

# 5. Rootfs Ubuntu Touch (rootfs generik + overlay device kita)
./scripts/fetch-rootfs.sh --device-tar out/device_S666LN.tar.xz
```

Semua hasil ada di `out/`.

Mulai cepat versi **GitHub Actions** (tanpa Linux lokal): lihat
[`docs/04-BUILD-GITHUB-ACTIONS.md`](docs/04-BUILD-GITHUB-ACTIONS.md).

---

## Lima hal yang paling menentukan berhasil/gagal

0. **Kernel harus varian Halium.** Ini jebakan paling mahal: kernel Android
   (termasuk kernel custom populer untuk RS4) punya `USER_NS=n, DEVTMPFS=n, VT=n,
   SECURITY_APPARMOR=n`. Halium tidak bisa jalan di atasnya. Karena itu repo ini
   **menolak** melanjutkan build (`check-halium-config.sh`) kecuali kernel layak.
1. **ABI kernel.** `module_layout` harus `0x7c24b32d`. Satu `CONFIG_CGROUP_DEVICE=y`
   saja sudah menggeser layout struct → semua 198 modul menolak load → device mati
   total (tanpa storage, tanpa layar). Karena itu `config/halium.config-rs4`
   **sengaja tidak** mengambil `CGROUP_DEVICE/CGROUP_PIDS` dari `halium.config` UBports.
2. **Modul harus ada di `vendor_boot`.** Boot header v4 + `BOARD_USES_GENERIC_KERNEL_IMAGE`,
   jadi modul first-stage (ufs, display, touch, charger) diangkut vendor ramdisk.
   `scripts/prepare-modules.sh` menyusunnya, termasuk menolak modul dengan vermagic beda.
3. **DTB vs DTBO.** FDT base hanya `mediatek,MT6789`; **model RS4 dipilih overlay DTBO
   saat boot**. Jangan pakai `dtbo.img` device lain — panel/touch akan salah.
4. **`systempart=/dev/mapper/system`.** Wajib ada di vendor cmdline karena system
   berada di super partisi dinamis.

---

## Roadmap

- [x] Analisa sumber & verifikasi ABI (198/198, `0x7c24b32d`)
- [x] `deviceinfo`, overlay Halium MTK, skrip build, CI GitHub Actions
- [x] Gate ABI otomatis (tanpa ketergantungan `kmod`)
- [x] Preflight kesiapan Halium + ekstraksi config stock tanpa `boot.img`
- [ ] Build kernel varian `droidian` (~30 menit di runner)
- [ ] Boot pertama: recovery UBports + instal rootfs
- [ ] Verifikasi fitur: display, touch, WiFi, RIL/call/SMS, audio, kamera, sensor, GPS
- [ ] Ajukan sebagai community port di `gitlab.com/ubports/porting/community-ports`
- [ ] Tambahkan data device di `devices.ubuntu-touch.io` (lihat `docs/06`)

Detail tiap langkah: [`docs/01-RENCANA-PORTING.md`](docs/01-RENCANA-PORTING.md).

---

## Kredit

Port ini berdiri di atas kerja orang lain:
- **UBports** — Halium, `halium-generic-adaptation-build-tools`, dan port referensi
  `volla-mimir` (MT8781, Halium 13) yang menjadi cetak biru overlay MTK.
- **Riza (`riza220201`)** — kernel GKI 5.10 RS4 + gate KMI (198 modul) + fragment
  `droidian`; tanpa ini port tidak punya kernel yang layak.
- **KimelaZX / KimelaZPrjkt** — device tree Android RS4, OrangeFox, artefak DTB/DTBO/modul.
- **Evolution-X-Devices** — `device_itel_S666LN@bka` (referensi geometri boot & config).
- **Google/AOSP** — GKI `android12-5.10-lts`.

Lisensi: skrip & dokumentasi di repo ini **GPL-3.0**; konten yang diturunkan dari
port mimir mengikuti lisensi aslinya (GPL-3.0).
