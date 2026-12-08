-- Cilt yolculuğu (mobil hikâye modülü): çok cihazlı ilerleme ve ürün analitiği.
-- Bkz. backend/journey_sync.py, docs/MOBIL-HIKAYE-MODULU.md (Faz 6).

-- İlerleme: kullanıcı başına tek sürümlü JSON. Birleştirme telefonda yapılır; sunucu yalnızca `version` ile
-- iyimser eşzamanlılık uygular (eski sürüme yazan 409 alır, güncel hâli birleştirip yeniden yazar).
create table if not exists public.journey_progress (
  user_id uuid primary key references auth.users (id) on delete cascade,
  progress jsonb not null default '{}'::jsonb,
  version integer not null default 1 check (version >= 1),
  updated_at timestamptz not null default now(),
  constraint journey_progress_size check (pg_column_size(progress) <= 65536)
);

alter table public.journey_progress enable row level security;

-- Yazma yalnızca backend'e (service_role) ait; kullanıcı kendi ilerlemesini görebilir ve silebilir.
drop policy if exists "Users can view own journey_progress" on public.journey_progress;
create policy "Users can view own journey_progress"
  on public.journey_progress for select
  to authenticated
  using (auth.uid() = user_id);

drop policy if exists "Users can delete own journey_progress" on public.journey_progress;
create policy "Users can delete own journey_progress"
  on public.journey_progress for delete
  to authenticated
  using (auth.uid() = user_id);

comment on table public.journey_progress is
  'Rebi: cilt yolculuğu ilerlemesi (backend yazar, birleştirme istemcide; version ile iyimser kilit).';

-- Olaylar: bölüm/görev/mühür/koç/bildirim. İçerik metni ya da cevap yok; yalnızca kimlikler ve sayılar.
create table if not exists public.journey_events (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  client_event_id text not null,
  name text not null,
  props jsonb not null default '{}'::jsonb,
  occurred_at timestamptz not null,
  created_at timestamptz not null default now(),
  constraint journey_events_client_unique unique (user_id, client_event_id),
  constraint journey_events_name_check check (name in (
    'chapter_started', 'chapter_completed', 'chapter_quit',
    'quest_accepted', 'quest_completed', 'seal_earned',
    'coach_shown', 'coach_tapped', 'nudge_opened', 'nudges_toggled', 'focus_chosen'
  ))
);

create index if not exists journey_events_name_time_idx on public.journey_events (name, occurred_at);
create index if not exists journey_events_user_time_idx on public.journey_events (user_id, occurred_at);

alter table public.journey_events enable row level security;

drop policy if exists "Users can view own journey_events" on public.journey_events;
create policy "Users can view own journey_events"
  on public.journey_events for select
  to authenticated
  using (auth.uid() = user_id);

drop policy if exists "Users can delete own journey_events" on public.journey_events;
create policy "Users can delete own journey_events"
  on public.journey_events for delete
  to authenticated
  using (auth.uid() = user_id);

comment on table public.journey_events is
  'Rebi: cilt yolculuğu analitik olayları (backend yazar; client_event_id ile tekrarsız).';

-- Huni görünümü: bölüm başına başlayan, biten, yarıda bırakan kullanıcı sayısı. Yalnızca service_role okur.
create or replace view public.journey_chapter_funnel
with (security_invoker = true) as
select
  props ->> 'chapter' as chapter,
  count(distinct user_id) filter (where name = 'chapter_started') as started_users,
  count(distinct user_id) filter (where name = 'chapter_completed') as completed_users,
  count(distinct user_id) filter (where name = 'chapter_quit') as quit_users
from public.journey_events
where name in ('chapter_started', 'chapter_completed', 'chapter_quit')
group by 1;

revoke all on public.journey_chapter_funnel from anon, authenticated;
