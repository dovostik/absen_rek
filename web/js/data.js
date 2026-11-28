// Akses data: Supabase (normal) atau data contoh (?demo=1)
import { DEMO } from './demo.js';

export const MODE_DEMO = new URLSearchParams(location.search).has('demo');

const cfg = window.ABSEN_CONFIG || {};
export let sb = null;
if (!MODE_DEMO && cfg.SUPABASE_URL && cfg.SUPABASE_KEY) {
  const { createClient } = await import('https://esm.sh/@supabase/supabase-js@2');
  sb = createClient(cfg.SUPABASE_URL, cfg.SUPABASE_KEY);
}

function cek({ data, error }) {
  if (error) throw new Error(error.message);
  return data;
}

export async function ambilKategori() {
  if (MODE_DEMO) return DEMO.kategori;
  return cek(await sb.from('absen_kategori').select('*').eq('aktif', true).order('urutan'));
}

export async function ambilPeriode() {
  if (MODE_DEMO) return DEMO.periode;
  return cek(await sb.from('absen_periode').select('*').order('mulai', { ascending: false }));
}

export async function ambilSetting() {
  if (MODE_DEMO) return DEMO.setting;
  const rows = cek(await sb.from('absen_setting').select('*'));
  return Object.fromEntries(rows.map((r) => [r.key, r.value]));
}

// Semua bahan untuk satu rekap (periode × kategori)
export async function ambilBahanRekap(periodeId, kodeKategori) {
  if (MODE_DEMO) {
    const periode = DEMO.periode.find((p) => p.id === periodeId);
    const kategori = DEMO.kategori.find((k) => k.kode === kodeKategori);
    const karyawan = DEMO.karyawan.filter((k) => k.kategori === kodeKategori)
      .sort((a, b) => a.urutan - b.urutan);
    const ids = new Set(karyawan.map((k) => k.id));
    const harian = DEMO.harian.filter((h) => ids.has(h.karyawan_id)
      && h.tanggal >= periode.mulai && h.tanggal <= periode.selesai);
    const ttd = DEMO.ttd.filter((t) => !t.kategori || t.kategori === kodeKategori);
    return { periode, kategori, karyawan, harian, ttd, setting: DEMO.setting };
  }
  const periode = cek(await sb.from('absen_periode').select('*').eq('id', periodeId).single());
  const kategori = cek(await sb.from('absen_kategori').select('*').eq('kode', kodeKategori).single());
  const semuaKaryawan = cek(await sb.from('absen_karyawan').select('*')
    .eq('kategori', kodeKategori).order('urutan').order('nama'));
  const harian = semuaKaryawan.length ? cek(await sb.from('absen_harian')
    .select('karyawan_id,tanggal,status,hk,telat_menit')
    .in('karyawan_id', semuaKaryawan.map((k) => k.id))
    .gte('tanggal', periode.mulai).lte('tanggal', periode.selesai)) : [];
  // Karyawan nonaktif tetap muncul kalau punya data di periode ini
  const punyaData = new Set(harian.map((h) => h.karyawan_id));
  const karyawan = semuaKaryawan.filter((k) => k.aktif || punyaData.has(k.id));
  const ttd = cek(await sb.from('absen_ttd').select('*').order('urutan'))
    .filter((t) => !t.kategori || t.kategori === kodeKategori);
  const setting = await ambilSetting();
  return { periode, kategori, karyawan, harian, ttd, setting };
}
