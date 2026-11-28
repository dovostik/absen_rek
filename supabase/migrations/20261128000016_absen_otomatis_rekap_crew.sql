-- 1) Tidak ada setengah hari: hadir selalu 1 HK
-- 2) Toleransi 5 menit untuk telat masuk & pulang cepat
-- 3) Absen IN & OUT tepat waktu (dalam toleransi) → otomatis HADIR tanpa GL
--    Selain itu GL yang memutuskan; telat/cepat tetap tercatat
-- 4) Kiosk: crew melihat rekap periode berjalan miliknya (scan wajah dulu)

update public.absen_setting
   set value = jsonb_set(value, '{toleransi_menit}', '5')
 where key = 'jam_kerja';

alter table public.absen_harian add column if not exists otomatis boolean not null default false;

-- Pulang cepat juga memakai toleransi (pulang ≥ 15:55 dianggap tepat waktu bila toleransi 5)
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
  if lokal >= jam - make_interval(mins => coalesce((cfg->>'toleransi_menit')::int, 0)) then return 0; end if;
  return ceil(extract(epoch from (jam - lokal)) / 60)::int;
end $$;

-- Hadir otomatis bila hari itu ada IN & OUT diterima, tidak telat, tidak pulang cepat,
-- dan belum ada keputusan GL. Dipanggil setiap ada absen baru.
create or replace function public.absen_cek_otomatis(p_karyawan uuid, p_tanggal date)
returns boolean language plpgsql security definer set search_path = public as $$
declare
  v_in  public.absen_log%rowtype;
  v_out public.absen_log%rowtype;
begin
  if exists (select 1 from public.absen_harian where karyawan_id = p_karyawan and tanggal = p_tanggal) then
    return false;
  end if;
  select * into v_in from public.absen_log
   where karyawan_id = p_karyawan and tanggal = p_tanggal and jenis = 'masuk' and diterima
   order by waktu_gps limit 1;
  select * into v_out from public.absen_log
   where karyawan_id = p_karyawan and tanggal = p_tanggal and jenis = 'pulang' and diterima
   order by waktu_gps desc limit 1;
  if v_in.id is null or v_out.id is null then return false; end if;
  if coalesce(v_in.telat_menit, 0) > 0 or coalesce(v_out.pulang_cepat_menit, 0) > 0 then return false; end if;
  if exists (select 1 from public.absen_periode p
               join public.absen_karyawan k on k.id = p_karyawan
               join public.absen_kategori c on c.kode = k.kategori
              where p.ditutup and p_tanggal between p.mulai and p.selesai
                and (p.kategori = k.kategori or (p.kategori is null and not c.periode_sendiri))) then
    return false;
  end if;
  insert into public.absen_harian (karyawan_id, tanggal, status, hk, catatan, disetujui_oleh,
                                   telat_menit, pulang_cepat_menit, otomatis)
  values (p_karyawan, p_tanggal, 'hadir', 1, 'Otomatis: IN & OUT tepat waktu', null, 0, 0, true)
  on conflict (karyawan_id, tanggal) do nothing;
  return true;
end $$;
revoke execute on function public.absen_cek_otomatis(uuid, date) from public, anon, authenticated;

create or replace function public.absen_kirim(p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_hasil jsonb;
  v_ver   boolean;
  v_telat int := 0;
  v_cepat int := 0;
  v_oto   boolean := false;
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
  if coalesce((v_hasil->>'diterima')::boolean, false) then
    v_oto := public.absen_cek_otomatis(v_log.karyawan_id, v_log.tanggal);
  end if;
  return v_hasil || jsonb_build_object('telat_menit', v_telat, 'pulang_cepat_menit', v_cepat,
                                       'hadir_otomatis', v_oto);
end $$;
revoke execute on function public.absen_kirim(jsonb) from public, anon;
grant execute on function public.absen_kirim(jsonb) to authenticated;

-- Periode berjalan untuk satu crew (periode kategori sendiri / umum; bila belum dibuat admin,
-- dihitung dari hari_mulai & hari_selesai kategori)
create or replace function public.absen_periode_crew(p_karyawan uuid, p_tanggal date)
returns table(mulai date, selesai date) language plpgsql stable security definer set search_path = public as $$
declare
  c public.absen_kategori%rowtype;
  awal date;
begin
  select kt.* into c from public.absen_karyawan k join public.absen_kategori kt on kt.kode = k.kategori
   where k.id = p_karyawan;
  return query
    select p.mulai, p.selesai from public.absen_periode p
     where p_tanggal between p.mulai and p.selesai
       and (case when c.periode_sendiri then p.kategori = c.kode else p.kategori is null or p.kategori = c.kode end)
     order by p.mulai desc limit 1;
  if found then return; end if;
  awal := case when extract(day from p_tanggal) >= coalesce(c.hari_mulai, 26)
               then make_date(extract(year from p_tanggal)::int, extract(month from p_tanggal)::int, coalesce(c.hari_mulai, 26))
               else (make_date(extract(year from p_tanggal)::int, extract(month from p_tanggal)::int, coalesce(c.hari_mulai, 26))
                     - interval '1 month')::date end;
  return query select awal, (awal + interval '1 month' - interval '1 day')::date;
end $$;
revoke execute on function public.absen_periode_crew(uuid, date) from public, anon, authenticated;

-- Rekap periode berjalan untuk crew, dibuka dari kiosk setelah scan wajah
create or replace function public.absen_kiosk_rekap(p_device text, p_rahasia text, p_karyawan uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  tz    text;
  hari  date;
  v_mulai date;
  v_selesai date;
  baris jsonb;
begin
  if not public.absen_kiosk_masuk(p_device, p_rahasia) then
    raise exception 'KIOSK_BELUM_DISETUJUI';
  end if;
  select value #>> '{}' into tz from public.absen_setting where key = 'zona_waktu';
  tz := coalesce(tz, 'Asia/Jakarta');
  hari := (now() at time zone tz)::date;
  select pc.mulai, pc.selesai into v_mulai, v_selesai from public.absen_periode_crew(p_karyawan, hari) pc;

  select coalesce(jsonb_agg(jsonb_build_object(
           'tanggal', d.tgl,
           'jam_in',  to_char(li.waktu_gps at time zone tz, 'HH24:MI'),
           'jam_out', to_char(lo.waktu_gps at time zone tz, 'HH24:MI'),
           'telat',   coalesce(h.telat_menit, li.telat_menit, 0),
           'cepat',   coalesce(h.pulang_cepat_menit, lo.pulang_cepat_menit, 0),
           'status',  coalesce(h.status, case when li.id is not null or lo.id is not null then 'menunggu' end),
           'otomatis', coalesce(h.otomatis, false)) order by d.tgl), '[]'::jsonb)
    into baris
    from (select g::date as tgl from generate_series(v_mulai, least(v_selesai, hari), interval '1 day') g) d
    left join public.absen_harian h on h.karyawan_id = p_karyawan and h.tanggal = d.tgl
    left join lateral (select * from public.absen_log l
                        where l.karyawan_id = p_karyawan and l.tanggal = d.tgl and l.jenis = 'masuk' and l.diterima
                        order by l.waktu_gps limit 1) li on true
    left join lateral (select * from public.absen_log l
                        where l.karyawan_id = p_karyawan and l.tanggal = d.tgl and l.jenis = 'pulang' and l.diterima
                        order by l.waktu_gps desc limit 1) lo on true;

  return jsonb_build_object(
    'nama', (select nama from public.absen_karyawan where id = p_karyawan),
    'mulai', v_mulai, 'selesai', v_selesai,
    'baris', baris,
    'hadir', (select count(*) from public.absen_harian where karyawan_id = p_karyawan and status = 'hadir' and tanggal between v_mulai and v_selesai),
    'izin',  (select count(*) from public.absen_harian where karyawan_id = p_karyawan and status = 'izin'  and tanggal between v_mulai and v_selesai),
    'sakit', (select count(*) from public.absen_harian where karyawan_id = p_karyawan and status = 'sakit' and tanggal between v_mulai and v_selesai),
    'alpa',  (select count(*) from public.absen_harian where karyawan_id = p_karyawan and status = 'alpa'  and tanggal between v_mulai and v_selesai));
end $$;
revoke execute on function public.absen_kiosk_rekap(text, text, uuid) from public;
grant execute on function public.absen_kiosk_rekap(text, text, uuid) to anon, authenticated;
