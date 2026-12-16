-- Mobil uygulama hata/çökme raporları (Firebase Crashlytics yerine). Bkz. backend/client_errors.py.
-- Kullanıcı kimliği, e-posta ya da IP tutulmaz. Yazma ve okuma yalnızca backend'e (service_role) ait:
-- RLS açık, politika yok. İnceleme Supabase panelinden; 90 günden eski kayıtları backend siler.

create table if not exists public.app_error_reports (
  id bigint generated always as identity primary key,
  platform text not null check (platform in ('android', 'ios', 'web', 'other')),
  app_version text not null check (char_length(app_version) <= 40),
  os_version text check (os_version is null or char_length(os_version) <= 81),
  error_type text not null check (char_length(error_type) <= 121),
  message text not null default '' check (char_length(message) <= 301),
  stack text not null default '' check (char_length(stack) <= 4001),
  fatal boolean not null default false,
  library text check (library is null or char_length(library) <= 121),
  created_at timestamptz not null default now()
);

create index if not exists app_error_reports_created_idx on public.app_error_reports (created_at desc);
create index if not exists app_error_reports_version_idx on public.app_error_reports (app_version, created_at desc);

alter table public.app_error_reports enable row level security;

revoke all on public.app_error_reports from anon, authenticated;

comment on table public.app_error_reports is
  'Rebi: mobil uygulama hata/çökme raporları (kişisel kimlik yok; backend yazar, 90 gün saklanır).';
