// Aplikasi web Absen Reklamasi — halaman GL (persetujuan) & Admin
import { TAB_NOTIF, aktifkanNotif, matikanNotif, statusNotif, hitungMenunggu } from './notif.js';
import { sb, MODE_DEMO, ambilKategori, ambilPeriode } from './data.js';
import { teksPeriode, keISO, keDate } from './rekap.js';

const $ = (s, el = document) => el.querySelector(s);
const esc = (s) => String(s ?? '').replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
const jam = (t) => t ? new Date(t).toLocaleTimeString('id-ID', { hour: '2-digit', minute: '2-digit', timeZone: 'Asia/Jakarta' }) : '—';
const hariIni = () => new Date(Date.now() + 7 * 3600e3).toISOString().slice(0, 10); // WIB

let saya = { uid: null, nama: '', peran: null };

function toast(teks, galat = false) {
  const t = $('#toast');
  t.textContent = teks; t.className = 'toast' + (galat ? ' galat' : ''); t.hidden = false;
  clearTimeout(toast.h); toast.h = setTimeout(() => { t.hidden = true; }, galat ? 6000 : 2500);
}
function cek({ data, error }) { if (error) throw new Error(error.message); return data; }
async function aman(fn) { try { return await fn(); } catch (e) { toast(e.message, true); console.error(e); } }

const ALASAN = {
  fake_gps: 'Fake GPS', di_luar_area_kerja: 'Di luar area', akurasi_gps_buruk: 'GPS tidak akurat',
  liveness_gagal: 'Bukan wajah asli', wajah_tidak_cocok: 'Wajah tidak cocok',
  hp_bukan_milik_karyawan: 'HP orang lain', hp_belum_didaftarkan: 'HP belum didaftarkan',
  hp_belum_diverifikasi: 'HP belum diverifikasi GL',
  kiosk_tidak_terdaftar: 'Kiosk tak terdaftar', waktu_tidak_wajar: 'Waktu tidak wajar',
  wajah_belum_diregistrasi: 'Wajah belum diregistrasi',
  wajah_belum_diverifikasi: 'Wajah menunggu verifikasi',
};
const teksAlasan = (a) => (a || []).map((x) => `<span class="label-kecil bahaya">${esc(ALASAN[x] || x)}</span>`).join('');

// ------------------------------------------------------------------
// Login & peran
// ------------------------------------------------------------------
async function mulai() {
  if (MODE_DEMO) {
    saya = { uid: null, nama: 'Mode demo (data contoh Excel)', peran: 'demo' };
    return tampilkanApp();
  }
  if (!sb) {
    $('#layarLogin').hidden = false;
    $('#pesanLogin').textContent = 'Supabase belum diatur di js/config.js.';
    return;
  }
  const { data } = await sb.auth.getSession();
  if (!data.session) { $('#layarLogin').hidden = false; return; }
  saya.uid = data.session.user.id;
  const p = cek(await sb.from('absen_pengguna').select('nama,peran').eq('user_id', saya.uid).maybeSingle());
  if (!p) {
    $('#layarLogin').hidden = false;
    $('#pesanLogin').textContent = 'Akun ini belum diberi peran oleh admin.';
    return;
  }
  saya.nama = p.nama || data.session.user.email; saya.peran = p.peran;
  tampilkanApp();
}

$('#formLogin').onsubmit = async (e) => {
  e.preventDefault();
  const f = new FormData(e.target);
  const { error } = await sb.auth.signInWithPassword({ email: f.get('email'), password: f.get('password') });
  if (error) { $('#pesanLogin').textContent = 'Gagal masuk: ' + error.message; return; }
  location.reload();
};
$('#btnKeluar').onclick = async () => { if (sb) await sb.auth.signOut(); location.href = 'index.html'; };

const TAB = {
  gl: [['Persetujuan', halPersetujuan], ['Daftar Hadir', halDaftarHadir], ['Karyawan', halKaryawan], ['Verifikasi Wajah', halVerifikasiWajah], ['Rekap & Cetak', halRekap], ['Percobaan Ditolak', halDitolak]],
  spv: [['Konfirmasi Crew', halKonfirmasi], ['Daftar Hadir', halDaftarHadir], ['Karyawan', halKaryawan], ['Verifikasi Wajah', halVerifikasiWajah], ['Rekap & Cetak', halRekap], ['Percobaan Ditolak', halDitolak]],
  admin: [['Daftar Hadir', halDaftarHadir], ['Rekap & Cetak', halRekap], ['Karyawan', halKaryawan], ['Konfirmasi Crew', halKonfirmasi], ['Verifikasi Wajah', halVerifikasiWajah], ['HP Kiosk', halKiosk], ['Periode', halPeriode],
          ['Area Kerja', halArea], ['Pengguna', halPengguna], ['Percobaan Ditolak', halDitolak], ['Pengaturan', halPengaturan]],
  demo: [['Rekap & Cetak', halRekap]],
};

async function pasangTombolNotif() {
  if (MODE_DEMO || !['admin', 'spv', 'gl'].includes(saya.peran)) return;
  const b = $('#btnNotif');
  const segarkan = async () => {
    const st = await statusNotif();
    b.hidden = st === 'tidak_didukung';
    b.textContent = st === 'aktif' ? '🔔 Notifikasi aktif' : st === 'diblokir' ? '🔕 Notifikasi diblokir' : '🔔 Aktifkan notifikasi';
    b.dataset.st = st;
  };
  b.onclick = () => aman(async () => {
    if (b.dataset.st === 'aktif') {
      if (!confirm('Matikan notifikasi di perangkat ini?')) return;
      await matikanNotif(); toast('Notifikasi dimatikan di perangkat ini.');
    } else if (b.dataset.st === 'diblokir') {
      alert('Notifikasi diblokir browser. Buka ikon gembok/ⓘ di samping alamat situs → Notifikasi → Izinkan, lalu muat ulang.');
    } else {
      await aktifkanNotif(); toast('Notifikasi aktif. Anda akan diberi tahu bila ada yang perlu disetujui.');
    }
    await segarkan();
  });
  await segarkan();
}

// Angka penanda (badge) di tab yang ada permintaan persetujuan
async function segarkanPenanda() {
  if (MODE_DEMO || !TAB[saya.peran]) return;
  try {
    const n = await hitungMenunggu(saya.peran, saya.uid);
    $('#tab').querySelectorAll('button').forEach((b) => {
      const jml = n[b.dataset.judul] || 0;
      b.innerHTML = esc(b.dataset.judul) + (jml ? ` <span class="penanda">${jml}</span>` : '');
    });
    const total = Object.values(n).reduce((a, x) => a + x, 0);
    document.title = (total ? `(${total}) ` : '') + 'Absen Reklamasi';
    if ('setAppBadge' in navigator) (total ? navigator.setAppBadge(total) : navigator.clearAppBadge()).catch(() => {});
  } catch (_) { /* abaikan */ }
}

function tampilkanApp() {
  $('#layarLogin').hidden = true;
  $('#layarApp').hidden = false;
  $('#akun').hidden = false;
  $('#namaAkun').textContent = `${saya.nama} · ${saya.peran.toUpperCase()}`;
  const daftar = TAB[saya.peran];
  if (!daftar) {
    $('#konten').innerHTML = `<div class="kartu">Akun ${esc(saya.peran)} dipakai di aplikasi Android untuk absen.</div>`;
    return;
  }
  const nav = $('#tab');
  nav.innerHTML = '';
  const awal = TAB_NOTIF[new URLSearchParams(location.search).get('tab')];
  daftar.forEach(([judul, fn], i) => {
    const b = document.createElement('button');
    b.textContent = judul;
    b.dataset.judul = judul;
    b.onclick = () => { nav.querySelectorAll('button').forEach((x) => x.classList.remove('aktif')); b.classList.add('aktif'); aman(async () => { await fn($('#konten')); segarkanPenanda(); }); };
    nav.appendChild(b);
  });
  const pilih = [...nav.querySelectorAll('button')].find((b) => b.dataset.judul === awal) || nav.querySelector('button');
  pilih?.click();
  pasangTombolNotif();
  segarkanPenanda();
  setInterval(segarkanPenanda, 60000);
  addEventListener('focus', segarkanPenanda);
  navigator.serviceWorker?.addEventListener('message', (e) => {
    if (e.data?.jenis === 'buka-tab') [...nav.querySelectorAll('button')].find((b) => b.dataset.judul === TAB_NOTIF[e.data.tab])?.click();
    segarkanPenanda();
  });
}

// ------------------------------------------------------------------
// Daftar hadir (lihat saja): siapa yang sudah absen hari ini & statusnya
// ------------------------------------------------------------------
async function halDaftarHadir(el) {
  el.innerHTML = `
    <div class="kartu baris">
      <label>Tanggal <input type="date" id="dhTgl" value="${hariIni()}"></label>
      <button id="dhMuat" class="tipis" style="color:var(--hijau2)">Muat ulang</button>
      <span class="kecil" id="dhRingkas"></span>
    </div>
    <div class="kartu" id="dhKiosk" hidden></div>
    <div class="kartu" style="overflow-x:auto"><table class="data" id="dhTabel"></table>
      <p class="kecil">IN/OUT = absen yang <b>berhasil</b> dari kiosk. "Ditolak sistem" = percobaan yang gagal (wajah tidak cocok, di luar area, dll.).
      Halaman diperbarui otomatis setiap 30 detik.</p></div>`;
  const muat = async () => {
    const tgl = $('#dhTgl').value;
    const [kar, log, harian] = await Promise.all([
      sb.from('absen_karyawan').select('id,nama,kategori,wajah_template,wajah_terverifikasi').eq('aktif', true).order('kategori').order('urutan').order('nama').then(cek),
      sb.from('absen_log').select('karyawan_id,jenis,waktu_gps,diterima,alasan,telat_menit,pulang_cepat_menit').eq('tanggal', tgl).order('waktu_gps').then(cek),
      sb.from('absen_harian').select('karyawan_id,status,otomatis').eq('tanggal', tgl).then(cek),
    ]);
    const putus = new Map(harian.map((h) => [h.karyawan_id, h]));
    const STATUS = { hadir: 'Hadir', off: 'Off', izin: 'Izin', sakit: 'Sakit', alpa: 'Alpa', tolak: 'Ditolak GL' };
    let nIn = 0, nOut = 0;
    $('#dhTabel').innerHTML = `<thead><tr><th>Nama</th><th>Kategori</th><th>IN</th><th>OUT</th><th>Keterangan</th><th>Status hari ini</th></tr></thead><tbody>${kar.map((k) => {
      const milik = log.filter((l) => l.karyawan_id === k.id);
      const masuk = milik.find((l) => l.jenis === 'masuk' && l.diterima);
      const pulang = [...milik].reverse().find((l) => l.jenis === 'pulang' && l.diterima);
      const gagal = milik.filter((l) => !l.diterima);
      if (masuk) nIn++; if (pulang) nOut++;
      const h = putus.get(k.id);
      const ket = [
        masuk?.telat_menit > 0 ? `<span class="label-kecil bahaya">telat ${masuk.telat_menit} mnt</span>` : '',
        pulang?.pulang_cepat_menit > 0 ? `<span class="label-kecil bahaya">pulang cepat ${pulang.pulang_cepat_menit} mnt</span>` : '',
        !k.wajah_template ? '<span class="label-kecil">belum registrasi wajah</span>' : !k.wajah_terverifikasi ? '<span class="label-kecil bahaya">wajah menunggu verifikasi</span>' : '',
        gagal.length ? `<span class="kecil">Ditolak sistem: ${gagal.map((g) => `${jam(g.waktu_gps)} ${g.jenis === 'masuk' ? 'IN' : 'OUT'} ${teksAlasan(g.alasan)}`).join(' ')}</span>` : '',
      ].join(' ');
      const st = h ? `<b style="color:${h.status === 'hadir' ? 'var(--hijau2)' : '#b45309'}">${STATUS[h.status] || h.status}</b>${h.otomatis ? ' <span class="kecil">(otomatis)</span>' : ''}`
        : masuk || pulang ? '<span style="color:#1d4ed8">Menunggu GL</span>' : '<span class="kecil">belum absen</span>';
      return `<tr><td><b>${esc(k.nama)}</b></td><td class="kecil">${esc(k.kategori)}</td>
        <td>${masuk ? `✅ ${jam(masuk.waktu_gps)}` : '—'}</td><td>${pulang ? `✅ ${jam(pulang.waktu_gps)}` : '—'}</td><td>${ket}</td><td>${st}</td></tr>`;
    }).join('')}</tbody>`;
    $('#dhRingkas').textContent = `${nIn} dari ${kar.length} crew sudah IN · ${nOut} sudah OUT`;
    // Status HP kiosk: kapan terakhir tersambung ke server (absen yang belum terkirim tertahan di HP)
    const { data: hp } = await sb.from('absen_perangkat').select('nama,device_id,terakhir_aktif').eq('aktif', true);
    if (hp?.length) {
      $('#dhKiosk').hidden = false;
      $('#dhKiosk').innerHTML = hp.map((h) => {
        const menit = h.terakhir_aktif ? Math.round((Date.now() - new Date(h.terakhir_aktif)) / 60000) : null;
        const putus = menit == null || menit > 10;
        const lalu = menit == null ? 'belum pernah' : menit < 60 ? `${menit} menit lalu` : menit < 1440 ? `${Math.floor(menit / 60)} jam ${menit % 60} menit lalu` : `${Math.floor(menit / 1440)} hari lalu`;
        return `<div style="color:${putus ? '#b45309' : 'var(--hijau2)'}">${putus ? '⚠' : '●'} <b>Kiosk ${esc(h.nama || h.device_id)}</b>: terakhir tersambung ${h.terakhir_aktif ? jam(h.terakhir_aktif) : '—'} (${lalu})${putus
          ? ' — kemungkinan HP tanpa internet / aplikasi tertutup. Absen yang dilakukan sejak itu tersimpan di HP dan masuk ke sini setelah HP tersambung.' : ''}</div>`;
      }).join('');
    }
  };
  $('#dhMuat').onclick = () => aman(muat);
  $('#dhTgl').onchange = () => aman(muat);
  await muat();
  const t = setInterval(() => { if (!document.body.contains($('#dhTabel'))) return clearInterval(t); muat().catch(() => {}); }, 30000);
}

// ------------------------------------------------------------------
// GL: persetujuan harian
// ------------------------------------------------------------------
const PILIHAN = [
  ['hadir', 1, 'Hadir'], ['off', 0, 'Off'],
  ['izin', 0, 'Izin'], ['sakit', 0, 'Sakit'], ['alpa', 0, 'Alpa'], ['tolak', 0, 'Tolak'],
];

async function fotoUrl(path) {
  if (!path) return null;
  const { data } = await sb.storage.from('absen-foto').createSignedUrl(path, 3600);
  return data?.signedUrl || null;
}

async function halPersetujuan(el) {
  el.innerHTML = `
    <div class="kartu baris">
      <label>Tanggal <input type="date" id="tglGL" value="${hariIni()}"></label>
      <button id="btnMuat" class="tipis" style="color:var(--hijau2)">Muat</button>
      <button id="btnSemua" class="kuning">Setujui hadir semua yang IN & OUT lengkap</button>
    </div>
    <div id="daftarGL" class="daftar-gl"></div>
    <dialog id="dlgFoto"><img alt=""></dialog>`;
  $('#dlgFoto').onclick = () => $('#dlgFoto').close();
  const muat = () => aman(() => muatPersetujuan($('#tglGL').value));
  $('#btnMuat').onclick = muat;
  $('#tglGL').onchange = muat;
  $('#btnSemua').onclick = () => aman(async () => {
    const lengkap = [...document.querySelectorAll('.orang[data-lengkap="1"][data-putus=""]')];
    if (!lengkap.length) return toast('Tidak ada yang perlu disetujui.');
    await simpanPutusan(lengkap.map((o) => ({ karyawan_id: o.dataset.id, status: 'hadir', hk: 1, telat_menit: Number(o.dataset.telat || 0), pulang_cepat_menit: Number(o.dataset.cepat || 0) })), $('#tglGL').value);
    toast(`${lengkap.length} orang disetujui hadir.`);
    muat();
  });
  muat();
}

async function simpanPutusan(daftar, tanggal) {
  const baris = daftar.map((d) => ({ ...d, tanggal, otomatis: false, disetujui_oleh: saya.uid, disetujui_at: new Date().toISOString() }));
  cek(await sb.from('absen_harian').upsert(baris, { onConflict: 'karyawan_id,tanggal' }));
}

async function muatPersetujuan(tanggal) {
  const wadah = $('#daftarGL');
  wadah.innerHTML = '<p class="kecil">Memuat…</p>';
  const karyawan = cek(await sb.from('absen_karyawan').select('id,nama,jabatan,kategori,gl_user,wajah_foto_path')
    .eq('aktif', true).order('kategori').order('urutan').order('nama'))
    .filter((k) => !k.gl_user || k.gl_user === saya.uid);
  const log = cek(await sb.from('absen_log').select('*').eq('tanggal', tanggal).order('waktu_gps'));
  const harian = cek(await sb.from('absen_harian').select('*').eq('tanggal', tanggal));
  const putus = new Map(harian.map((h) => [h.karyawan_id, h]));

  if (!karyawan.length) { wadah.innerHTML = '<p class="kecil">Belum ada karyawan.</p>'; return; }
  wadah.innerHTML = '';
  for (const k of karyawan) {
    const milik = log.filter((l) => l.karyawan_id === k.id);
    const masuk = milik.find((l) => l.jenis === 'masuk' && l.diterima);
    const pulang = [...milik].reverse().find((l) => l.jenis === 'pulang' && l.diterima);
    const ditolak = milik.filter((l) => !l.diterima);
    const h = putus.get(k.id);
    const kelas = !h ? '' : h.status === 'hadir' ? 'putus-hadir' : h.status === 'tolak' ? 'putus-tolak' : 'putus-lain';

    const div = document.createElement('div');
    div.className = `orang ${kelas}`;
    div.dataset.id = k.id;
    div.dataset.lengkap = masuk && pulang ? '1' : '0';
    div.dataset.putus = h ? h.status : '';
    div.dataset.telat = masuk?.telat_menit || 0;
    div.dataset.cepat = pulang?.pulang_cepat_menit || 0;
    const slot = (judul, l) => `
      <div class="slot">
        ${l?.foto_path ? `<img data-foto="${esc(l.foto_path)}" alt="selfie">` : ''}
        <b>${judul}</b><br>${l ? jam(l.waktu_gps) : '<span class="kecil">belum absen</span>'}
        ${l ? `<br><a target="_blank" href="https://maps.google.com/?q=${l.lat},${l.lon}">peta</a>` : ''}
        ${l?.telat_menit > 0 ? `<span class="label-kecil bahaya">telat ${l.telat_menit} mnt</span>` : ''}
        ${l?.pulang_cepat_menit > 0 ? `<span class="label-kecil bahaya">pulang cepat ${l.pulang_cepat_menit} mnt</span>` : ''}
        ${l?.skor_wajah != null ? `<span class="label-kecil">wajah ${Math.round(l.skor_wajah * 100)}%</span>` : ''}
        ${l?.area_blok ? `<span class="label-kecil">${esc(l.area_blok)}</span>` : ''}
        ${l?.via === 'kiosk' ? '<span class="label-kecil">kiosk</span>' : ''}
        ${l?.offline ? '<span class="label-kecil">terkirim telat (offline)</span>' : ''}
      </div>`;
    div.innerHTML = `
      <div class="kepala"><span class="nama">${k.wajah_foto_path ? `<img class="foto-daftar" data-foto="${esc(k.wajah_foto_path)}" alt="foto terdaftar" title="Foto wajah saat daftar HP">` : ''}${esc(k.nama)}</span><span class="kecil">${esc(k.kategori)} · ${esc(k.jabatan)}</span></div>
      <div class="jejak">${slot('Masuk', masuk)}${slot('Pulang', pulang)}</div>
      ${h?.otomatis ? '<div class="kecil" style="color:var(--hijau2)"><b>✓ Hadir otomatis</b> — IN & OUT tepat waktu (toleransi 5 menit), tidak perlu persetujuan GL.</div>' : ''}
      ${!h && masuk && pulang ? '<div class="kecil" style="color:#b45309"><b>Perlu persetujuan GL</b> — telat masuk / pulang cepat.</div>' : ''}
      ${ditolak.length ? `<div class="kecil">Ditolak sistem ${ditolak.length}×: ${ditolak.map((d) => `${jam(d.waktu_gps)} ${teksAlasan(d.alasan)}`).join(' ')}</div>` : ''}
      <div class="tombol-putus">${PILIHAN.map(([s, hk, t]) => {
        const dipilih = h && h.status === s && Number(h.hk) === hk;
        return `<button data-s="${s}" data-hk="${hk}" class="t-${s}${dipilih ? ' dipilih' : ''}">${t}</button>`;
      }).join('')}</div>`;
    div.querySelectorAll('.tombol-putus button').forEach((b) => {
      b.onclick = () => aman(async () => {
        await simpanPutusan([{ karyawan_id: k.id, status: b.dataset.s, hk: Number(b.dataset.hk),
          telat_menit: b.dataset.s === 'hadir' ? (masuk?.telat_menit || 0) : 0,
          pulang_cepat_menit: b.dataset.s === 'hadir' ? (pulang?.pulang_cepat_menit || 0) : 0 }], tanggal);
        toast(`${k.nama}: ${b.textContent}`);
        muatPersetujuan(tanggal);
      });
    });
    div.querySelectorAll('img[data-foto]').forEach(async (img) => {
      img.src = await fotoUrl(img.dataset.foto);
      img.onclick = () => { $('#dlgFoto img').src = img.src; $('#dlgFoto').showModal(); };
    });
    wadah.appendChild(div);
  }
}

// ------------------------------------------------------------------
// GL/Admin: verifikasi pendaftaran HP karyawan
// ------------------------------------------------------------------
async function halVerifikasi(el) {
  const daftar = cek(await sb.from('absen_karyawan')
    .select('id,nama,jabatan,kategori,gl_user,device_id,device_terverifikasi,device_didaftar_at,wajah_foto_path')
    .eq('aktif', true).not('device_id', 'is', null).order('device_didaftar_at', { ascending: false }))
    .filter((k) => saya.peran === 'admin' || !k.gl_user || k.gl_user === saya.uid);
  const menunggu = daftar.filter((k) => !k.device_terverifikasi);
  const kartu = (k) => `
    <div class="orang ${k.device_terverifikasi ? 'putus-hadir' : ''}">
      <div class="kepala"><span class="nama">${esc(k.nama)}</span><span class="kecil">${esc(k.kategori)}</span></div>
      <div style="display:flex;gap:10px;margin:8px 0">
        ${k.wajah_foto_path ? `<img data-foto="${esc(k.wajah_foto_path)}" style="width:120px;height:120px;object-fit:cover;border-radius:8px;cursor:zoom-in">` : '<div class="kecil">tanpa foto</div>'}
        <div class="kecil">ID HP: <code>${esc(k.device_id)}</code><br>Didaftarkan: ${k.device_didaftar_at ? new Date(k.device_didaftar_at).toLocaleString('id-ID', { timeZone: 'Asia/Jakarta' }) : '-'}</div>
      </div>
      <div class="tombol-putus">
        ${k.device_terverifikasi ? '<span class="label-kecil">terverifikasi</span>' : `<button data-ok="${k.id}" class="dipilih">Setujui — ini benar orangnya</button>`}
        <button data-tolak="${k.id}" class="t-tolak">${k.device_terverifikasi ? 'Lepas HP' : 'Tolak'}</button>
      </div>
    </div>`;
  el.innerHTML = `
    <div class="kartu"><h3>Menunggu verifikasi (${menunggu.length})</h3>
      <p class="kecil">Pastikan foto wajah benar orangnya dan HP itu memang milik karyawan tersebut. Absen dari HP yang belum diverifikasi akan ditolak.</p>
      <div class="daftar-gl">${menunggu.map(kartu).join('') || '<p class="kecil">Tidak ada pendaftaran baru.</p>'}</div></div>
    <div class="kartu"><h3>Sudah terverifikasi</h3>
      <div class="daftar-gl">${daftar.filter((k) => k.device_terverifikasi).map(kartu).join('') || '<p class="kecil">Belum ada.</p>'}</div></div>
    <dialog id="dlgFoto"><img alt=""></dialog>`;
  $('#dlgFoto').onclick = () => $('#dlgFoto').close();
  el.querySelectorAll('img[data-foto]').forEach(async (img) => {
    img.src = await fotoUrl(img.dataset.foto);
    img.onclick = () => { $('#dlgFoto img').src = img.src; $('#dlgFoto').showModal(); };
  });
  el.querySelectorAll('[data-ok]').forEach((b) => b.onclick = () => aman(async () => {
    cek(await sb.rpc('absen_verifikasi_perangkat', { p_karyawan: b.dataset.ok, p_setuju: true }));
    toast('HP diverifikasi'); halVerifikasi(el);
  }));
  el.querySelectorAll('[data-tolak]').forEach((b) => b.onclick = () => aman(async () => {
    if (!confirm('Lepas/tolak HP ini? Karyawan harus mendaftar ulang.')) return;
    cek(await sb.rpc('absen_verifikasi_perangkat', { p_karyawan: b.dataset.tolak, p_setuju: false }));
    toast('HP dilepas'); halVerifikasi(el);
  }));
}

// ------------------------------------------------------------------
// GL/Admin: verifikasi wajah hasil daftar mandiri di kiosk
// ------------------------------------------------------------------
async function halVerifikasiWajah(el) {
  const { data, error } = await sb.from('absen_karyawan')
    .select('id,nama,jabatan,kategori,gl_user,wajah_foto_path,wajah_terverifikasi,device_didaftar_at')
    .eq('aktif', true).not('wajah_template', 'is', null).order('device_didaftar_at', { ascending: false });
  if (error) {
    el.innerHTML = `<div class="kartu">Fitur ini butuh pembaruan database (migrasi 8) yang belum terpasang.<br><span class="kecil">${esc(error.message)}</span></div>`;
    return;
  }
  const daftar = data.filter((k) => saya.peran === 'admin' || !k.gl_user || k.gl_user === saya.uid);
  const menunggu = daftar.filter((k) => !k.wajah_terverifikasi);
  const kartu = (k) => `
    <div class="orang ${k.wajah_terverifikasi ? 'putus-hadir' : ''}">
      <div class="kepala"><span class="nama">${esc(k.nama)}</span><span class="kecil">${esc(k.kategori)} · ${esc(k.jabatan)}</span></div>
      <div style="display:flex;gap:10px;margin:8px 0;align-items:flex-start">
        ${k.wajah_foto_path ? `<img data-foto="${esc(k.wajah_foto_path)}" style="width:130px;height:130px;object-fit:cover;border-radius:8px;cursor:zoom-in">` : '<div class="kecil">tanpa foto</div>'}
        <div class="kecil">Didaftarkan:<br>${k.device_didaftar_at ? new Date(k.device_didaftar_at).toLocaleString('id-ID', { timeZone: 'Asia/Jakarta' }) : '-'}</div>
      </div>
      <div class="tombol-putus">
        ${k.wajah_terverifikasi ? '<span class="label-kecil">terverifikasi</span>' : `<button data-ok="${k.id}" class="dipilih">Setujui — ini benar ${esc(k.nama)}</button>`}
        <button data-tolak="${k.id}" class="t-tolak">${k.wajah_terverifikasi ? 'Hapus wajah' : 'Tolak'}</button>
      </div>
    </div>`;
  el.innerHTML = `
    <div class="kartu"><h3>Menunggu verifikasi (${menunggu.length})</h3>
      <p class="kecil">Karyawan yang mendaftar wajah sendiri di kiosk. Pastikan foto benar orangnya. Absen mereka tetap tercatat, tapi ditandai sampai diverifikasi. Kalau ditolak, wajah dihapus dan harus daftar ulang.</p>
      <div class="daftar-gl">${menunggu.map(kartu).join('') || '<p class="kecil">Tidak ada pendaftaran baru.</p>'}</div></div>
    <div class="kartu"><h3>Sudah terverifikasi</h3>
      <div class="daftar-gl">${daftar.filter((k) => k.wajah_terverifikasi).map(kartu).join('') || '<p class="kecil">Belum ada.</p>'}</div></div>
    <dialog id="dlgFoto"><img alt=""></dialog>`;
  $('#dlgFoto').onclick = () => $('#dlgFoto').close();
  el.querySelectorAll('img[data-foto]').forEach(async (img) => {
    img.src = await fotoUrl(img.dataset.foto);
    img.onclick = () => { $('#dlgFoto img').src = img.src; $('#dlgFoto').showModal(); };
  });
  el.querySelectorAll('[data-ok]').forEach((b) => b.onclick = () => aman(async () => {
    cek(await sb.rpc('absen_verifikasi_wajah', { p_karyawan: b.dataset.ok, p_setuju: true }));
    toast('Wajah diverifikasi'); halVerifikasiWajah(el);
  }));
  el.querySelectorAll('[data-tolak]').forEach((b) => b.onclick = () => aman(async () => {
    if (!confirm('Hapus wajah ini? Karyawan harus daftar ulang di kiosk.')) return;
    cek(await sb.rpc('absen_verifikasi_wajah', { p_karyawan: b.dataset.tolak, p_setuju: false }));
    toast('Wajah dihapus'); halVerifikasiWajah(el);
  }));
}

// ------------------------------------------------------------------
// Admin/GL: HP kiosk (tanpa login) — setujui, nonaktifkan, hapus
// ------------------------------------------------------------------
async function halKiosk(el) {
  const daftar = cek(await sb.from('absen_perangkat')
    .select('device_id,nama,aktif,info,diminta_at,terakhir_aktif,rahasia_hash').order('diminta_at', { ascending: false }));
  const wkt = (t) => t ? new Date(t).toLocaleString('id-ID', { timeZone: 'Asia/Jakarta' }) : '-';
  const menunggu = daftar.filter((d) => !d.aktif && d.rahasia_hash);
  const aktif = daftar.filter((d) => d.aktif);
  const lama = daftar.filter((d) => !d.aktif && !d.rahasia_hash);
  const baris = (d) => `
    <tr>
      <td><input data-nama="${esc(d.device_id)}" value="${esc(d.nama)}" style="min-width:160px"></td>
      <td><code>${esc(d.device_id)}</code><div class="kecil">${esc(d.info || '')}</div></td>
      <td class="kecil">Diminta: ${wkt(d.diminta_at)}<br>Terakhir aktif: ${wkt(d.terakhir_aktif)}</td>
      <td style="white-space:nowrap">
        ${d.aktif
          ? `<button class="tipis" data-aktif="${esc(d.device_id)}" data-v="false" style="color:var(--merah)">Nonaktifkan</button>`
          : d.rahasia_hash ? `<button data-aktif="${esc(d.device_id)}" data-v="true">Setujui</button>` : '<span class="kecil">versi lama</span>'}
        <button class="tipis" data-hapus="${esc(d.device_id)}" style="color:var(--abu)">Hapus</button>
      </td>
    </tr>`;
  const tabel = (arr, kosong) => arr.length
    ? `<div style="overflow:auto"><table class="data"><thead><tr><th>Nama kiosk</th><th>ID HP</th><th>Waktu</th><th></th></tr></thead><tbody>${arr.map(baris).join('')}</tbody></table></div>`
    : `<p class="kecil">${kosong}</p>`;
  el.innerHTML = `
    <div class="kartu">
      <h3>Menunggu persetujuan (${menunggu.length})</h3>
      <p class="kecil">HP yang baru memasang aplikasi absen muncul di sini. Cocokkan <b>ID HP</b> dengan yang tampil di layar HP, beri nama (mis. "Kiosk Nursery"), lalu <b>Setujui</b>. Aplikasi di HP langsung terbuka ke layar absen — tanpa login.</p>
      ${tabel(menunggu, 'Tidak ada HP yang menunggu.')}
    </div>
    <div class="kartu"><h3>Kiosk aktif</h3>${tabel(aktif, 'Belum ada kiosk aktif.')}</div>
    ${lama.length ? `<div class="kartu"><h3>Versi lama</h3><p class="kecil">HP dari versi aplikasi lama (pakai login) — hapus saja; pasang APK terbaru lalu setujui ulang.</p>${tabel(lama, '')}</div>` : ''}
    <p class="kecil">Kalau aplikasi di HP kiosk dipasang ulang, HP itu harus <b>Hapus</b> dulu di sini, lalu disetujui lagi.</p>`;
  el.querySelectorAll('[data-aktif]').forEach((b) => b.onclick = () => aman(async () => {
    const dev = b.dataset.aktif;
    const nama = [...el.querySelectorAll('[data-nama]')].find((x) => x.dataset.nama === dev)?.value;
    cek(await sb.rpc('absen_kiosk_atur', { p_device: dev, p_aktif: b.dataset.v === 'true', p_nama: nama }));
    toast(b.dataset.v === 'true' ? 'Kiosk disetujui' : 'Kiosk dinonaktifkan'); halKiosk(el);
  }));
  el.querySelectorAll('[data-nama]').forEach((inp) => inp.onchange = () => aman(async () => {
    const d = daftar.find((x) => x.device_id === inp.dataset.nama);
    cek(await sb.rpc('absen_kiosk_atur', { p_device: d.device_id, p_aktif: d.aktif, p_nama: inp.value }));
    toast('Nama disimpan');
  }));
  el.querySelectorAll('[data-hapus]').forEach((b) => b.onclick = () => aman(async () => {
    if (!confirm('Hapus HP kiosk ini? HP harus minta persetujuan lagi.')) return;
    cek(await sb.rpc('absen_kiosk_hapus', { p_device: b.dataset.hapus }));
    toast('Kiosk dihapus'); halKiosk(el);
  }));
}

// ------------------------------------------------------------------
// Rekap & cetak
// ------------------------------------------------------------------
async function halRekap(el) {
  const [periode, kategori] = await Promise.all([ambilPeriode(), ambilKategori()]);
  if (!periode.length) { el.innerHTML = '<div class="kartu">Belum ada periode. Buat dulu di tab Periode.</div>'; return; }
  el.innerHTML = `
    <div class="kartu baris">
      <label>Periode <select id="rPeriode"></select></label>
      <label>Kategori <select id="rKat">${kategori.map((k) => `<option value="${k.kode}">${esc(k.nama)}${k.digaji_oleh === 'hrd' ? ' (gaji HRD)' : ''}</option>`).join('')}</select></label>
      <button id="rRekap">Cetak Rekap (A4)</button>
      <button id="rSlip" class="kuning">Cetak Slip Gaji</button>
      <button id="rFee" class="tipis" style="color:var(--hijau2)">Rekap Bantuan Transport</button>
      <button id="rSlipFee" class="tipis" style="color:var(--hijau2)">Slip Bantuan Transport</button>
    </div>
    <div class="pratinjau"><iframe id="rFrame" style="width:100%;height:75vh;border:0"></iframe></div>`;
  const url = (jenis) => `cetak.html?periode=${$('#rPeriode').value}&kat=${$('#rKat').value}&jenis=${jenis}${MODE_DEMO ? '&demo=1' : ''}`;
  // Kategori dengan periode sendiri (Enviro: 21–20) hanya melihat periodenya sendiri
  const isiPeriode = () => {
    const kat = kategori.find((k) => k.kode === $('#rKat').value);
    const lama = $('#rPeriode').value;
    const cocok = periode.filter((p) => (kat?.periode_sendiri ? p.kategori === kat.kode : !p.kategori || p.kategori === kat?.kode));
    $('#rPeriode').innerHTML = cocok.map((p) => `<option value="${p.id}">${esc(teksPeriode(p))}${p.ditutup ? ' (ditutup)' : ''}</option>`).join('')
      || '<option value="">— belum ada periode untuk kategori ini —</option>';
    if (cocok.some((p) => p.id === lama)) $('#rPeriode').value = lama;
  };
  const segarkan = () => {
    const kat = kategori.find((k) => k.kode === $('#rKat').value);
    $('#rSlip').disabled = !kat.cetak_slip;
    $('#rSlip').title = kat.cetak_slip ? '' : 'Digaji HRD — cukup rekap';
    $('#rFee').hidden = !(Number(kat.fee_desa_per_hari) > 0);
    $('#rFee').textContent = `Rekap Bantuan Transport${kat.penerima_fee ? ' — ' + kat.penerima_fee : ''}`;
    $('#rSlipFee').hidden = $('#rFee').hidden;
    $('#rSlipFee').textContent = `Slip ${kat.penerima_fee || 'Bantuan Transport'}`;
    $('#rFrame').src = url('rekap');
  };
  $('#rPeriode').onchange = segarkan;
  $('#rKat').onchange = () => { isiPeriode(); segarkan(); };
  $('#rRekap').onclick = () => window.open(url('rekap') + '&auto=1');
  $('#rSlip').onclick = () => window.open(url('slip') + '&auto=1');
  $('#rFee').onclick = () => window.open(url('fee') + '&auto=1');
  $('#rSlipFee').onclick = () => window.open(url('slipfee') + '&auto=1');
  if (MODE_DEMO) {
    // Demo: periode Sep untuk Hajak, Jun untuk Sabuh
    $('#rKat').onchange = () => { isiPeriode(); $('#rPeriode').value = $('#rKat').value === 'SABUH' ? 'p-jun' : 'p-sep'; segarkan(); };
  }
  isiPeriode();
  segarkan();
}

// ------------------------------------------------------------------
// Admin: karyawan
// ------------------------------------------------------------------
async function halKaryawan(el) {
  const admin = saya.peran === 'admin';
  const gl = saya.peran === 'gl';
  const [kategori, karyawan, daftarGL, usulan] = await Promise.all([
    ambilKategori(),
    sb.from('absen_karyawan').select('*').order('aktif', { ascending: false }).order('kategori').order('urutan').order('nama').then(cek),
    sb.rpc('absen_daftar_gl').then(cek),
    sb.from('absen_usulan').select('*').eq('status', 'menunggu').order('diajukan_at').then(({ data }) => data || []),
  ]);
  const namaGL = new Map(daftarGL.map((g) => [g.user_id, g.nama]));
  const menunggu = new Map(usulan.filter((u) => u.karyawan_id).map((u) => [u.karyawan_id, u]));
  const bisaUbah = admin || gl;
  const JENIS = { tambah: 'Tambah', ubah: 'Ubah', hapus: 'Hapus' };

  el.innerHTML = `
    ${bisaUbah ? `<div class="kartu">
      <h3 id="kJudul">${admin ? 'Tambah crew harian' : 'Usulkan crew harian baru'}</h3>
      <form id="kForm" class="baris">
        <input type="hidden" name="id">
        <label>Nama <input name="nama" required></label>
        <label>Jabatan <input name="jabatan" value="Crew Reklamasi" required></label>
        <label>Kategori <select name="kategori">${kategori.map((k) => `<option value="${k.kode}">${esc(k.nama)}</option>`).join('')}</select></label>
        ${admin ? '<label>Upah/hari (kosong = default kategori) <input name="tarif_harian" type="number" min="0" step="1000"></label>' : ''}
        <label>GL penanggung jawab <select name="gl_user"><option value="">Semua GL</option>${daftarGL.map((g) => `<option value="${g.user_id}">${esc(g.nama)}</option>`).join('')}</select></label>
        <label>Urutan <input name="urutan" type="number" value="100"></label>
        <label>Mulai kerja <input name="tgl_mulai" type="date"></label>
        ${admin ? '<label>Status <select name="aktif"><option value="true">Aktif</option><option value="false">Nonaktif</option></select></label>' : '<label>Alasan / keterangan <input name="alasan" placeholder="opsional"></label>'}
        <button type="submit">${admin ? 'Simpan' : 'Kirim usulan ke SPV'}</button>
        <button type="reset" class="tipis" style="color:var(--abu)">Batal</button>
      </form>
      ${gl ? '<p class="kecil">Tambah, ubah, dan hapus crew berlaku setelah <b>dikonfirmasi SPV</b>. Upah hanya diatur admin.</p>' : ''}
    </div>` : ''}
    ${usulan.length ? `<div class="kartu"><h3>Menunggu konfirmasi SPV (${usulan.length})</h3>
      <table class="data"><tbody>${usulan.map((u) => `<tr><td><span class="label-kecil">${JENIS[u.jenis]}</span></td>
        <td>${esc(u.data?.nama || u.nama_lama || '')}</td><td class="kecil">${esc(u.alasan || '')}</td>
        <td class="kecil">${new Date(u.diajukan_at).toLocaleString('id-ID', { timeZone: 'Asia/Jakarta' })}</td>
        <td>${u.diajukan_oleh === saya.uid ? `<button class="tipis" data-batal="${u.id}" style="color:var(--abu)">Batalkan</button>` : ''}</td></tr>`).join('')}</tbody></table></div>` : ''}
    <div class="kartu" style="overflow:auto">
      <table class="data"><thead><tr><th>Nama</th><th>Jabatan</th><th>Kategori</th><th class="r">Upah/hari</th><th>GL</th><th>Wajah</th><th>Status</th><th></th></tr></thead>
      <tbody>${karyawan.map((k) => `
        <tr>
          <td>${esc(k.nama)}</td><td>${esc(k.jabatan)}</td><td>${esc(k.kategori)}</td>
          <td class="r">${k.tarif_harian ? Number(k.tarif_harian).toLocaleString('id-ID') : '<span class="kecil">default</span>'}</td>
          <td>${esc(namaGL.get(k.gl_user) || 'Semua')}</td>
          <td>${!k.wajah_template ? '<span class="label-kecil bahaya">wajah belum</span>' : k.wajah_terverifikasi === false ? '<span class="label-kecil bahaya">menunggu verifikasi</span>' : '<span class="label-kecil">wajah terdaftar</span>'}</td>
          <td>${k.aktif ? 'Aktif' : 'Nonaktif'}</td>
          <td style="white-space:nowrap">
            ${menunggu.has(k.id) ? `<span class="label-kecil">usulan ${JENIS[menunggu.get(k.id).jenis].toLowerCase()} menunggu SPV</span>`
              : bisaUbah && k.aktif ? `<button class="tipis" data-ubah="${k.id}" style="color:var(--hijau2)">Ubah</button>` : ''}
            ${k.wajah_template ? `<button class="tipis" data-hapuswajah="${k.id}" style="color:var(--merah)">Hapus wajah</button>` : ''}
            ${bisaUbah && k.aktif && !menunggu.has(k.id) ? `<button class="tipis" data-hapus="${k.id}" style="color:var(--abu)">Hapus</button>` : ''}
          </td>
        </tr>`).join('')}</tbody></table>
      <p class="kecil">Crew baru muncul di HP kiosk (Menu → Daftar wajah) setelah kiosk memuat ulang data (otomatis tiap 3 menit).
      <b>Hapus wajah</b>: kalau crew salah pilih nama saat daftar — nama ini muncul lagi di kiosk untuk didaftar ulang.
      <b>Hapus</b>: crew yang sudah pernah absen hanya dinonaktifkan supaya rekap lama tetap utuh.</p>
    </div>`;

  const f = $('#kForm');
  if (f) {
    f.onreset = () => { $('#kJudul').textContent = admin ? 'Tambah crew harian' : 'Usulkan crew harian baru'; f.id.value = ''; };
    f.onsubmit = (e) => aman(async () => {
      e.preventDefault();
      const d = Object.fromEntries(new FormData(f));
      const row = { nama: d.nama.trim(), jabatan: d.jabatan.trim(), kategori: d.kategori, gl_user: d.gl_user || null,
        urutan: Number(d.urutan || 100), tgl_mulai: d.tgl_mulai || null };
      if (admin) {
        Object.assign(row, { tarif_harian: d.tarif_harian ? Number(d.tarif_harian) : null, aktif: d.aktif === 'true' });
        if (d.id) cek(await sb.from('absen_karyawan').update(row).eq('id', d.id));
        else cek(await sb.from('absen_karyawan').insert(row));
        toast('Tersimpan');
      } else {
        cek(await sb.rpc('absen_usul_crew', { p_jenis: d.id ? 'ubah' : 'tambah', p_karyawan: d.id || null, p_data: row, p_alasan: d.alasan || null }));
        toast('Usulan terkirim — menunggu konfirmasi SPV');
      }
      halKaryawan(el);
    });
  }
  el.querySelectorAll('[data-ubah]').forEach((b) => b.onclick = () => {
    const k = karyawan.find((x) => x.id === b.dataset.ubah);
    $('#kJudul').textContent = admin ? `Ubah: ${k.nama}` : `Usulkan perubahan: ${k.nama}`;
    for (const n of ['id', 'nama', 'jabatan', 'kategori', 'urutan', 'tgl_mulai']) f[n].value = k[n] ?? '';
    f.gl_user.value = k.gl_user || '';
    if (admin) { f.tarif_harian.value = k.tarif_harian ?? ''; f.aktif.value = String(k.aktif); }
    f.scrollIntoView({ behavior: 'smooth' });
  });
  el.querySelectorAll('[data-hapuswajah]').forEach((b) => b.onclick = () => aman(async () => {
    const k = karyawan.find((x) => x.id === b.dataset.hapuswajah);
    if (!confirm(`Hapus data wajah ${k.nama}? ${k.nama} harus daftar wajah ulang di kiosk.`)) return;
    cek(await sb.rpc('absen_verifikasi_wajah', { p_karyawan: k.id, p_setuju: false }));
    toast('Wajah dihapus — bisa didaftar ulang di kiosk'); halKaryawan(el);
  }));
  el.querySelectorAll('[data-hapus]').forEach((b) => b.onclick = () => aman(async () => {
    const k = karyawan.find((x) => x.id === b.dataset.hapus);
    if (admin) {
      if (!confirm(`Hapus crew ${k.nama}?`)) return;
      const hasil = cek(await sb.rpc('absen_karyawan_hapus', { p_karyawan: k.id }));
      toast(hasil === 'dihapus' ? `${k.nama} dihapus` : `${k.nama} dinonaktifkan (punya riwayat absen)`);
    } else {
      const alasan = prompt(`Usulkan hapus ${k.nama}? Tulis alasannya (dikirim ke SPV):`);
      if (alasan === null) return;
      cek(await sb.rpc('absen_usul_crew', { p_jenis: 'hapus', p_karyawan: k.id, p_data: {}, p_alasan: alasan }));
      toast('Usulan hapus terkirim — menunggu konfirmasi SPV');
    }
    halKaryawan(el);
  }));
  el.querySelectorAll('[data-batal]').forEach((b) => b.onclick = () => aman(async () => {
    cek(await sb.rpc('absen_batal_usulan', { p_id: b.dataset.batal }));
    toast('Usulan dibatalkan'); halKaryawan(el);
  }));
}

// ------------------------------------------------------------------
// SPV (dan admin): konfirmasi usulan perubahan crew dari GL
// ------------------------------------------------------------------
async function halKonfirmasi(el) {
  const [usulan, karyawan, pengusul] = await Promise.all([
    sb.from('absen_usulan').select('*').order('diajukan_at', { ascending: false }).limit(100).then(cek),
    sb.from('absen_karyawan').select('id,nama,jabatan,kategori,gl_user,urutan,tgl_mulai').then(cek),
    sb.rpc('absen_daftar_gl').then(cek),
  ]);
  const kar = new Map(karyawan.map((k) => [k.id, k]));
  const namaGL = new Map(pengusul.map((g) => [g.user_id, g.nama]));
  const LABEL = { nama: 'Nama', jabatan: 'Jabatan', kategori: 'Kategori', gl_user: 'GL', urutan: 'Urutan', tgl_mulai: 'Mulai kerja' };
  const nilai = (k, v) => (k === 'gl_user' ? (namaGL.get(v) || 'Semua GL') : (v ?? '-'));
  const rinci = (u) => {
    if (u.jenis === 'hapus') return `Hapus crew <b>${esc(u.nama_lama)}</b>`;
    if (u.jenis === 'tambah') return Object.entries(u.data).map(([k, v]) => `${LABEL[k] || k}: <b>${esc(nilai(k, v))}</b>`).join('<br>');
    const lama = kar.get(u.karyawan_id) || {};
    const beda = Object.entries(u.data).filter(([k, v]) => String(lama[k] ?? '') !== String(v ?? ''));
    return `<b>${esc(u.nama_lama)}</b><br>` + (beda.length
      ? beda.map(([k, v]) => `${LABEL[k] || k}: ${esc(nilai(k, lama[k]))} → <b>${esc(nilai(k, v))}</b>`).join('<br>')
      : '<span class="kecil">tidak ada perubahan</span>');
  };
  const tunggu = usulan.filter((u) => u.status === 'menunggu');
  const selesai = usulan.filter((u) => u.status !== 'menunggu').slice(0, 30);
  const JENIS = { tambah: 'Tambah crew', ubah: 'Ubah data crew', hapus: 'Hapus crew' };
  el.innerHTML = `
    <div class="kartu"><h3>Menunggu konfirmasi (${tunggu.length})</h3>
      ${tunggu.length ? `<div class="daftar-gl">${tunggu.map((u) => `
        <div class="orang">
          <div class="kepala"><span class="nama">${JENIS[u.jenis]}</span><span class="kecil">${new Date(u.diajukan_at).toLocaleString('id-ID', { timeZone: 'Asia/Jakarta' })}</span></div>
          <div style="margin:8px 0">${rinci(u)}</div>
          ${u.alasan ? `<div class="kecil">Alasan: ${esc(u.alasan)}</div>` : ''}
          <div class="tombol-putus" style="margin-top:8px">
            <button data-ok="${u.id}" class="dipilih">Setujui</button>
            <button data-tolak="${u.id}" class="t-tolak">Tolak</button>
          </div>
        </div>`).join('')}</div>` : '<p class="kecil">Tidak ada usulan yang menunggu.</p>'}
    </div>
    <div class="kartu"><h3>Riwayat</h3>
      <table class="data"><tbody>${selesai.map((u) => `<tr><td>${JENIS[u.jenis]}</td><td>${esc(u.data?.nama || u.nama_lama || '')}</td>
        <td><span class="label-kecil ${u.status === 'disetujui' ? '' : 'bahaya'}">${u.status}</span></td><td class="kecil">${esc(u.catatan || '')}</td></tr>`).join('') || '<tr><td class="kecil">Belum ada.</td></tr>'}</tbody></table>
    </div>`;
  el.querySelectorAll('[data-ok]').forEach((b) => b.onclick = () => aman(async () => {
    const hasil = cek(await sb.rpc('absen_putus_usulan', { p_id: b.dataset.ok, p_setuju: true }));
    toast(`Disetujui — crew ${hasil}`); halKonfirmasi(el);
  }));
  el.querySelectorAll('[data-tolak]').forEach((b) => b.onclick = () => aman(async () => {
    const cat = prompt('Alasan penolakan (opsional):');
    if (cat === null) return;
    cek(await sb.rpc('absen_putus_usulan', { p_id: b.dataset.tolak, p_setuju: false, p_catatan: cat }));
    toast('Usulan ditolak'); halKonfirmasi(el);
  }));
}

// ------------------------------------------------------------------
// Admin: periode
// ------------------------------------------------------------------
function usulanPeriode(kat) {
  // Umum: 26 s.d 25, gaji tgl 25. Enviro: 21 s.d 20, cetak tgl 21 (ikut pengaturan kategori).
  const hm = kat?.hari_mulai ?? 26, hs = kat?.hari_selesai ?? 25, hc = kat?.hari_cetak ?? 25;
  const d = keDate(hariIni());
  const awal = d.getUTCDate() >= hm ? new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), hm))
                                    : new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth() - 1, hm));
  const akhir = new Date(Date.UTC(awal.getUTCFullYear(), awal.getUTCMonth() + (hs < hm ? 1 : 0), hs));
  const cetak = new Date(Date.UTC(akhir.getUTCFullYear(), akhir.getUTCMonth() + (hc <= hs && hc !== hs ? 1 : 0), hc));
  return { mulai: keISO(awal), selesai: keISO(akhir), tgl_gaji: keISO(cetak) };
}

async function halPeriode(el) {
  const [periode, kategori] = await Promise.all([ambilPeriode(), ambilKategori()]);
  const sendiri = kategori.filter((k) => k.periode_sendiri);
  const u = usulanPeriode();
  const namaKat = (kode) => kode ? (kategori.find((k) => k.kode === kode)?.nama || kode)
    : 'Umum (' + kategori.filter((k) => !k.periode_sendiri).map((k) => k.nama.replace('Harian ', '')).join(', ') + ')';
  el.innerHTML = `
    <div class="kartu">
      <h3>Periode baru</h3>
      <form id="pForm" class="baris">
        <label>Untuk <select name="kategori"><option value="">${esc(namaKat(null))}</option>${sendiri.map((k) => `<option value="${k.kode}">${esc(k.nama)}</option>`).join('')}</select></label>
        <label>Mulai <input type="date" name="mulai" value="${u.mulai}" required></label>
        <label>Selesai (cut-off) <input type="date" name="selesai" value="${u.selesai}" required></label>
        <label>Tanggal gaji / cetak <input type="date" name="tgl_gaji" value="${u.tgl_gaji}" required></label>
        <label>Tempat <input name="tempat" value="Hajak" required></label>
        <button type="submit">Buat</button>
      </form>
      <p class="kecil">Umum (Hajak & Sabuh): 26 s.d. 25, gaji tanggal 25. ${sendiri.map((k) => `${esc(k.nama)}: tutup buku ${k.hari_mulai} s.d. ${k.hari_selesai}, dicetak tanggal ${k.hari_cetak}.`).join(' ')}
        Tanggal selesai bisa dimajukan. Periode yang ditutup tidak bisa diubah GL lagi (hanya untuk kategori periode itu).</p>
    </div>
    <div class="kartu"><table class="data"><thead><tr><th>Untuk</th><th>Periode</th><th>Tgl gaji / cetak</th><th>Tempat</th><th>Status</th><th></th></tr></thead>
    <tbody>${periode.map((p) => `<tr><td>${esc(namaKat(p.kategori))}</td><td>${esc(teksPeriode(p))}</td><td>${p.tgl_gaji}</td><td>${esc(p.tempat)}</td>
      <td>${p.ditutup ? 'Ditutup' : 'Berjalan'}</td>
      <td style="white-space:nowrap"><button class="tipis" data-ubahsel="${p.id}" style="color:var(--hijau2)">Ubah selesai</button>
      <button class="tipis" data-tutup="${p.id}" data-nilai="${!p.ditutup}" style="color:${p.ditutup ? 'var(--hijau2)' : 'var(--merah)'}">${p.ditutup ? 'Buka lagi' : 'Tutup'}</button></td></tr>`).join('')}</tbody></table></div>`;
  const f = $('#pForm');
  f.kategori.onchange = () => {
    const v = usulanPeriode(kategori.find((k) => k.kode === f.kategori.value));
    f.mulai.value = v.mulai; f.selesai.value = v.selesai; f.tgl_gaji.value = v.tgl_gaji;
  };
  f.onsubmit = (e) => aman(async () => {
    e.preventDefault();
    const d = Object.fromEntries(new FormData(e.target));
    d.kategori = d.kategori || null;
    cek(await sb.from('absen_periode').insert(d));
    toast('Periode dibuat'); halPeriode(el);
  });
  el.querySelectorAll('[data-tutup]').forEach((b) => b.onclick = () => aman(async () => {
    cek(await sb.from('absen_periode').update({ ditutup: b.dataset.nilai === 'true' }).eq('id', b.dataset.tutup));
    halPeriode(el);
  }));
  el.querySelectorAll('[data-ubahsel]').forEach((b) => b.onclick = () => aman(async () => {
    const p = periode.find((x) => x.id === b.dataset.ubahsel);
    const baru = prompt('Tanggal selesai baru (YYYY-MM-DD):', p.selesai);
    if (!baru) return;
    const tg = prompt('Tanggal gaji (YYYY-MM-DD):', p.tgl_gaji) || p.tgl_gaji;
    cek(await sb.from('absen_periode').update({ selesai: baru, tgl_gaji: tg }).eq('id', p.id));
    halPeriode(el);
  }));
}

// ------------------------------------------------------------------
// Admin: area kerja (geofence)
// ------------------------------------------------------------------
async function halArea(el) {
  const area = cek(await sb.from('absen_area').select('id,nama,buffer_m,aktif,geojson').order('nama'));
  el.innerHTML = `
    <div class="kartu">
      <h3>Tambah area kerja</h3>
      <form id="aForm" class="baris">
        <label>Nama area <input name="nama" placeholder="mis. Blok Reklamasi 2026" required></label>
        <label>File SHP (.zip, atau .shp+.dbf+.prj), KML, atau GeoJSON <input type="file" name="file" accept=".zip,.shp,.dbf,.prj,.shx,.cpg,.kml,.geojson,.json" multiple required></label>
        <label>Toleransi tepi (m) <input type="number" name="buffer_m" value="30" min="0"></label>
        <button type="submit">Simpan</button>
      </form>
      <p class="kecil">Hanya <b>polygon</b> yang diterima — file berisi titik/garis ditolak. SHP: pilih .shp, .dbf, dan .prj sekaligus (atau satu .zip) supaya koordinat UTM otomatis diubah ke lon/lat. Area nursery dari web GIS sudah otomatis aktif; tambah di sini hanya untuk lokasi lain.</p>
    </div>
    <div class="kartu"><table class="data"><thead><tr><th>Nama</th><th>Fitur</th><th class="r">Toleransi</th><th>Status</th><th></th></tr></thead>
    <tbody>${area.map((a) => `<tr><td>${esc(a.nama)}</td><td>${a.geojson.type === 'FeatureCollection' ? a.geojson.features.length + ' polygon' : a.geojson.type}</td>
      <td class="r">${a.buffer_m} m</td><td>${a.aktif ? 'Aktif' : 'Nonaktif'}</td>
      <td><button class="tipis" data-a="${a.id}" data-v="${!a.aktif}" style="color:var(--hijau2)">${a.aktif ? 'Nonaktifkan' : 'Aktifkan'}</button></td></tr>`).join('')}</tbody></table></div>`;
  $('#aForm').onsubmit = (e) => aman(async () => {
    e.preventDefault();
    const fd = new FormData(e.target);
    const { bacaAreaPolygon } = await import('./impor.js');
    const geo = await bacaAreaPolygon(e.target.file.files);
    cek(await sb.from('absen_area').insert({ nama: fd.get('nama'), buffer_m: Number(fd.get('buffer_m') || 0), geojson: geo }));
    toast(`Area tersimpan (${geo.features.length} polygon)`); halArea(el);
  });
  el.querySelectorAll('[data-a]').forEach((b) => b.onclick = () => aman(async () => {
    cek(await sb.from('absen_area').update({ aktif: b.dataset.v === 'true' }).eq('id', b.dataset.a));
    halArea(el);
  }));
}

// ------------------------------------------------------------------
// Admin: pengguna & peran
// ------------------------------------------------------------------
async function halPengguna(el) {
  const pengguna = cek(await sb.rpc('absen_daftar_pengguna'));
  el.innerHTML = `
    <div class="kartu">
      <h3>Beri peran</h3>
      <form id="uForm" class="baris">
        <label>Email akun <input type="email" name="email" required></label>
        <label>Nama tampilan <input name="nama" required></label>
        <label>Peran <select name="peran"><option value="gl">GL</option><option value="spv">SPV</option><option value="admin">Admin</option></select></label>
        <button type="submit">Simpan</button>
      </form>
      <p class="kecil">Pakai email akun web GIS yang sudah ada. Crew harian tidak perlu akun — mereka absen dengan scan wajah di HP kiosk nursery (tanpa login).</p>
    </div>
    <div class="kartu"><table class="data"><thead><tr><th>Nama</th><th>Email</th><th>Peran</th></tr></thead>
    <tbody>${pengguna.filter((p) => ['gl', 'spv', 'admin'].includes(p.peran)).map((p) => `<tr><td>${esc(p.nama)}</td><td>${esc(p.email)}</td><td>${esc({ gl: 'GL', spv: 'SPV', admin: 'Admin' }[p.peran])}</td></tr>`).join('')}</tbody></table></div>
    <div class="kartu kecil"><b>Admin</b>: semua pengaturan (peran, upah, jam kerja, HP kiosk, area, periode) dan ubah crew langsung.
      <b>SPV</b>: konfirmasi usulan tambah/ubah/hapus crew dari GL. <b>GL</b>: persetujuan absen harian, verifikasi wajah, usulan perubahan crew.
      SPV & GL tidak bisa mengubah upah maupun data absen.</div>`;
  $('#uForm').onsubmit = (e) => aman(async () => {
    e.preventDefault();
    const d = Object.fromEntries(new FormData(e.target));
    cek(await sb.rpc('absen_set_pengguna', { p_email: d.email, p_peran: d.peran, p_nama: d.nama, p_karyawan: null }));
    toast('Peran disimpan'); halPengguna(el);
  });
}

// ------------------------------------------------------------------
// Percobaan absen yang ditolak sistem
// ------------------------------------------------------------------
async function halDitolak(el) {
  const sejak = keISO(new Date(Date.now() - 31 * 864e5));
  const log = cek(await sb.from('absen_log').select('*, absen_karyawan(nama)')
    .eq('diterima', false).gte('tanggal', sejak).order('waktu_gps', { ascending: false }).limit(300));
  el.innerHTML = `<div class="kartu" style="overflow:auto"><h3>Absen ditolak 31 hari terakhir</h3>
    ${log.length ? `<table class="data"><thead><tr><th>Waktu</th><th>Nama</th><th>Jenis</th><th>Alasan</th><th>Lokasi</th><th>Via</th></tr></thead><tbody>
    ${log.map((l) => `<tr><td>${l.tanggal} ${jam(l.waktu_gps)}</td><td>${esc(l.absen_karyawan?.nama)}</td><td>${l.jenis}</td>
      <td>${teksAlasan(l.alasan)}</td><td><a target="_blank" href="https://maps.google.com/?q=${l.lat},${l.lon}">peta</a></td><td>${l.via}</td></tr>`).join('')}
    </tbody></table>` : '<p class="kecil">Tidak ada percobaan yang ditolak.</p>'}</div>`;
}

// ------------------------------------------------------------------
// Admin: pengaturan (penandatangan, ukuran slip, ambang)
// ------------------------------------------------------------------
async function halPengaturan(el) {
  const [ttd, setRows, kategori] = await Promise.all([
    sb.from('absen_ttd').select('*').order('urutan').then(cek),
    sb.from('absen_setting').select('*').then(cek),
    ambilKategori(),
  ]);
  const s = Object.fromEntries(setRows.map((r) => [r.key, r.value]));
  const kertas = s.slip_kertas || {}; const wajah = s.ambang_wajah || {}; const gps = s.ambang_gps || {};
  const jamKerja = s.jam_kerja || {};
  el.innerHTML = `
    <div class="kartu">
      <h3>Ukuran kertas slip (kertas karbon)</h3>
      <form id="sKertas" class="baris">
        <label>Lebar (mm) <input type="number" name="lebar_mm" value="${kertas.lebar_mm}"></label>
        <label>Tinggi (mm) <input type="number" name="tinggi_mm" value="${kertas.tinggi_mm}"></label>
        <label>Margin (mm) <input type="number" name="margin_mm" value="${kertas.margin_mm}"></label>
        <button type="submit">Simpan</button>
      </form>
      <p class="kecil">Kertas slip: continuous form lebar 9,5 inci × tinggi ±14 cm = 241 × 140 mm. Ukuran huruf otomatis menyesuaikan tinggi kertas. Di dialog cetak pilih ukuran kertas yang sama & skala 100%. Rekap dicetak A4 landscape.</p>
    </div>
    <div class="kartu">
      <h3>Jam kerja</h3>
      <form id="sJam" class="baris">
        <label>Jam masuk <input type="time" name="masuk" value="${esc(jamKerja.masuk || '07:00')}"></label>
        <label>Toleransi (menit, masuk & pulang) <input type="number" min="0" name="toleransi_menit" value="${jamKerja.toleransi_menit ?? 0}"></label>
        <label>Jam pulang <input type="time" name="pulang" value="${esc(jamKerja.pulang || '16:00')}"></label>
        <button type="submit">Simpan</button>
      </form>
      <p class="kecil">IN & OUT dalam toleransi → <b>hadir otomatis</b> tanpa persetujuan GL. Telat masuk atau pulang cepat melebihi toleransi → GL harus menyetujui; menit telat (dari jam masuk) dan pulang cepat (dari jam pulang) dicatat dan bisa dilihat crew di kiosk. Catatan telat muncul di kartu persetujuan GL, kolom Telat di rekap, dan baris "Terlambat" di slip.</p>
    </div>
    <div class="kartu">
      <h3>Ambang anti-curang</h3>
      <form id="sAmbang" class="baris">
        <label>Skor kemiripan wajah minimum (0–1) <input type="number" step="0.01" name="min_skor" value="${wajah.min_skor}"></label>
        <label>Selisih minimum dengan orang kedua <input type="number" step="0.01" name="selisih_min" value="${wajah.selisih_min ?? 0.08}"></label>
        <label>Akurasi GPS maksimum (m) <input type="number" name="akurasi_max_m" value="${gps.akurasi_max_m}"></label>
        <label>Ditandai offline jika terkirim setelah (jam) <input type="number" name="telat_kirim_jam" value="${gps.telat_kirim_jam}"></label>
        <button type="submit">Simpan</button>
      </form>
    </div>
    <div class="kartu">
      <h3>Penandatangan rekap</h3>
      <table class="data"><thead><tr><th>Urutan</th><th>Label</th><th>Nama</th><th>Jabatan</th><th>Kategori</th><th></th></tr></thead>
      <tbody>${ttd.map((t) => `<tr data-id="${t.id}">
        <td><input name="urutan" type="number" value="${t.urutan}" style="width:60px"></td>
        <td><input name="label" value="${esc(t.label)}"></td><td><input name="nama" value="${esc(t.nama)}"></td>
        <td><input name="jabatan" value="${esc(t.jabatan)}"></td>
        <td><select name="kategori"><option value="">Semua</option>${kategori.map((k) => `<option value="${k.kode}" ${t.kategori === k.kode ? 'selected' : ''}>${esc(k.nama)}</option>`).join('')}</select></td>
        <td><button class="tipis simpan-ttd" style="color:var(--hijau2)">Simpan</button></td></tr>`).join('')}</tbody></table>
    </div>
    <div class="kartu">
      <h3>Kategori harian</h3>
      <table class="data"><thead><tr><th>Kategori</th><th>Judul rekap</th><th class="r">Upah default</th><th class="r">Bantuan transport/orang/hari</th><th>Penerima bantuan transport</th><th>Digaji oleh</th><th></th></tr></thead>
      <tbody>${kategori.map((k) => `<tr data-kode="${k.kode}">
        <td>${esc(k.nama)}</td><td><input name="judul_rekap" value="${esc(k.judul_rekap)}"></td>
        <td><input name="tarif_default" type="number" value="${k.tarif_default}" style="width:110px"></td>
        <td><input name="fee_desa_per_hari" type="number" value="${k.fee_desa_per_hari}" style="width:100px"></td>
        <td><input name="penerima_fee" value="${esc(k.penerima_fee || '')}" placeholder="nama penerima" style="width:140px"></td>
        <td>${k.digaji_oleh === 'hrd' ? 'HRD (rekap saja)' : 'Reklamasi (slip)'}</td>
        <td><button class="tipis simpan-kat" style="color:var(--hijau2)">Simpan</button></td></tr>`).join('')}</tbody></table>
    </div>`;
  const simpanSetting = (key, value) => sb.from('absen_setting').upsert({ key, value }).then(cek);
  $('#sKertas').onsubmit = (e) => aman(async () => {
    e.preventDefault(); const d = Object.fromEntries(new FormData(e.target));
    await simpanSetting('slip_kertas', { lebar_mm: +d.lebar_mm, tinggi_mm: +d.tinggi_mm, margin_mm: +d.margin_mm }); toast('Tersimpan');
  });
  $('#sJam').onsubmit = (e) => aman(async () => {
    e.preventDefault(); const d = Object.fromEntries(new FormData(e.target));
    await simpanSetting('jam_kerja', { masuk: d.masuk, pulang: d.pulang, toleransi_menit: Number(d.toleransi_menit || 0) }); toast('Jam kerja disimpan');
  });
  $('#sAmbang').onsubmit = (e) => aman(async () => {
    e.preventDefault(); const d = Object.fromEntries(new FormData(e.target));
    await simpanSetting('ambang_wajah', { min_skor: +d.min_skor, selisih_min: +d.selisih_min });
    await simpanSetting('ambang_gps', { akurasi_max_m: +d.akurasi_max_m, telat_kirim_jam: +d.telat_kirim_jam }); toast('Tersimpan');
  });
  el.querySelectorAll('.simpan-ttd').forEach((b) => b.onclick = () => aman(async () => {
    const tr = b.closest('tr'); const v = (n) => tr.querySelector(`[name=${n}]`).value;
    cek(await sb.from('absen_ttd').update({ urutan: +v('urutan'), label: v('label'), nama: v('nama'), jabatan: v('jabatan'), kategori: v('kategori') || null }).eq('id', tr.dataset.id));
    toast('Tersimpan');
  }));
  el.querySelectorAll('.simpan-kat').forEach((b) => b.onclick = () => aman(async () => {
    const tr = b.closest('tr'); const v = (n) => tr.querySelector(`[name=${n}]`).value;
    cek(await sb.from('absen_kategori').update({ judul_rekap: v('judul_rekap'), tarif_default: +v('tarif_default'), fee_desa_per_hari: +v('fee_desa_per_hari'), penerima_fee: v('penerima_fee').trim() || null }).eq('kode', tr.dataset.kode));
    toast('Tersimpan');
  }));
}

mulai();
