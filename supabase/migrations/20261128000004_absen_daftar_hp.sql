-- =====================================================================
-- Pendaftaran HP oleh karyawan sendiri + verifikasi GL/admin
-- =====================================================================
alter table public.absen_karyawan
  add column if not exists device_terverifikasi boolean not null default false,
  add column if not exists device_didaftar_at timestamptz;

-- Pencocokan wajah otomatis belum aktif di versi pertama aplikasi:
-- min_skor 0 = tidak dicek server; identitas dijaga HP terikat + liveness
-- + GL membandingkan selfie dengan foto pendaftaran.
update public.absen_setting set value = '{"min_skor": 0}'
 where key = 'ambang_wajah' and (value->>'min_skor')::numeric = 0.80;

drop function if exists public.absen_daftar_perangkat(uuid, text, jsonb, text);

-- Karyawan mendaftarkan HP-nya sendiri (status menunggu verifikasi).
-- Admin/GL juga bisa mendaftarkan untuk karyawan (langsung terverifikasi).
create or replace function public.absen_daftar_perangkat(p_device text, p_foto text,
                                                        p_wajah jsonb default null,
                                                        p_karyawan uuid default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_peran text := public.absen_peran();
  v_kid   uuid;
  v_k     public.absen_karyawan%rowtype;
begin
  if v_peran = 'karyawan' then v_kid := public.absen_karyawan_saya();
  elsif v_peran in ('admin','gl') then v_kid := p_karyawan;
  else raise exception 'Akun ini tidak bisa mendaftarkan HP';
  end if;
  if p_device is null or length(p_device) < 6 then raise exception 'ID HP tidak valid'; end if;

  select * into v_k from public.absen_karyawan where id = v_kid and aktif for update;
  if not found then raise exception 'Karyawan tidak ditemukan / tidak aktif'; end if;
  if v_k.device_id is not null and v_k.device_id <> p_device then
    raise exception 'Akun ini sudah terikat ke HP lain. Minta admin "Lepas HP" dulu.';
  end if;
  if exists (select 1 from public.absen_karyawan
              where device_id = p_device and id <> v_kid and aktif) then
    raise exception 'HP ini sudah dipakai karyawan lain.';
  end if;

  update public.absen_karyawan
     set device_id = p_device,
         wajah_foto_path = coalesce(p_foto, wajah_foto_path),
         wajah_template = coalesce(p_wajah, wajah_template),
         device_terverifikasi = (v_peran in ('admin','gl')),
         device_didaftar_at = now()
   where id = v_kid;

  return jsonb_build_object('karyawan_id', v_kid, 'terverifikasi', v_peran in ('admin','gl'));
end $$;

-- GL/admin menyetujui atau menolak pendaftaran HP
create or replace function public.absen_verifikasi_perangkat(p_karyawan uuid, p_setuju boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if public.absen_peran() not in ('admin','gl') then raise exception 'Hanya GL/admin'; end if;
  if p_setuju then
    update public.absen_karyawan set device_terverifikasi = true
     where id = p_karyawan and device_id is not null;
  else
    update public.absen_karyawan
       set device_id = null, device_terverifikasi = false, wajah_template = null
     where id = p_karyawan;
  end if;
end $$;

-- Waktu server (dipakai aplikasi untuk mendeteksi jam HP yang diubah)
create or replace function public.absen_waktu_server()
returns timestamptz language sql stable as $$ select now() $$;

-- ---------------------------------------------------------------------
-- absen_kirim versi 2: cek HP terverifikasi; skor wajah opsional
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
  v_mock      boolean := coalesce((p->>'mock')::boolean, true);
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

  select id into v_sudah from public.absen_log where client_id = p->>'client_id';
  if v_sudah is not null then
    return (select jsonb_build_object('id', id, 'diterima', diterima, 'alasan', alasan,
                                      'tanggal', tanggal, 'duplikat', true)
            from public.absen_log where id = v_sudah);
  end if;

  if v_peran = 'karyawan' then v_kid := public.absen_karyawan_saya(); end if;
  select * into v_kary from public.absen_karyawan where id = v_kid and aktif;
  if not found then raise exception 'Karyawan tidak ditemukan / tidak aktif'; end if;

  select (value->>'min_skor')::numeric into v_min_skor from public.absen_setting where key = 'ambang_wajah';
  select (value->>'akurasi_max_m')::numeric, (value->>'telat_kirim_jam')::numeric
    into v_akur_max, v_telat_jam from public.absen_setting where key = 'ambang_gps';
  select value #>> '{}' into v_tz from public.absen_setting where key = 'zona_waktu';
  v_tz := coalesce(v_tz, 'Asia/Jakarta');

  if v_peran = 'karyawan' then
    if v_kary.device_id is null then
      v_alasan := array_append(v_alasan, 'hp_belum_didaftarkan');
    elsif v_kary.device_id is distinct from v_device then
      v_alasan := array_append(v_alasan, 'hp_bukan_milik_karyawan');
    elsif not v_kary.device_terverifikasi then
      v_alasan := array_append(v_alasan, 'hp_belum_diverifikasi');
    end if;
  else
    if not exists (select 1 from public.absen_perangkat where device_id = v_device and aktif) then
      v_alasan := array_append(v_alasan, 'kiosk_tidak_terdaftar');
    end if;
  end if;

  if v_mock then v_alasan := array_append(v_alasan, 'fake_gps'); end if;
  if v_akurasi is null or v_akurasi > coalesce(v_akur_max, 50) then
    v_alasan := array_append(v_alasan, 'akurasi_gps_buruk');
  end if;

  select id into v_area from public.absen_area a
   where a.aktif and public.absen_titik_dalam_area(a.geojson, a.buffer_m, v_lon, v_lat)
   limit 1;
  if v_area is null then v_alasan := array_append(v_alasan, 'di_luar_area_kerja'); end if;

  if not v_live then v_alasan := array_append(v_alasan, 'liveness_gagal'); end if;
  if coalesce(v_min_skor, 0) > 0 and (v_skor is null or v_skor < v_min_skor) then
    v_alasan := array_append(v_alasan, 'wajah_tidak_cocok');
  end if;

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

revoke execute on function public.absen_daftar_perangkat(text, text, jsonb, uuid) from public, anon;
revoke execute on function public.absen_verifikasi_perangkat(uuid, boolean) from public, anon;
grant execute on function public.absen_daftar_perangkat(text, text, jsonb, uuid) to authenticated;
grant execute on function public.absen_verifikasi_perangkat(uuid, boolean) to authenticated;
grant execute on function public.absen_waktu_server() to authenticated;
