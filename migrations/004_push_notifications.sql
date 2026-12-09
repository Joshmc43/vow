-- Vow: push notifications (deadline reminders + reaction alerts).
-- Paste into Supabase > SQL Editor and press Run. Safe to run more than once.

-- Each phone/browser that has turned notifications on
create table if not exists public.push_subs(
  endpoint text primary key,
  user_id uuid not null references auth.users on delete cascade,
  p256dh text not null,
  auth text not null,
  created_at timestamptz not null default now()
);
create index if not exists push_subs_user on public.push_subs(user_id);
alter table public.push_subs enable row level security;
drop policy if exists ps_sel on public.push_subs;
create policy ps_sel on public.push_subs for select to authenticated using (user_id = auth.uid());
grant select on public.push_subs to authenticated;

-- Save / remove this device's subscription (always for the signed-in user)
create or replace function public.save_push_sub(p_endpoint text, p_p256dh text, p_auth text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Not signed in'; end if;
  insert into public.push_subs(endpoint, user_id, p256dh, auth)
  values (p_endpoint, auth.uid(), p_p256dh, p_auth)
  on conflict (endpoint) do update set user_id = auth.uid(), p256dh = excluded.p256dh, auth = excluded.auth;
end $$;

create or replace function public.delete_push_sub(p_endpoint text)
returns void language sql security definer set search_path = public as $$
  delete from public.push_subs where endpoint = p_endpoint and user_id = auth.uid();
$$;
grant execute on function public.save_push_sub(text, text, text), public.delete_push_sub(text) to authenticated;

-- Remembers which reminders were already sent, so nobody gets doubles
create table if not exists public.notif_log(
  goal_id uuid not null references public.goals on delete cascade,
  day date not null,
  kind text not null,
  sent_at timestamptz not null default now(),
  primary key (goal_id, day, kind)
);
alter table public.notif_log enable row level security;   -- server-only, no policies

-- Reactions get a "notified" stamp; mark existing ones so there's no backlog of alerts
alter table public.reactions add column if not exists notified_at timestamptz;
update public.reactions set notified_at = now() where notified_at is null;
