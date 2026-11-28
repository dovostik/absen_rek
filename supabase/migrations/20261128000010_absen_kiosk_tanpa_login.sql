-- =====================================================================
-- Kiosk TANPA LOGIN
-- HP kiosk dikenali dari ID HP + kunci rahasia acak yang dibuat HP sendiri
-- saat pertama dibuka (hanya hash-nya yang disimpan di server). HP baru
-- berstatus "menunggu" sampai admin/GL menyetujui di website.
-- Semua akses kiosk lewat fungsi khusus di bawah (bisa dipanggil tanpa
-- login), yang selalu memeriksa ID HP + kunci rahasia dulu.
-- =====================================================================
alter table public.absen_perangkat
  add column if not exists rahasia_hash text,
  add column if not exists info text,
  add column if not exists diminta_at timestamptz default now(),
  add column if not exists disetujui_oleh uuid references auth.users(id),
  add column if not exists terakhir_aktif timestamptz;

-- Kiosk lama (pakai login) belum punya kunci → harus minta ulang
update public.absen_perangkat set aktif = false where rahasia_hash is null;

-- Peran "kiosk" berlaku di dalam fungsi kiosk yang sudah memverifikasi HP
-- (penanda transaksi-lokal, tidak bisa diatur dari luar lewat API).
create or replace function public.absen_peran()
returns text language sql stable security definer set search_path = public as $$
  select coalesce(
    (select peran from public.absen_pengguna where user_id = auth.uid()),
    case when coalesce(current_setting('absen.kiosk_device', true), '') <> '' then 'kiosk' end)
$$;

create or replace function public.absen_kiosk_hash(p_rahasia text)
returns text language sql immutable set search_path = public, extensions as $$
  select encode(extensions.digest('absen-kiosk:' || coalesce(p_rahasia, ''), 'sha256'), 'hex')
$$;

-- true kalau HP disetujui & kuncinya cocok; sekaligus menyalakan peran kiosk
create or replace function public.absen_kiosk_masuk(p_device text, p_rahasia text)
returns boolean language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from public.absen_perangkat
                  where device_id = p_device and aktif
                    and rahasia_hash = public.absen_kiosk_hash(p_rahasia)) then
    return false;
  end if;
  perform set_config('absen.kiosk_device', p_device, true);
  update public.absen_perangkat set terakhir_aktif = now() where device_id = p_device;
  return true;
end $$;

-- Untuk aturan storage: folder kiosk/<device_id>/ hanya untuk HP yang aktif
create or replace function public.absen_kiosk_aktif(p_device text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.absen_perangkat where device_id = p_device and aktif and rahasia_hash is not null)
$$;

-- 1) HP meminta jadi kiosk (pertama kali dibuka)
create or replace function public.absen_kiosk_minta(p_device text, p_rahasia text, p_info text)
returns text language plpgsql security definer set search_path = public as $$
declare
  v public.absen_perangkat%rowtype;
  h text := public.absen_kiosk_hash(p_rahasia);
begin
  if p_device is null or length(p_device) < 6 or length(coalesce(p_rahasia, '')) < 32 then
    raise exception 'Data HP tidak valid';
  end if;
  select * into v from public.absen_perangkat where device_id = p_device;
  if not found then
    insert into public.absen_perangkat(device_id, nama, aktif, rahasia_hash, info, diminta_at)
    values (p_device, 'Kiosk baru', false, h, left(p_info, 200), now());
    return 'menunggu';
  end if;
  if v.rahasia_hash = h then
    return case when v.aktif then 'aktif' else 'menunggu' end;
  end if;
  if v.aktif then
    -- ID HP sama tapi kunci beda (aplikasi dipasang ulang): admin harus hapus dulu
    return 'perlu_reset';
  end if;
  update public.absen_perangkat
     set rahasia_hash = h, info = left(p_info, 200), diminta_at = now()
   where device_id = p_device;
  return 'menunggu';
end $$;

-- 2) Data untuk kiosk: daftar karyawan + template wajah + pengaturan
create or replace function public.absen_kiosk_data(p_device text, p_rahasia text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v public.absen_perangkat%rowtype;
begin
  select * into v from public.absen_perangkat where device_id = p_device;
  if not found or v.rahasia_hash is distinct from public.absen_kiosk_hash(p_rahasia) then
    return jsonb_build_object('status', 'tidak_dikenal');
  end if;
  if not v.aktif then return jsonb_build_object('status', 'menunggu', 'nama', v.nama); end if;
  perform public.absen_kiosk_masuk(p_device, p_rahasia);
  return jsonb_build_object(
    'status', 'aktif',
    'nama', v.nama,
    'karyawan', coalesce((select jsonb_agg(jsonb_build_object(
        'id', k.id, 'nama', k.nama, 'jabatan', k.jabatan, 'kategori', k.kategori,
        'wajah_template', k.wajah_template, 'wajah_foto_path', k.wajah_foto_path,
        'wajah_terverifikasi', k.wajah_terverifikasi) order by k.nama)
      from public.absen_karyawan k where k.aktif), '[]'::jsonb),
    'ambang_wajah', (select value from public.absen_setting where key = 'ambang_wajah'),
    'jam_kerja', (select value from public.absen_setting where key = 'jam_kerja'));
end $$;

-- 3) Kirim absen dari kiosk
create or replace function public.absen_kiosk_kirim(p_device text, p_rahasia text, p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.absen_kiosk_masuk(p_device, p_rahasia) then
    raise exception 'KIOSK_BELUM_DISETUJUI';
  end if;
  return public.absen_kirim(p || jsonb_build_object('device_id', p_device));
end $$;

-- 4) Daftar wajah mandiri dari kiosk (hanya yang belum punya wajah)
create or replace function public.absen_kiosk_daftar_wajah(p_device text, p_rahasia text,
                                                           p_karyawan uuid, p_template jsonb, p_foto text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.absen_kiosk_masuk(p_device, p_rahasia) then
    raise exception 'KIOSK_BELUM_DISETUJUI';
  end if;
  perform public.absen_daftar_wajah(p_karyawan, p_template, p_foto);
end $$;

-- 5) Admin/GL di website: setujui, nonaktifkan, ganti nama, hapus kiosk
create or replace function public.absen_kiosk_atur(p_device text, p_aktif boolean, p_nama text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if public.absen_peran() not in ('admin','gl') or auth.uid() is null then
    raise exception 'Hanya admin/GL';
  end if;
  update public.absen_perangkat
     set aktif = p_aktif and rahasia_hash is not null,
         nama = coalesce(nullif(trim(p_nama), ''), nama),
         disetujui_oleh = case when p_aktif then auth.uid() else disetujui_oleh end
   where device_id = p_device;
end $$;

create or replace function public.absen_kiosk_hapus(p_device text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if public.absen_peran() not in ('admin','gl') or auth.uid() is null then
    raise exception 'Hanya admin/GL';
  end if;
  delete from public.absen_perangkat where device_id = p_device;
end $$;

-- Storage: kiosk boleh unggah foto ke kiosk/<device_id>/... kalau HP-nya aktif
update storage.buckets
   set file_size_limit = 3145728, allowed_mime_types = array['image/jpeg']
 where id = 'absen-foto';

create policy absen_foto_kiosk on storage.objects for insert to anon, authenticated
  with check (bucket_id = 'absen-foto'
              and (storage.foldername(name))[1] = 'kiosk'
              and public.absen_kiosk_aktif((storage.foldername(name))[2]));

-- Hak akses
revoke execute on function public.absen_kiosk_masuk(text, text) from public, anon, authenticated;
grant execute on function public.absen_kiosk_minta(text, text, text) to anon, authenticated;
grant execute on function public.absen_kiosk_data(text, text) to anon, authenticated;
grant execute on function public.absen_kiosk_kirim(text, text, jsonb) to anon, authenticated;
grant execute on function public.absen_kiosk_daftar_wajah(text, text, uuid, jsonb, text) to anon, authenticated;
grant execute on function public.absen_kiosk_aktif(text) to anon, authenticated;
revoke execute on function public.absen_kiosk_atur(text, boolean, text) from public, anon;
revoke execute on function public.absen_kiosk_hapus(text) from public, anon;
grant execute on function public.absen_kiosk_atur(text, boolean, text) to authenticated;
grant execute on function public.absen_kiosk_hapus(text) to authenticated;
