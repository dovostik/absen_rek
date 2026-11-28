// Perhitungan rekap absen & gaji — murni (tanpa Supabase), dipakai halaman
// rekap, cetak, dan mode demo.

export const BULAN = ['Januari','Februari','Maret','April','Mei','Juni','Juli',
  'Agustus','September','Oktober','November','Desember'];
export const HARI = ['Min','Sen','Sel','Rab','Kam','Jum','Sab'];

// 'YYYY-MM-DD' -> Date (UTC, supaya tidak geser karena zona waktu)
export const keDate = (s) => new Date(s + 'T00:00:00Z');
export const keISO = (d) => d.toISOString().slice(0, 10);

export function rentangTanggal(mulai, selesai) {
  const hasil = [];
  for (let d = keDate(mulai); d <= keDate(selesai); d.setUTCDate(d.getUTCDate() + 1)) {
    hasil.push(keISO(d));
  }
  return hasil;
}

export const tglPanjang = (s) => {
  const d = keDate(s);
  return `${String(d.getUTCDate()).padStart(2, '0')} ${BULAN[d.getUTCMonth()]} ${d.getUTCFullYear()}`;
};
const tglPanjangTanpaNol = (s) => {
  const d = keDate(s);
  return `${d.getUTCDate()} ${BULAN[d.getUTCMonth()]} ${d.getUTCFullYear()}`;
};
export const teksPeriode = (p) => `${tglPanjangTanpaNol(p.mulai)} s.d ${tglPanjangTanpaNol(p.selesai)}`;
export const teksTempatTanggal = (p) => `${p.tempat}, ${tglPanjangTanpaNol(p.tgl_gaji)}`;

// Format angka seperti Excel: 3,250,000
export const angka = (n) => Math.round(Number(n) || 0).toLocaleString('en-US');
export const rupiah = (n) => `Rp ${angka(n)}`;

// Kode sel di matriks rekap
export function kodeSel(h) {
  if (!h) return '';
  if (h.status === 'hadir') return h.hk === 1 ? '1' : String(h.hk).replace('.', ',');
  return { off: 'off', izin: 'I', sakit: 'S', alpa: 'A', tolak: 'X' }[h.status] || '';
}

// "28 dan 29 Agustus 2026", "02, 04 dan 05 September 2026", lintas bulan dipisah ";"
// "03 (15 mnt), 10 (5 mnt) September 2026"
export function teksTelat(telat) {
  if (!telat.length) return '-';
  const perBulan = [];
  for (const x of telat) {
    const d = keDate(x.tanggal);
    const kunci = `${BULAN[d.getUTCMonth()]} ${d.getUTCFullYear()}`;
    let g = perBulan.find((y) => y.kunci === kunci);
    if (!g) perBulan.push(g = { kunci, isi: [] });
    g.isi.push(`${String(d.getUTCDate()).padStart(2, '0')} (${x.menit} mnt)`);
  }
  return perBulan.map((g) => `${g.isi.join(', ')} ${g.kunci}`).join('; ');
}

export function teksTidakMasuk(tanggal) {
  if (!tanggal.length) return '-';
  const perBulan = [];
  for (const t of tanggal) {
    const d = keDate(t);
    const kunci = `${BULAN[d.getUTCMonth()]} ${d.getUTCFullYear()}`;
    let g = perBulan.find((x) => x.kunci === kunci);
    if (!g) perBulan.push(g = { kunci, hari: [] });
    g.hari.push(String(d.getUTCDate()).padStart(2, '0'));
  }
  return perBulan.map((g) => {
    const h = g.hari;
    const daftar = h.length === 1 ? h[0] : `${h.slice(0, -1).join(', ')} dan ${h[h.length - 1]}`;
    return `${daftar} ${g.kunci}`;
  }).join('; ');
}

/**
 * @param periode  {mulai, selesai, tgl_gaji, tempat}
 * @param kategori {kode, judul_rekap, tarif_default, fee_desa_per_hari, penerima_fee, tampil_thp, cetak_slip}
 * @param karyawan [{id, nama, jabatan, tarif_harian, urutan}]
 * @param harian   [{karyawan_id, tanggal, status, hk}]
 */
// Tanggal hari ini di WIB (UTC+7), format YYYY-MM-DD
export const hariIniWib = () => new Date(Date.now() + 7 * 3600e3).toISOString().slice(0, 10);

export function hitungRekap({ periode, kategori, karyawan, harian }, hariIni = hariIniWib()) {
  const tanggal = rentangTanggal(periode.mulai, periode.selesai);
  // Hanya s.d. hari ini: tanggal yang belum tiba tidak dihitung tidak masuk / belum diputuskan
  const sudah = (t) => t <= hariIni;
  const peta = new Map(harian.map((h) => [`${h.karyawan_id}|${h.tanggal}`, h]));
  let belumDiputus = 0;

  const baris = karyawan.map((k, i) => {
    const sel = {};
    let hk = 0;
    const tidakMasuk = [];
    const telat = []; // [{tanggal, menit}]
    for (const t of tanggal) {
      const h = peta.get(`${k.id}|${t}`);
      sel[t] = kodeSel(h);
      if (h && h.status === 'hadir') {
        hk += Number(h.hk);
        if (Number(h.telat_menit) > 0) telat.push({ tanggal: t, menit: Number(h.telat_menit) });
      } else if (t < hariIni || (t === hariIni && h)) tidakMasuk.push(t); // hari ini belum selesai
      if (!h && t < hariIni) belumDiputus++;
    }
    const tarif = Number(k.tarif_harian ?? kategori.tarif_default);
    const telatMenit = telat.reduce((s, x) => s + x.menit, 0);
    return { no: i + 1, id: k.id, nama: k.nama, jabatan: k.jabatan, sel, hk, tarif,
             thp: hk * tarif, tidakMasuk, telat, telatMenit };
  });

  const totalHk = baris.reduce((s, b) => s + b.hk, 0);
  const totalThp = baris.reduce((s, b) => s + b.thp, 0);
  const hargaFee = Number(kategori.fee_desa_per_hari) || 0;
  const fee = hargaFee > 0
    ? { harga: hargaFee, jumlahHari: totalHk, total: totalHk * hargaFee, penerima: kategori.penerima_fee,
        baris: baris.map((b) => ({ no: b.no, nama: b.nama, jabatan: b.jabatan, hk: b.hk, jumlah: b.hk * hargaFee })) }
    : null;

  const sampai = tanggal.filter(sudah).pop() || null; // tanggal terakhir yang dihitung
  return { tanggal, baris, totalHk, totalThp, fee, belumDiputus, sampai, berjalan: periode.selesai > hariIni };
}
