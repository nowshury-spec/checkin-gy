-- CheckIn GY: full database install for a new (private) Supabase project.
-- Run this once in the new project's SQL editor, then follow PRIVATE-DATABASE.md.
-- It is the same setup as the main CheckIn GY database, in the order it was built.

------------------------------------------------------------------
-- 1. Core: clinics, kiosks, staff, check-ins
------------------------------------------------------------------
create table public.clinics(
  id uuid primary key default gen_random_uuid(),
  name text not null,
  code text unique not null,
  created_at timestamptz not null default now()
);
create table public.kiosks(
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinics(id) on delete cascade,
  label text not null,
  kiosk_key text unique not null default encode(extensions.gen_random_bytes(12),'hex'),
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create table public.staff(
  user_id uuid primary key references auth.users(id) on delete cascade,
  clinic_id uuid not null references public.clinics(id) on delete cascade,
  full_name text not null,
  role text not null check (role in ('nurse','doctor','admin'))
);
create table public.checkins(
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinics(id) on delete cascade,
  kiosk_id uuid references public.kiosks(id) on delete set null,
  day date not null default (now() at time zone 'America/Guyana')::date,
  ticket int not null,
  status text not null default 'waiting' check (status in ('waiting','called','seen','left')),
  level int not null check (level between 1 and 3),
  flags text[] not null default '{}',
  patient jsonb not null,
  vitals jsonb not null default '{}'::jsonb,
  room text,
  called_at timestamptz,
  seen_at timestamptz,
  updated_by uuid,
  created_at timestamptz not null default now(),
  unique (clinic_id, day, ticket)
);
create index checkins_clinic_day_status on public.checkins(clinic_id, day, status);
create index kiosks_clinic on public.kiosks(clinic_id);
create index staff_clinic on public.staff(clinic_id);

alter table public.clinics enable row level security;
alter table public.kiosks enable row level security;
alter table public.staff enable row level security;
alter table public.checkins enable row level security;

create or replace function public.my_clinic() returns uuid
language sql stable security definer set search_path = '' as $$
  select clinic_id from public.staff where user_id = (select auth.uid())
$$;
revoke execute on function public.my_clinic() from public, anon;
grant execute on function public.my_clinic() to authenticated;

create policy "staff read own clinic" on public.clinics for select to authenticated using (id = (select public.my_clinic()));
create policy "staff read own kiosks" on public.kiosks for select to authenticated using (clinic_id = (select public.my_clinic()));
create policy "staff read colleagues" on public.staff for select to authenticated using (clinic_id = (select public.my_clinic()));
create policy "staff read checkins" on public.checkins for select to authenticated using (clinic_id = (select public.my_clinic()));
create policy "staff update checkins" on public.checkins for update to authenticated
  using (clinic_id = (select public.my_clinic())) with check (clinic_id = (select public.my_clinic()));

revoke all on public.clinics, public.kiosks, public.staff, public.checkins from anon;
revoke insert, delete, truncate on public.checkins, public.clinics, public.kiosks, public.staff from authenticated;

create or replace function public.kiosk_info(p_kiosk_key text)
returns table(clinic_name text, kiosk_label text)
language sql stable security definer set search_path = '' as $$
  select c.name, k.label from public.kiosks k join public.clinics c on c.id = k.clinic_id
  where k.kiosk_key = p_kiosk_key and k.active
$$;

create or replace function public.kiosk_check_in(p_kiosk_key text, p_patient jsonb, p_level int, p_flags text[])
returns table(ticket int, level int, ahead int)
language plpgsql security definer set search_path = '' as $$
declare k record; v_day date := (now() at time zone 'America/Guyana')::date; v_ticket int; v_level int; v_id uuid;
begin
  select id, clinic_id into k from public.kiosks where kiosk_key = p_kiosk_key and active;
  if k.id is null then raise exception 'Unknown or inactive kiosk'; end if;
  if p_patient is null or jsonb_typeof(p_patient) <> 'object' or length(p_patient::text) > 20000 then raise exception 'Invalid check-in data'; end if;
  v_level := greatest(1, least(3, coalesce(p_level, 3)));
  perform pg_advisory_xact_lock(hashtext(k.clinic_id::text || v_day::text));
  select coalesce(max(c.ticket), 100) + 1 into v_ticket from public.checkins c where c.clinic_id = k.clinic_id and c.day = v_day;
  insert into public.checkins(clinic_id, kiosk_id, day, ticket, level, flags, patient)
  values (k.clinic_id, k.id, v_day, v_ticket, v_level, coalesce(p_flags[1:30], '{}'), p_patient)
  returning id into v_id;
  return query select v_ticket, v_level,
    (select count(*)::int from public.checkins c where c.clinic_id = k.clinic_id and c.day = v_day and c.status = 'waiting' and c.level <= v_level and c.id <> v_id);
end $$;

create or replace function public.stamp_checkin() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  new.updated_by := auth.uid();
  new.clinic_id := old.clinic_id; new.ticket := old.ticket; new.day := old.day; new.created_at := old.created_at;
  if new.status = 'called' and old.status <> 'called' then new.called_at := now(); end if;
  if new.status = 'seen' and old.status <> 'seen' then new.seen_at := now(); end if;
  return new;
end $$;
create trigger checkins_stamp before update on public.checkins for each row execute function public.stamp_checkin();
revoke execute on function public.stamp_checkin() from public, anon, authenticated;

alter publication supabase_realtime add table public.checkins;

------------------------------------------------------------------
-- 2. Owner/admin accounts and TV ads
------------------------------------------------------------------
create table public.platform_admins(user_id uuid primary key references auth.users(id) on delete cascade);
alter table public.platform_admins enable row level security;
create policy "see own admin row" on public.platform_admins for select to authenticated using (user_id = (select auth.uid()));

create or replace function public.is_platform_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists(select 1 from public.platform_admins where user_id = (select auth.uid()))
$$;
revoke execute on function public.is_platform_admin() from public, anon;
grant execute on function public.is_platform_admin() to authenticated;

create table public.ads(
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid references public.clinics(id) on delete cascade,
  advertiser text not null check (length(advertiser) between 1 and 80),
  headline text not null check (length(headline) between 1 and 90),
  body text check (body is null or length(body) <= 200),
  contact text check (contact is null or length(contact) <= 80),
  theme text not null default 'gold' check (theme in ('gold','white','green','blue','red','dark')),
  seconds int not null default 12 check (seconds between 5 and 60),
  starts_on date not null default (now() at time zone 'America/Guyana')::date,
  ends_on date,
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create index ads_clinic on public.ads(clinic_id);
alter table public.ads enable row level security;
create policy "platform admin manages ads" on public.ads for all to authenticated
  using ((select public.is_platform_admin())) with check ((select public.is_platform_admin()));

create table public.ad_plays(
  ad_id uuid not null references public.ads(id) on delete cascade,
  clinic_id uuid not null references public.clinics(id) on delete cascade,
  day date not null,
  plays int not null default 0,
  primary key (ad_id, clinic_id, day)
);
create index ad_plays_clinic on public.ad_plays(clinic_id);
alter table public.ad_plays enable row level security;
create policy "platform admin reads plays" on public.ad_plays for select to authenticated using ((select public.is_platform_admin()));
create policy "platform admin reads clinics" on public.clinics for select to authenticated using ((select public.is_platform_admin()));

revoke all on public.ads, public.ad_plays, public.platform_admins from anon;
revoke insert, update, delete, truncate on public.ad_plays, public.platform_admins from authenticated;

create or replace function public.log_ad_play(p_code text, p_ad uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare v_clinic uuid; v_today date := (now() at time zone 'America/Guyana')::date;
begin
  select id into v_clinic from public.clinics where code = p_code;
  if v_clinic is null then return; end if;
  if not exists (select 1 from public.ads a where a.id = p_ad and a.active and (a.clinic_id is null or a.clinic_id = v_clinic)
                 and a.starts_on <= v_today and (a.ends_on is null or a.ends_on >= v_today)) then return; end if;
  insert into public.ad_plays(ad_id, clinic_id, day, plays) values (p_ad, v_clinic, v_today, 1)
  on conflict (ad_id, clinic_id, day) do update set plays = public.ad_plays.plays + 1;
end $$;

------------------------------------------------------------------
-- 3. Screen time between ads, and the TV board
------------------------------------------------------------------
alter table public.clinics add column ad_break_seconds int not null default 20 check (ad_break_seconds between 0 and 300);
create policy "platform admin updates clinics" on public.clinics for update to authenticated
  using ((select public.is_platform_admin())) with check ((select public.is_platform_admin()));
revoke update on public.clinics from authenticated;
grant update (ad_break_seconds) on public.clinics to authenticated;

create or replace function public.display_board(p_code text)
returns jsonb language sql stable security definer set search_path = '' as $$
  with c as (select id, name, ad_break_seconds from public.clinics where code = p_code),
  d as (select (now() at time zone 'America/Guyana')::date as today)
  select jsonb_build_object(
    'clinic', c.name,
    'ad_break', c.ad_break_seconds,
    'called', coalesce((select jsonb_agg(jsonb_build_object('ticket', x.ticket, 'room', x.room, 'called_at', x.called_at) order by x.called_at desc)
       from (select ticket, room, called_at from public.checkins, d
             where clinic_id = c.id and day = d.today and status = 'called'
             order by called_at desc limit 8) x), '[]'::jsonb),
    'waiting', (select count(*) from public.checkins, d where clinic_id = c.id and day = d.today and status = 'waiting'),
    'ads', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'advertiser', a.advertiser, 'headline', a.headline, 'body', a.body, 'contact', a.contact, 'theme', a.theme, 'seconds', a.seconds) order by a.created_at)
       from public.ads a, d where a.active and (a.clinic_id is null or a.clinic_id = c.id) and a.starts_on <= d.today and (a.ends_on is null or a.ends_on >= d.today)), '[]'::jsonb))
  from c
$$;

revoke execute on function public.kiosk_info(text), public.kiosk_check_in(text, jsonb, int, text[]), public.display_board(text), public.log_ad_play(text, uuid) from public;
grant execute on function public.kiosk_info(text), public.kiosk_check_in(text, jsonb, int, text[]), public.display_board(text), public.log_ad_play(text, uuid) to anon, authenticated;

------------------------------------------------------------------
-- 4. Admin screen: clinics, kiosks, staff
------------------------------------------------------------------
alter table public.staff add column if not exists email text;

create policy "platform admin adds clinics" on public.clinics for insert to authenticated with check ((select public.is_platform_admin()));
grant insert (name, code) on public.clinics to authenticated;
grant update (name) on public.clinics to authenticated;
alter table public.clinics add constraint clinics_code_format check (code ~ '^[A-Z0-9]{3,12}$');
alter table public.clinics add constraint clinics_name_len check (length(name) between 2 and 80);

create policy "platform admin reads kiosks" on public.kiosks for select to authenticated using ((select public.is_platform_admin()));
create policy "platform admin adds kiosks" on public.kiosks for insert to authenticated with check ((select public.is_platform_admin()));
create policy "platform admin edits kiosks" on public.kiosks for update to authenticated using ((select public.is_platform_admin())) with check ((select public.is_platform_admin()));
grant insert (clinic_id, label) on public.kiosks to authenticated;
grant update (label, active) on public.kiosks to authenticated;
alter table public.kiosks add constraint kiosks_label_len check (length(label) between 1 and 60);

create policy "platform admin reads staff" on public.staff for select to authenticated using ((select public.is_platform_admin()));

------------------------------------------------------------------
-- 6. Offline mode
------------------------------------------------------------------
-- Offline check-ins: kiosks keep working without internet and send check-ins later.
alter table public.checkins add column if not exists offline_id uuid;
alter table public.checkins add column if not exists offline_ref text;
alter table public.checkins add constraint checkins_offline_ref_len check (offline_ref is null or length(offline_ref) <= 12);
create unique index if not exists checkins_offline_id_key on public.checkins(offline_id) where offline_id is not null;

drop function if exists public.kiosk_check_in(text, jsonb, int, text[]);
create or replace function public.kiosk_check_in(p_kiosk_key text, p_patient jsonb, p_level int, p_flags text[],
  p_offline_id uuid default null, p_offline_ref text default null, p_checked_in_at timestamptz default null)
returns table(ticket int, level int, ahead int)
language plpgsql security definer set search_path = '' as $$
declare k record; v_day date := (now() at time zone 'America/Guyana')::date; v_ticket int; v_level int; v_id uuid; v_at timestamptz := now(); v_old record;
begin
  select id, clinic_id into k from public.kiosks where kiosk_key = p_kiosk_key and active;
  if k.id is null then raise exception 'Unknown or inactive kiosk'; end if;
  if p_patient is null or jsonb_typeof(p_patient) <> 'object' or length(p_patient::text) > 20000 then raise exception 'Invalid check-in data'; end if;
  if p_offline_ref is not null and (length(p_offline_ref) > 12 or p_offline_ref !~ '^[A-Z0-9-]+$') then raise exception 'Invalid offline code'; end if;
  if p_offline_id is not null then
    -- Already received (kiosk retried after a dropped connection): return the same ticket.
    select c.id, c.ticket, c.level, c.day into v_old from public.checkins c where c.offline_id = p_offline_id and c.kiosk_id = k.id;
    if v_old.id is not null then
      return query select v_old.ticket, v_old.level,
        (select count(*)::int from public.checkins c where c.clinic_id = k.clinic_id and c.day = v_old.day and c.status = 'waiting' and c.level <= v_old.level and c.id <> v_old.id);
      return;
    end if;
    -- Keep the patient's real arrival time (never in the future, at most 12 hours back) so the queue stays fair.
    v_at := greatest(now() - interval '12 hours', least(now(), coalesce(p_checked_in_at, now())));
  end if;
  v_level := greatest(1, least(3, coalesce(p_level, 3)));
  perform pg_advisory_xact_lock(hashtext(k.clinic_id::text || v_day::text));
  select coalesce(max(c.ticket), 100) + 1 into v_ticket from public.checkins c where c.clinic_id = k.clinic_id and c.day = v_day;
  insert into public.checkins(clinic_id, kiosk_id, day, ticket, level, flags, patient, created_at, offline_id, offline_ref)
  values (k.clinic_id, k.id, v_day, v_ticket, v_level, coalesce(p_flags[1:30], '{}'), p_patient, v_at, p_offline_id, case when p_offline_id is null then null else p_offline_ref end)
  returning id into v_id;
  return query select v_ticket, v_level,
    (select count(*)::int from public.checkins c where c.clinic_id = k.clinic_id and c.day = v_day and c.status = 'waiting' and c.level <= v_level and c.id <> v_id);
end $$;
revoke execute on function public.kiosk_check_in(text, jsonb, int, text[], uuid, text, timestamptz) from public;
grant execute on function public.kiosk_check_in(text, jsonb, int, text[], uuid, text, timestamptz) to anon, authenticated;

create or replace function public.stamp_checkin() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  new.updated_by := auth.uid();
  new.clinic_id := old.clinic_id; new.ticket := old.ticket; new.day := old.day; new.created_at := old.created_at;
  new.offline_id := old.offline_id; new.offline_ref := old.offline_ref;
  if new.status = 'called' and old.status <> 'called' then new.called_at := now(); end if;
  if new.status = 'seen' and old.status <> 'seen' then new.seen_at := now(); end if;
  return new;
end $$;

create or replace function public.display_board(p_code text)
returns jsonb language sql stable security definer set search_path = '' as $$
  with c as (select id, name, ad_break_seconds from public.clinics where code = p_code),
  d as (select (now() at time zone 'America/Guyana')::date as today)
  select jsonb_build_object(
    'clinic', c.name,
    'ad_break', c.ad_break_seconds,
    'called', coalesce((select jsonb_agg(jsonb_build_object('ticket', x.ticket, 'ref', x.offline_ref, 'room', x.room, 'called_at', x.called_at) order by x.called_at desc)
       from (select ticket, offline_ref, room, called_at from public.checkins, d
             where clinic_id = c.id and day = d.today and status = 'called'
             order by called_at desc limit 8) x), '[]'::jsonb),
    'waiting', (select count(*) from public.checkins, d where clinic_id = c.id and day = d.today and status = 'waiting'),
    'ads', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'advertiser', a.advertiser, 'headline', a.headline, 'body', a.body, 'contact', a.contact, 'theme', a.theme, 'seconds', a.seconds) order by a.created_at)
       from public.ads a, d where a.active and (a.clinic_id is null or a.clinic_id = c.id) and a.starts_on <= d.today and (a.ends_on is null or a.ends_on >= d.today)), '[]'::jsonb))
  from c
$$;

------------------------------------------------------------------
-- 7. Home check-in with arrival QR code, priority history, repeat-emergency alert
------------------------------------------------------------------
-- Home check-in: patients fill in the form at home; it is only sent when they scan the
-- QR code on the waiting-room TV, which changes every minute (proves they are in the building).
alter table public.checkins add column if not exists via text not null default 'kiosk';
alter table public.checkins add constraint checkins_via check (via in ('kiosk', 'home'));
-- Priority history: the level the patient got at check-in, and every change a nurse makes.
alter table public.checkins add column if not exists first_level int;
alter table public.checkins add column if not exists level_log jsonb not null default '[]'::jsonb;
update public.checkins set first_level = level where first_level is null;

create table if not exists public.clinic_secrets(
  clinic_id uuid primary key references public.clinics(id) on delete cascade,
  arrival_secret text not null default encode(extensions.gen_random_bytes(24), 'hex'));
alter table public.clinic_secrets enable row level security;
revoke all on public.clinic_secrets from anon, authenticated;
insert into public.clinic_secrets(clinic_id) select id from public.clinics on conflict do nothing;

create or replace function public.add_clinic_secret() returns trigger language plpgsql security definer set search_path = '' as $$
begin insert into public.clinic_secrets(clinic_id) values (new.id) on conflict do nothing; return new; end $$;
drop trigger if exists clinics_secret on public.clinics;
create trigger clinics_secret after insert on public.clinics for each row execute function public.add_clinic_secret();
revoke execute on function public.add_clinic_secret() from public, anon, authenticated;

create or replace function public.arrival_token(p_clinic uuid, p_minute bigint) returns text
language sql stable security definer set search_path = '' as $$
  select left(encode(extensions.hmac(p_minute::text, s.arrival_secret, 'sha256'), 'hex'), 12) from public.clinic_secrets s where s.clinic_id = p_clinic
$$;
revoke execute on function public.arrival_token(uuid, bigint) from public, anon, authenticated;

create or replace function public.init_checkin() returns trigger language plpgsql security definer set search_path = '' as $$
begin new.first_level := new.level; new.level_log := '[]'::jsonb; return new; end $$;
drop trigger if exists checkins_init on public.checkins;
create trigger checkins_init before insert on public.checkins for each row execute function public.init_checkin();
revoke execute on function public.init_checkin() from public, anon, authenticated;

create or replace function public.stamp_checkin() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  new.updated_by := auth.uid();
  new.clinic_id := old.clinic_id; new.ticket := old.ticket; new.day := old.day; new.created_at := old.created_at;
  new.offline_id := old.offline_id; new.offline_ref := old.offline_ref; new.via := old.via; new.first_level := old.first_level;
  new.level_log := old.level_log;
  -- A priority change never moves the patient's arrival time: they keep their place in line.
  if new.level is distinct from old.level then
    new.level_log := old.level_log || jsonb_build_array(jsonb_build_object('from', old.level, 'to', new.level, 'at', now(),
      'by', coalesce((select full_name from public.staff where user_id = auth.uid()), 'Staff')));
  end if;
  if new.status = 'called' and old.status <> 'called' then new.called_at := now(); end if;
  if new.status = 'seen' and old.status <> 'seen' then new.seen_at := now(); end if;
  return new;
end $$;

create or replace function public.home_info(p_code text) returns table(clinic_name text)
language sql stable security definer set search_path = '' as $$ select name from public.clinics where code = p_code $$;

create or replace function public.home_check_in(p_code text, p_token text, p_patient jsonb, p_level int, p_flags text[], p_home_id uuid)
returns table(ticket int, level int, ahead int)
language plpgsql security definer set search_path = '' as $$
declare v_clinic uuid; v_day date := (now() at time zone 'America/Guyana')::date; v_m bigint := floor(extract(epoch from now()) / 60);
  v_ticket int; v_level int; v_id uuid; v_old record;
begin
  select id into v_clinic from public.clinics where code = p_code;
  if v_clinic is null then raise exception 'Unknown clinic'; end if;
  -- The QR code on the TV is valid for 5 minutes after it is shown.
  if p_token is null or not exists (select 1 from generate_series(0, 4) g where public.arrival_token(v_clinic, v_m - g) = p_token) then
    raise exception 'QR code expired' using errcode = 'P0002'; end if;
  if p_home_id is null then raise exception 'Missing check-in id'; end if;
  if p_patient is null or jsonb_typeof(p_patient) <> 'object' or length(p_patient::text) > 20000 then raise exception 'Invalid check-in data'; end if;
  select c.id, c.ticket, c.level, c.day into v_old from public.checkins c where c.offline_id = p_home_id and c.clinic_id = v_clinic;
  if v_old.id is not null then
    return query select v_old.ticket, v_old.level,
      (select count(*)::int from public.checkins c where c.clinic_id = v_clinic and c.day = v_old.day and c.status = 'waiting' and c.level <= v_old.level and c.id <> v_old.id);
    return;
  end if;
  if (select count(*) from public.checkins c where c.clinic_id = v_clinic and c.via = 'home' and c.created_at > now() - interval '1 minute') >= 30 then
    raise exception 'Too many check-ins right now. Please use the kiosk.'; end if;
  v_level := greatest(1, least(3, coalesce(p_level, 3)));
  perform pg_advisory_xact_lock(hashtext(v_clinic::text || v_day::text));
  select coalesce(max(c.ticket), 100) + 1 into v_ticket from public.checkins c where c.clinic_id = v_clinic and c.day = v_day;
  insert into public.checkins(clinic_id, kiosk_id, day, ticket, level, flags, patient, offline_id, via)
  values (v_clinic, null, v_day, v_ticket, v_level, coalesce(p_flags[1:30], '{}'), p_patient, p_home_id, 'home')
  returning id into v_id;
  return query select v_ticket, v_level,
    (select count(*)::int from public.checkins c where c.clinic_id = v_clinic and c.day = v_day and c.status = 'waiting' and c.level <= v_level and c.id <> v_id);
end $$;
revoke execute on function public.home_info(text), public.home_check_in(text, text, jsonb, int, text[], uuid) from public;
grant execute on function public.home_info(text), public.home_check_in(text, text, jsonb, int, text[], uuid) to anon, authenticated;

-- Pattern alert for nurses: how many earlier visits by the same phone or ID number
-- were checked in as an emergency and then lowered by a nurse. Staff of the same clinic only.
create or replace function public.emergency_downgrades(p_checkin uuid) returns int
language sql stable security definer set search_path = '' as $$
  with me as (select c.id, c.clinic_id, right(regexp_replace(coalesce(c.patient->>'phone', ''), '\D', '', 'g'), 7) as ph,
                     upper(trim(coalesce(c.patient->>'eid', ''))) as eid
              from public.checkins c where c.id = p_checkin and c.clinic_id = (select public.my_clinic()))
  select count(*)::int from public.checkins o, me
  where o.clinic_id = me.clinic_id and o.id <> me.id and o.created_at > now() - interval '1 year'
    and o.first_level = 1 and exists (select 1 from jsonb_array_elements(o.level_log) e where (e->>'from')::int = 1 and (e->>'to')::int > 1)
    and ((length(me.ph) = 7 and right(regexp_replace(coalesce(o.patient->>'phone', ''), '\D', '', 'g'), 7) = me.ph)
      or (length(me.eid) >= 4 and upper(trim(coalesce(o.patient->>'eid', ''))) = me.eid))
$$;
revoke execute on function public.emergency_downgrades(uuid) from public, anon;
grant execute on function public.emergency_downgrades(uuid) to authenticated;

-- The arrival QR code is only given to screens inside the clinic: the kiosk, or a TV whose link includes a kiosk key.
create or replace function public.kiosk_arrival_token(p_kiosk_key text) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('code', c.code, 'token', public.arrival_token(c.id, floor(extract(epoch from now()) / 60)::bigint))
  from public.kiosks k join public.clinics c on c.id = k.clinic_id where k.kiosk_key = p_kiosk_key and k.active
$$;
revoke execute on function public.kiosk_arrival_token(text) from public;
grant execute on function public.kiosk_arrival_token(text) to anon, authenticated;

drop function if exists public.display_board(text);
create or replace function public.display_board(p_code text, p_kiosk_key text default null)
returns jsonb language sql stable security definer set search_path = '' as $$
  with c as (select id, name, ad_break_seconds from public.clinics where code = p_code),
  d as (select (now() at time zone 'America/Guyana')::date as today)
  select jsonb_build_object(
    'clinic', c.name,
    'ad_break', c.ad_break_seconds,
    'arrive_token', case when exists (select 1 from public.kiosks k where k.kiosk_key = p_kiosk_key and k.clinic_id = c.id and k.active)
                    then public.arrival_token(c.id, floor(extract(epoch from now()) / 60)::bigint) end,
    'called', coalesce((select jsonb_agg(jsonb_build_object('ticket', x.ticket, 'ref', x.offline_ref, 'room', x.room, 'called_at', x.called_at) order by x.called_at desc)
       from (select ticket, offline_ref, room, called_at from public.checkins, d
             where clinic_id = c.id and day = d.today and status = 'called'
             order by called_at desc limit 8) x), '[]'::jsonb),
    'waiting', (select count(*) from public.checkins, d where clinic_id = c.id and day = d.today and status = 'waiting'),
    'ads', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'advertiser', a.advertiser, 'headline', a.headline, 'body', a.body, 'contact', a.contact, 'theme', a.theme, 'seconds', a.seconds) order by a.created_at)
       from public.ads a, d where a.active and (a.clinic_id is null or a.clinic_id = c.id) and a.starts_on <= d.today and (a.ends_on is null or a.ends_on >= d.today)), '[]'::jsonb))
  from c
$$;
revoke execute on function public.display_board(text, text) from public;
grant execute on function public.display_board(text, text) to anon, authenticated;

------------------------------------------------------------------
-- 8. Patient QR code scanned by the nurse
------------------------------------------------------------------
-- Patient's own QR code: a nurse scans the code on the patient's phone to check them in (the nurse being
-- there proves the patient has arrived), and the patient's phone can see when that has happened.
create or replace function public.staff_scan_check_in(p_patient jsonb, p_level int, p_flags text[], p_home_id uuid)
returns table(ticket int, level int, ahead int)
language plpgsql security definer set search_path = '' as $$
declare v_clinic uuid := public.my_clinic(); v_day date := (now() at time zone 'America/Guyana')::date; v_ticket int; v_level int; v_id uuid; v_old record;
begin
  if v_clinic is null then raise exception 'Only clinic staff can scan patients in'; end if;
  if p_home_id is null then raise exception 'Missing check-in id'; end if;
  if p_patient is null or jsonb_typeof(p_patient) <> 'object' or length(p_patient::text) > 20000 then raise exception 'Invalid check-in data'; end if;
  select c.id, c.ticket, c.level, c.day into v_old from public.checkins c where c.offline_id = p_home_id and c.clinic_id = v_clinic;
  if v_old.id is not null then
    return query select v_old.ticket, v_old.level,
      (select count(*)::int from public.checkins c where c.clinic_id = v_clinic and c.day = v_old.day and c.status = 'waiting' and c.level <= v_old.level and c.id <> v_old.id);
    return;
  end if;
  v_level := greatest(1, least(3, coalesce(p_level, 3)));
  perform pg_advisory_xact_lock(hashtext(v_clinic::text || v_day::text));
  select coalesce(max(c.ticket), 100) + 1 into v_ticket from public.checkins c where c.clinic_id = v_clinic and c.day = v_day;
  insert into public.checkins(clinic_id, kiosk_id, day, ticket, level, flags, patient, offline_id, via)
  values (v_clinic, null, v_day, v_ticket, v_level, coalesce(p_flags[1:30], '{}'), p_patient, p_home_id, 'home')
  returning id into v_id;
  return query select v_ticket, v_level,
    (select count(*)::int from public.checkins c where c.clinic_id = v_clinic and c.day = v_day and c.status = 'waiting' and c.level <= v_level and c.id <> v_id);
end $$;
revoke execute on function public.staff_scan_check_in(jsonb, int, text[], uuid) from public, anon;
grant execute on function public.staff_scan_check_in(jsonb, int, text[], uuid) to authenticated;

-- The patient's phone asks "have I been checked in yet?" using its own random check-in id. Returns only the ticket number.
create or replace function public.home_status(p_home_id uuid) returns table(ticket int, level int, ahead int)
language sql stable security definer set search_path = '' as $$
  select c.ticket, c.level,
    (select count(*)::int from public.checkins o where o.clinic_id = c.clinic_id and o.day = c.day and o.status = 'waiting' and o.level <= c.level and o.id <> c.id)
  from public.checkins c where c.offline_id = p_home_id and c.day = (now() at time zone 'America/Guyana')::date
$$;
revoke execute on function public.home_status(uuid) from public;
grant execute on function public.home_status(uuid) to anon, authenticated;

------------------------------------------------------------------
-- 9. Separate nurse and doctor screens
------------------------------------------------------------------
-- Separate nurse and doctor screens: the nurse marks a patient "ready for the doctor" after triage,
-- and the doctor can keep a short note on the visit.
alter table public.checkins add column if not exists ready_at timestamptz;
alter table public.checkins add column if not exists ready_by text;
alter table public.checkins add column if not exists doctor_note text;
alter table public.checkins add constraint checkins_doctor_note_len check (doctor_note is null or length(doctor_note) <= 4000);

create or replace function public.stamp_checkin() returns trigger language plpgsql security definer set search_path = '' as $$
declare v_name text := coalesce((select full_name from public.staff where user_id = auth.uid()), 'Staff');
begin
  new.updated_by := auth.uid();
  new.clinic_id := old.clinic_id; new.ticket := old.ticket; new.day := old.day; new.created_at := old.created_at;
  new.offline_id := old.offline_id; new.offline_ref := old.offline_ref; new.via := old.via; new.first_level := old.first_level;
  new.level_log := old.level_log;
  if new.level is distinct from old.level then
    new.level_log := old.level_log || jsonb_build_array(jsonb_build_object('from', old.level, 'to', new.level, 'at', now(), 'by', v_name));
  end if;
  -- "Ready for the doctor": the time and nurse are set here, not by the browser.
  if new.ready_at is not null and old.ready_at is null then new.ready_at := now(); new.ready_by := v_name;
  elsif new.ready_at is null then new.ready_by := null;
  else new.ready_at := old.ready_at; new.ready_by := old.ready_by; end if;
  if new.status = 'called' and old.status <> 'called' then new.called_at := now(); end if;
  if new.status = 'seen' and old.status <> 'seen' then new.seen_at := now(); end if;
  return new;
end $$;

------------------------------------------------------------------
-- 10. Only doctors write doctors notes
------------------------------------------------------------------
-- Reception (nurse) accounts can't write doctors' notes; only doctor accounts can.
create or replace function public.guard_doctor_note() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.doctor_note is distinct from old.doctor_note
     and coalesce((select role from public.staff where user_id = auth.uid()), '') <> 'doctor' then
    new.doctor_note := old.doctor_note;
  end if;
  return new;
end $$;
drop trigger if exists checkins_doctor_note on public.checkins;
create trigger checkins_doctor_note before update on public.checkins for each row execute function public.guard_doctor_note();
revoke execute on function public.guard_doctor_note() from public, anon, authenticated;

------------------------------------------------------------------
-- 11. Reception sees the last 24 hours; doctors see full history
------------------------------------------------------------------
-- Reception (nurse) accounts can only read and change the last 24 hours of check-ins (the day's queue).
-- Doctor accounts can read their clinic's full history, for records and downloads.
create or replace function public.my_role() returns text
language sql stable security definer set search_path = '' as $$
  select role from public.staff where user_id = (select auth.uid())
$$;
revoke execute on function public.my_role() from public, anon;
grant execute on function public.my_role() to authenticated;

drop policy if exists "staff read checkins" on public.checkins;
create policy "staff read checkins" on public.checkins for select to authenticated
  using (clinic_id = (select public.my_clinic()) and ((select public.my_role()) = 'doctor' or created_at > now() - interval '24 hours'));
drop policy if exists "staff update checkins" on public.checkins;
create policy "staff update checkins" on public.checkins for update to authenticated
  using (clinic_id = (select public.my_clinic()) and ((select public.my_role()) = 'doctor' or created_at > now() - interval '24 hours'))
  with check (clinic_id = (select public.my_clinic()));
create index if not exists checkins_clinic_day on public.checkins(clinic_id, day);
