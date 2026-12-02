-- =============================================================================
-- Delirium recognition survey: database schema for Supabase (PostgreSQL)
--
-- Run once in the Supabase dashboard: SQL Editor -> New query -> paste -> Run.
--
-- Security model: the public website can NOT read or write the tables directly.
-- It can only call the five functions at the bottom of this file, which check
-- their inputs. Nobody using the website can see anyone else's answers.
-- The study team reads the data through the Supabase dashboard.
-- =============================================================================

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------------------
-- Settings: one row. Close the survey with:
--   update public.settings set survey_open = false;
-- ---------------------------------------------------------------------------
create table if not exists public.settings (
  id          int primary key default 1 check (id = 1),
  survey_open boolean not null default true,
  n_blocks    int not null default 4 check (n_blocks between 1 and 50)
);
insert into public.settings default values on conflict do nothing;

-- ---------------------------------------------------------------------------
-- One row per person who presses Start
-- ---------------------------------------------------------------------------
create table if not exists public.respondents (
  resp_id     uuid primary key default gen_random_uuid(),
  block       int not null,
  device      text,
  created_at  timestamptz not null default now(),
  finished_at timestamptz,
  role        text,
  uk          text,
  specialty   text,
  years       text,
  training    text,
  frequency   text,
  att1        text,
  att2        text,
  att3        text,
  att4        text,
  honeypot    boolean not null default false,  -- hidden field filled in: likely a bot
  is_test     boolean not null default false   -- answers given in preview mode
);

-- ---------------------------------------------------------------------------
-- Two rows per patient pair (one per patient shown), long format
-- ---------------------------------------------------------------------------
create table if not exists public.choices (
  resp_id    uuid not null references public.respondents(resp_id) on delete cascade,
  q_id       int  not null check (q_id between 1 and 30),
  task_type  text not null check (task_type in ('main', 'check', 'repeat')),
  design_q   int  not null,
  alt_id     int  not null check (alt_id in (1, 2)),
  choice     int  not null check (choice in (0, 1)),
  followup   text check (followup in ('Yes', 'No')),
  rt_ms      int  check (rt_ms >= 0),
  age        int  not null check (age in (70, 80, 90)),
  cognition  text not null check (cognition in ('none', 'dementia')),
  collateral text not null check (collateral in ('no_change', 'gradual', 'acute', 'unavailable')),
  attention  text not null check (attention in ('normal', 'impaired', 'untestable')),
  alertness  text not null check (alertness in ('alert', 'drowsy', 'agitated')),
  sbp        int  not null check (sbp in (90, 110, 130)),
  crp        int  not null check (crp in (5, 75, 150)),
  saved_at   timestamptz not null default now(),
  primary key (resp_id, q_id, alt_id)
);

-- Lock the tables: row level security on, and no policies, so the website's
-- public key gets nothing. (The dashboard and the service role bypass this.)
alter table public.settings    enable row level security;
alter table public.respondents enable row level security;
alter table public.choices     enable row level security;
revoke all on public.settings, public.respondents, public.choices from anon, authenticated;

-- ---------------------------------------------------------------------------
-- Function 1: start a response and assign the least-filled block.
-- Counts finished responses plus those started in the last hour.
-- ---------------------------------------------------------------------------
create or replace function public.start_response(p_device text default null, p_test boolean default false)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_open  boolean;
  v_n     int;
  v_block int;
  v_id    uuid;
begin
  select survey_open, n_blocks into v_open, v_n from settings where id = 1;
  if not v_open then
    raise exception 'survey_closed';
  end if;

  perform pg_advisory_xact_lock(424242);  -- one assignment at a time

  select g.b into v_block
  from generate_series(1, v_n) as g(b)
  left join respondents r
    on r.block = g.b
   and not r.is_test
   and (r.finished_at is not null or r.created_at > now() - interval '1 hour')
  group by g.b
  order by count(r.resp_id), random()
  limit 1;

  insert into respondents (block, device, is_test)
  values (v_block, left(p_device, 20), coalesce(p_test, false))
  returning resp_id into v_id;

  return jsonb_build_object('resp_id', v_id, 'block', v_block);
end $$;

-- ---------------------------------------------------------------------------
-- Function 2: save the "about you" answers
-- ---------------------------------------------------------------------------
create or replace function public.save_profile(p_resp uuid, p_profile jsonb)
returns void
language plpgsql security definer set search_path = public as $$
begin
  update respondents set
    role      = left(p_profile->>'role', 80),
    uk        = left(p_profile->>'uk', 10),
    specialty = left(p_profile->>'specialty', 80),
    years     = left(p_profile->>'years', 40),
    training  = left(p_profile->>'training', 60),
    frequency = left(p_profile->>'frequency', 40),
    honeypot  = coalesce(nullif(p_profile->>'hp', ''), '') <> ''
  where resp_id = p_resp and finished_at is null;
  if not found then
    raise exception 'unknown_or_finished';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- Function 3: save one patient pair (replaces it if sent twice)
-- p_alts is a JSON array of the two patients exactly as shown, left then right.
-- ---------------------------------------------------------------------------
create or replace function public.save_task(
  p_resp uuid, p_q int, p_task_type text, p_design_q int,
  p_choice int, p_followup text, p_rt int, p_alts jsonb)
returns void
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from respondents where resp_id = p_resp and finished_at is null) then
    raise exception 'unknown_or_finished';
  end if;
  if jsonb_typeof(p_alts) <> 'array' or jsonb_array_length(p_alts) <> 2 then
    raise exception 'bad_alts';
  end if;

  delete from choices where resp_id = p_resp and q_id = p_q;

  insert into choices (resp_id, q_id, task_type, design_q, alt_id, choice, followup, rt_ms,
                       age, cognition, collateral, attention, alertness, sbp, crp)
  select p_resp, p_q, p_task_type, p_design_q, t.i::int,
         case when t.i - 1 = p_choice then 1 else 0 end,
         case when t.i - 1 = p_choice then nullif(p_followup, '') end,
         greatest(p_rt, 0),
         (t.a->>'age')::int, t.a->>'cognition', t.a->>'collateral', t.a->>'attention',
         t.a->>'alertness', (t.a->>'sbp')::int, (t.a->>'crp')::int
  from jsonb_array_elements(p_alts) with ordinality as t(a, i);
end $$;

-- ---------------------------------------------------------------------------
-- Function 4: save attitude statements and mark the response finished
-- ---------------------------------------------------------------------------
create or replace function public.finish_response(p_resp uuid, p_attitudes jsonb)
returns void
language plpgsql security definer set search_path = public as $$
begin
  update respondents set
    att1 = left(p_attitudes->>'att1', 30),
    att2 = left(p_attitudes->>'att2', 30),
    att3 = left(p_attitudes->>'att3', 30),
    att4 = left(p_attitudes->>'att4', 30),
    finished_at = now()
  where resp_id = p_resp and finished_at is null;
  if not found then
    raise exception 'unknown_or_finished';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- Function 5: progress counts for the status page (counts only, no answers)
-- ---------------------------------------------------------------------------
create or replace function public.survey_progress()
returns jsonb
language sql security definer set search_path = public as $$
  select jsonb_build_object(
    'open',      (select survey_open from settings where id = 1),
    'started',   (select count(*) from respondents where not is_test),
    'finished',  (select count(*) from respondents where not is_test and finished_at is not null),
    'by_block',  coalesce((select jsonb_object_agg(block, n) from (
                    select block, count(*) as n from respondents
                    where not is_test and finished_at is not null group by block) s), '{}'::jsonb),
    'by_specialty', coalesce((select jsonb_object_agg(coalesce(specialty, 'Not given'), n) from (
                    select specialty, count(*) as n from respondents
                    where not is_test and finished_at is not null group by specialty) s), '{}'::jsonb)
  );
$$;

-- Only these five functions are callable from the website
revoke execute on function public.start_response(text, boolean) from public;
revoke execute on function public.save_profile(uuid, jsonb) from public;
revoke execute on function public.save_task(uuid, int, text, int, int, text, int, jsonb) from public;
revoke execute on function public.finish_response(uuid, jsonb) from public;
revoke execute on function public.survey_progress() from public;
grant execute on function public.start_response(text, boolean) to anon, authenticated;
grant execute on function public.save_profile(uuid, jsonb) to anon, authenticated;
grant execute on function public.save_task(uuid, int, text, int, int, text, int, jsonb) to anon, authenticated;
grant execute on function public.finish_response(uuid, jsonb) to anon, authenticated;
grant execute on function public.survey_progress() to anon, authenticated;

-- ---------------------------------------------------------------------------
-- Export views for the study team (dashboard only). Column names match the
-- R script: respID, qID, altID, choice, attributes.
--   SQL Editor:  select * from choices_long;     -> Export -> CSV
--                select * from respondents_export;
-- ---------------------------------------------------------------------------
create or replace view public.choices_long with (security_invoker = true) as
select c.resp_id as "respID", r.block, c.q_id as "qID", c.task_type, c.design_q,
       c.alt_id as "altID", c.choice, c.followup, c.rt_ms,
       c.age, c.cognition, c.collateral, c.attention, c.alertness, c.sbp, c.crp,
       r.specialty, r.role
from choices c
join respondents r using (resp_id)
where r.finished_at is not null and not r.is_test
order by r.created_at, c.q_id, c.alt_id;

create or replace view public.respondents_export with (security_invoker = true) as
select resp_id as "respID", block, role, uk, specialty, years, training, frequency,
       att1, att2, att3, att4, device, honeypot, created_at, finished_at,
       extract(epoch from finished_at - created_at)::int as seconds_taken
from respondents
where finished_at is not null and not is_test
order by created_at;

revoke all on public.choices_long, public.respondents_export from anon, authenticated;

-- ---------------------------------------------------------------------------
-- Housekeeping (run by hand when needed)
--   delete from respondents where is_test;            -- remove preview answers
--   update settings set survey_open = false;          -- close the survey
-- ---------------------------------------------------------------------------
