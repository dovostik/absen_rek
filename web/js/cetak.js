// Tata letak cetak: rekap absen (A4 landscape) & slip gaji per orang
import { hitungRekap, teksPeriode, teksTempatTanggal, tglPanjang, angka, rupiah,
         teksTidakMasuk, teksTelat, keDate, HARI } from './rekap.js';

const esc = (s) => String(s ?? '').replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
const uang = (n) => `<span class="rp">Rp</span><span class="nilai">${angka(n)}</span>`;

const tglPanjangTanpaNol = (s) => tglPanjang(s).replace(/^0/, '');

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

  const fee = r.fee ? `
    <table class="fee">
      <tr><td>Jumlah hari</td><td class="r">${angka(r.fee.jumlahHari)}</td></tr>
      <tr><td>Harga</td><td class="r">${angka(r.fee.harga)}</td></tr>
      <tr><td class="b">THP${r.fee.penerima ? ` (${esc(r.fee.penerima)})` : ''}</td><td class="r b">${angka(r.fee.total)}</td></tr>
    </table>` : '';

  const kolomTtd = ttd.sort((a, b) => a.urutan - b.urutan).map((t, i) => `
    <div class="ttd">
      <div class="tempat">${i === 0 ? esc(teksTempatTanggal(periode)) : '&nbsp;'}</div>
      <div class="label">${esc(t.label)}</div>
      <div class="ruang"></div>
      <div class="nama">${esc(t.nama)}</div>
      <div class="jabatan">${esc(t.jabatan)}</div>
    </div>`).join('');

  const peringatan = r.belumDiputus
    ? `<div class="peringatan layar">⚠ ${r.belumDiputus} hari-orang belum diputuskan GL — sel kosong dihitung tidak masuk.</div>` : '';

  return `
  <section class="hal rekap">
    ${peringatan}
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
    ${fee}
    <div class="ttd-baris">${kolomTtd}</div>
  </section>`;
}

function slip({ judul, nama, jabatan, periodeTeks, besaran, notes, thp, tempatTanggal }) {
  return `
  <section class="hal slip">
    <div class="judul">${esc(judul)}</div>
    <table class="isian">
      <tr><td>Nama</td><td>:</td><td class="b">${esc(nama)}</td></tr>
      <tr><td>Jabatan</td><td>:</td><td>${esc(jabatan)}</td></tr>
      <tr><td>Periode</td><td>:</td><td>${esc(periodeTeks)}</td></tr>
      <tr><td>Besaran Upah</td><td>:</td><td>${esc(besaran)}</td></tr>
      ${notes.map((x) => `<tr><td class="i">Note</td><td>:</td><td class="i">${x}</td></tr>`).join('')}
    </table>
    <div class="bawah">
      <div class="kiri">
        <div>Take Home Pay</div>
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

export function htmlSlip(bahan) {
  const { periode, kategori } = bahan;
  const r = hitungRekap(bahan);
  const periodeTeks = teksPeriode(periode);
  const tempatTanggal = teksTempatTanggal(periode);

  const slips = r.baris.map((b) => slip({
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
      judul: 'SLIP FEE KEPALA DESA',
      nama: r.fee.penerima || 'Kepala Desa',
      jabatan: `Fee tenaga kerja ${kategori.nama}`,
      periodeTeks,
      besaran: `${rupiah(r.fee.harga)}/Orang/Hari`,
      notes: [`Jumlah hari kerja warga <span class="jarak">${angka(r.fee.jumlahHari)}</span> Hari`],
      thp: r.fee.total,
      tempatTanggal,
    }));
  }
  return slips.join('');
}

// CSS @page sesuai jenis cetakan (dipasang dinamis di cetak.html)
export function cssHalaman(jenis, setting) {
  if (jenis === 'rekap') return '@page { size: A4 landscape; margin: 10mm 8mm; }';
  const k = setting.slip_kertas || { lebar_mm: 241, tinggi_mm: 93, margin_mm: 4 };
  return `@page { size: ${k.lebar_mm}mm ${k.tinggi_mm}mm; margin: ${k.margin_mm}mm; }
          .slip { width: ${k.lebar_mm - 2 * k.margin_mm}mm; height: ${k.tinggi_mm - 2 * k.margin_mm - 0.5}mm; }`;
}
