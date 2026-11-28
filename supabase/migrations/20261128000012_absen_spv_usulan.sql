-- =====================================================================
-- Pembagian peran:
--   admin : semua pengaturan (peran, upah, jam kerja/pulang, HP kiosk,
--           area, periode) + ubah crew langsung
--   spv   : konfirmasi usulan tambah/ubah/hapus crew dari GL; lihat data
--   gl    : persetujuan absen harian, verifikasi wajah, USULKAN perubahan
--           crew (berlaku setelah dikonfirmasi SPV); tidak ubah upah/absen
-- Plus: jam pulang & catatan pulang cepat, slip K3/3, gaji tanggal 25.
-- =====================================================================

-- 1) Peran SPV
alter table public.absen_pengguna drop constraint if exists absen_pengguna_peran_check;
alter table public.absen_pengguna add constraint absen_pengguna_peran_check
  check (peran in ('admin','spv','gl','karyawan','kiosk'));

-- 2) Hak baca untuk SPV; ubah crew langsung hanya admin; kiosk hanya admin
alter policy baca on public.absen_karyawan
  using (public.absen_peran() in ('admin','spv','gl','kiosk') or id = public.absen_karyawan_saya());
alter policy ubah_admin on public.absen_karyawan
  using (public.absen_peran() = 'admin') with check (public.absen_peran() = 'admin');
alter policy baca on public.absen_log
  using (public.absen_peran() in ('admin','spv','gl') or karyawan_id = public.absen_karyawan_saya());
alter policy baca on public.absen_harian
  using (public.absen_peran() in ('admin','spv','gl') or karyawan_id = public.absen_karyawan_saya());
alter policy absen_foto_baca on storage.objects
  using (bucket_id = 'absen-foto' and (
    public.absen_peran() in ('admin','spv','gl')
    or (storage.foldername(name))[1] = public.absen_karyawan_saya()::text));
alter policy kiosk_gl on public.absen_perangkat with check (public.absen_peran() = 'admin');

create or replace function public.absen_daftar_gl()
returns table(user_id uuid, nama text)
language sql stable security definer set search_path = public as $$
  select user_id, nama from public.absen_pengguna
   where peran = 'gl' and public.absen_peran() in ('admin','spv','gl')
   order by nama
$$;

create or replace function public.absen_verifikasi_wajah(p_karyawan uuid, p_setuju boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if public.absen_peran() not in ('admin','spv','gl') or auth.uid() is null then
    raise exception 'Hanya admin/SPV/GL';
  end if;
  if p_setuju then
    update public.absen_karyawan set wajah_terverifikasi = true
     where id = p_karyawan and wajah_template is not null;
  else
    update public.absen_karyawan
       set wajah_template = null, wajah_foto_path = null, wajah_terverifikasi = false
     where id = p_karyawan;
  end if;
end $$;

-- Persetujuan / penghapusan HP kiosk: admin saja
create or replace function public.absen_kiosk_atur(p_device text, p_aktif boolean, p_nama text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if public.absen_peran() <> 'admin' or auth.uid() is null then raise exception 'Hanya admin'; end if;
  update public.absen_perangkat
     set aktif = p_aktif and rahasia_hash is not null,
         nama = coalesce(nullif(trim(p_nama), ''), nama),
         disetujui_oleh = case when p_aktif then auth.uid() else disetujui_oleh end
   where device_id = p_device;
end $$;

create or replace function public.absen_kiosk_hapus(p_device text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if public.absen_peran() <> 'admin' or auth.uid() is null then raise exception 'Hanya admin'; end if;
  delete from public.absen_perangkat where device_id = p_device;
end $$;

-- 3) Hapus crew: inti (tanpa cek peran) + pintu admin
create or replace function public.absen_karyawan_hapus_inti(p_karyawan uuid)
returns text language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from public.absen_log where karyawan_id = p_karyawan)
     or exists (select 1 from public.absen_harian where karyawan_id = p_karyawan) then
    update public.absen_karyawan
       set aktif = false, wajah_template = null, wajah_terverifikasi = false
     where id = p_karyawan;
    return 'dinonaktifkan';
  end if;
  delete from public.absen_karyawan where id = p_karyawan;
  return 'dihapus';
end $$;
revoke execute on function public.absen_karyawan_hapus_inti(uuid) from public, anon, authenticated;

create or replace function public.absen_karyawan_hapus(p_karyawan uuid)
returns text language plpgsql security definer set search_path = public as $$
begin
  if public.absen_peran() <> 'admin' or auth.uid() is null then raise exception 'Hanya admin'; end if;
  return public.absen_karyawan_hapus_inti(p_karyawan);
end $$;

-- 4) Usulan perubahan crew (GL) → konfirmasi SPV
create table if not exists public.absen_usulan (
  id            uuid primary key default gen_random_uuid(),
  jenis         text not null check (jenis in ('tambah','ubah','hapus')),
  karyawan_id   uuid references public.absen_karyawan(id) on delete set null,
  nama_lama     text,
  data          jsonb not null default '{}',
  alasan        text,
  diajukan_oleh uuid not null default auth.uid() references auth.users(id),
  diajukan_at   timestamptz not null default now(),
  status        text not null default 'menunggu' check (status in ('menunggu','disetujui','ditolak','batal')),
  diputus_oleh  uuid references auth.users(id),
  diputus_at    timestamptz,
  catatan       text
);
alter table public.absen_usulan enable row level security;
create policy baca on public.absen_usulan for select to authenticated
  using (public.absen_peran() in ('admin','spv','gl'));
revoke all on public.absen_usulan from anon;
grant select on public.absen_usulan to authenticated;

-- Kolom crew yang boleh diusulkan GL (upah TIDAK termasuk — hanya admin)
create or replace function public.absen_usulan_bersih(p jsonb)
returns jsonb language sql immutable as $$
  select coalesce(jsonb_object_agg(k, v), '{}'::jsonb)
    from jsonb_each(coalesce(p, '{}'::jsonb)) as e(k, v)
   where k in ('nama','jabatan','kategori','gl_user','urutan','tgl_mulai')
$$;

create or replace function public.absen_usul_crew(p_jenis text, p_karyawan uuid, p_data jsonb, p_alasan text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
  v_nama text;
  d jsonb := public.absen_usulan_bersih(p_data);
begin
  if public.absen_peran() not in ('gl','admin') or auth.uid() is null then
    raise exception 'Hanya GL yang mengusulkan perubahan crew';
  end if;
  if p_jenis = 'tambah' then
    if coalesce(trim(d->>'nama'), '') = '' or coalesce(d->>'kategori', '') = '' then
      raise exception 'Nama dan kategori wajib diisi';
    end if;
  else
    select nama into v_nama from public.absen_karyawan where id = p_karyawan;
    if v_nama is null then raise exception 'Crew tidak ditemukan'; end if;
    if exists (select 1 from public.absen_usulan where karyawan_id = p_karyawan and status = 'menunggu') then
      raise exception 'Masih ada usulan untuk % yang menunggu konfirmasi SPV', v_nama;
    end if;
  end if;
  insert into public.absen_usulan(jenis, karyawan_id, nama_lama, data, alasan)
  values (p_jenis, case when p_jenis = 'tambah' then null else p_karyawan end, v_nama, d, nullif(trim(p_alasan), ''))
  returning id into v_id;
  return v_id;
end $$;

create or replace function public.absen_putus_usulan(p_id uuid, p_setuju boolean, p_catatan text default null)
returns text language plpgsql security definer set search_path = public as $$
declare
  u public.absen_usulan%rowtype;
  d jsonb;
  hasil text := 'ditolak';
begin
  if public.absen_peran() not in ('spv','admin') or auth.uid() is null then
    raise exception 'Hanya SPV yang mengonfirmasi usulan';
  end if;
  select * into u from public.absen_usulan where id = p_id and status = 'menunggu' for update;
  if not found then raise exception 'Usulan tidak ada / sudah diputuskan'; end if;
  d := public.absen_usulan_bersih(u.data);

  if p_setuju then
    if u.jenis = 'tambah' then
      insert into public.absen_karyawan(nama, jabatan, kategori, gl_user, urutan, tgl_mulai)
      values (trim(d->>'nama'), coalesce(nullif(trim(d->>'jabatan'), ''), 'Crew Reklamasi'), d->>'kategori',
              nullif(d->>'gl_user', '')::uuid, coalesce((d->>'urutan')::int, 100), nullif(d->>'tgl_mulai', '')::date);
      hasil := 'ditambahkan';
    elsif u.jenis = 'ubah' then
      update public.absen_karyawan set
        nama      = coalesce(nullif(trim(d->>'nama'), ''), nama),
        jabatan   = coalesce(nullif(trim(d->>'jabatan'), ''), jabatan),
        kategori  = coalesce(nullif(d->>'kategori', ''), kategori),
        gl_user   = case when d ? 'gl_user' then nullif(d->>'gl_user', '')::uuid else gl_user end,
        urutan    = coalesce((d->>'urutan')::int, urutan),
        tgl_mulai = case when d ? 'tgl_mulai' then nullif(d->>'tgl_mulai', '')::date else tgl_mulai end
      where id = u.karyawan_id;
      hasil := 'diubah';
    else
      hasil := public.absen_karyawan_hapus_inti(u.karyawan_id);
    end if;
  end if;

  update public.absen_usulan
     set status = case when p_setuju then 'disetujui' else 'ditolak' end,
         diputus_oleh = auth.uid(), diputus_at = now(), catatan = nullif(trim(p_catatan), '')
   where id = p_id;
  return hasil;
end $$;

create or replace function public.absen_batal_usulan(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  update public.absen_usulan set status = 'batal', diputus_at = now()
   where id = p_id and status = 'menunggu' and diajukan_oleh = auth.uid();
  if not found then raise exception 'Hanya pengusul yang bisa membatalkan usulan yang masih menunggu'; end if;
end $$;

revoke execute on function public.absen_usul_crew(text, uuid, jsonb, text) from public, anon;
revoke execute on function public.absen_putus_usulan(uuid, boolean, text) from public, anon;
revoke execute on function public.absen_batal_usulan(uuid) from public, anon;
grant execute on function public.absen_usul_crew(text, uuid, jsonb, text) to authenticated;
grant execute on function public.absen_putus_usulan(uuid, boolean, text) to authenticated;
grant execute on function public.absen_batal_usulan(uuid) to authenticated;

-- 5) Jam pulang & catatan pulang cepat
update public.absen_setting set value = value || '{"pulang": "16:00"}'
 where key = 'jam_kerja' and not (value ? 'pulang');
alter table public.absen_log    add column if not exists pulang_cepat_menit int not null default 0;
alter table public.absen_harian add column if not exists pulang_cepat_menit int not null default 0;

create or replace function public.absen_hitung_pulang_cepat(p_waktu timestamptz)
returns int language plpgsql stable set search_path = public as $$
declare
  cfg jsonb; tz text; lokal timestamp; jam timestamp;
begin
  select value into cfg from public.absen_setting where key = 'jam_kerja';
  select value #>> '{}' into tz from public.absen_setting where key = 'zona_waktu';
  if cfg->>'pulang' is null then return 0; end if;
  lokal := p_waktu at time zone coalesce(tz, 'Asia/Jakarta');
  jam := lokal::date + (cfg->>'pulang')::time;
  if lokal >= jam then return 0; end if;
  return ceil(extract(epoch from (jam - lokal)) / 60)::int;
end $$;

create or replace function public.absen_kirim(p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_hasil jsonb;
  v_ver   boolean;
  v_telat int := 0;
  v_cepat int := 0;
  v_log   public.absen_log%rowtype;
begin
  v_hasil := public.absen_kirim_inti(p);
  select * into v_log from public.absen_log where id = (v_hasil->>'id')::uuid;
  if coalesce((v_hasil->>'duplikat')::boolean, false) then
    return v_hasil || jsonb_build_object('telat_menit', coalesce(v_log.telat_menit, 0),
                                         'pulang_cepat_menit', coalesce(v_log.pulang_cepat_menit, 0));
  end if;
  if v_log.jenis = 'masuk' then
    v_telat := public.absen_hitung_telat(v_log.waktu_gps);
    update public.absen_log set telat_menit = v_telat where id = v_log.id;
  else
    v_cepat := public.absen_hitung_pulang_cepat(v_log.waktu_gps);
    update public.absen_log set pulang_cepat_menit = v_cepat where id = v_log.id;
  end if;
  select wajah_terverifikasi into v_ver from public.absen_karyawan where id = v_log.karyawan_id;
  if v_ver is false and public.absen_peran() in ('kiosk','gl','admin') then
    update public.absen_log
       set alasan = array_append(alasan, 'wajah_belum_diverifikasi'), diterima = false
     where id = v_log.id and not ('wajah_belum_diverifikasi' = any(alasan));
    v_hasil := v_hasil || jsonb_build_object(
      'diterima', false,
      'alasan', (v_hasil->'alasan') || '["wajah_belum_diverifikasi"]'::jsonb);
  end if;
  return v_hasil || jsonb_build_object('telat_menit', v_telat, 'pulang_cepat_menit', v_cepat);
end $$;
revoke execute on function public.absen_kirim(jsonb) from public, anon;
grant execute on function public.absen_kirim(jsonb) to authenticated;

-- 6) Kertas slip K3/3 (continuous form 9,5" × 11/3") & gaji tanggal 25
update public.absen_setting set value = '{"lebar_mm": 241, "tinggi_mm": 93, "margin_mm": 4}'
 where key = 'slip_kertas';
update public.absen_periode
   set tgl_gaji = make_date(extract(year from selesai)::int, extract(month from selesai)::int, 25)
 where not ditutup;
