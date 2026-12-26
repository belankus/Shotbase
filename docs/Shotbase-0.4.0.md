# Shotbase 0.4.0 · Referensi desain capture

[Editor interaktif](shotbase-edit.html) · [Perbandingan seleksi](shotbase-selection.html) · [Eksplorasi layout](shotbase-layouts.html)

Gunakan editor interaktif sebagai acuan untuk hierarki alat. Dua studi sebelumnya menunjukkan bentuk kontrol seleksi dan perbandingan kepadatan toolbar. Jika urutan berbeda, ikuti spesifikasi di bawah.

## Seleksi

![Seleksi](shotbase-selection.png)

Gelapkan bagian luar sebesar 35%. Tampilkan garis satu piksel, empat lingkaran sudut 9 DIP dan empat gagang sisi 22 × 4 DIP. Area tarik membentang 9 DIP dari setiap tepi. Letakkan dimensi di luar area dan sembunyikan gagang saat mengedit. Selama drag, sembunyikan toolbar. Gunakan warna sistem dalam high contrast.

## Toolbar

- **Compact** menjadi pilihan awal. Select dan pilihan area diikuti Edit, riwayat, Copy, Save, More, dan Cancel. Edit membuka alat dengan Redact aktif. Back kembali ke seleksi.
- **Extended** menampilkan Select, pilihan area, seluruh alat dan perintah keluaran dalam satu toolbar. Toolbar dapat membungkus ke baris berikutnya pada layar sempit.
- **More** berisi Save As (Ctrl+S), Share (Alt+H) dan pergantian layout. Settings → Capture → Toolbar layout menyimpan pilihan yang sama.
- Tampilkan satu aksen pada alat aktif. Gunakan tooltip, fokus keyboard dan ikon 18 DIP. Tombol Save mengikuti tombol perintah biasa.

![Menu More](shotbase-edit-More.png)

## Alat dan properti

| Alat | Akses | Properti |
|---|---|---|
| Redact | R | Warna solid |
| Blur, Pixelate | B, P | Area |
| Text | T | Isi, font, ukuran, tebal, warna, latar transparan, putih atau hitam |
| Highlight | H | Warna, tebal, opasitas |
| Pen, Arrow, Box | D, A, O | Warna, tebal |
| Background | Ikon gambar | Tanpa latar, solid, gradasi, padding, radius, bayangan |

![Highlight](shotbase-edit-Highlight.png)
![Latar](shotbase-edit-Background.png)

Mode Edit menyembunyikan gagang seleksi. Pilih alat yang sama lalu klik atau seret objeknya untuk mengubah atau memindahkannya. Setiap sapuan Redact membuat penutup baru agar area sebelumnya tetap tertutup. Gunakan Undo untuk membatalkan redaksi. Seluruh keluaran membaca satu hasil render, termasuk latar dan redaksi terakhir. Batas riwayat 64 langkah.

## Pilihan objek

Gunakan Select (S) untuk memilih anotasi atau gunakan alat yang sama. Garis putus-putus menunjukkan sasaran sebelum klik. Seret saat kursor empat arah muncul. Gagang muncul pada objek aktif dan tidak disertakan pada hasil ekspor.

- [Hover objek](shotbase-native-hover.png) menandai objek yang akan dipilih.
- [Teks](shotbase-native-wrap.png) memiliki dua gagang lebar. Tinggi mengikuti jumlah baris.
- [Box](shotbase-native-box.png) dapat diubah melalui empat sudut dan empat sisi.
- [Arrow](shotbase-native-arrow.png) dapat diubah dengan menyeret salah satu ujungnya.

## Implementasi Windows

Settings memakai WinUI 3. Overlay memakai Win32 dengan tombol owner-drawn, GDI+ dan dialog warna Windows. Pada build 0.4.0, menu ukuran, gaya teks, opasitas dan latar menggunakan pilihan diskret. Mockup memakai palet dan slider sebagai referensi visual. Salinan mockup tidak menyimpan atau mengirim berkas.

### Render aplikasi dengan data sintetis

![Seleksi Win32](shotbase-native-selection.png)
![Editor Win32](shotbase-native-highlight.png)

Render ini dihasilkan oleh pengujian EditorModel dari buffer aplikasi dengan gambar sintetis. Pengujian tidak membuka target Share.
