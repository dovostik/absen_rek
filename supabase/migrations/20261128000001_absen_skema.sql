-- =====================================================================
-- ABSEN REKLAMASI — skema database
-- Semua tabel memakai prefix absen_ supaya bisa hidup berdampingan dengan
-- aplikasi lain di project Supabase yang sama.
-- =====================================================================

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------------
-- 1. Kategori harian (Hajak, Sabuh, Enviro)
-- ---------------------------------------------------------------------
create table if not exists public.absen_kategori (
  kode               text primary key,
  nama               text not null,
  judul_rekap        text not null,
  tempat             text not null default 'Hajak',
  tarif_default      numeric not null default 130000,
  -- Fee kepala desa per orang per hari masuk (Desa Sabuh = 10.000)
  fee_desa_per_hari  numeric not null default 0,
  penerima_fee       text,
  -- 'reklamasi' = dibayar tim reklamasi (cetak slip);
  -- 'hrd'       = dibayar HRD, tim reklamasi hanya menyetor rekap
  digaji_oleh        text not null default 'reklamasi'
                     check (digaji_oleh in ('reklamasi','hrd')),
  tampil_thp         boolean not null default true,
  cetak_slip         boolean not null default true,
  urutan             int not null default 100,
  aktif              boolean not null default true
);

insert into public.absen_kategori
  (kode, nama, judul_rekap, tempat, tarif_default, fee_desa_per_hari, penerima_fee, digaji_oleh, tampil_thp, cetak_slip, urutan)
values
  ('HAJAK',  'Harian Hajak',  'ABSEN KARYAWAN HARIAN REKLAMASI HM TIM DESA HAJAK', 'Hajak', 130000, 0,     null,                 'reklamasi', true,  true,  1),
  ('SABUH',  'Harian Sabuh',  'ABSENSI TENAGA KERJA DESA SABUH',                    'Hajak', 130000, 10000, 'Kepala Desa Sabuh',  'reklamasi', true,  true,  2),
  ('ENVIRO', 'Harian Enviro', 'ABSEN KARYAWAN HARIAN ENVIRO HM',                    'Hajak', 130000, 0,     null,                 'hrd',       false, false, 3)
on conflict (kode) do nothing;

-- ---------------------------------------------------------------------
-- 2. Karyawan
-- ---------------------------------------------------------------------
create table if not exists public.absen_karyawan (
  id               uuid primary key default gen_random_uuid(),
  nama             text not null,
  jabatan          text not null default 'Crew Reklamasi',
  kategori         text not null references public.absen_kategori(kode),
  tarif_harian     numeric,                 -- null = pakai tarif kategori
  gl_user          uuid references auth.users(id),  -- GL yang menyetujui (null = semua GL)
  device_id        text,                    -- HP yang terikat ke karyawan ini
  wajah_template   jsonb,                   -- embedding wajah dari pendaftaran di HP
  wajah_foto_path  text,                    -- foto wajah saat pendaftaran (storage)
  tgl_mulai        date,
  urutan           int not null default 100,
  aktif            boolean not null default true,
  created_at       timestamptz not null default now()
);
create unique index if not exists absen_karyawan_device_uq
  on public.absen_karyawan(device_id) where device_id is not null and aktif;

-- ---------------------------------------------------------------------
-- 3. Pengguna aplikasi (peran)
-- ---------------------------------------------------------------------
create table if not exists public.absen_pengguna (
  user_id      uuid primary key references auth.users(id) on delete cascade,
  nama         text,
  peran        text not null check (peran in ('admin','gl','karyawan','kiosk')),
  karyawan_id  uuid references public.absen_karyawan(id),
  created_at   timestamptz not null default now()
);

-- HP kiosk (HP dedicated di area kerja)
create table if not exists public.absen_perangkat (
  device_id  text primary key,
  nama       text not null,
  aktif      boolean not null default true
);

-- ---------------------------------------------------------------------
-- 4. Area kerja (geofence) — GeoJSON Polygon / MultiPolygon, WGS84
-- ---------------------------------------------------------------------
create table if not exists public.absen_area (
  id          uuid primary key default gen_random_uuid(),
  nama        text not null,
  geojson     jsonb not null,
  buffer_m    numeric not null default 30,   -- toleransi tepi area
  aktif       boolean not null default true,
  created_at  timestamptz not null default now()
);

-- ---------------------------------------------------------------------
-- 5. Log absen (setiap tap masuk/pulang, termasuk yang ditolak)
-- ---------------------------------------------------------------------
create table if not exists public.absen_log (
  id            uuid primary key default gen_random_uuid(),
  client_id     text unique,              -- id dari HP, supaya kirim ulang offline tidak dobel
  karyawan_id   uuid not null references public.absen_karyawan(id),
  jenis         text not null check (jenis in ('masuk','pulang')),
  tanggal       date not null,            -- tanggal WIB dari waktu GPS
  waktu_gps     timestamptz not null,     -- waktu dari satelit GPS (tidak bisa diubah user)
  waktu_hp      timestamptz,
  diterima_at   timestamptz not null default now(),
  lat           double precision not null,
  lon           double precision not null,
  akurasi_m     numeric,
  mock          boolean not null default false,
  dalam_area    boolean not null default false,
  area_id       uuid references public.absen_area(id),
  foto_path     text,
  liveness_ok   boolean not null default false,
  skor_wajah    numeric,
  device_id     text,
  via           text not null default 'hp' check (via in ('hp','kiosk')),
  offline       boolean not null default false,
  diterima      boolean not null,         -- false = ditolak sistem
  alasan        text[] not null default '{}',
  oleh_user     uuid default auth.uid()
);
create index if not exists absen_log_kary_tgl on public.absen_log(karyawan_id, tanggal);

-- ---------------------------------------------------------------------
-- 6. Status harian — keputusan GL (dasar rekap & gaji)
-- ---------------------------------------------------------------------
create table if not exists public.absen_harian (
  karyawan_id    uuid not null references public.absen_karyawan(id),
  tanggal        date not null,
  status         text not null check (status in ('hadir','off','izin','sakit','alpa','tolak')),
  hk             numeric not null default 0 check (hk in (0, 0.5, 1)),
  catatan        text,
  disetujui_oleh uuid references auth.users(id) default auth.uid(),
  disetujui_at   timestamptz not null default now(),
  primary key (karyawan_id, tanggal)
);

-- ---------------------------------------------------------------------
-- 7. Periode gaji (cut-off 26 s.d. 25, bisa ditutup lebih awal)
-- ---------------------------------------------------------------------
create table if not exists public.absen_periode (
  id          uuid primary key default gen_random_uuid(),
  mulai       date not null,
  selesai     date not null,
  tgl_gaji    date not null,
  tempat      text not null default 'Hajak',
  ditutup     boolean not null default false,
  created_at  timestamptz not null default now(),
  check (selesai >= mulai)
);

-- ---------------------------------------------------------------------
-- 8. Penandatangan rekap (Dibuat / Diperiksa / Diketahui)
-- ---------------------------------------------------------------------
create table if not exists public.absen_ttd (
  id        uuid primary key default gen_random_uuid(),
  urutan    int not null,
  label     text not null,
  nama      text not null,
  jabatan   text not null,
  kategori  text references public.absen_kategori(kode)  -- null = semua kategori
);
insert into public.absen_ttd (urutan, label, nama, jabatan)
select * from (values
  (1, 'Dibuat oleh',     'M Afrianur S',          'SPV  Reclamation'),
  (2, 'Diperiksa Oleh,', 'Casimin',               'Reclamation Supt.'),
  (3, 'Diketahui  Oleh,','M. Hazri',              'HRGA Supt.'),
  (4, 'Diketahui Oleh,', 'Augustinus M.Harjanto', 'KTT - PT HM')
) v where not exists (select 1 from public.absen_ttd);

-- ---------------------------------------------------------------------
-- 9. Pengaturan umum (ukuran kertas slip, ambang wajah, dll.)
-- ---------------------------------------------------------------------
create table if not exists public.absen_setting (
  key    text primary key,
  value  jsonb not null
);
insert into public.absen_setting(key, value) values
  ('slip_kertas',  '{"lebar_mm": 241, "tinggi_mm": 140, "margin_mm": 8}'),
  ('ambang_wajah', '{"min_skor": 0.80}'),
  ('ambang_gps',   '{"akurasi_max_m": 50, "telat_kirim_jam": 2}'),
  ('zona_waktu',   '"Asia/Jakarta"')
on conflict (key) do nothing;
