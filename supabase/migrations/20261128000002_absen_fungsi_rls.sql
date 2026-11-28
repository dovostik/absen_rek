-- =====================================================================
-- ABSEN REKLAMASI — fungsi, validasi absen, dan Row Level Security
-- =====================================================================

-- Peran user yang sedang login
create or replace function public.absen_peran()
returns text language sql stable security definer set search_path = public as $$
  select peran from public.absen_pengguna where user_id = auth.uid()
$$;

create or replace function public.absen_karyawan_saya()
returns uuid language sql stable security definer set search_path = public as $$
  select karyawan_id from public.absen_pengguna where user_id = auth.uid()
$$;

-- ---------------------------------------------------------------------
-- Titik di dalam polygon (ray casting) untuk GeoJSON Polygon/MultiPolygon.
-- Tidak butuh PostGIS. Ring pertama = batas luar, ring berikutnya = lubang.
-- ---------------------------------------------------------------------
create or replace function public.absen_titik_dalam_ring(ring jsonb, x double precision, y double precision)
returns boolean language plpgsql immutable as $$
declare
  n int := jsonb_array_length(ring);
  i int; j int;
  xi double precision; yi double precision; xj double precision; yj double precision;
  dalam boolean := false;
begin
  j := n - 1;
  for i in 0 .. n - 1 loop
    xi := (ring->i->>0)::double precision; yi := (ring->i->>1)::double precision;
    xj := (ring->j->>0)::double precision; yj := (ring->j->>1)::double precision;
    if ((yi > y) <> (yj > y)) and (x < (xj - xi) * (y - yi) / (yj - yi) + xi) then
      dalam := not dalam;
    end if;
    j := i;
  end loop;
  return dalam;
end $$;

-- Jarak (meter) titik ke tepi ring terdekat — untuk toleransi buffer
create or replace function public.absen_jarak_ke_ring_m(ring jsonb, x double precision, y double precision)
returns double precision language plpgsql immutable as $$
declare
  n int := jsonb_array_length(ring);
  i int;
  kx double precision := 111320 * cos(radians(y));  -- meter per derajat bujur
  ky double precision := 110540;                     -- meter per derajat lintang
  ax double precision; ay double precision; bx double precision; by_ double precision;
  dx double precision; dy double precision; t double precision;
  px double precision; py double precision; d double precision;
  terdekat double precision := 1e12;
begin
  for i in 0 .. n - 2 loop
    ax := ((ring->i->>0)::double precision - x) * kx;  ay := ((ring->i->>1)::double precision - y) * ky;
    bx := ((ring->(i+1)->>0)::double precision - x) * kx; by_ := ((ring->(i+1)->>1)::double precision - y) * ky;
    dx := bx - ax; dy := by_ - ay;
    if dx = 0 and dy = 0 then t := 0;
    else t := greatest(0, least(1, -(ax*dx + ay*dy) / (dx*dx + dy*dy)));
    end if;
    px := ax + t*dx; py := ay + t*dy;
    d := sqrt(px*px + py*py);
    if d < terdekat then terdekat := d; end if;
  end loop;
  return terdekat;
end $$;

create or replace function public.absen_titik_dalam_area(geo jsonb, buffer_m numeric, x double precision, y double precision)
returns boolean language plpgsql immutable as $$
declare
  polys jsonb; poly jsonb; k int; dalam boolean;
begin
  if geo->>'type' = 'Feature' then geo := geo->'geometry'; end if;
  if geo->>'type' = 'FeatureCollection' then
    for k in 0 .. jsonb_array_length(geo->'features') - 1 loop
      if public.absen_titik_dalam_area(geo->'features'->k, buffer_m, x, y) then return true; end if;
    end loop;
    return false;
  end if;
  if geo->>'type' = 'Polygon' then polys := jsonb_build_array(geo->'coordinates');
  elsif geo->>'type' = 'MultiPolygon' then polys := geo->'coordinates';
  else return false; end if;

  for poly in select * from jsonb_array_elements(polys) loop
    dalam := public.absen_titik_dalam_ring(poly->0, x, y);
    if dalam then
      for k in 1 .. jsonb_array_length(poly) - 1 loop
        if public.absen_titik_dalam_ring(poly->k, x, y) then dalam := false; end if;
      end loop;
    end if;
    if dalam then return true; end if;
    -- toleransi: sedikit di luar tepi masih dianggap di area
    if coalesce(buffer_m, 0) > 0 and public.absen_jarak_ke_ring_m(poly->0, x, y) <= buffer_m then
      return true;
    end if;
  end loop;
  return false;
end $$;

-- ---------------------------------------------------------------------
-- RPC utama: kirim absen dari HP karyawan / HP kiosk.
-- Semua pengecekan dilakukan di server; percobaan yang ditolak tetap
-- dicatat supaya GL bisa melihat siapa yang mencoba mengakali.
-- ---------------------------------------------------------------------
create or replace function public.absen_kirim(p jsonb)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_peran     text := public.absen_peran();
  v_kary      public.absen_karyawan%rowtype;
  v_kid       uuid := (p->>'karyawan_id')::uuid;
  v_device    text := p->>'device_id';
  v_lat       double precision := (p->>'lat')::double precision;
  v_lon       double precision := (p->>'lon')::double precision;
  v_akurasi   numeric := (p->>'akurasi_m')::numeric;
  v_wgps      timestamptz := (p->>'waktu_gps')::timestamptz;
  v_jenis     text := p->>'jenis';
  v_mock      boolean := coalesce((p->>'mock')::boolean, true);   -- tidak dikirim = dianggap mock
  v_live      boolean := coalesce((p->>'liveness_ok')::boolean, false);
  v_skor      numeric := (p->>'skor_wajah')::numeric;
  v_via       text := case when v_peran = 'kiosk' then 'kiosk' else 'hp' end;
  v_area      uuid;
  v_alasan    text[] := '{}';
  v_min_skor  numeric;
  v_akur_max  numeric;
  v_telat_jam numeric;
  v_tz        text;
  v_tgl       date;
  v_offline   boolean;
  v_id        uuid;
  v_sudah     uuid;
begin
  if v_peran is null or v_peran not in ('karyawan','kiosk') then
    raise exception 'Akun ini tidak boleh mengirim absen';
  end if;
  if v_jenis not in ('masuk','pulang') then raise exception 'Jenis absen tidak valid'; end if;
  if v_lat is null or v_lon is null or v_wgps is null then raise exception 'Data GPS tidak lengkap'; end if;

  -- Kirim ulang dari antrean offline: kembalikan hasil sebelumnya
  select id into v_sudah from public.absen_log where client_id = p->>'client_id';
  if v_sudah is not null then
    return (select jsonb_build_object('id', id, 'diterima', diterima, 'alasan', alasan, 'duplikat', true)
            from public.absen_log where id = v_sudah);
  end if;

  if v_peran = 'karyawan' then
    v_kid := public.absen_karyawan_saya();     -- karyawan hanya bisa absen untuk dirinya
  end if;
  select * into v_kary from public.absen_karyawan where id = v_kid and aktif;
  if not found then raise exception 'Karyawan tidak ditemukan / tidak aktif'; end if;

  select (value->>'min_skor')::numeric into v_min_skor from public.absen_setting where key = 'ambang_wajah';
  select (value->>'akurasi_max_m')::numeric, (value->>'telat_kirim_jam')::numeric
    into v_akur_max, v_telat_jam from public.absen_setting where key = 'ambang_gps';
  select value #>> '{}' into v_tz from public.absen_setting where key = 'zona_waktu';
  v_tz := coalesce(v_tz, 'Asia/Jakarta');

  -- 1) HP: karyawan hanya dari HP yang terikat; kiosk hanya dari HP kiosk terdaftar
  if v_peran = 'karyawan' then
    if v_kary.device_id is null then
      v_alasan := array_append(v_alasan, 'hp_belum_didaftarkan');
    elsif v_kary.device_id is distinct from v_device then
      v_alasan := array_append(v_alasan, 'hp_bukan_milik_karyawan');
    end if;
  else
    if not exists (select 1 from public.absen_perangkat where device_id = v_device and aktif) then
      v_alasan := array_append(v_alasan, 'kiosk_tidak_terdaftar');
    end if;
  end if;

  -- 2) Fake GPS
  if v_mock then v_alasan := array_append(v_alasan, 'fake_gps'); end if;

  -- 3) Akurasi GPS
  if v_akurasi is null or v_akurasi > coalesce(v_akur_max, 50) then
    v_alasan := array_append(v_alasan, 'akurasi_gps_buruk');
  end if;

  -- 4) Di dalam area kerja
  select id into v_area from public.absen_area a
   where a.aktif and public.absen_titik_dalam_area(a.geojson, a.buffer_m, v_lon, v_lat)
   limit 1;
  if v_area is null then v_alasan := array_append(v_alasan, 'di_luar_area_kerja'); end if;

  -- 5) Wajah asli (liveness) & cocok dengan wajah terdaftar
  if not v_live then v_alasan := array_append(v_alasan, 'liveness_gagal'); end if;
  if v_skor is null or v_skor < coalesce(v_min_skor, 0.8) then
    v_alasan := array_append(v_alasan, 'wajah_tidak_cocok');
  end if;

  -- 6) Waktu GPS tidak boleh di masa depan
  if v_wgps > now() + interval '10 minutes' then v_alasan := array_append(v_alasan, 'waktu_tidak_wajar'); end if;

  v_tgl := (v_wgps at time zone v_tz)::date;
  v_offline := (now() - v_wgps) > make_interval(hours => coalesce(v_telat_jam, 2)::int);

  insert into public.absen_log(client_id, karyawan_id, jenis, tanggal, waktu_gps, waktu_hp,
      lat, lon, akurasi_m, mock, dalam_area, area_id, foto_path, liveness_ok, skor_wajah,
      device_id, via, offline, diterima, alasan)
  values (p->>'client_id', v_kid, v_jenis, v_tgl, v_wgps, (p->>'waktu_hp')::timestamptz,
      v_lat, v_lon, v_akurasi, v_mock, v_area is not null, v_area, p->>'foto_path', v_live, v_skor,
      v_device, v_via, v_offline, cardinality(v_alasan) = 0, v_alasan)
  returning id into v_id;

  return jsonb_build_object('id', v_id, 'diterima', cardinality(v_alasan) = 0,
                            'alasan', v_alasan, 'tanggal', v_tgl, 'offline', v_offline);
end $$;

-- ---------------------------------------------------------------------
-- Pendaftaran HP + wajah karyawan (dilakukan admin/GL bersama karyawan).
-- Mengganti HP = admin mengosongkan device_id lalu daftar ulang.
-- ---------------------------------------------------------------------
create or replace function public.absen_daftar_perangkat(p_karyawan uuid, p_device text,
                                                        p_wajah jsonb, p_foto text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if public.absen_peran() not in ('admin','gl') then
    raise exception 'Hanya admin/GL yang boleh mendaftarkan HP karyawan';
  end if;
  update public.absen_karyawan
     set device_id = p_device, wajah_template = p_wajah, wajah_foto_path = p_foto
   where id = p_karyawan and (device_id is null or device_id = p_device);
  if not found then
    raise exception 'Karyawan sudah terikat ke HP lain. Kosongkan dulu HP lamanya.';
  end if;
end $$;

-- ---------------------------------------------------------------------
-- Usulan harian untuk GL: gabungan absen masuk & pulang yang diterima
-- ---------------------------------------------------------------------
create or replace view public.absen_usulan_harian with (security_invoker = true) as
select k.id as karyawan_id, k.nama, k.kategori, l.tanggal,
       min(l.waktu_gps) filter (where l.jenis = 'masuk'  and l.diterima) as masuk,
       max(l.waktu_gps) filter (where l.jenis = 'pulang' and l.diterima) as pulang,
       count(*) filter (where not l.diterima) as ditolak,
       bool_or(l.offline) as ada_offline,
       h.status, h.hk, h.catatan
  from public.absen_log l
  join public.absen_karyawan k on k.id = l.karyawan_id
  left join public.absen_harian h on h.karyawan_id = l.karyawan_id and h.tanggal = l.tanggal
 group by k.id, k.nama, k.kategori, l.tanggal, h.status, h.hk, h.catatan;

-- =====================================================================
-- Row Level Security
-- =====================================================================
alter table public.absen_kategori  enable row level security;
alter table public.absen_karyawan  enable row level security;
alter table public.absen_pengguna  enable row level security;
alter table public.absen_perangkat enable row level security;
alter table public.absen_area      enable row level security;
alter table public.absen_log       enable row level security;
alter table public.absen_harian    enable row level security;
alter table public.absen_periode   enable row level security;
alter table public.absen_ttd       enable row level security;
alter table public.absen_setting   enable row level security;

-- Data referensi: semua user absen boleh baca, hanya admin yang ubah
do $$
declare t text;
begin
  foreach t in array array['absen_kategori','absen_area','absen_periode','absen_ttd','absen_setting','absen_perangkat'] loop
    execute format('drop policy if exists baca on public.%I', t);
    execute format('create policy baca on public.%I for select to authenticated using (public.absen_peran() is not null)', t);
    execute format('drop policy if exists ubah_admin on public.%I', t);
    execute format('create policy ubah_admin on public.%I for all to authenticated using (public.absen_peran() = ''admin'') with check (public.absen_peran() = ''admin'')', t);
  end loop;
end $$;

-- Karyawan: admin/GL/kiosk baca semua; karyawan hanya dirinya; admin yang ubah
drop policy if exists baca on public.absen_karyawan;
create policy baca on public.absen_karyawan for select to authenticated
  using (public.absen_peran() in ('admin','gl','kiosk') or id = public.absen_karyawan_saya());
drop policy if exists ubah_admin on public.absen_karyawan;
create policy ubah_admin on public.absen_karyawan for all to authenticated
  using (public.absen_peran() = 'admin') with check (public.absen_peran() = 'admin');

-- Pengguna: lihat diri sendiri; admin kelola
drop policy if exists baca on public.absen_pengguna;
create policy baca on public.absen_pengguna for select to authenticated
  using (user_id = auth.uid() or public.absen_peran() = 'admin');
drop policy if exists ubah_admin on public.absen_pengguna;
create policy ubah_admin on public.absen_pengguna for all to authenticated
  using (public.absen_peran() = 'admin') with check (public.absen_peran() = 'admin');

-- Log: hanya lewat RPC absen_kirim (tidak ada insert langsung). Baca: admin/GL, karyawan miliknya
drop policy if exists baca on public.absen_log;
create policy baca on public.absen_log for select to authenticated
  using (public.absen_peran() in ('admin','gl') or karyawan_id = public.absen_karyawan_saya());

-- Harian: keputusan GL. Admin & karyawan hanya membaca.
drop policy if exists baca on public.absen_harian;
create policy baca on public.absen_harian for select to authenticated
  using (public.absen_peran() in ('admin','gl') or karyawan_id = public.absen_karyawan_saya());
drop policy if exists putus_gl on public.absen_harian;
create policy putus_gl on public.absen_harian for all to authenticated
  using (
    public.absen_peran() = 'gl'
    and exists (select 1 from public.absen_karyawan k
                 where k.id = karyawan_id and (k.gl_user is null or k.gl_user = auth.uid()))
    and not exists (select 1 from public.absen_periode p
                     where p.ditutup and tanggal between p.mulai and p.selesai))
  with check (
    public.absen_peran() = 'gl'
    and disetujui_oleh = auth.uid()
    and exists (select 1 from public.absen_karyawan k
                 where k.id = karyawan_id and (k.gl_user is null or k.gl_user = auth.uid()))
    and not exists (select 1 from public.absen_periode p
                     where p.ditutup and tanggal between p.mulai and p.selesai));

-- Hak akses
revoke all on
  public.absen_kategori, public.absen_karyawan, public.absen_pengguna, public.absen_perangkat,
  public.absen_area, public.absen_log, public.absen_harian, public.absen_periode, public.absen_ttd,
  public.absen_setting, public.absen_usulan_harian
  from anon;
grant select, insert, update, delete on
  public.absen_kategori, public.absen_karyawan, public.absen_pengguna, public.absen_perangkat,
  public.absen_area, public.absen_harian, public.absen_periode, public.absen_ttd, public.absen_setting
  to authenticated;
grant select on public.absen_log, public.absen_usulan_harian to authenticated;
revoke execute on function public.absen_kirim(jsonb) from public, anon;
revoke execute on function public.absen_daftar_perangkat(uuid, text, jsonb, text) from public, anon;
grant execute on function public.absen_kirim(jsonb) to authenticated;
grant execute on function public.absen_daftar_perangkat(uuid, text, jsonb, text) to authenticated;

-- ---------------------------------------------------------------------
-- Storage: foto selfie absen (privat)
-- Path: <karyawan_id>/<tanggal>/<client_id>.jpg
-- ---------------------------------------------------------------------
insert into storage.buckets (id, name, public)
values ('absen-foto', 'absen-foto', false)
on conflict (id) do nothing;

drop policy if exists absen_foto_upload on storage.objects;
create policy absen_foto_upload on storage.objects for insert to authenticated
  with check (bucket_id = 'absen-foto' and (
    public.absen_peran() in ('kiosk','admin','gl')
    or (storage.foldername(name))[1] = public.absen_karyawan_saya()::text));

drop policy if exists absen_foto_baca on storage.objects;
create policy absen_foto_baca on storage.objects for select to authenticated
  using (bucket_id = 'absen-foto' and (
    public.absen_peran() in ('admin','gl')
    or (storage.foldername(name))[1] = public.absen_karyawan_saya()::text));
