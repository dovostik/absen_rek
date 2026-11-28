-- =====================================================================
-- Catatan terlambat: crew yang telat tetap dihitung masuk (1 HK),
-- tapi dicatat berapa menit terlambatnya.
-- =====================================================================
insert into public.absen_setting(key, value)
values ('jam_kerja', '{"masuk": "07:00", "toleransi_menit": 0}')
on conflict (key) do nothing;

alter table public.absen_log    add column if not exists telat_menit int not null default 0;
alter table public.absen_harian add column if not exists telat_menit int not null default 0;

-- Menit terlambat dari jam masuk (WIB) untuk satu waktu absen
create or replace function public.absen_hitung_telat(p_waktu timestamptz)
returns int language plpgsql stable set search_path = public as $$
declare
  cfg   jsonb;
  tz    text;
  lokal timestamp;
  batas timestamp;
  m     int;
begin
  select value into cfg from public.absen_setting where key = 'jam_kerja';
  select value #>> '{}' into tz from public.absen_setting where key = 'zona_waktu';
  lokal := p_waktu at time zone coalesce(tz, 'Asia/Jakarta');
  batas := lokal::date + coalesce(cfg->>'masuk', '07:00')::time
           + make_interval(mins => coalesce((cfg->>'toleransi_menit')::int, 0));
  if lokal <= batas then return 0; end if;
  -- telat dihitung dari jam masuk resmi, bukan dari batas toleransi
  m := floor(extract(epoch from (lokal - (lokal::date + coalesce(cfg->>'masuk', '07:00')::time))) / 60)::int;
  return greatest(m, 0);
end $$;

-- absen_kirim: isi telat_menit untuk absen masuk
create or replace function public.absen_kirim(p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_hasil jsonb;
  v_ver   boolean;
  v_telat int := 0;
  v_log   public.absen_log%rowtype;
begin
  v_hasil := public.absen_kirim_inti(p);
  select * into v_log from public.absen_log where id = (v_hasil->>'id')::uuid;
  if coalesce((v_hasil->>'duplikat')::boolean, false) then
    return v_hasil || jsonb_build_object('telat_menit', coalesce(v_log.telat_menit, 0));
  end if;

  if v_log.jenis = 'masuk' then
    v_telat := public.absen_hitung_telat(v_log.waktu_gps);
    update public.absen_log set telat_menit = v_telat where id = v_log.id;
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
  return v_hasil || jsonb_build_object('telat_menit', v_telat);
end $$;

revoke execute on function public.absen_kirim(jsonb) from public, anon;
grant execute on function public.absen_kirim(jsonb) to authenticated;
revoke execute on function public.absen_hitung_telat(timestamptz) from public, anon;
grant execute on function public.absen_hitung_telat(timestamptz) to authenticated;
