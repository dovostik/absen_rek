-- Periode per kategori: Harian Enviro tutup buku tgl 21 s.d. 20 bulan berjalan,
-- dicetak tgl 21. Hajak & Sabuh tetap memakai periode umum (26 s.d. 25, gaji tgl 25).
alter table public.absen_kategori
  add column if not exists periode_sendiri boolean not null default false,
  add column if not exists hari_mulai   int not null default 26 check (hari_mulai between 1 and 28),
  add column if not exists hari_selesai int not null default 25 check (hari_selesai between 1 and 28),
  add column if not exists hari_cetak   int not null default 25 check (hari_cetak between 1 and 28);

update public.absen_kategori
   set periode_sendiri = true, hari_mulai = 21, hari_selesai = 20, hari_cetak = 21
 where kode = 'ENVIRO';

-- null = periode umum (kategori tanpa periode sendiri); diisi = khusus kategori itu
alter table public.absen_periode
  add column if not exists kategori text references public.absen_kategori(kode);

-- Periode Enviro yang sedang berjalan: 21 Nov 2026 s.d. 20 Des 2026, cetak 21 Des 2026
insert into public.absen_periode (mulai, selesai, tgl_gaji, tempat, kategori)
select date '2026-11-21', date '2026-12-20', date '2026-12-21', 'Hajak', 'ENVIRO'
 where not exists (select 1 from public.absen_periode where kategori = 'ENVIRO' and mulai = date '2026-11-21');

-- Kunci keputusan GL mengikuti periode kategori masing-masing
alter policy putus_gl on public.absen_harian
  using (
    public.absen_peran() = 'gl'
    and exists (select 1 from public.absen_karyawan k
                 where k.id = karyawan_id and (k.gl_user is null or k.gl_user = auth.uid()))
    and not exists (
      select 1 from public.absen_periode p
        join public.absen_karyawan k2 on k2.id = karyawan_id
        join public.absen_kategori c on c.kode = k2.kategori
       where p.ditutup and tanggal between p.mulai and p.selesai
         and (p.kategori = k2.kategori or (p.kategori is null and not c.periode_sendiri))))
  with check (
    public.absen_peran() = 'gl'
    and disetujui_oleh = auth.uid()
    and exists (select 1 from public.absen_karyawan k
                 where k.id = karyawan_id and (k.gl_user is null or k.gl_user = auth.uid()))
    and not exists (
      select 1 from public.absen_periode p
        join public.absen_karyawan k2 on k2.id = karyawan_id
        join public.absen_kategori c on c.kode = k2.kategori
       where p.ditutup and tanggal between p.mulai and p.selesai
         and (p.kategori = k2.kategori or (p.kategori is null and not c.periode_sendiri))));
