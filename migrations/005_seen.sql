-- Vow: "Seen" replaces the emoji reactions.
-- Paste into Supabase > SQL Editor and press Run. Safe to run more than once.
-- Older emoji reactions stay in the table and simply count as "seen" in the app.

alter table public.reactions drop constraint if exists reactions_kind_check;
alter table public.reactions add constraint reactions_kind_check
  check (kind in ('seen','fire','strong','fist','clap','comment'));
