-- Notifikasi (Web Push) ke HP/laptop admin, SPV, GL saat ada yang minta persetujuan.
-- Kunci VAPID & rahasia pemanggil disimpan di absen_rahasia (diisi terpisah, tidak di git).
create extension if not exists pg_net;

-- Langganan push per browser/HP pengguna website
create table if not exists public.absen_push (
  endpoint   text primary key,
  user_id    uuid not null references auth.users(id) on delete cascade default auth.uid(),
  p256dh     text not null,
  auth       text not null,
  info       text,
  created_at timestamptz not null default now()
);
alter table public.absen_push enable row level security;
create policy milik_sendiri on public.absen_push for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
revoke all on public.absen_push from anon;
grant select, insert, update, delete on public.absen_push to authenticated;

-- Rahasia server (tanpa akses dari aplikasi)
create table if not exists public.absen_rahasia (key text primary key, value text not null);
alter table public.absen_rahasia enable row level security;
revoke all on public.absen_rahasia from anon, authenticated;

-- Antrean notifikasi (dibaca edge function absen-notif)
create table if not exists public.absen_notif (
  id         bigserial primary key,
  peran      text[] not null,
  user_id    uuid,              -- bila diisi: hanya ke orang ini (mis. GL penanggung jawab crew)
  judul      text not null,
  isi        text not null,
  tab        text,
  dibuat     timestamptz not null default now(),
  terkirim   int
);
alter table public.absen_notif enable row level security;
revoke all on public.absen_notif from anon, authenticated;

-- Kunci publik VAPID boleh dibaca website untuk berlangganan
create or replace function public.absen_vapid_publik()
returns text language sql stable security definer set search_path = public as $$
  select value from public.absen_rahasia where key = 'vapid_publik'
$$;
revoke execute on function public.absen_vapid_publik() from public, anon;
grant execute on function public.absen_vapid_publik() to authenticated;

-- Kirim notifikasi: catat di antrean lalu panggil edge function (tidak pernah menggagalkan transaksi)
create or replace function public.absen_kirim_notif(p_peran text[], p_judul text, p_isi text,
                                                    p_tab text default null, p_user uuid default null)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_id bigint;
  v_url text;
  v_rhs text;
begin
  insert into public.absen_notif(peran, user_id, judul, isi, tab)
  values (p_peran, p_user, p_judul, p_isi, p_tab) returning id into v_id;
  select value into v_url from public.absen_rahasia where key = 'notif_url';
  select value into v_rhs from public.absen_rahasia where key = 'notif_rahasia';
  if v_url is null or v_rhs is null then return; end if;
  perform net.http_post(
    url := v_url,
    body := jsonb_build_object('id', v_id),
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-absen-rahasia', v_rhs),
    timeout_milliseconds := 20000);
exception when others then
  raise warning 'notifikasi gagal: %', sqlerrm;
end $$;
revoke execute on function public.absen_kirim_notif(text[], text, text, text, uuid) from public, anon, authenticated;

-- 1) HP kiosk minta persetujuan → admin
create or replace function public.absen_notif_perangkat()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if not new.aktif and (tg_op = 'INSERT' or new.diminta_at is distinct from old.diminta_at) then
    perform public.absen_kirim_notif(array['admin'], 'HP kiosk minta persetujuan',
      'ID ' || new.device_id || coalesce(' · ' || new.info, '') || '. Buka tab HP Kiosk untuk menyetujui.', 'kiosk');
  end if;
  return new;
end $$;
create or replace trigger notif_perangkat after insert or update of diminta_at on public.absen_perangkat
  for each row execute function public.absen_notif_perangkat();

-- 2) Usulan crew dari GL → SPV (dan admin)
create or replace function public.absen_notif_usulan()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_gl text;
begin
  select nama into v_gl from public.absen_pengguna where user_id = new.diajukan_oleh;
  perform public.absen_kirim_notif(array['spv','admin'], 'Usulan crew menunggu konfirmasi',
    initcap(new.jenis) || ' crew: ' || coalesce(new.data->>'nama', new.nama_lama, '-')
      || coalesce(' — oleh ' || v_gl, '') || coalesce('. Alasan: ' || new.alasan, ''), 'konfirmasi');
  return new;
end $$;
create or replace trigger notif_usulan after insert on public.absen_usulan
  for each row execute function public.absen_notif_usulan();

-- 3) Wajah baru didaftarkan di kiosk → GL & SPV verifikasi
create or replace function public.absen_notif_wajah()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.wajah_template is not null and not new.wajah_terverifikasi
     and (old.wajah_template is null or new.wajah_foto_path is distinct from old.wajah_foto_path) then
    perform public.absen_kirim_notif(array['gl','spv'], 'Wajah baru perlu diverifikasi',
      new.nama || ' (' || new.kategori || ') baru registrasi wajah di kiosk.', 'wajah', new.gl_user);
  end if;
  return new;
end $$;
create or replace trigger notif_wajah after update of wajah_template, wajah_foto_path on public.absen_karyawan
  for each row execute function public.absen_notif_wajah();

-- 4) Absen telat / pulang cepat (perlu persetujuan GL) → GL
create or replace function public.absen_notif_absen()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  k public.absen_karyawan%rowtype;
  v_ket text;
begin
  if not new.diterima then return new; end if;
  if new.jenis = 'masuk' and coalesce(new.telat_menit, 0) > 0 and coalesce(old.telat_menit, 0) = 0 then
    v_ket := 'IN telat ' || new.telat_menit || ' menit';
  elsif new.jenis = 'pulang' and coalesce(new.pulang_cepat_menit, 0) > 0 and coalesce(old.pulang_cepat_menit, 0) = 0 then
    v_ket := 'OUT lebih awal ' || new.pulang_cepat_menit || ' menit';
  else
    return new;
  end if;
  select * into k from public.absen_karyawan where id = new.karyawan_id;
  perform public.absen_kirim_notif(array['gl'], 'Absen perlu persetujuan GL',
    k.nama || ': ' || v_ket || ' (' || to_char(new.tanggal, 'DD/MM') || ').', 'persetujuan', k.gl_user);
  return new;
end $$;
create or replace trigger notif_absen after update of telat_menit, pulang_cepat_menit on public.absen_log
  for each row execute function public.absen_notif_absen();
