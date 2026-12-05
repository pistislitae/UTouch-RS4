# 03 — Flashing & Testing di Itel RS4 (S666LN)

> **Status build:** semua artefak di bawah dihasilkan oleh GitHub Actions
> (`pistislitae/UTouch-RS4`), run **47563413456** (2026-12-05), mode
> `kernel_mode=build`, `strict_halium=true`, `build_rootfs=true` — **sukses**.
> Kernel Halium-ready (`-Riza-droidian`, USER_NS+PID_NS+DEVTMPFS+VT+AppArmor),
> KMI gate `RESULT: CLEAN`, 29 pemeriksaan image lulus, `ubuntu.img` 2,9 GB
> (707 MB setelah zstd).

## 0. Artefak yang perlu diunduh

| Artefak | Isi | Ukuran |
|---|---|---|
| `utouch-rs4-images` | `boot.img`, `vendor_boot.img`, `dtbo.img`, `device_S666LN.tar.xz`, log | 92,8 MB |
| `kernel-droidian` | `Image.gz`, `kernel.config`, `kernel-provenance.txt` | 19,8 MB |
| `utouch-rs4-rootfs` | `ubuntu.img.zst` | 739 MB |

Unduh dari tab **Actions → run terakhir → Artifacts**, atau lewat gh:
`gh run download 47563413456 -R pistislitae/UTouch-RS4`.

## 1. Sebelum menyentuh device (WAJIB)

1. **Backup** seluruh partisi stock lewat recovery/TWRP (minimal `boot`,
   `vendor_boot`, `dtbo`, `super`, `userdata`) — HP ini belum pernah di-flash
   ROM/kernel custom.
2. Catat **slot aktif** (`fastboot getvar current-slot`). RS4 memakai A/B untuk
   beberapa partisi; salah slot = bootloop.
3. Pastikan **bootloader unlock** dan `fastboot devices` mendeteksi device.
4. **Jangan flash `dtbo.img`** kecuali panel/touch bermasalah: DTBO menentukan
   model panel. Salah DTBO = layar mati total.

## 2. Flash kernel + initramfs (langkah pertama, paling aman)

```bash
fastboot flash boot         boot.img
fastboot flash vendor_boot  vendor_boot.img
# opsional, hanya kalau perlu:
# fastboot flash dtbo       dtbo.img
fastboot reboot
```

Yang diharapkan: logo boot muncul, kernel masuk initramfs Halium, lalu mencari
rootfs. Tanpa rootfs ter-flash, device akan berhenti di layar diagnostik
Halium/initramfs — **itu normal**, artinya kernel + modul first-stage bekerja.

Cek cepat kalau device bisa diakses:

```bash
# saat di initramfs Halium, USB gadget aktif
lsusb | grep -i -E "ubuntu|halium|google"
sudo screen /dev/ttyACM0 115200     # atau: ssh phablet@10.15.19.82
```

## 3. Flash rootfs `ubuntu.img` (butuh partisi system yang cukup)

`ubuntu.img` berukuran 2,9 GB dan harus masuk ke partisi `system` (bukan
`userdata`). Dua jalur:

**A. Lewat fastboot (paling sederhana, kalau partisi system logical/A-B):**
```bash
zstd -d ubuntu.img.zst
fastboot flash system ubuntu.img      # butuh ruang >= 2,9 GB
fastboot -w                            # hanya jika userdata dari stock
fastboot reboot
```

**B. Lewat TWRP/OrangeFox (disarankan untuk MTK):** push `ubuntu.img` ke
`/sdcard`, lalu *Install → Install Image → pilih partisi System*.

**C. Lewat installer UBports (jalur akhir yang dituju):** `device_S666LN.tar.xz`
sudah berisi overlay Halium + `partitions/`; setelah port stabil, device bisa
didaftarkan di `installer-configs` supaya flashing memakai `ubports-installer`.

> ⚠️ Kalau `system` terlalu kecil: hapus/geser partisi lewat `parted` di TWRP
> hanya bila backup `super` sudah ada. Ini satu-satunya langkah yang berisiko
> brick.

## 4. Setelah boot pertama

```bash
ssh phablet@10.15.19.82      # password: phablet
sudo systemctl status lxc-android
sudo journalctl -b -p err | tail -50
dmesg | grep -i -E "unknown symbol|failed to load"
```

Kriteria "berhasil boot": layar menampilkan UI Ubuntu Touch (bukan hanya logo),
`systemctl is-system-running` = `running`, dan `lxc-android` aktif.

## 5. Kalau gagal (peta gejala → penyebab)

| Gejala | Penyebab paling mungkin | Tindakan |
|---|---|---|
| Layar hitam setelah logo | DTBO/panel salah atau `mediatek-drm` tidak termuat | kembali ke `dtbo.img` stock, cek `modules.load` |
| Bootloop di logo | modul vendor tidak load (vermagic/CRC) | lihat `dmesg`; pastikan kernel `-Riza-droidian` |
| Masuk initramfs, tidak menemukan rootfs | `ubuntu.img` belum ter-flash / partisi salah | ulangi langkah 3, cek `systempart=/dev/mapper/system` |
| `Unknown symbol` di dmesg | KMI tidak cocok | jangan pakai kernel non-droidian |
| Touchscreen mati | `focaltech_ft8057s_spi` tidak dimuat | cek `modules.load` dan DTBO |

Selalu simpan `out/verify-images.log` + `out/halium-preflight.log` dari artefak
sebagai bukti kondisi image saat melapor masalah.
