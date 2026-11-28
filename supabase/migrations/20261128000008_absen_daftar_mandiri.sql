-- =====================================================================
-- Daftar wajah mandiri di kiosk + verifikasi GL + PIN pengawas kiosk
-- =====================================================================
alter table public.absen_karyawan
  add column if not exists wajah_terverifikasi boolean not null default false;

-- Wajah yang sudah diregistrasi GL/admin sebelum migrasi ini dianggap terverifikasi
update public.absen_karyawan set wajah_terverifikasi = true
 where wajah_template is not null and not wajah_terverifikasi;

-- PIN pengawas kiosk (disimpan sebagai hash; dicek di HP supaya jalan offline).
-- PIN awal 2580 — WAJIB diganti admin di web → Pengaturan.
insert into public.absen_setting(key, value)
values ('kiosk_pin', jsonb_build_object('hash', encode(extensions.digest('absen-rek:2580', 'sha256'), 'hex')))
on conflict (key) do nothing;

-- Registrasi wajah:
--  * GL/admin: boleh daftar/ulang siapa saja → langsung terverifikasi
--  * kiosk  : hanya karyawan yang BELUM punya wajah → menunggu verifikasi GL
create or replace function public.absen_daftar_wajah(p_karyawan uuid, p_template jsonb, p_foto text)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_peran text := public.absen_peran();
  v_k     public.absen_karyawan%rowtype;
  v_ok    boolean;
begin
  if v_peran not in ('admin','gl','kiosk') then
    raise exception 'Akun ini tidak boleh meregistrasi wajah';
  end if;
  if jsonb_typeof(p_template->'vektor') <> 'array' or jsonb_array_length(p_template->'vektor') < 1 then
    raise exception 'Template wajah kosong';
  end if;
  select * into v_k from public.absen_karyawan where id = p_karyawan and aktif for update;
  if not found then raise exception 'Karyawan tidak ditemukan / tidak aktif'; end if;
  if v_peran = 'kiosk' and v_k.wajah_template is not null then
    raise exception 'Wajah % sudah terdaftar. Registrasi ulang harus oleh GL.', v_k.nama;
  end if;
  v_ok := v_peran in ('admin','gl');
  update public.absen_karyawan
     set wajah_template = p_template,
         wajah_foto_path = coalesce(p_foto, wajah_foto_path),
         wajah_terverifikasi = v_ok,
         device_didaftar_at = now()
   where id = p_karyawan;
end $$;

-- GL/admin menyetujui / menolak wajah hasil daftar mandiri
create or replace function public.absen_verifikasi_wajah(p_karyawan uuid, p_setuju boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if public.absen_peran() not in ('admin','gl') then raise exception 'Hanya GL/admin'; end if;
  if p_setuju then
    update public.absen_karyawan set wajah_terverifikasi = true
     where id = p_karyawan and wajah_template is not null;
  else
    update public.absen_karyawan
       set wajah_template = null, wajah_foto_path = null, wajah_terverifikasi = false
     where id = p_karyawan;
  end if;
end $$;

-- Admin mengganti PIN kiosk
create or replace function public.absen_set_pin_kiosk(p_pin text)
returns void language plpgsql security definer set search_path = public, extensions as $$
begin
  if public.absen_peran() <> 'admin' then raise exception 'Hanya admin'; end if;
  if p_pin !~ '^[0-9]{4,8}$' then raise exception 'PIN harus 4–8 angka'; end if;
  insert into public.absen_setting(key, value)
  values ('kiosk_pin', jsonb_build_object('hash', encode(digest('absen-rek:' || p_pin, 'sha256'), 'hex')))
  on conflict (key) do update set value = excluded.value;
end $$;

-- absen_kirim: tandai absen dari wajah yang belum diverifikasi.
-- Dibungkus: panggil versi sebelumnya lalu tambah alasan bila perlu.
alter function public.absen_kirim(jsonb) rename to absen_kirim_inti;
revoke execute on function public.absen_kirim_inti(jsonb) from public, anon, authenticated;

create or replace function public.absen_kirim(p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_hasil jsonb;
  v_ver   boolean;
begin
  v_hasil := public.absen_kirim_inti(p);
  if coalesce((v_hasil->>'duplikat')::boolean, false) then return v_hasil; end if;
  select wajah_terverifikasi into v_ver from public.absen_karyawan
   where id = (select karyawan_id from public.absen_log where id = (v_hasil->>'id')::uuid);
  if v_ver is false and public.absen_peran() in ('kiosk','gl','admin') then
    update public.absen_log
       set alasan = array_append(alasan, 'wajah_belum_diverifikasi'), diterima = false
     where id = (v_hasil->>'id')::uuid
       and not ('wajah_belum_diverifikasi' = any(alasan));
    v_hasil := v_hasil || jsonb_build_object(
      'diterima', false,
      'alasan', (v_hasil->'alasan') || '["wajah_belum_diverifikasi"]'::jsonb);
  end if;
  return v_hasil;
end $$;

revoke execute on function public.absen_kirim(jsonb) from public, anon;
grant execute on function public.absen_kirim(jsonb) to authenticated;
revoke execute on function public.absen_daftar_wajah(uuid, jsonb, text) from public, anon;
grant execute on function public.absen_daftar_wajah(uuid, jsonb, text) to authenticated;
revoke execute on function public.absen_verifikasi_wajah(uuid, boolean) from public, anon;
grant execute on function public.absen_verifikasi_wajah(uuid, boolean) to authenticated;
revoke execute on function public.absen_set_pin_kiosk(text) from public, anon;
grant execute on function public.absen_set_pin_kiosk(text) to authenticated;
