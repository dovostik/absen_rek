// Unduh PDF dengan ukuran kertas pasti (tidak bergantung pengaturan printer/browser):
// rekap & rekap bantuan transport → A4 landscape; slip → ukuran slip (default K3/3 241 × 93 mm).
const muatSkrip = (src) => new Promise((ok, gagal) => {
  if (document.querySelector(`script[src="${src}"]`)) return ok();
  const s = document.createElement('script');
  s.src = src; s.onload = ok; s.onerror = () => gagal(new Error('Gagal memuat ' + src));
  document.head.appendChild(s);
});

export function ukuranKertas(jenis, setting) {
  if (jenis === 'slip' || jenis === 'slipfee') {
    const k = setting?.slip_kertas || { lebar_mm: 241, tinggi_mm: 93, margin_mm: 4 };
    return { w: Number(k.lebar_mm), h: Number(k.tinggi_mm), margin: Number(k.margin_mm), skala: 4 };
  }
  return { w: 297, h: 210, margin: 0, skala: 2.5 }; // A4 landscape
}

export async function unduhPdf({ jenis, setting, namaFile, onProgres }) {
  await Promise.all([muatSkrip('lib/html2canvas.min.js'), muatSkrip('lib/jspdf.umd.min.js')]);
  const { jsPDF } = window.jspdf;
  const k = ukuranKertas(jenis, setting);
  const pdf = new jsPDF({ unit: 'mm', format: [k.w, k.h], orientation: k.w > k.h ? 'landscape' : 'portrait', compress: true });
  const halaman = [...document.querySelectorAll('#isi > .hal')];
  document.body.classList.add('membuat-pdf');
  try {
    for (let i = 0; i < halaman.length; i++) {
      onProgres?.(i + 1, halaman.length);
      const kanvas = await window.html2canvas(halaman[i], { scale: k.skala, backgroundColor: '#ffffff', logging: false });
      if (i > 0) pdf.addPage([k.w, k.h], k.w > k.h ? 'landscape' : 'portrait');
      const ruangW = k.w - 2 * k.margin, ruangH = k.h - 2 * k.margin;
      const rasio = Math.min(ruangW / kanvas.width, ruangH / kanvas.height);
      const w = kanvas.width * rasio, h = kanvas.height * rasio;
      pdf.addImage(kanvas.toDataURL('image/jpeg', 0.92), 'JPEG', k.margin + (ruangW - w) / 2, k.margin, w, h);
    }
  } finally {
    document.body.classList.remove('membuat-pdf');
  }
  pdf.save(namaFile.replace(/[\\/:*?"<>|]+/g, '-') + '.pdf');
}
