# 01 — Rencana Porting Ubuntu Touch untuk Itel RS4

Dokumen ini adalah rencana kerja yang bisa dieksekusi, disusun setelah seluruh
sumber Anda diperiksa. Setiap klaim faktual punya alamat (repo/branch/file) supaya
bisa diverifikasi ulang saat firmware atau sumber berubah.

---

## 1. Kondisi awal: apa yang sebenarnya Anda punya

| Sumber yang Anda berikan | Status saat diperiksa | Isi yang berguna |
|---|---|---|
| `Evolution-X-Devices/device_itel_S666LN` | **ada**, branch `bka`, `cnb` (push terakhir 2026-06-29) | `BoardConfig.mk` (geometri boot, super, cmdline), `device.mk` (A/B virtual), `rootdir/etc/fstab.mt6789`, `configs/` (audio, wifi, NFC, thermal) |
| `KimelaZX/device_itel_S666LN` | **404** (tidak ada) | — (link yang Anda pakai mengarah ke issue Axion #365) |
| `AxionAOSP/official_devices#365` | ada | mengonfirmasi codename & maintainer: `device_itel_S666LN/tree/axion-16.1` oleh @gustmynuts |
| `KimelaZX/device_itel_S666LN-kernel` | ada, branch `sixteen` | `dtb/mt6789.dtb`, `dtbo.img`, `ramdisk/*.ko` (211), `vendor_dlkm/*.ko` (**198**) |
| `devices.ubuntu-touch.io` → `data/devices/mimir` | ada | `mimir` = **Volla Tablet**, **MT8781**, Halium **13**, kernel **5.10.198** — bukan RS4, tapi satu keluarga SoC |

### Tiga temuan yang mengubah strategi

**Temuan 1 — `mimir` bukan device Anda.**
File `data.md` di path mimir menjelaskan: Volla Tablet, 12.6", baterai 10.000 mAh,
MT8781 (versi tablet dari MT6789), Halium 13, kernel 5.10.198. Data spesifikasi
yang Anda tempel (RAM "12 GB tidak diketahui @2133 MHz", dll.) memang berasal dari
sana. **Nilai itu tidak boleh dipakai mentah** untuk RS4 (RS4: 6.56" 720×1612,
5000 mAh, MT6789). Yang *bisa* dipakai dari mimir adalah **struktur port-nya**
(overlay Halium MTK, ofono binder, usb-moded musb, dsb.), bukan angkanya.

**Temuan 2 — kernel RS4 yang layak untuk Halium sudah ada.**
`KimelaZX/...-kernel@sixteen` hanya berisi artefak: **tidak ada `Image.gz`**
(tidak ada rilis, tidak ada tag). Jadi Anda *tidak bisa* langsung membangun boot
image dari situ. Yang menyelamatkan: `riza220201/itel-rs4-kernel@5.10` — kernel
GKI `android12-5.10-lts` untuk RS4 yang:
- lolos ABI gate terhadap **198 modul vendor** (`module_layout=0x7c24b32d`),
- punya `config/droidian.fragment` yang **secara eksplisit** menyiapkan Halium
  (`USER_NS`, `PID_NS`, `DEVTMPFS`, `VT`, `CMDLINE_EXTEND`, `module_blacklist`),
- punya varian build `droidian` di `build.sh`.

Artinya: kerja "kernel Halium" yang biasanya jadi tahap tersulit di port MTK,
di device ini **sudah 90% selesai** oleh orang lain.

**Temuan 3 — kernel prebuilt RS4 yang beredar tidak layak Halium.**
Saya ekstrak `.config` yang ter-embed di dalam `Image` rilis kernel RS4
(`IKCFG_ST…IKCFG_ED`) dan hasilnya:

```
CONFIG_USER_NS=n  CONFIG_PID_NS=n  CONFIG_DEVTMPFS=n
CONFIG_VT=n       CONFIG_SECURITY_APPARMOR=n  CONFIG_SQUASHFS=n
CONFIG_CFI_CLANG=y CONFIG_LTO_CLANG_FULL=y CONFIG_MODVERSIONS=y
CONFIG_CGROUP_DEVICE=n CONFIG_CGROUP_PIDS=n      (bagus: ABI aman)
```

Artinya kernel itu **Android kernel**: bagus untuk ROM, mustahil untuk Halium
(container `lxc-android` butuh USER_NS/PID_NS; initramfs butuh devtmpfs; compositor
butuh tty0; UT butuh AppArmor). Karena itu langkah build kernel **bukan opsional** —
harus varian `droidian`. Repo ini punya gerbang otomatis (`check-halium-config.sh`)
supaya kesalahan ini tidak termakan diam-diam.

**Temuan 4 — `dtb/mt6789.dtb` di repo itu bukan FDT.**
Saya periksa langsung: magic-nya `0xd7b7ab1e` (DTBO table, big-endian, page 2048),
berisi **satu** entri FDT `mediatek,MT6789`. Tidak ada string `S666LN`/`itel` di
dalamnya → **model RS4 dipilih oleh overlay di `dtbo.img` saat boot**. `mkbootimg`
header v4 butuh FDT mentah, jadi harus diekstrak (`scripts/extract-dtb.py`).

---

## 2. Arsitektur port (apa yang dibangun, apa yang diambil)

```
                 ┌────────────────────────────────────────────────┐
                 │  UBports system-image server                   │
                 │  channel: 24.04-2.x/arm64/android9plus          │
                 └───────────────┬────────────────────────────────┘
                                 │ OTA (rootfs Halium GSI, generik)
                                 ▼
┌────────────┐   overlay    ┌──────────────────┐   vendor_boot    ┌─────────────┐
│ repo ini   │─────────────▶│ rootfs UT        │─────────────────▶│  RS4        │
│ deviceinfo │              │ + overlay RS4    │                  │  (device)   │
│ overlay/   │              └──────────────────┘                  └─────────────┘
│ config/    │                        ▲                                 ▲
└─────┬──────┘                        │ boot.img (kernel+dtb)           │
      │                               │ vendor_boot.img (modul+ramdisk) │
      │ build                         │                                 │
      ▼                               │                                 │
┌──────────────────────────┐   ┌───────┴────────┐   ┌────────────────────┐
│ halium-generic-          │   │ Image.gz        │◀──│ itel-rs4-kernel@5.10│
│ adaptation-build-tools   │   │ mt6789.fdt.dtb  │   │ varian "droidian"   │
│ (UBports)                │   │ dtbo.img        │   │ + ABI gate 198/198  │
└──────────────────────────┘   │ *.ko (modul)    │   └────────────────────┘
                               └─────────────────┘
```

Prinsipnya: **jangan membangun yang sudah ada.** Rootfs, GSI, dan skrip build
diambil dari UBports; yang kita tulis hanya yang benar-benar khas RS4.

---

## 3. Fase kerja

### Fase 0 — Verifikasi prasyarat (tanpa perangkat) — **SELESAI**
- [x] Konfirmasi ABI vendor: 198 modul, semua `module_layout=0x7c24b32d`.
- [x] Konfirmasi format DTB/DTBO (DTBO table → FDT).
- [x] Konfirmasi geometri boot dari `BoardConfig.mk`.
- [x] Konfirmasi varian A/B virtual + system di super.
- [x] Klon/inspeksi port referensi `volla-mimir` (Halium 13, MT8781).

### Fase 1 — Siapkan artefak kernel — **siap, tidak butuh file dari Anda**
- [x] Skrip build kernel varian `droidian` + preflight Halium.
- [x] **Tidak perlu `boot.img` stock**: config RS4 ter-embed di `Image`
      (`IKCFG_ST`), jadi base config bisa diambil dari situ. (`boot.img` stock tetap
      pilihan terbaik bila Anda punya.)
- [ ] Build di CI/lokal → `prebuilt/Image.gz` + `Module.symvers` (~30 menit).
- [ ] Gate ABI terhadap `Module.symvers` (harus LULUS) + preflight Halium.

### Fase 2 — Boot image + vendor_boot — **siap dijalankan**
- [x] `deviceinfo` lengkap (cmdline, offset, partisi, super, lz4).
- [x] `prepare-modules.sh` menyusun modul first-stage dari 2 sumber.
- [ ] Jalankan `scripts/build-port.sh` → `boot.img`, `vendor_boot.img`, `dtbo.img`.

### Fase 3 — Recovery & boot pertama — **butuh perangkat**
- [ ] Flash `boot`/`vendor_boot`/`dtbo` di slot aktif.
- [ ] Recovery UBports jalan (layar terlihat, sentuh bekerja) ← **milestone pertama**.
- [ ] Instal rootfs → boot ke Lomiri.

### Fase 4 — Fungsional per komponen
Urutkan sesuai risiko (lihat `docs/05-TROUBLESHOOTING.md` untuk tiap gejala):
1. display + touch (paling sering gagal di MTK),
2. storage/UFS + mount super,
3. USB (MTP/ADB) — penting untuk debugging,
4. WiFi (`/dev/wmtWifi` + `device-hacks`),
5. audio (pulseaudio-droid + DSP volume Transsion),
6. RIL (ofono binder + `mtk.conf`, dual SIM, VoLTE),
7. sensor/GPS, kamera (paling sulit; butuh modul `camera_isp`/imgsensor),
8. suspend/baterai (`repowerd`), Bluetooth.

### Fase 5 — Publikasi
- [ ] Repo di GitLab + CI UBports (`gsi-port-ci.yml`).
- [ ] Ajukan community port: `ubports/porting/community-ports`.
- [ ] Tambah data device di `devices.ubuntu-touch.io` (bukan menyalin `mimir`!).

---

## 4. Perkiraan usaha & risiko

| Fase | Usaha | Risiko |
|---|---|---|
| 1 kernel | 1–2 jam CI (30 menit build) | **sedang** — butuh `boot.img` stock yang cocok |
| 2 boot image | < 30 menit | rendah (semua input sudah terverifikasi) |
| 3 boot pertama | 1–3 hari iterasi | **tinggi** — display/touch MTK, recovery |
| 4 fungsional | 2–6 minggu paruh waktu | sedang–tinggi (kamera, VoLTE, suspend) |

Risiko terbesar bukan teknis-murni, tapi **iterasi**: setiap kali boot gagal,
Anda harus keluar dari kondisi itu. Karena itu flashing harus selalu bisa balik
(lihat prosedur backup di docs/03).

---

## 5. Yang TIDAK akan saya sarankan

1. **Memakai `device_itel_S666LN` (Android tree) untuk build UT.** Itu tree Soong/AOSP;
   Halium hanya butuh *kernel* + *blobs* + *overlay*. Membangunnya cuma membuang waktu.
2. **Menyalin `deviceinfo` mimir apa adanya.** Berbeda form factor, berbeda partisi,
   berbeda panel. Sudah saya sesuaikan satu per satu.
3. **Memakai kernel stock Itel untuk Halium.** Kernel stock Android tidak punya
   `USER_NS`/`DEVTMPFS`/`VT` → container Android tidak bisa jalan.
4. **Force-load modul.** Kalau ABI tidak cocok, force-load hanya memindahkan crash
   ke titik yang lebih sulit didiagnosis.
5. **Membangun rootfs sendiri.** Tidak perlu; OTA UBports sudah menangani ini.
