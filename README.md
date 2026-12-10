# Meruya · GitHub Pages dan Supabase

Aplikasi ini menjalankan Dashboard Meruya, Riwayat, Retur / EA, Retur In, Customer Order, Datang Barang, pencocokan STO dan penyelesaian order langsung dari GitHub Pages. Supabase menyimpan transaksi, akun operator, dan lampiran. Gunakan proyek **RETUR IN OUT** yang sudah berisi master toko.

## 1. Siapkan database

1. Buka **Supabase → RETUR IN OUT → SQL Editor → New query**. Tempel seluruh isi `supabase/setup.sql` dan klik **Run**. Jika tabel hasil input sudah ada, skrip memakai kembali transaksi yang tersimpan.
2. Di **Table Editor**, pilih satu SKU dari `INVENTORY` yang juga terdaftar di `MASTER ARTICLE`. Catat kode serta status bin untuk uji formulir.

| Data pada formulir | Sumber Supabase |
| --- | --- |
| Site, nama, branch, regional | `MASTER SITE` → `Site`, `Name`, `Branch`, `Regional` |
| SKU, nama artikel, harga | `MASTER ARTICLE` → `Article`, `Article Description`, `Loc Amount` |
| Lokasi bin dan statusnya | `INVENTORY` → `SKU Code`, `Bin Code`, `Bin Status` |

Satu SKU dapat memiliki beberapa bin. Formulir menampilkan setiap pasangan kode bin dan status yang berbeda. Status ini dibaca saat memasukkan SKU. Tabel `meruya_transaksi` menyimpan hasil transaksi dan status operasionalnya.

Jika proyek hanya memiliki `master_site` dan `master_artikel` dari versi sebelumnya, aplikasi tetap bisa memakai kedua tabel tersebut. Jika master versi lama dan master impor tersedia bersamaan, pencarian dan validasi saat menyimpan memakai master impor. Pada instalasi lama, skrip menyesuaikan dua relasi bawaan di tabel transaksi yang masih menunjuk ke master versi lama. Data transaksi terdahulu tetap tersimpan.

## 2. Daftarkan operator

1. Buka **Authentication → Users → Add user → Create new user**. Isi email dan kata sandi operator. Aktifkan konfirmasi email saat membuat akun jika alamat sudah diverifikasi oleh pengelola.
2. Salin **User UID** akun itu. Di **Table Editor → meruya_operator → Insert row**, tempel UID ke kolom **user_id** lalu **Save**.
3. Ulangi untuk operator berikutnya. Operator terdaftar dapat melihat transaksi semua toko di ruang kerja Meruya dan menjalankan menu operasional. Akun lain tidak mendapat akses data dari kebijakan yang disertakan. Pemberian hak pengelola database tetap melalui dashboard Supabase.

## 3. Pasang website di GitHub

1. Ekstrak ZIP. Masukkan isi folder `meruya-operasional` ke repositori. Pada tingkat atas repositori ada folder `docs`, folder `supabase`, dan README ini.
2. File `docs/config.js` sudah berisi Project URL dan publishable key untuk proyek **RETUR IN OUT**. Sertakan file ini saat mengunggah folder `docs`.
3. Di GitHub pilih **Settings → Pages → Deploy from a branch → main → /docs → Save**. Buka alamat Pages setelah penerbitan selesai; masuk dengan email dan kata sandi operator.

## 4. Cek hasil

Buka **Input Retur / EA**, ketik kode site `1000` dan periksa nama toko, branch, serta regional. Ketik SKU uji dan cocokkan nama, harga, serta **Bin Status** dengan tabel asal. Coba juga Retur In dan Customer Order. Pemeriksaan Bin Status cukup dilakukan dengan mengetik SKU. Satu kali **Simpan** membuat transaksi sungguhan. Lihat hasil di **Riwayat** pada kategori yang sama atau di `meruya_transaksi`. Pilih **Keluar** di bagian bawah menu setelah menggunakan perangkat bersama.

Datang Barang mendukung foto dan video opsional. Berkas disimpan di bucket privat `meruya-dokumen`. Dari **Riwayat → Datang Barang**, geser tabel ke kolom Foto atau Video dan klik **Buka** untuk memperoleh tautan sementara. SKU, nilai barang dan nama toko diverifikasi di database ketika menyimpan. Baris satu transaksi disimpan bersama. Menu pelengkapan berkas memeriksa ulang versi baris dan periode bulan berjalan (Asia/Jakarta) saat menyimpan.

Jika muncul pesan akun belum terdaftar, cocokkan UID dengan tabel `meruya_operator`. Jika tabel atau fungsi belum ditemukan, pastikan SQL dijalankan lengkap dan layanan Data API di proyek aktif untuk skema `public`. Proyek memakai koneksi internet untuk Supabase dan pustaka antarmuka.
