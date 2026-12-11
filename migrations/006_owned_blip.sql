-- 006: let a man own a miss on the day (shown in the app as "Miss")
-- An owned blip is a check-in row with blip = true. It counts as a blip, not a kept day.

alter table public.checkins add column if not exists blip boolean not null default false;

-- Same rules as before, except an owned blip can be logged any time today (even after the deadline)
create or replace function public.checkin_guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare g public.goals; loc timestamp;
begin
  select * into g from public.goals where id = new.goal_id;
  if g.id is null or g.owner <> auth.uid() then raise exception 'Not your vow'; end if;
  if g.closed or g.ending then raise exception 'This vow is finished'; end if;
  loc := now() at time zone g.tz;
  if new.day <> loc::date then raise exception 'You can only check in for today'; end if;
  if not new.blip and loc::time > g.deadline then raise exception 'Deadline passed. Today is a miss.'; end if;
  if new.day < g.start_day or new.day > g.start_day + g.days - 1 then raise exception 'Outside this vow''s dates'; end if;
  new.owner := auth.uid(); new.created_at := now();
  return new;
end $$;

-- A blip can't be turned into a kept day afterwards
create or replace function public.checkin_lock() returns trigger
language plpgsql as $$
begin
  new.day := old.day; new.goal_id := old.goal_id; new.owner := old.owner; new.created_at := old.created_at;
  new.blip := old.blip;
  return new;
end $$;
