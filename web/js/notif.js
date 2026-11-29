// Notifikasi persetujuan: Web Push ke HP/laptop + angka penanda di tab.
import { sb } from './data.js';

export const TAB_NOTIF = { kiosk: 'HP Kiosk', konfirmasi: 'Konfirmasi Crew', wajah: 'Verifikasi Wajah', persetujuan: 'Persetujuan' };

const keBytes = (b64) => {
  const p = '='.repeat((4 - (b64.length % 4)) % 4);
  const s = atob((b64 + p).replace(/-/g, '+').replace(/_/g, '/'));
  return Uint8Array.from([...s].map((c) => c.charCodeAt(0)));
};
const b64url = (buf) => btoa(String.fromCharCode(...new Uint8Array(buf))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');

export const pushDidukung = () => 'serviceWorker' in navigator && 'PushManager' in window && 'Notification' in window;

async function simpan(sub) {
  const j = sub.toJSON();
  const { error } = await sb.from('absen_push').upsert({
    endpoint: sub.endpoint, p256dh: j.keys?.p256dh || b64url(sub.getKey('p256dh')),
    auth: j.keys?.auth || b64url(sub.getKey('auth')), info: navigator.userAgent.slice(0, 180),
  }, { onConflict: 'endpoint' });
  if (error) throw error;
}

export async function statusNotif() {
  if (!pushDidukung()) return 'tidak_didukung';
  if (Notification.permission === 'denied') return 'diblokir';
  const reg = await navigator.serviceWorker.getRegistration();
  const sub = await reg?.pushManager.getSubscription();
  if (sub && Notification.permission === 'granted') { simpan(sub).catch(() => {}); return 'aktif'; }
  return 'mati';
}

export async function aktifkanNotif() {
  if (!pushDidukung()) throw new Error('Browser ini belum mendukung notifikasi. Pakai Chrome, atau pasang ikon website ke layar HP dulu.');
  const izin = await Notification.requestPermission();
  if (izin !== 'granted') throw new Error('Izin notifikasi ditolak. Izinkan di pengaturan situs browser.');
  const reg = await navigator.serviceWorker.register('sw.js');
  await navigator.serviceWorker.ready;
  const { data: kunci, error } = await sb.rpc('absen_vapid_publik');
  if (error || !kunci) throw new Error('Kunci notifikasi server belum siap.');
  let sub = await reg.pushManager.getSubscription();
  if (!sub) {
    const daftar = () => reg.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: keBytes(kunci) });
    try {
      // Percobaan pertama kadang gagal saat layanan push HP baru bangun → coba lagi sekali
      sub = await daftar().catch(async () => { await new Promise((r) => setTimeout(r, 2500)); return daftar(); });
    } catch (e) {
      if (/push service/i.test(e.message)) {
        throw new Error('Layanan notifikasi Google di HP ini tidak bisa dihubungi (push service error). '
          + 'Coba: matikan VPN/AdBlock/DNS pribadi, ganti WiFi ↔ data seluler, perbarui Google Play Services & Chrome, '
          + 'lalu tekan Aktifkan notifikasi lagi.');
      }
      throw new Error('Browser menolak pendaftaran notifikasi. Pakai Chrome biasa (bukan mode penyamaran), '
        + 'izinkan notifikasi untuk situs ini, dan pastikan ada internet. (' + e.message + ')');
    }
  }
  await simpan(sub);
  reg.showNotification('Notifikasi Absen Reklamasi aktif', {
    body: 'Anda akan diberi tahu bila ada yang perlu disetujui.', icon: 'ikon/ikon-192.png', tag: 'absen-uji',
  });
}

export async function matikanNotif() {
  const reg = await navigator.serviceWorker.getRegistration();
  const sub = await reg?.pushManager.getSubscription();
  if (sub) { await sb.from('absen_push').delete().eq('endpoint', sub.endpoint); await sub.unsubscribe(); }
}

/** Jumlah yang menunggu persetujuan per tab, sesuai peran */
export async function hitungMenunggu(peran, uid) {
  const hasil = {};
  const jumlah = async (q) => { const { count } = await q; return count || 0; };
  if (peran === 'admin') {
    hasil['HP Kiosk'] = await jumlah(sb.from('absen_perangkat').select('device_id', { count: 'exact', head: true })
      .eq('aktif', false).not('rahasia_hash', 'is', null));
  }
  if (peran === 'admin' || peran === 'spv') {
    hasil['Konfirmasi Crew'] = await jumlah(sb.from('absen_usulan').select('id', { count: 'exact', head: true }).eq('status', 'menunggu'));
  }
  if (['admin', 'spv', 'gl'].includes(peran)) {
    hasil['Verifikasi Wajah'] = await jumlah(sb.from('absen_karyawan').select('id', { count: 'exact', head: true })
      .eq('aktif', true).eq('wajah_terverifikasi', false).not('wajah_template', 'is', null));
  }
  if (peran === 'gl') {
    // Absen 7 hari terakhir yang telat / pulang cepat dan belum diputuskan GL
    const awal = new Date(Date.now() + 7 * 3600e3 - 7 * 864e5).toISOString().slice(0, 10);
    const [{ data: log }, { data: harian }, { data: kar }] = await Promise.all([
      sb.from('absen_log').select('karyawan_id,tanggal,telat_menit,pulang_cepat_menit').eq('diterima', true).gte('tanggal', awal)
        .or('telat_menit.gt.0,pulang_cepat_menit.gt.0'),
      sb.from('absen_harian').select('karyawan_id,tanggal').gte('tanggal', awal),
      sb.from('absen_karyawan').select('id,gl_user').eq('aktif', true),
    ]);
    const milik = new Set((kar || []).filter((k) => !k.gl_user || k.gl_user === uid).map((k) => k.id));
    const sudah = new Set((harian || []).map((h) => `${h.karyawan_id}|${h.tanggal}`));
    hasil['Persetujuan'] = new Set((log || []).filter((l) => milik.has(l.karyawan_id) && !sudah.has(`${l.karyawan_id}|${l.tanggal}`))
      .map((l) => `${l.karyawan_id}|${l.tanggal}`)).size;
  }
  return hasil;
}
