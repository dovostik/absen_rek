// Edge function: kirim Web Push untuk satu baris absen_notif.
// Dipanggil trigger database (pg_net) dengan header x-absen-rahasia.
import webpush from "npm:web-push@3.6.7";
import { createClient } from "npm:@supabase/supabase-js@2";

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false },
});

let kunci: Record<string, string> | null = null;
async function ambilKunci() {
  if (kunci) return kunci;
  const { data, error } = await sb.from("absen_rahasia").select("key,value");
  if (error) throw error;
  kunci = Object.fromEntries((data ?? []).map((r) => [r.key, r.value]));
  webpush.setVapidDetails(kunci.vapid_subjek ?? "mailto:admin@example.com", kunci.vapid_publik, kunci.vapid_privat);
  return kunci;
}

const json = (b: unknown, status = 200) =>
  new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  try {
    const k = await ambilKunci();
    if (req.headers.get("x-absen-rahasia") !== k.notif_rahasia) return json({ error: "tidak diizinkan" }, 401);
    const { id } = await req.json();

    const { data: n, error } = await sb.from("absen_notif").select("*").eq("id", id).single();
    if (error || !n) return json({ error: "notif tidak ada" }, 404);

    // Penerima: peran yang dituju; bila user_id diisi, GL hanya orang itu (peran lain tetap menerima)
    const { data: orang } = await sb.from("absen_pengguna").select("user_id,peran").in("peran", n.peran);
    const tujuan = (orang ?? [])
      .filter((o) => !n.user_id || o.peran !== "gl" || o.user_id === n.user_id)
      .map((o) => o.user_id);
    if (!tujuan.length) return json({ terkirim: 0 });

    const { data: langganan } = await sb.from("absen_push").select("*").in("user_id", tujuan);
    const isi = JSON.stringify({ judul: n.judul, isi: n.isi, tab: n.tab, tag: `absen-${n.tab ?? "umum"}` });
    let terkirim = 0;
    await Promise.all((langganan ?? []).map(async (s) => {
      try {
        await webpush.sendNotification({ endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } }, isi,
          { TTL: 60 * 60 * 12, urgency: "high" });
        terkirim++;
      } catch (e) {
        const kode = (e as { statusCode?: number }).statusCode;
        if (kode === 404 || kode === 410) await sb.from("absen_push").delete().eq("endpoint", s.endpoint);
        else console.error("push gagal", kode, String(e));
      }
    }));
    await sb.from("absen_notif").update({ terkirim }).eq("id", id);
    return json({ terkirim });
  } catch (e) {
    console.error(e);
    return json({ error: String(e) }, 500);
  }
});
