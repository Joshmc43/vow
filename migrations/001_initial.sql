-- Vow: database setup. Paste all of this into Supabase > SQL Editor and press Run.

-- PROFILES: one per person who signs in
create table if not exists public.profiles(
  id uuid primary key references auth.users on delete cascade,
  name text not null default '',
  email text
);

-- GOALS (vows)
create table if not exists public.goals(
  id uuid primary key default gen_random_uuid(),
  owner uuid not null default auth.uid() references auth.users on delete cascade,
  title text not null,
  why text not null default '',
  slip text not null default '',
  days int not null check (days between 1 and 365),
  deadline time not null default '21:00',
  tz text not null default 'Australia/Perth',
  start_day date not null,
  ending boolean not null default false,
  closed boolean not null default false,
  worked text not null default '',
  didnt text not null default '',
  created_at timestamptz not null default now()
);

-- CHECK-INS: one per vow per day
create table if not exists public.checkins(
  id uuid primary key default gen_random_uuid(),
  goal_id uuid not null references public.goals on delete cascade,
  owner uuid not null default auth.uid() references auth.users on delete cascade,
  day date not null,
  note text not null default '',
  video_path text,
  created_at timestamptz not null default now(),
  unique(goal_id, day)
);

-- CREW: who can see your vows (by email)
create table if not exists public.crew(
  owner uuid not null default auth.uid() references auth.users on delete cascade,
  member_email text not null check (member_email = lower(member_email)),
  created_at timestamptz not null default now(),
  primary key(owner, member_email)
);

-- HELPERS
create or replace function public.my_email() returns text
language sql stable as $$ select lower(coalesce(auth.jwt()->>'email','')) $$;

create or replace function public.can_view(target uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select auth.uid() = target
      or exists(select 1 from public.crew c
                where c.owner = target and c.member_email = public.my_email() and public.my_email() <> '');
$$;

-- New sign-ups get a profile row automatically
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles(id, email) values (new.id, lower(new.email)) on conflict (id) do nothing;
  return new;
end $$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- RULES THE SERVER ENFORCES (no back-dating, no late check-ins, no editing history)
create or replace function public.checkin_guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare g public.goals; loc timestamp;
begin
  select * into g from public.goals where id = new.goal_id;
  if g.id is null or g.owner <> auth.uid() then raise exception 'Not your vow'; end if;
  if g.closed or g.ending then raise exception 'This vow is finished'; end if;
  loc := now() at time zone g.tz;
  if new.day <> loc::date then raise exception 'You can only check in for today'; end if;
  if loc::time > g.deadline then raise exception 'Deadline passed. Today is a blip.'; end if;
  if new.day < g.start_day or new.day > g.start_day + g.days - 1 then raise exception 'Outside this vow''s dates'; end if;
  new.owner := auth.uid(); new.created_at := now();
  return new;
end $$;
drop trigger if exists checkin_guard on public.checkins;
create trigger checkin_guard before insert on public.checkins
  for each row execute function public.checkin_guard();

create or replace function public.checkin_lock() returns trigger
language plpgsql as $$
begin
  new.day := old.day; new.goal_id := old.goal_id; new.owner := old.owner; new.created_at := old.created_at;
  return new;
end $$;
drop trigger if exists checkin_lock on public.checkins;
create trigger checkin_lock before update on public.checkins
  for each row execute function public.checkin_lock();

create or replace function public.goal_lock() returns trigger
language plpgsql as $$
begin
  new.owner := old.owner; new.start_day := old.start_day; new.tz := old.tz;
  new.deadline := old.deadline; new.created_at := old.created_at;
  if new.days > old.days then new.days := old.days; end if;
  if old.closed then new.closed := true; end if;
  return new;
end $$;
drop trigger if exists goal_lock on public.goals;
create trigger goal_lock before update on public.goals
  for each row execute function public.goal_lock();

-- ROW LEVEL SECURITY: you write your own; your crew can read
alter table public.profiles enable row level security;
alter table public.goals    enable row level security;
alter table public.checkins enable row level security;
alter table public.crew     enable row level security;

drop policy if exists p_sel on public.profiles;
drop policy if exists p_ins on public.profiles;
drop policy if exists p_upd on public.profiles;
create policy p_sel on public.profiles for select to authenticated using (public.can_view(id));
create policy p_ins on public.profiles for insert to authenticated with check (id = auth.uid());
create policy p_upd on public.profiles for update to authenticated using (id = auth.uid()) with check (id = auth.uid());

drop policy if exists g_sel on public.goals;
drop policy if exists g_ins on public.goals;
drop policy if exists g_upd on public.goals;
drop policy if exists g_del on public.goals;
create policy g_sel on public.goals for select to authenticated using (public.can_view(owner));
create policy g_ins on public.goals for insert to authenticated with check (owner = auth.uid());
create policy g_upd on public.goals for update to authenticated using (owner = auth.uid()) with check (owner = auth.uid());
create policy g_del on public.goals for delete to authenticated using (owner = auth.uid());

drop policy if exists c_sel on public.checkins;
drop policy if exists c_ins on public.checkins;
drop policy if exists c_upd on public.checkins;
create policy c_sel on public.checkins for select to authenticated using (public.can_view(owner));
create policy c_ins on public.checkins for insert to authenticated with check (owner = auth.uid());
create policy c_upd on public.checkins for update to authenticated using (owner = auth.uid()) with check (owner = auth.uid());

drop policy if exists cr_sel on public.crew;
drop policy if exists cr_ins on public.crew;
drop policy if exists cr_del on public.crew;
create policy cr_sel on public.crew for select to authenticated using (owner = auth.uid() or member_email = public.my_email());
create policy cr_ins on public.crew for insert to authenticated with check (owner = auth.uid());
create policy cr_del on public.crew for delete to authenticated using (owner = auth.uid());

grant usage on schema public to authenticated;
grant select, insert, update on public.profiles to authenticated;
grant select, insert, update, delete on public.goals to authenticated;
grant select, insert, update on public.checkins to authenticated;
grant select, insert, delete on public.crew to authenticated;
grant execute on function public.my_email(), public.can_view(uuid) to authenticated;

-- VIDEO STORAGE: private bucket; files live under <your user id>/...
insert into storage.buckets(id, name, public, file_size_limit)
values ('checkins', 'checkins', false, 52428800)
on conflict (id) do nothing;

drop policy if exists "vow upload own" on storage.objects;
drop policy if exists "vow delete own" on storage.objects;
drop policy if exists "vow read crew" on storage.objects;
create policy "vow upload own" on storage.objects for insert to authenticated
  with check (bucket_id = 'checkins' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "vow delete own" on storage.objects for delete to authenticated
  using (bucket_id = 'checkins' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "vow read crew" on storage.objects for select to authenticated
  using (bucket_id = 'checkins' and public.can_view(((storage.foldername(name))[1])::uuid));
