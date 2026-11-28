-- Admin menetapkan peran pengguna berdasarkan email akun Supabase Auth.
-- Akun dibuat dulu di Supabase (Authentication → Add user), lalu diberi peran di aplikasi.
create or replace function public.absen_set_pengguna(p_email text, p_peran text,
                                                    p_nama text, p_karyawan uuid default null)
returns uuid language plpgsql security definer set search_path = public, auth as $$
declare v_uid uuid;
begin
  if public.absen_peran() <> 'admin' then raise exception 'Hanya admin'; end if;
  select id into v_uid from auth.users where lower(email) = lower(trim(p_email));
  if v_uid is null then
    raise exception 'Email % belum terdaftar di Supabase Auth', p_email;
  end if;
  insert into public.absen_pengguna(user_id, nama, peran, karyawan_id)
  values (v_uid, p_nama, p_peran, p_karyawan)
  on conflict (user_id) do update
    set nama = excluded.nama, peran = excluded.peran, karyawan_id = excluded.karyawan_id;
  return v_uid;
end $$;

-- Daftar pengguna beserta email (untuk halaman admin)
create or replace function public.absen_daftar_pengguna()
returns table(user_id uuid, email text, nama text, peran text, karyawan_id uuid)
language plpgsql stable security definer set search_path = public, auth as $$
begin
  if public.absen_peran() <> 'admin' then raise exception 'Hanya admin'; end if;
  return query
    select p.user_id, u.email::text, p.nama, p.peran, p.karyawan_id
      from public.absen_pengguna p join auth.users u on u.id = p.user_id
     order by p.peran, p.nama;
end $$;

-- Daftar GL (nama saja) untuk pilihan penanggung jawab karyawan
create or replace function public.absen_daftar_gl()
returns table(user_id uuid, nama text)
language sql stable security definer set search_path = public as $$
  select user_id, nama from public.absen_pengguna
   where peran = 'gl' and public.absen_peran() in ('admin','gl')
   order by nama
$$;

revoke execute on function public.absen_set_pengguna(text, text, text, uuid) from public, anon;
revoke execute on function public.absen_daftar_pengguna() from public, anon;
revoke execute on function public.absen_daftar_gl() from public, anon;
grant execute on function public.absen_set_pengguna(text, text, text, uuid) to authenticated;
grant execute on function public.absen_daftar_pengguna() to authenticated;
grant execute on function public.absen_daftar_gl() to authenticated;
