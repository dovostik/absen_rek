-- Perbaikan saran keamanan Supabase (search_path tetap)
alter function public.absen_usulan_bersih(jsonb) set search_path = public;
