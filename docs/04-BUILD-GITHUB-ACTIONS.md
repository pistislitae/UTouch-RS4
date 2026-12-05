# 04 — Build di GitHub Actions (tanpa Linux lokal)

Anda bilang tidak punya Halium/environment build lokal — dan Anda tidak perlu.
Workflow di `.github/workflows/build-port.yml` menjalankan seluruh proses di runner
GitHub (Ubuntu 22.04, 4 core / 16 GB RAM / ~72 GB disk).

> Kabar baik: **tidak ada file yang harus Anda sediakan lebih dulu.** Base config
> kernel RS4 ter-embed di dalam `Image` (`IKCFG_ST`), jadi job `kernel` bisa berjalan
> tanpa `boot.img` stock. (`prebuilt/boot-stock.img` tetap dipakai bila Anda memilikinya.)

---

## 1. Push repo ke GitHub

```bash
cd itel_rs4_ubports
git init && git add -A
git commit -m "Ubuntu Touch port for Itel RS4 (S666LN, MT6789, Halium 13)"
gh repo create itel-rs4-ut --private --source=. --push
# atau: buat repo di web, lalu: git remote add origin <url> && git push -u origin main
```

`prebuilt/`, `workdir/`, dan `out/` sudah masuk `.gitignore` — tidak perlu di-commit
(binary besar; CI mengunduhnya sendiri).

## 2. Struktur 4 job

```
prepare ──▶ kernel ──▶ abi-gate ──▶ port ──▶ rootfs (opsional)
 (dtb/dtbo+modul)  (GKI droidian)   (198 modul)   (boot/vendor_boot/tarball)  (ubuntu.img.zst)
```

| Job | Isi | Lama (perkiraan) |
|---|---|---|
| `prepare` | unduh dtb/dtbo + 198 modul vendor + 206 modul first-stage | ~3–6 menit |
| `kernel` | clone kernel GKI + Neutron clang + build varian `droidian` + preflight Halium | **20–40 menit** |
| `abi-gate` | verifikasi `module_layout` + simbol hilang | < 1 menit |
| `port` | susun `/lib/modules`, `boot.img`, `vendor_boot.img`, device tarball | ~5–10 menit |
| `rootfs` | unduh OTA UBports, bungkus `ubuntu.img.zst` (~2 GB) | ~10–20 menit |

Artefak diunggah per-job sehingga bisa diperiksa lebih awal tanpa menunggu semua.

## 3. Menjalankan

Tab **Actions → Build Ubuntu Touch port → Run workflow**:

| Input | Arti |
|---|---|
| `kernel_mode` | `build` = build kernel `droidian` (utama) · `prebuilt` = lewati job kernel, pakai `Image.gz` yang sudah ada (harus kernel Halium!) |
| `ut_release` | `24.04-2.x` (rekomendasi) / `24.04-1.x` / `20.04` |
| `rootfs_channel` | default `24.04-2.x/arm64/android9plus/daily` |
| `upload_rootfs` | `true` bila ingin artefak rootfs (~2 GB, makan waktu) |

**Urutan yang saya sarankan:**
1. `kernel_mode=build`, `upload_rootfs=false` → kernel `droidian` + gate ABI + preflight.
   Ini run pertama yang wajib; tanpa kernel Halium, image apa pun tidak berguna.
2. `kernel_mode=prebuilt`, `upload_rootfs=false` → iterasi cepat `boot.img`/`vendor_boot.img`
   tanpa membangun ulang kernel (artefak `kernel-image` diambil dari run sebelumnya).
3. `kernel_mode=build`, `upload_rootfs=true` → paket lengkap untuk flashing.

## 4. (Opsional) Menambahkan `boot.img` stock ke CI

Tidak wajib. Kalau Anda ingin base config yang persis milik device Anda, repo privat
tidak bisa menyimpan `boot.img` 64 MB sebagai secret (batas 48 KB), jadi pilih:

- **Actions cache/artifact**: unggah `boot-stock.img` sebagai artifact manual pada
  run pertama (`prepare` job punya langkah untuk mengunduh artifact
  `boot-stock` bila ada), atau
- **Release asset** di repo privat Anda, lalu unduh di step `kernel` dengan
  `gh release download`, atau
- **Self-hosted runner** dengan file lokal.

Contoh menambahkan langkah unduh dari release (tambahkan di job `kernel`, sebelum
`Build kernel`):

```yaml
      - name: Ambil boot.img stock dari release privat
        env:
          GH_TOKEN: ${{ secrets.GITHUB_TOKEN }}
        run: |
          gh release download stock-boot --pattern 'boot-stock.img' --dir prebuilt/ \
            || echo "::warning::release stock-boot belum ada — akan pakai bootstrap"
```

## 5. Batasan runner gratis (penting)

- Runner `ubuntu-latest` = **4 core / 16 GB RAM / 14 GB SSD gratis** + disk ~72 GB
  pada repo publik. Build kernel full-LTO butuh ~20–30 menit dan puncak memori tinggi;
  workflow sudah menambahkan **8 GB swap**.
- **Repo privat** memakai kuota menit (2.000 menit/bulan untuk Free). 3 run lengkap
  ≈ 100–150 menit — masih aman.
- Kalau kena limit: tambahkan cache toolchain (sudah ada) dan **jangan** set
  `upload_rootfs=true` di setiap run.
- Alternatif gratis lain: GitLab CI (pakai `.gitlab-ci.yml` yang sudah disertakan;
  port UBports asli juga memakai GitLab `tags: ["ubports"]`).

## 6. Kalau ingin mengajukan sebagai community port UBports

1. Push ke **GitLab** di grup Anda, dengan `.gitlab-ci.yml` yang sudah ada.
2. Pastikan pipeline hijau (`build`, `devel-flashable`).
3. Buka topik di forum UBports / matrix `#ubports-porting`, lampirkan hasil test
   (docs/03 §5) — lalu ajukan pindah ke
   `gitlab.com/ubports/porting/community-ports`.

Panduan struktur port UBports (deviceinfo, overlay, recovery) yang saya ikuti:
`halium-generic-adaptation-build-tools/deviceinfo.sample` + port `volla-mimir`.
