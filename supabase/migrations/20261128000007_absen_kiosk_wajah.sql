-- =====================================================================
-- Kiosk nursery + pengenalan wajah otomatis
-- - Absen dilakukan di satu HP kiosk (aset nursery) yang login dengan
--   akun GL/admin web GIS dan terdaftar di absen_perangkat.
-- - Area absen = polygon nursery (tabel nursery_fitur web GIS).
-- - Kemiripan wajah dihitung ulang di server dari embedding yang dikirim
--   HP terhadap template wajah hasil registrasi (tidak percaya skor dari HP).
-- =====================================================================

-- Area nursery dari web GIS; blok reklamasi dimatikan (absen hanya di nursery)
insert into public.absen_setting(key, value) values
  ('area_nursery_webgis', '{"aktif": true, "layer": ["fasilitas","cluster"], "buffer_m": 50}')
on conflict (key) do nothing;
update public.absen_setting set value = jsonb_set(value, '{aktif}', 'false')
 where key = 'area_blok_webgis';

-- Ambang kemiripan wajah (cosine similarity FaceNet ter-normalisasi).
-- Dikalibrasi saat uji coba; selisih dengan orang kedua juga dicek di HP.
update public.absen_setting set value = '{"min_skor": 0.55, "selisih_min": 0.08}'
 where key = 'ambang_wajah';

create or replace function public.absen_cari_area(x double precision, y double precision,
                                                 out area_id uuid, out area_blok text)
language plpgsql stable security definer set search_path = public as $$
declare
  cfg jsonb;
begin
  select a.id into area_id from public.absen_area a
   where a.aktif and public.absen_titik_dalam_area(a.geojson, a.buffer_m, x, y)
   limit 1;
  if area_id is not null then return; end if;

  select value into cfg from public.absen_setting where key = 'area_nursery_webgis';
  if coalesce((cfg->>'aktif')::boolean, false) and to_regclass('public.nursery_fitur') is not null then
    execute $q$
      select 'Nursery' || coalesce(' — ' || nullif(f.props->>'NAMA', ''), '')
        from public.nursery_fitur f
       where f.geom is not null
         and f.layer in (select jsonb_array_elements_text($1->'layer'))
         and public.absen_titik_dalam_area(f.geom, ($1->>'buffer_m')::numeric, $2, $3)
       limit 1 $q$
      into area_blok using cfg, x, y;
    if area_blok is not null then return; end if;
  end if;

  select value into cfg from public.absen_setting where key = 'area_blok_webgis';
  if coalesce((cfg->>'aktif')::boolean, false) and to_regclass('public.blok') is not null then
    execute $q$
      select coalesce(nullif(b.nama, ''), b.id::text)
        from public.blok b
       where b.geom is not null
         and b.layer in (select jsonb_array_elements_text($1->'layer'))
         and public.absen_titik_dalam_area(b.geom, ($1->>'buffer_m')::numeric, $2, $3)
       limit 1 $q$
      into area_blok using cfg, x, y;
  end if;
end $$;

-- Cosine similarity terbaik antara embedding dan template wajah karyawan
-- template: {"model": "...", "vektor": [[...128...], [...], ...]}
create or replace function public.absen_skor_wajah(p_template jsonb, p_emb jsonb)
returns numeric language plpgsql immutable set search_path = public as $$
declare
  v jsonb; i int; n int; dot double precision; na double precision; nb double precision;
  a double precision; b double precision; terbaik double precision := null;
begin
  if p_template is null or p_emb is null or jsonb_typeof(p_template->'vektor') <> 'array' then
    return null;
  end if;
  n := jsonb_array_length(p_emb);
  for v in select * from jsonb_array_elements(p_template->'vektor') loop
    if jsonb_array_length(v) <> n then continue; end if;
    dot := 0; na := 0; nb := 0;
    for i in 0 .. n - 1 loop
      a := (v->>i)::double precision; b := (p_emb->>i)::double precision;
      dot := dot + a*b; na := na + a*a; nb := nb + b*b;
    end loop;
    if na > 0 and nb > 0 then
      terbaik := greatest(coalesce(terbaik, -1), dot / sqrt(na*nb));
    end if;
  end loop;
  return round(terbaik::numeric, 4);
end $$;

-- Registrasi nama + wajah karyawan dari HP kiosk (GL/admin)
create or replace function public.absen_daftar_wajah(p_karyawan uuid, p_template jsonb, p_foto text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if public.absen_peran() not in ('admin','gl') then
    raise exception 'Hanya GL/admin yang boleh meregistrasi wajah';
  end if;
  if jsonb_typeof(p_template->'vektor') <> 'array' or jsonb_array_length(p_template->'vektor') < 1 then
    raise exception 'Template wajah kosong';
  end if;
  update public.absen_karyawan
     set wajah_template = p_template,
         wajah_foto_path = coalesce(p_foto, wajah_foto_path),
         device_didaftar_at = now()
   where id = p_karyawan and aktif;
  if not found then raise exception 'Karyawan tidak ditemukan / tidak aktif'; end if;
end $$;

-- ---------------------------------------------------------------------
-- absen_kirim versi 4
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
  v_skor      numeric;
  v_kiosk     boolean;
  v_area      uuid;
  v_blok      text;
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
  if v_peran is null then raise exception 'Akun ini belum punya peran di aplikasi absen'; end if;
  v_kiosk := v_peran in ('kiosk','gl','admin');
  if not v_kiosk and v_peran <> 'karyawan' then raise exception 'Akun ini tidak boleh mengirim absen'; end if;
  if v_jenis not in ('masuk','pulang') then raise exception 'Jenis absen tidak valid'; end if;
  if v_lat is null or v_lon is null or v_wgps is null then raise exception 'Data GPS tidak lengkap'; end if;

  select id into v_sudah from public.absen_log where client_id = p->>'client_id';
  if v_sudah is not null then
    return (select jsonb_build_object('id', id, 'diterima', diterima, 'alasan', alasan,
                                      'tanggal', tanggal, 'area', area_blok, 'skor', skor_wajah,
                                      'duplikat', true)
            from public.absen_log where id = v_sudah);
  end if;

  if not v_kiosk then v_kid := public.absen_karyawan_saya(); end if;
  select * into v_kary from public.absen_karyawan where id = v_kid and aktif;
  if not found then raise exception 'Karyawan tidak ditemukan / tidak aktif'; end if;

  select (value->>'min_skor')::numeric into v_min_skor from public.absen_setting where key = 'ambang_wajah';
  select (value->>'akurasi_max_m')::numeric, (value->>'telat_kirim_jam')::numeric
    into v_akur_max, v_telat_jam from public.absen_setting where key = 'ambang_gps';
  select value #>> '{}' into v_tz from public.absen_setting where key = 'zona_waktu';
  v_tz := coalesce(v_tz, 'Asia/Jakarta');

  if v_kiosk then
    if not exists (select 1 from public.absen_perangkat where device_id = v_device and aktif) then
      v_alasan := array_append(v_alasan, 'kiosk_tidak_terdaftar');
    end if;
  else
    if v_kary.device_id is null then
      v_alasan := array_append(v_alasan, 'hp_belum_didaftarkan');
    elsif v_kary.device_id is distinct from v_device then
      v_alasan := array_append(v_alasan, 'hp_bukan_milik_karyawan');
    elsif not v_kary.device_terverifikasi then
      v_alasan := array_append(v_alasan, 'hp_belum_diverifikasi');
    end if;
  end if;

  if v_mock then v_alasan := array_append(v_alasan, 'fake_gps'); end if;
  if v_akurasi is null or v_akurasi > coalesce(v_akur_max, 50) then
    v_alasan := array_append(v_alasan, 'akurasi_gps_buruk');
  end if;

  select c.area_id, c.area_blok into v_area, v_blok from public.absen_cari_area(v_lon, v_lat) c;
  if v_area is null and v_blok is null then
    v_alasan := array_append(v_alasan, 'di_luar_area_kerja');
  end if;

  if not v_live then v_alasan := array_append(v_alasan, 'liveness_gagal'); end if;

  -- Skor wajah dihitung server dari embedding; tidak memakai angka dari HP
  v_skor := public.absen_skor_wajah(v_kary.wajah_template, p->'embedding');
  if v_kiosk and v_kary.wajah_template is null then
    v_alasan := array_append(v_alasan, 'wajah_belum_diregistrasi');
  elsif coalesce(v_min_skor, 0) > 0 and (v_skor is null or v_skor < v_min_skor) then
    v_alasan := array_append(v_alasan, 'wajah_tidak_cocok');
  end if;

  if v_wgps > now() + interval '10 minutes' then v_alasan := array_append(v_alasan, 'waktu_tidak_wajar'); end if;

  v_tgl := (v_wgps at time zone v_tz)::date;
  v_offline := (now() - v_wgps) > make_interval(hours => coalesce(v_telat_jam, 2)::int);

  insert into public.absen_log(client_id, karyawan_id, jenis, tanggal, waktu_gps, waktu_hp,
      lat, lon, akurasi_m, mock, dalam_area, area_id, area_blok, foto_path, liveness_ok, skor_wajah,
      device_id, via, offline, diterima, alasan)
  values (p->>'client_id', v_kid, v_jenis, v_tgl, v_wgps, (p->>'waktu_hp')::timestamptz,
      v_lat, v_lon, v_akurasi, v_mock, (v_area is not null or v_blok is not null), v_area, v_blok,
      p->>'foto_path', v_live, v_skor, v_device, case when v_kiosk then 'kiosk' else 'hp' end,
      v_offline, cardinality(v_alasan) = 0, v_alasan)
  returning id into v_id;

  return jsonb_build_object('id', v_id, 'diterima', cardinality(v_alasan) = 0,
                            'alasan', v_alasan, 'tanggal', v_tgl, 'offline', v_offline,
                            'skor', v_skor,
                            'area', coalesce(v_blok, (select nama from public.absen_area where id = v_area)));
end $$;

-- GL/admin boleh mendaftarkan HP kiosk (bukan hanya admin)
drop policy if exists kiosk_gl on public.absen_perangkat;
create policy kiosk_gl on public.absen_perangkat for insert to authenticated
  with check (public.absen_peran() in ('admin','gl'));

revoke execute on function public.absen_daftar_wajah(uuid, jsonb, text) from public, anon;
grant execute on function public.absen_daftar_wajah(uuid, jsonb, text) to authenticated;
revoke execute on function public.absen_skor_wajah(jsonb, jsonb) from public, anon;
