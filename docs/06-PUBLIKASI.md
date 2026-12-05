# 06 — Publikasi: devices.ubuntu-touch.io & community port

## 1. Jangan menyalin `mimir`

File `data/devices/mimir/data.md` adalah **Volla Tablet**. Yang boleh dipinjam hanya
*struktur* YAML-nya. Untuk RS4, semua nilai harus diisi dari spesifikasi RS4.

## 2. Struktur yang dipakai repo `devices.ubuntu-touch.io`

```
data/devices/<codename>/
├── data.md            # nama, gambar, harga, deviceInfo (CPU/GPU/RAM/display/...), kontributor
└── releases/
    ├── focal.md       # portStatus per fitur untuk 20.04 (bila ada)
    └── noble.md       # portStatus untuk 24.04
```

Field penting di `data.md` (contoh nilai **RS4**, bukan mimir):

```yaml
name: "Itel RS4"
deviceType: "phone"
deviceInfo:
  - id: "cpu"
    value: "Octa-core (2x Cortex-A76 @2.2 GHz + 6x Cortex-A55 @2.0 GHz)"
  - id: "chipset"
    value: "MediaTek Helio G99 (MT6789)"
  - id: "gpu"
    value: "ARM Mali-G57 MC2 (Valhall) @ 850 MHz"
  - id: "rom"
    value: "128/256 GB, UFS 2.2"
  - id: "ram"
    value: "8/12 GB, LPDDR4X"
  - id: "android"
    value: "13.0"
  - id: "battery"
    value: "5000 mAh, Li-Polymer, 45 W"
  - id: "display"
    value: "6.56\" IPS, 720 x 1612 (269 PPI), 120 Hz"
  - id: "rearCamera"
    value: "50 MP (hi5022q), LED flash"
  - id: "frontCamera"
    value: "8 MP (gc08a8)"
  - id: "arch"
    value: "arm64"
  - id: "dimensions"
    value: "163.5 mm x 75.5 mm x 8.3 mm"
  - id: "weight"
    value: "198 g"
  - id: "releaseDate"
    value: "2024-04"

sources:
  portType: "community"
  portPath: "halium13"
  deviceGroup: "itel-rs4"
  deviceSource: "s666ln"
  kernelSource: "itel-rs4-kernel"
```

`releases/noble.md` mengikuti format `portStatus` (lihat mimir sebagai contoh field),
tapi **isi `value` hanya berdasarkan hasil test nyata**:
`+` berfungsi, `+-` sebagian, `-` belum jalan, `x` tidak berlaku.

## 3. Urutan pengajuan yang saya sarankan

1. **Repo GitLab** dengan `.gitlab-ci.yml` (sudah disertakan) → pipeline hijau.
2. **Thread forum UBports** (`Ports` → device baru), lampirkan:
   - tautan repo, `uname -a`, screenshot Lomiri,
   - hasil checklist docs/03 §5 (tabel status),
   - catatan khusus RS4 (mis. touch di recovery, KMI 0x7c24b32d).
3. Setelah stabil → ajukan ke grup
   `gitlab.com/ubports/porting/community-ports`.
4. Setelah diterima → PR ke `devices.ubuntu-touch.io` (data device) dan
   `ubports/installer-configs` (agar bisa di-install via UBports Installer).

## 4. Kalau Anda ingin submit ke `devices.ubuntu-touch.io`

```bash
git clone https://gitlab.com/ubports/infrastructure/devices.ubuntu-touch.io.git
cd devices.ubuntu-touch.io
mkdir -p data/devices/s666ln/releases
# tulis data.md + releases/noble.md
git checkout -b add-itel-rs4-s666ln
git add data/devices/s666ln && git commit -m "Add Itel RS4 (S666LN)"
git push -u origin add-itel-rs4-s666ln   # fork dulu
```
Sertakan gambar device (`image:`), dan pastikan tidak ada field kosong yang wajib.

## 5. Untuk `ubports/installer-configs`

Minimal butuh: `name`, `codename: s666ln`/`S666LN` (sesuai `deviceinfo_codename`),
`formfactor: phone`, langkah `fastboot:flash` untuk `boot`/`vendor_boot`/`dtbo`,
dan sumber `systemimage` channel. Karena RS4 virtual A/B, ikuti pola mimir
(`set_active`, flash `*_a`), tapi **tanpa** blok preloader kecuali benar-benar perlu.

> Jangan pernah memasukkan langkah `preloader` ke installer config device yang
> preloader-nya tidak Anda kontrol — risiko hard brick untuk pengguna awam.
