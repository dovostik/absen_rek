// Tata letak cetak: rekap absen (A4 landscape), rekap bantuan transport, & slip per orang
import { hitungRekap, teksPeriode, teksTempatTanggal, tglPanjang, angka, rupiah,
         teksTidakMasuk, teksTelat, keDate, HARI } from './rekap.js';

const esc = (s) => String(s ?? '').replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
const uang = (n) => `<span class="rp">Rp</span><span class="nilai">${angka(n)}</span>`;

const tglPanjangTanpaNol = (s) => tglPanjang(s).replace(/^0/, '');

function htmlTtd(periode, ttd, awal = []) {
  const kolom = [...awal, ...[...ttd].sort((a, b) => a.urutan - b.urutan)];
  return kolom.map((t, i) => `
    <div class="ttd">
      <div class="tempat">${i === 0 ? esc(teksTempatTanggal(periode)) : '&nbsp;'}</div>
      <div class="label">${esc(t.label)}</div>
      <div class="ruang"></div>
      <div class="nama">${esc(t.nama)}</div>
      <div class="jabatan">${esc(t.jabatan)}</div>
    </div>`).join('');
}

export function htmlRekap(bahan) {
  const { periode, kategori, ttd } = bahan;
  const r = hitungRekap(bahan);
  const thp = kategori.tampil_thp;
  const n = r.tanggal.length;

  const kepalaTgl = r.tanggal.map((t) => `<th class="tgl">${String(keDate(t).getUTCDate()).padStart(2, '0')}</th>`).join('');
  const kepalaHari = r.tanggal.map((t) => {
    const h = keDate(t).getUTCDay();
    return `<th class="hari${h === 0 ? ' minggu' : ''}">${HARI[h]}</th>`;
  }).join('');

  const baris = r.baris.map((b) => `
    <tr>
      <td class="c">${b.no}</td>
      <td>${esc(b.nama)}</td>
      <td>${esc(b.jabatan)}</td>
      <td class="r b">${angka(b.hk)}</td>
      <td class="c">${b.telat.length ? `${b.telat.length}x<br>${b.telatMenit}'` : '-'}</td>
      ${r.tanggal.map((t) => `<td class="c sel${b.sel[t] === 'off' ? ' off' : ''}">${b.sel[t]}</td>`).join('')}
      ${thp ? `<td class="uang">${uang(b.thp)}</td>` : ''}
    </tr>`).join('');

  const catatan = kategori.digaji_oleh === 'hrd'
    ? 'Note : Rekap kehadiran diserahkan ke HRD untuk penggajian'
    : `Note : Penggajian pada tanggal ${tglPanjangTanpaNol(periode.tgl_gaji)} tanda terima gaji terlampir`;

  const kolomTtd = htmlTtd(periode, ttd);
  const peringatan = r.belumDiputus
    ? `<div class="peringatan layar">⚠ ${r.belumDiputus} hari-orang belum diputuskan GL — sel kosong dihitung tidak masuk.</div>` : '';
  const infoBerjalan = r.berjalan && r.sampai
    ? `<div class="peringatan layar" style="background:#e7f1fb;border-color:#9cc3ea">Periode masih berjalan — dihitung s.d. ${tglPanjangTanpaNol(r.sampai)}. Tanggal setelahnya belum dihitung.</div>` : '';

  return `
  <section class="hal rekap">
    ${peringatan}${infoBerjalan}
    <h1>${esc(kategori.judul_rekap)}</h1>
    <table class="matriks">
      <thead>
        <tr>
          <th rowspan="2" class="no">No.</th>
          <th rowspan="2" class="nama">Nama Karyawan</th>
          <th rowspan="2" class="jab">Jabatan</th>
          <th rowspan="2" class="hk">Kehadiran</th>
          <th rowspan="2" class="telat">Telat</th>
          <th colspan="${n}">${esc(teksPeriode(periode))}</th>
          ${thp ? '<th rowspan="2" class="thp">THP</th>' : ''}
        </tr>
        <tr>${kepalaTgl}</tr>
        <tr class="sub">
          <th></th><th class="kiri">Karyawan Harian</th><th></th><th>Hari Masuk</th><th>kali / mnt</th>
          ${kepalaHari}
          ${thp ? '<th>Berdasar Hari Masuk</th>' : ''}
        </tr>
      </thead>
      <tbody>${baris}</tbody>
      <tfoot>
        <tr>
          <td colspan="${5 + n}" class="catatan">${esc(catatan)}</td>
          ${thp ? `<td class="uang b">${uang(r.totalThp)}</td>` : ''}
        </tr>
      </tfoot>
    </table>
    <div class="ttd-baris">${kolomTtd}</div>
  </section>`;
}

// Rekap khusus bantuan transport (mis. Harian Sabuh → diterima Martoyo)
export function htmlRekapFee(bahan) {
  const { periode, kategori, ttd } = bahan;
  const r = hitungRekap(bahan);
  if (!r.fee) return `<section class="hal rekap-fee"><p>${esc(kategori.nama)} tidak memakai bantuan transport.</p></section>`;
  const f = r.fee;
  const peringatan = r.belumDiputus
    ? `<div class="peringatan layar">⚠ ${r.belumDiputus} hari-orang belum diputuskan GL — sel kosong dihitung tidak masuk.</div>` : '';
  const infoBerjalan = r.berjalan && r.sampai
    ? `<div class="peringatan layar" style="background:#e7f1fb;border-color:#9cc3ea">Periode masih berjalan — dihitung s.d. ${tglPanjangTanpaNol(r.sampai)}. Tanggal setelahnya belum dihitung.</div>` : '';
  const penerima = { label: 'Diterima oleh,', nama: f.penerima || '', jabatan: 'Penerima Bantuan Transport' };
  return `
  <section class="hal rekap-fee">
    ${peringatan}${infoBerjalan}
    <h1>REKAP BANTUAN TRANSPORT TENAGA KERJA ${esc(kategori.nama.toUpperCase())}</h1>
    <table class="isian-fee">
      <tr><td>Penerima</td><td>:</td><td class="b">${esc(f.penerima || '-')}</td></tr>
      <tr><td>Periode</td><td>:</td><td>${esc(teksPeriode(periode))}</td></tr>
      <tr><td>Besaran</td><td>:</td><td>${esc(rupiah(f.harga))} / orang / hari masuk</td></tr>
    </table>
    <table class="matriks fee-tabel">
      <thead><tr><th class="no">No.</th><th>Nama Tenaga Kerja</th><th>Jabatan</th><th>Hari Masuk</th><th>Bantuan / Hari</th><th>Jumlah</th></tr></thead>
      <tbody>${f.baris.map((b) => `<tr><td class="c">${b.no}</td><td>${esc(b.nama)}</td><td>${esc(b.jabatan)}</td>
        <td class="c b">${angka(b.hk)}</td><td class="uang">${uang(f.harga)}</td><td class="uang">${uang(b.jumlah)}</td></tr>`).join('')}</tbody>
      <tfoot><tr><td colspan="3" class="b">Total</td><td class="c b">${angka(f.jumlahHari)}</td><td></td><td class="uang b">${uang(f.total)}</td></tr></tfoot>
    </table>
    <p class="catatan-fee">Note : Bantuan transport dibayarkan kepada ${esc(f.penerima || '-')} pada tanggal ${tglPanjangTanpaNol(periode.tgl_gaji)}</p>
    <div class="ttd-baris">${htmlTtd(periode, ttd, [penerima])}</div>
  </section>`;
}

function slip({ judul, nama, jabatan, periodeTeks, besaran, notes, thp, tempatTanggal, labelBesaran = 'Besaran Upah', labelTotal = 'Take Home Pay' }) {
  return `
  <section class="hal slip">
    <div class="judul">${esc(judul)}</div>
    <table class="isian">
      <tr><td>Nama</td><td>:</td><td class="b">${esc(nama)}</td></tr>
      <tr><td>Jabatan</td><td>:</td><td>${esc(jabatan)}</td></tr>
      <tr><td>Periode</td><td>:</td><td>${esc(periodeTeks)}</td></tr>
      <tr><td>${esc(labelBesaran)}</td><td>:</td><td>${esc(besaran)}</td></tr>
      ${notes.map((x) => `<tr><td class="i">Note</td><td>:</td><td class="i">${x}</td></tr>`).join('')}
    </table>
    <div class="bawah">
      <div class="kiri">
        <div>${esc(labelTotal)}</div>
        <div class="oval"><span>Rp</span><span>${angka(thp)}</span></div>
      </div>
      <div class="kanan">
        <div class="i">${esc(tempatTanggal)}</div>
        <div class="ruang-ttd"></div>
        <div class="penerima">${esc(nama)}</div>
      </div>
    </div>
  </section>`;
}

export function htmlSlip(bahan, { hanyaFee = false } = {}) {
  const { periode, kategori } = bahan;
  const r = hitungRekap(bahan);
  const periodeTeks = teksPeriode(periode);
  const tempatTanggal = teksTempatTanggal(periode);
  if (hanyaFee && !r.fee) return `<section class="hal slip"><p>${esc(kategori.nama)} tidak memakai bantuan transport.</p></section>`;

  const slips = hanyaFee ? [] : r.baris.map((b) => slip({
    judul: 'SLIP GAJI HARIAN',
    nama: b.nama,
    jabatan: b.jabatan,
    periodeTeks,
    besaran: `${rupiah(b.tarif)}/Hari`,
    notes: [
      `Masuk kerja <span class="jarak">${angka(b.hk)}</span> Hari`,
      `Tidak masuk → Tgl. ${esc(teksTidakMasuk(b.tidakMasuk))}`,
      ...(b.telat.length ? [`Terlambat → Tgl. ${esc(teksTelat(b.telat))}`] : []),
    ],
    thp: b.thp,
    tempatTanggal,
  }));

  if (r.fee) {
    slips.push(slip({
      judul: 'SLIP BANTUAN TRANSPORT',
      nama: r.fee.penerima || '-',
      jabatan: 'Penerima Bantuan Transport',
      periodeTeks,
      besaran: `${rupiah(r.fee.harga)}/Orang/Hari`,
      notes: [
        `Tenaga kerja ${esc(kategori.nama)} masuk <span class="jarak">${angka(r.fee.jumlahHari)}</span> Hari`,
      ],
      thp: r.fee.total,
      labelBesaran: 'Besaran',
      tempatTanggal,
    }));
  }
  return slips.join('');
}

// CSS @page sesuai jenis cetakan (dipasang dinamis di cetak.html)
export function cssHalaman(jenis, setting) {
  if (jenis === 'rekap') return '@page { size: A4 landscape; margin: 10mm 8mm; }';
  if (jenis === 'fee') return '@page { size: A4 landscape; margin: 10mm 8mm; }';
  const k = setting.slip_kertas || { lebar_mm: 241, tinggi_mm: 140, margin_mm: 5 };
  const tinggi = k.tinggi_mm - 2 * k.margin_mm - 0.5;
  // Huruf ikut tinggi kertas: ±12 pt untuk kertas 14 cm, tidak kurang dari 9,5 pt
  const huruf = Math.max(9.5, Math.min(13, tinggi * 0.093)).toFixed(1);
  return `@page { size: ${k.lebar_mm}mm ${k.tinggi_mm}mm; margin: ${k.margin_mm}mm; }
          .slip { width: ${k.lebar_mm - 2 * k.margin_mm}mm; height: ${tinggi}mm; font-size: ${huruf}pt; }`;
}
