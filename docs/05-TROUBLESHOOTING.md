# 05 — Troubleshooting: gejala → sebab → tindakan

Disusun khusus untuk MT6789/RS4 + Halium 13. Urut berdasarkan frekuensi.

---

## A. Device tidak mau boot sama sekali (layar hitam, tanpa logo)

| Kemungkinan | Cek | Tindakan |
|---|---|---|
| Kernel tidak kompatibel / boot.img salah | `fastboot getvar current-slot`, pastikan flash ke `_a`/`_b` yang aktif | flash ulang ke slot aktif; kembalikan boot stock untuk memastikan device masih hidup |
| ABI modul salah | `dmesg \| grep -i "disagrees about version\|Unknown symbol"` | jalankan `./scripts/verify-abi.sh --symvars ... --vendor-dir workdir/vendor-ko`; **jangan** force-load |
| DTB salah | boot loop tepat setelah logo | pastikan `prebuilt/mt6789.fdt.dtb` (FDT!), bukan `mt6789.dtb` (DTBO table) |
| `dtbo` device lain | layar mati tapi device hidup (bisa `adb`) | flash `dtbo.img` RS4 asli (repo ini), jangan dari device lain |
| Super rusak | fastboot error saat flash system | re-flash super dari firmware stock |

**Ciri khas "ABI break":** device bergetar/menyala, `adb` mungkin masuk sebentar, lalu
mati; `dmesg` tidak sampai muncul karena driver storage (`ufs-mediatek-mod`) gagal load.

---

## B. Layar hitam tapi device hidup (`adb shell` bisa masuk)

1. Cek DRM/panel:
   ```bash
   dmesg | grep -iE "drm|dsi|panel|mtk_drm|mediatek-drm"
   ls /sys/class/drm/
   ```
2. Panel RS4 ada dua: **FT8057S** (`focaltech_ft8057s_spi`) dan **TD4160**
   (`omnivision_td4160`). Keduanya harus ada di `/lib/modules` vendor_boot.
3. Pastikan modul display sudah termuat **sebelum** compositor:
   `cat /proc/modules | grep -E "mediatek-drm|mtk_drm|mtk_panel_ext"`.
4. Kalau modul ada tapi tidak termuat: cek `modules.load` di vendor-ramdisk
   (`scripts/prepare-modules.sh` menaruhnya di `vendor-ramdisk-overlay/lib/modules/modules.load`).
5. Cek apakah compositor mendapat DRM master: butuh `CONFIG_VT=y` + `/dev/tty0`.
   `ls -l /dev/tty0` → harus ada.

---

## C. Sentuh tidak bekerja di recovery (touch mati)

Ini kasus khusus RS4 yang penting (dari catatan maintainer kernel):

1. `adaptive-ts.ko` (Transsion) **menolak inisialisasi panel bila `bootmode==2`
   (RECOVERY_BOOT)**. Jika recovery Anda memakai kernel yang memuat `adaptive-ts`,
   sentuh tidak akan pernah hidup — bukan bug UI.
2. Recovery juga butuh `/vendor/firmware`: controller memuat firmware saat probe;
   tanpa itu ia tetap di bootloader dan tidak pernah memicu interrupt.
3. Tindakan:
   - pastikan modul `focaltech_ft8057s_spi`/`omnivision_td4160` dan folder
     `/vendor/firmware` ada di recovery ramdisk;
   - bila perlu, gunakan recovery UBports dengan `ramdisk-recovery-overlay/` repo ini;
   - sebagai jalan pintas saat debugging: `insmod` manual lalu `getevent` untuk
     memastikan device input terdaftar (`ls /dev/input/`).

---

## D. Rootfs tidak ter-mount / berhenti di splash

```bash
cat /run/initramfs/halium.log 2>/dev/null || cat /tmp/halium.log
dmesg | tail -50
```

| Gejala di log | Sebab | Tindakan |
|---|---|---|
| `Couldn't find a system partition` | `systempart=` hilang | pastikan `deviceinfo_kernel_vendor_cmdline` memuat `systempart=/dev/mapper/system` |
| `Failed to mount /dev/mapper/system` | rootfs > ukuran system, atau super korup | turunkan `deviceinfo_system_partition_size`, re-flash; cek `lpdump` |
| `mount: unknown filesystem type 'squashfs'/'erofs'` | modul fs tidak ada di vendor_boot | tambahkan ke `config/modules-halium-extra.txt`, jalankan `prepare-modules.sh` |
| `dm-verity`/AVB error | vbmeta menolak image | flash `vbmeta` dengan `--disable-verity --disable-verification` **hanya** untuk uji |

---

## E. WiFi tidak muncul

1. MTK memakai `/dev/wmtWifi` (bukan nl80211 langsung). Cek: `ls -l /dev/wmtWifi`.
2. `device-hacks` (dari mimir) melakukan:
   - tunggu `/dev/socket/property_service` dan NVRAM ready,
   - `setprop wifi.interface wlan0`,
   - `echo P > /dev/wmtWifi` untuk mode P2P,
   - WoWLAN `iw phy phy0 wowlan enable magic-packet`.
   Pastikan skrip itu terpasang di rootfs UT Anda (ambil dari repo mimir bagian
   `usr/libexec/lxc-android-config/device-hacks`, sesuaikan nama file).
3. Modul `wlan_drv_gen4m*`/`conninfra` harus ada di vendor_boot atau `/vendor/lib/modules`.
4. Cek dmesg: `dmesg | grep -iE "wmt|wifi|conninfra"`.

---

## F. Tidak ada suara / suara tidak sinkron

- RS4 memakai **DSP volume Transsion** — ada aplikasi khusus di device tree Android
  (`DSPVolumeSynchronizer`) untuk menyinkronkan volume DSP dengan Android. Di UT,
  konfigurasi awal: `PulseaudioModulesDroid_ExtraCardArgs: "hw_volume=false rate=48000"`
  (dari mimir; platform audio sama).
- Kalau suara ada tapi volumenya tidak menyesuaikan: coba `hw_volume=true`,
  lalu bandingkan.
- Kalau tidak ada suara sama sekali: cek `dmesg | grep -i "mt6789-mt6366\|snd-soc"`,
  dan pastikan `audio_param/AudioParamOptions.xml`/`SpeechVol_AudioParam.xml` ada di `/vendor/etc/audio_param`.

---

## G. RIL / SIM tidak terdeteksi

1. Pastikan ofono plugin binder aktif: `deviceinfo` → `OfonoPlugin: binder`.
2. Cek `ofono` melihat dua slot: `dbus-send --print-reply --system --dest=org.ofono / org.ofono.GetModems`.
3. File konfigurasi yang dipakai: `etc/ofono/binder.d/mtk.conf` +
   `ril_subscription.d/mtk.conf` (sudah disertakan, RIL 1.4, dual SIM).
4. `ccci*` modul harus load: `cat /proc/modules | grep ccci`. Kalau tidak, jaringan
   tidak akan pernah hidup — modul ini di vendor_boot (lihat `modules-first-stage-stock.txt`).
5. VoLTE: `OfonoImplementsIms: true` sudah diset; kalau operator menolak, coba
   tanpa IMS untuk memastikan jalur dasar (call 2G/3G) bekerja.

---

## H. Baterai terkuras saat idle / tidak suspend

- `repowerd` butuh config device. Ambil pola dari mimir
  (`usr/share/repowerd/device-configs/config-mimir.xml`), buat `config-S666LN.xml`
  dengan nama sysfs RS4 (`/sys/class/power_supply/battery/...`).
- Cek apakah suspend terjadi: `cat /sys/power/wait_for_fb_sleep` atau
  `dmesg | grep -i "PM: suspend entry"`.
- Modul `mtk_lpm*` bisa mematikan `console_suspend`; mimir mengembalikannya:
  `echo Y > /sys/module/printk/parameters/console_suspend`.

---

## I. Kamera tidak jalan

Ini komponen paling sulit dan **boleh ditunda**. RS4: sensor **hi5022q** (belakang 50 MP),
**gc08a8** (depan 8 MP).
- Butuh modul `camera_isp`, `camera_dip_isp6s`, `imgsensor_isp6s`, `camera_eeprom`, `camera_mem`.
  Perhatikan: `camera_dip_isp6s` ada di daftar **blacklist** kernel karena CFI panic!
  Jadi kamera butuh perlakuan khusus (biasanya: parameter SCP/ISP dulu, baru kamera).
- Driver HAL kamera UT (`ubuntu-camera`/`camera-app` + libhybris) perlu disesuaikan.
- Realistis: kerjakan setelah display/touch/RIL/WiFi stabil.

---

## J. "Tidak ada fastboot"/flashing gagal di RS4

Dilaporkan sebagian unit RS4 punya fastboot tidak andal. Opsi:
1. **Recovery** (PBRP/OrangeFox) → flash image dari SD/OTG.
2. **MTK DA** (`antumbra`, `mtkclient`) → menulis partisi via BROM/Preloader.
3. **SP Flash Tool** dengan scatter + firmware stock → jalur pemulihan terakhir.

Selalu simpan dump `preloader`/`nvdata` di awal; kehilangan `nvdata` = IMEI hilang.

---

## K. Cara melaporkan bug dengan data yang berguna

Sertakan:
```
uname -a
cat /proc/version
dmesg > ~/dmesg.txt
cat /run/initramfs/halium.log
journalctl -b -p err --no-pager > ~/err.txt
system-image-cli -i
```
plus hasil checklist docs/03 §5 (baris mana yang gagal).
