-- Rapikan peringatan Supabase Security Advisor untuk fungsi absen
alter function public.absen_titik_dalam_ring(jsonb, double precision, double precision) set search_path = public;
alter function public.absen_jarak_ke_ring_m(jsonb, double precision, double precision) set search_path = public;
alter function public.absen_titik_dalam_area(jsonb, numeric, double precision, double precision) set search_path = public;
alter function public.absen_waktu_server() set search_path = public;

revoke execute on function public.absen_peran() from public, anon;
revoke execute on function public.absen_karyawan_saya() from public, anon;
grant execute on function public.absen_peran() to authenticated;
grant execute on function public.absen_karyawan_saya() to authenticated;
revoke execute on function public.absen_waktu_server() from public, anon;
