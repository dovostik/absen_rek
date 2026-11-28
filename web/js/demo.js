// Data contoh dari Excel rekap (Desa Hajak Ags–Sep 2026, Desa Sabuh Mei–Jun 2026)
// supaya hasil cetak bisa dicocokkan dengan Excel tanpa database.
import { rentangTanggal } from './rekap.js';

const kategori = [
  { kode: 'HAJAK', nama: 'Harian Hajak', judul_rekap: 'ABSEN KARYAWAN HARIAN REKLAMASI HM TIM DESA HAJAK',
    tempat: 'Hajak', tarif_default: 130000, fee_desa_per_hari: 0, penerima_fee: null,
    digaji_oleh: 'reklamasi', tampil_thp: true, cetak_slip: true, urutan: 1 },
  { kode: 'SABUH', nama: 'Harian Sabuh', judul_rekap: 'ABSENSI TENAGA KERJA DESA SABUH',
    tempat: 'Hajak', tarif_default: 130000, fee_desa_per_hari: 10000, penerima_fee: 'Kepala Desa Sabuh',
    digaji_oleh: 'reklamasi', tampil_thp: true, cetak_slip: true, urutan: 2 },
  { kode: 'ENVIRO', nama: 'Harian Enviro', judul_rekap: 'ABSEN KARYAWAN HARIAN ENVIRO HM',
    tempat: 'Hajak', tarif_default: 130000, fee_desa_per_hari: 0, penerima_fee: null,
    digaji_oleh: 'hrd', tampil_thp: false, cetak_slip: false, urutan: 3 },
];

const periode = [
  { id: 'p-sep', mulai: '2026-08-26', selesai: '2026-09-21', tgl_gaji: '2026-09-30', tempat: 'Hajak', ditutup: false },
  { id: 'p-jun', mulai: '2026-05-26', selesai: '2026-06-25', tgl_gaji: '2026-06-30', tempat: 'Hajak', ditutup: false },
];

const karyawan = [
  { id: 'k1', nama: 'Rondo', jabatan: 'Crew Reklamasi', kategori: 'HAJAK', tarif_harian: null, urutan: 1, aktif: true },
  { id: 'k2', nama: 'Yosia', jabatan: 'Crew Reklamasi', kategori: 'HAJAK', tarif_harian: null, urutan: 2, aktif: true },
  { id: 's1', nama: 'Joko', jabatan: 'Crew Reklamasi', kategori: 'SABUH', tarif_harian: null, urutan: 1, aktif: true },
  { id: 's2', nama: 'Isman', jabatan: 'Crew Reklamasi', kategori: 'SABUH', tarif_harian: null, urutan: 2, aktif: true },
  { id: 's3', nama: 'M. Riady', jabatan: 'Crew Reklamasi', kategori: 'SABUH', tarif_harian: null, urutan: 3, aktif: true },
  { id: 's4', nama: 'Ari Juana', jabatan: 'Crew Reklamasi', kategori: 'SABUH', tarif_harian: null, urutan: 4, aktif: true },
  { id: 's5', nama: 'Akhmad. A', jabatan: 'Crew Reklamasi', kategori: 'SABUH', tarif_harian: null, urutan: 5, aktif: true },
];

// Hari "off" persis seperti di Excel
const off = {
  k1: ['2026-08-28', '2026-08-29'],
  k2: ['2026-09-02', '2026-09-04'],
  s1: ['2026-05-27', '2026-06-17'],
  s2: ['2026-05-27', '2026-06-08'],
  s3: ['2026-05-27', '2026-05-28', '2026-05-29'],
  s4: ['2026-05-27', '2026-05-28'],
  s5: ['2026-05-27', '2026-05-28', '2026-06-17'],
};

const harian = [];
for (const k of karyawan) {
  const p = k.kategori === 'HAJAK' ? periode[0] : periode[1];
  for (const t of rentangTanggal(p.mulai, p.selesai)) {
    const libur = off[k.id].includes(t);
    harian.push({ karyawan_id: k.id, tanggal: t, status: libur ? 'off' : 'hadir', hk: libur ? 0 : 1,
      telat_menit: !libur && k.id === 'k1' && (t === '2026-09-03' || t === '2026-09-10') ? (t.endsWith('03') ? 15 : 5) : 0 });
  }
}

const ttd = [
  { urutan: 1, label: 'Dibuat oleh', nama: 'M Afrianur S', jabatan: 'SPV  Reclamation', kategori: null },
  { urutan: 2, label: 'Diperiksa Oleh,', nama: 'Casimin', jabatan: 'Reclamation Supt.', kategori: null },
  { urutan: 3, label: 'Diketahui  Oleh,', nama: 'M. Hazri', jabatan: 'HRGA Supt.', kategori: null },
  { urutan: 4, label: 'Diketahui Oleh,', nama: 'Augustinus M.Harjanto', jabatan: 'KTT - PT HM', kategori: null },
];

const setting = { slip_kertas: { lebar_mm: 241, tinggi_mm: 140, margin_mm: 8 } };

export const DEMO = { kategori, periode, karyawan, harian, ttd, setting };
