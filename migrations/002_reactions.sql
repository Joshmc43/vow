-- Vow: reactions and comments on check-ins.
-- Paste into Supabase > SQL Editor and press Run. Safe to run more than once.

create table if not exists public.reactions(
  id uuid primary key default gen_random_uuid(),
  checkin_id uuid not null references public.checkins on delete cascade,
  owner uuid not null references auth.users on delete cascade,      -- whose vow it is
  author uuid not null default auth.uid() references auth.users on delete cascade,
  author_name text not null default '',
  kind text not null check (kind in ('fire','strong','fist','clap','comment')),
  comment text not null default '' check (char_length(comment) <= 280),
  created_at timestamptz not null default now()
);
create unique index if not exists reactions_one_each
  on public.reactions(checkin_id, author, kind) where kind <> 'comment';
create index if not exists reactions_owner on public.reactions(owner);

-- Fill in owner, author and name on the server so nobody can fake them
create or replace function public.reaction_fill() returns trigger
language plpgsql security definer set search_path = public as $$
declare o uuid; n text;
begin
  select c.owner into o from public.checkins c where c.id = new.checkin_id;
  if o is null then raise exception 'Check-in not found'; end if;
  if not public.can_view(o) then raise exception 'Not in this crew'; end if;
  select nullif(p.name,'') into n from public.profiles p where p.id = auth.uid();
  new.owner := o;
  new.author := auth.uid();
  new.author_name := coalesce(n, split_part(public.my_email(), '@', 1), 'A mate');
  new.created_at := now();
  if new.kind <> 'comment' then new.comment := ''; end if;
  if new.kind = 'comment' and btrim(new.comment) = '' then raise exception 'Empty comment'; end if;
  return new;
end $$;
drop trigger if exists reaction_fill on public.reactions;
create trigger reaction_fill before insert on public.reactions
  for each row execute function public.reaction_fill();

alter table public.reactions enable row level security;
drop policy if exists r_sel on public.reactions;
drop policy if exists r_ins on public.reactions;
drop policy if exists r_del on public.reactions;
create policy r_sel on public.reactions for select to authenticated using (public.can_view(owner));
create policy r_ins on public.reactions for insert to authenticated with check (author = auth.uid() and public.can_view(owner));
create policy r_del on public.reactions for delete to authenticated using (author = auth.uid());

grant select, insert, delete on public.reactions to authenticated;
