-- =====================================================================
-- GL boleh menambah, mengubah, dan menghapus crew harian.
-- Hapus crew: kalau sudah punya riwayat absen → dinonaktifkan (riwayat &
-- rekap lama tetap utuh); kalau belum pernah absen → dihapus permanen.
-- =====================================================================
alter policy ubah_admin on public.absen_karyawan
  using (public.absen_peran() in ('admin','gl'))
  with check (public.absen_peran() in ('admin','gl'));

create or replace function public.absen_karyawan_hapus(p_karyawan uuid)
returns text language plpgsql security definer set search_path = public as $$
begin
  if public.absen_peran() not in ('admin','gl') or auth.uid() is null then
    raise exception 'Hanya admin/GL';
  end if;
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

revoke execute on function public.absen_karyawan_hapus(uuid) from public, anon;
grant execute on function public.absen_karyawan_hapus(uuid) to authenticated;
