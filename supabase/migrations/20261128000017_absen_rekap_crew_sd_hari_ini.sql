-- Rekap crew di kiosk: jumlah hadir/izin/sakit/alpa dihitung s.d. hari ini saja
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
    'mulai', v_mulai, 'selesai', v_selesai, 'sampai', hari,
    'baris', baris,
    'hadir', (select count(*) from public.absen_harian where karyawan_id = p_karyawan and status = 'hadir' and tanggal between v_mulai and hari),
    'izin',  (select count(*) from public.absen_harian where karyawan_id = p_karyawan and status = 'izin'  and tanggal between v_mulai and hari),
    'sakit', (select count(*) from public.absen_harian where karyawan_id = p_karyawan and status = 'sakit' and tanggal between v_mulai and hari),
    'alpa',  (select count(*) from public.absen_harian where karyawan_id = p_karyawan and status = 'alpa'  and tanggal between v_mulai and hari));
end $$;
revoke execute on function public.absen_kiosk_rekap(text, text, uuid) from public;
grant execute on function public.absen_kiosk_rekap(text, text, uuid) to anon, authenticated;
