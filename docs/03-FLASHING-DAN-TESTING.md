# 03 — Flashing & Testing di Itel RS4

> ⚠️ **Baca seluruh dokumen sebelum menyentuh perangkat.** Semua langkah di sini
> mengasumsikan Anda sudah **unlock bootloader** (status Anda: unlock, masih ROM stock).
> Tanpa persiapan, satu flash salah bisa membuat device tidak bisa boot.

---

## 0. Aturan keselamatan (jangan dilewati)

1. **Backup partisi sebelum flash apa pun.** Minimal: `boot`, `vendor_boot`, `dtbo`,
   `super` (kalau ruang memungkinkan), `persist`? (RS4 tidak punya `persist`; ada `nvdata`/`nvcfg`).
2. **Catat slot aktif**: `fastboot getvar current-slot`.
3. **Jangan pernah flash `preloader`** kecuali darurat total — salah preloader =
   hard brick, hanya bisa dipulihkan dengan MTK BROM (`mtkclient`).
4. **Simpan boot.img stock** di PC *dan* cloud.
5. Kalau device tidak punya fastboot andal (dilaporkan untuk sebagian unit RS4),
   siapkan **SP Flash Tool / `mtkclient`** sebagai jalur pemulihan.

---

## 1. `boot.img` stock — **opsional** (tapi bagus kalau punya)

Base config kernel RS4 ternyata **ter-embed di dalam `Image`** (`IKCFG_ST…IKCFG_ED`),
jadi `scripts/build-kernel-gki.sh` bisa mendapatkannya tanpa `boot.img` stock.
Kalau Anda punya, pakai — lebih akurat. Tiga cara, dari paling aman:

**Cara A — dari device (paling akurat, device harus root/bisa `su`)**
```bash
adb shell 'su -c "dd if=/dev/block/by-name/boot$(getprop ro.boot.slot_suffix) of=/sdcard/boot-stock.img"'
adb pull /sdcard/boot-stock.img prebuilt/boot-stock.img
```

**Cara B — dari backup recovery (PBRP/OrangeFox, tanpa root)**
1. Boot ke recovery, pilih **Backup** → centang **Boot** → backup ke SD/USB.
2. Ambil file `boot.emmc.win` / `boot.img` hasil backup, salin ke `prebuilt/boot-stock.img`.

**Cara C — dari paket firmware**
1. Unduh firmware stock RS4 (formatnya biasanya `.ofp`/`.zip` MTK).
2. Ambil `boot.img` dari paket, salin ke `prebuilt/boot-stock.img`.
3. Verifikasi dengan parser bawaan repo (tidak butuh paket eksternal):
   `./scripts/unpack-bootimg.py --out /tmp/bs prebuilt/boot-stock.img`
   → harus muncul `header_version: 4`, `kernel`, `ramdisk`, `page_size: 4096`.

Verifikasi cepat bahwa file itu benar:
```bash
./scripts/unpack-bootimg.py --out /tmp/bs prebuilt/boot-stock.img
ls -l /tmp/bs
./scripts/fetch-prebuilt-kernel.sh --extract-config /tmp/bs/kernel   # config untuk build kernel
```

---

## 2. Build artefak

```bash
# 1. modul untuk vendor_boot
./scripts/fetch-first-stage-modules.sh
./scripts/prepare-modules.sh

# 2. kernel HALIUM (wajib varian droidian; ~30 menit)
./scripts/build-kernel-gki.sh                       # otomatis ambil config stock
#    atau, kalau punya boot.img stock:
# ./scripts/build-kernel-gki.sh --from-boot prebuilt/boot-stock.img

# 3. image
./scripts/build-port.sh            # -> out/boot.img, out/vendor_boot.img, out/dtbo.img, device_*.tar.xz
./scripts/fetch-rootfs.sh --device-tar out/device_S666LN.tar.xz   # -> out/ubuntu.img.zst
```

> ⚠️ **Jangan memakai kernel prebuilt rilis Riza varian `vanilla`.** Saya sudah
> membuktikan config-nya `USER_NS=n, DEVTMPFS=n, VT=n, APPARMOR=n` → Halium tidak
> bisa jalan. `build-port.sh` akan menolak kernel seperti itu
> (override hanya untuk eksperimen: `ALLOW_NON_HALIUM_KERNEL=1`).

---

## 3. Dua cara boot pertama

### 3A. Rekomendasi — lewat recovery UBports (tidak merusak super)

UBports umumnya memakai alur: flash `boot`/`vendor_boot` → masuk **recovery ramdisk
UBports** → instal rootfs ke partisi system.

```bash
adb reboot bootloader
fastboot getvar current-slot            # mis. a
fastboot flash boot_a        out/boot.img
fastboot flash vendor_boot_a out/vendor_boot.img
fastboot flash dtbo_a        out/dtbo.img
# JANGAN flash vbmeta dengan --disable-verity kecuali boot gagal; coba dulu tanpa.
fastboot reboot recovery
```

Di recovery: pilih **Install/Flash** → pilih `ubuntu.img`/`ubuntu.img.zst` →
**Wipe data** (wajib saat pindah dari Android) → reboot.

### 3B. Alternatif — tulis rootfs langsung (hati-hati)

Hanya kalau 3A gagal dan Anda paham risikonya (super bisa korup):
```bash
# Pastikan ukuran rootfs <= deviceinfo_system_partition_size (3584M)
fastboot flash system out/ubuntu.img
```
Kalau super tidak muat, `fastboot` akan error `size too large` — itu tanda Anda harus
mengecilkan rootfs atau mengukur ulang `lpdump` di device.

---

## 4. Cara balik (rollback) — hafalkan sebelum mulai

```bash
# Dengan boot.img stock yang sudah Anda backup:
fastboot flash boot_a        prebuilt/boot-stock.img
fastboot flash vendor_boot_a <vendor_boot_stock.img>
fastboot flash dtbo_a        <dtbo_stock.img>
fastboot set_active a       # atau slot yang tadi
fastboot reboot
```
Kalau tidak bisa masuk fastboot: pakai **SP Flash Tool** / `mtkclient` dengan
firmware stock penuh (jalur BROM).

---

## 5. Checklist verifikasi bertahap

Jangan lanjut ke nomor berikutnya sebelum nomor sebelumnya lolos.

| # | Yang diuji | Cara | Lolos kalau |
|---|---|---|---|
| 1 | Kernel bisa boot | flash boot+vendor_boot, lihat layar | muncul logo/UI recovery, tidak reboot loop |
| 2 | Initramfs Halium jalan | `adb shell` dari recovery | shell masuk, `/proc/version` = 5.10.x android12 |
| 3 | Touch di recovery | sentuh menu | kursor/pilihan bergerak |
| 4 | Rootfs terpasang | instal rootfs, reboot | splash UT → wizard bahasa |
| 5 | Display & sentuh di UT | UI Lomiri | bisa buka app, tidak ada tearing/freeze |
| 6 | Storage | `lsblk`, buka file manager | userdata & system ter-mount |
| 7 | USB MTP | colok ke PC Linux | device muncul sebagai MTP |
| 8 | WiFi | setelan jaringan | bisa konek, dapat IP |
| 9 | Audio | putar lagu | keluar suara dari speaker, volume berubah |
| 10 | RIL | masukkan SIM, telepon | terdeteksi operator, bisa call & SMS |
| 11 | Sensor/GPS | app kompas/peta | nilai berubah, GPS lock |
| 12 | Suspend | tinggalkan idle 5 menit | layar mati, bangun normal, baterai tidak terkuras |
| 13 | Kamera | app kamera | preview & foto tersimpan |

Catat hasil tiap baris — nanti dipakai untuk isi `portStatus` di
`devices.ubuntu-touch.io` (docs/06).

---

## 6. Mengambil log ketika gagal (wajib dikuasai)

```bash
# 1) Kernel log — sumber kebenaran saat boot gagal
fastboot oem last_dmesg 2>/dev/null    # kalau didukung
adb shell dmesg > dmesg.txt            # kalau sudah bisa masuk

# 2) Kernel log pasca-crash MTK (jika ada AEE/pstore)
adb shell 'ls /sys/fs/pstore /proc/aed'
adb pull /sys/fs/pstore .

# 3) Status modul: apakah ABI cocok?
adb shell 'cat /proc/version; dmesg | grep -i "module_layout\|disagrees\|unknown symbol"'

# 4) Initramfs Halium log (sangat berguna untuk masalah mount)
adb shell 'cat /run/initramfs/halium.log 2>/dev/null || cat /tmp/halium.log'

# 5) Systemd/Lomiri
adb shell 'journalctl -b -p err --no-pager | tail -100'
```

**Pesan error dan artinya** ada di `docs/05-TROUBLESHOOTING.md`.

---

## 7. Yang perlu Anda siapkan (ringkas)

- [x] ~~`prebuilt/boot-stock.img`~~ — tidak wajib lagi (config ter-embed di Image)
- [ ] Akses fastboot yang bisa diandalkan (cek: `fastboot devices` setelah `reboot bootloader`)
- [ ] SP Flash Tool / `mtkclient` + firmware stock, sebagai jalur pemulihan
- [ ] SD card atau OTG untuk menyimpan `ubuntu.img` (mempercepat flashing di recovery)
- [ ] Waktu: sisihkan beberapa sesi; boot pertama di MTK jarang langsung berhasil
